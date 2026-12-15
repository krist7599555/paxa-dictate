// Native side of the dictation daemon. src/main.ts spawns it in two modes:
//   helper keys <keycode>  stdout: "down"/"up" when the key is held/released
//                          stdin:  "t <text>" types text, "b <n>" presses backspace n times,
//                                  "r" model ready, "u <url>" the window's page (opened at once),
//                                  "c <base64>" copies UTF-8 text to the clipboard
//   helper mic             stdout: 16 kHz mono float32 little-endian samples until killed
import AVFoundation
import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import Security
import WebKit

func fail(_ message: String) -> Never {
  FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
  exit(1)
}

// MARK: keys + typing

var keyCode: Int64 = 61  // Right Option
var held = false
var tap: CFMachPort?
// A private source and empty flags, so a still-held hotkey (Option) does not modify the typed text.
let source = CGEventSource(stateID: .privateState)

func post(keyCode: CGKeyCode, text: [UniChar]? = nil) {
  for down in [true, false] {
    let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down)
    if let text { event?.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
    event?.flags = []
    event?.post(tap: .cghidEventTap)
  }
}

func type(_ text: String) {
  // An event carries at most 20 UTF-16 units; split between characters (grapheme clusters), never inside one.
  var chunk = ""
  for character in text {
    if chunk.utf16.count + character.utf16.count > 20 {
      post(keyCode: 0, text: Array(chunk.utf16))
      chunk = ""
    }
    chunk.append(character)
  }
  if !chunk.isEmpty { post(keyCode: 0, text: Array(chunk.utf16)) }
}

enum Status: String {
  case loading = "hourglass", ready = "mic", listening = "mic.fill", blocked = "exclamationmark.triangle"
}

// Made in keys(), after NSApplication: `helper mic` must not show an icon.
var statusItem: NSStatusItem?
var statusLine: NSMenuItem?

func show(_ status: Status, _ text: String) {
  statusItem?.button?.image = NSImage(systemSymbolName: status.rawValue, accessibilityDescription: text)
  statusItem?.button?.image?.isTemplate = true
  statusLine?.title = text
}

// MARK: window

var pageURL: URL?
var window: NSWindow?

/** The click-to-talk window: the daemon's page in a WKWebView, no title bar or URL bar. Closing only hides it. */
@objc class Opener: NSObject, WKNavigationDelegate {
  // WebKit's page process can die (memory pressure, a WebKit bug); the window would stay blank. Load the page again.
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    FileHandle.standardError.write("Window page process ended; reloading\n".data(using: .utf8)!)
    webView.reload()
  }
  @objc func open() {
    guard let pageURL else { return }
    if window == nil {
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.isMovableByWindowBackground = true
      w.isReleasedWhenClosed = false
      w.title = "Paxa Dictate (Unofficial)"
      let web = WKWebView(frame: w.contentView!.bounds)
      web.autoresizingMask = [.width, .height]
      web.setValue(false, forKey: "drawsBackground")
      web.navigationDelegate = self
      web.load(URLRequest(url: pageURL))
      w.contentView = web
      w.center()
      window = w
    }
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }
}
let opener = Opener()

// MARK: updates

let repo = "krist7599555/paxa-dictate"
let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String  // nil when the bare binary runs outside its .app

struct Release: Decodable {
  struct Asset: Decodable { let name: String, browser_download_url: URL, digest: String? }
  let tag_name: String, assets: [Asset]
  var version: String { String(tag_name.drop { $0 == "v" }) }
}
struct Failure: LocalizedError { let errorDescription: String?; init(_ s: String) { errorDescription = s } }

func newer(_ a: String, than b: String) -> Bool { a.compare(b, options: .numeric) == .orderedDescending }

func latestRelease() async throws -> Release {
  let (data, resp) = try await URLSession.shared.data(from: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
  let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
  guard status == 200 else { throw Failure("GitHub answered HTTP \(status)") }
  return try JSONDecoder().decode(Release.self, from: data)
}

func run(_ exe: String, _ args: [String]) async -> Int32 {
  await withCheckedContinuation { done in
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    p.terminationHandler = { done.resume(returning: $0.terminationStatus) }
    do { try p.run() } catch { done.resume(returning: -1) }
  }
}

/// True when `app` meets the running app's designated requirement: same identifier, same signing certificate.
/// That is what lets macOS keep the Microphone, Accessibility and Input Monitoring grants across the update.
func sameSigner(_ app: URL) -> Bool {
  var mine: SecStaticCode?, new: SecStaticCode?, requirement: SecRequirement?
  guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &mine) == errSecSuccess, let mine,
        SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
        SecStaticCodeCreateWithPath(app as CFURL, [], &new) == errSecSuccess, let new
  else { return false }
  return SecStaticCodeCheckValidity(new, [], requirement) == errSecSuccess
}

/// Downloads the release's dmg and swaps the app in it for the one at `app`, which stays untouched if any step fails.
/// ponytail: the digest comes from GitHub too, so it catches a broken download, not a hijacked account; the signer check needs the same certificate as the running app.
func installRelease(_ r: Release, over app: URL) async throws {
  guard let dmg = r.assets.first(where: { $0.name.hasSuffix(".dmg") }), let digest = dmg.digest else { throw Failure("no verifiable dmg in \(r.tag_name)") }
  let fm = FileManager.default
  // On the app's own volume, so the final swap is a rename. Throws where the app can't be replaced, such as on the dmg itself.
  let tmp = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
  defer { try? fm.removeItem(at: tmp) }
  let (data, resp) = try await URLSession.shared.data(from: dmg.browser_download_url)
  guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("download failed") }
  guard "sha256:" + SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else { throw Failure("download is corrupt") }
  let file = tmp.appending(path: "update.dmg"), mount = tmp.appending(path: "mount"), new = tmp.appending(path: "new.app")
  try data.write(to: file)
  guard await run("/usr/bin/hdiutil", ["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount.path, file.path]) == 0 else { throw Failure("cannot open the dmg") }
  let copied = await run("/usr/bin/ditto", [mount.appending(path: "PaxaDictate.app").path, new.path]) == 0
  _ = await run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path])
  let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist"))
  guard copied, info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, info?["CFBundleShortVersionString"] as? String == r.version,
        await run("/usr/bin/codesign", ["--verify", "--strict", "--deep", new.path]) == 0
  else { throw Failure("the dmg does not hold a valid \(r.version) app") }
  guard sameSigner(new) else { throw Failure("\(r.version) is signed by another certificate; install it from the dmg") }
  _ = try fm.replaceItemAt(app, withItemAt: new)
}

/// The update rows of the menu: version, check/update, automatic check.
@MainActor final class Updater: NSObject {
  enum State { case idle, checking, upToDate, available(Release), installing(Release), failed(String) }
  var state = State.idle { didSet { render() } }
  var auto = UserDefaults.standard.object(forKey: "autoUpdateCheck") as? Bool ?? true
  let aboutItem = NSMenuItem(title: "Version \(appVersion ?? "dev") · GitHub", action: #selector(github), keyEquivalent: "")
  let updateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  let autoItem = NSMenuItem(title: "Check for Updates Automatically", action: #selector(toggleAuto), keyEquivalent: "")
  var items: [NSMenuItem] { appVersion == nil ? [aboutItem] : [aboutItem, updateItem, autoItem] }

  override init() {
    super.init()
    aboutItem.target = self; autoItem.target = self; updateItem.target = self
    autoItem.state = auto ? .on : .off
    render()
    if appVersion != nil { Task { while true { if auto { await check(quiet: true) }; try? await Task.sleep(for: .seconds(86400)) } } }
  }

  func render() {
    let (title, action): (String, Selector?) = switch state {
    case .idle: ("Check for Updates…", #selector(checkNow))
    case .checking: ("Checking for Updates…", nil)
    case .upToDate: ("\(appVersion ?? "dev") is the latest version", nil)
    case .available(let r): ("Update to \(r.version) (now \(appVersion ?? "dev"))", #selector(update))
    case .installing(let r): ("Updating to \(r.version)…", nil)
    case .failed(let message): (message, #selector(checkNow))
    }
    updateItem.title = title
    updateItem.action = action
  }

  @objc func github() { NSWorkspace.shared.open(URL(string: "https://github.com/\(repo)")!) }
  @objc func toggleAuto() {
    auto.toggle()
    UserDefaults.standard.set(auto, forKey: "autoUpdateCheck")
    autoItem.state = auto ? .on : .off
    if auto { Task { await check(quiet: true) } }
  }
  @objc func checkNow() { Task { await check(quiet: false) } }
  @objc func update() { if case .available(let r) = state { Task { await install(r) } } }

  /// Quiet (automatic) checks only ever speak up about a new version.
  func check(quiet: Bool) async {
    guard let version = appVersion else { return }
    switch state { case .checking, .installing: return; case .available where quiet: break; default: if !quiet { state = .checking } }
    do {
      let r = try await latestRelease()
      if case .installing = state { return }
      if newer(r.version, than: version) { state = .available(r) } else if !quiet {
        state = .upToDate
        try? await Task.sleep(for: .seconds(4))
        if case .upToDate = state { state = .idle }
      }
    } catch { if !quiet { state = .failed("Update check failed: \(error.localizedDescription)") } }
  }

  func install(_ r: Release) async {
    state = .installing(r)
    do {
      let app = Bundle.main.bundleURL
      try await installRelease(r, over: app)
      // Outlives this app and reopens it, once this helper and the daemon that started it are gone. -n: LaunchServices can still list the app for a moment after it quits.
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/sh")
      p.arguments = ["-c", #"n=0; while { kill -0 "$1" || kill -0 "$2"; } 2>/dev/null && [ $n -lt 100 ]; do n=$((n+1)); sleep 0.2; done; open -n "$3""#, "sh",
                     "\(ProcessInfo.processInfo.processIdentifier)", "\(getppid())", app.path]
      try p.run()
      NSApp.terminate(nil)
    } catch { state = .failed("Update failed: \(error.localizedDescription)") }
  }
}
var updater: Updater?

/** Cut, copy, paste and undo keys reach the web view only through a main menu, even a hidden one. */
func editMenu() -> NSMenu {
  let main = NSMenu()
  let edit = NSMenu(title: "Edit")
  edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
  edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
  edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
  edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
  edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
  edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
  edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
  let item = NSMenuItem()
  item.submenu = edit
  main.addItem(item)
  return main
}

func command(_ line: String) {
  if line == "r", tap != nil { show(.ready, "Ready: hold the hotkey and speak") }
  if line.hasPrefix("c "), let data = Data(base64Encoded: String(line.dropFirst(2))), let text = String(data: data, encoding: .utf8) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
  if line.hasPrefix("u "), let url = URL(string: String(line.dropFirst(2))) {
    pageURL = url
    opener.open()
  }
  if line.hasPrefix("t ") { type(String(line.dropFirst(2))) }
  if line.hasPrefix("b "), let n = Int(line.dropFirst(2)) { for _ in 0..<n { post(keyCode: 51) } }
}

func keys() {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  app.mainMenu = editMenu()
  let menu = NSMenu()
  let line = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  statusLine = line
  menu.addItem(line)
  menu.addItem(NSMenuItem(title: "Paxa PoopeyASR by Paxa Labs", action: nil, keyEquivalent: ""))
  menu.addItem(.separator())
  let openItem = NSMenuItem(title: "Open Paxa Dictate…", action: #selector(Opener.open), keyEquivalent: "o")
  openItem.target = opener
  menu.addItem(openItem)
  menu.addItem(.separator())
  MainActor.assumeIsolated {
    updater = Updater()
    updater?.items.forEach { menu.addItem($0) }
  }
  menu.addItem(.separator())
  menu.addItem(NSMenuItem(title: "Quit Paxa Dictate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
  statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  statusItem?.menu = menu
  show(.loading, "Loading the model…")

  if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }
  if !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }
  let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
  tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
    callback: { _, type, event, _ in
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
      } else if event.getIntegerValueField(.keyboardEventKeycode) == keyCode {
        // ponytail: toggles per flagsChanged; desyncs if the key is held while the helper starts
        held.toggle()
        print(held ? "down" : "up")
        fflush(stdout)
        show(held ? .listening : .ready, held ? "Listening…" : "Ready: hold the hotkey and speak")
      }
      return Unmanaged.passUnretained(event)
    }, userInfo: nil)
  if let tap {
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
  } else {
    // Keep the icon up so the user sees why nothing happens.
    FileHandle.standardError.write("No Input Monitoring access\n".data(using: .utf8)!)
    DispatchQueue.main.async { show(.blocked, "Allow Input Monitoring and Accessibility, then reopen") }
  }
  Thread.detachNewThread {
    while let line = readLine() { DispatchQueue.main.async { command(line) } }
    exit(0)  // stdin closed: the daemon is gone
  }
  app.run()
}

// MARK: mic

func mic() {
  if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
    let asked = DispatchSemaphore(value: 0)
    AVCaptureDevice.requestAccess(for: .audio) { _ in asked.signal() }
    asked.wait()
  }
  guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
    fail("No microphone access: allow Microphone for this terminal app")
  }
  let engine = AVAudioEngine()
  let input = engine.inputNode
  let inFormat = input.outputFormat(forBus: 0)
  let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
  guard inFormat.sampleRate > 0, let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
    fail("No microphone input")
  }
  let tap: AVAudioNodeTapBlock = { buffer, _ in
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / inFormat.sampleRate) + 32
    guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
    var given = false
    converter.convert(to: out, error: nil) { _, status in
      if given { status.pointee = .noDataNow; return nil }
      given = true
      status.pointee = .haveData
      return buffer
    }
    let n = Int(out.frameLength)
    if n > 0 { FileHandle.standardOutput.write(Data(bytes: out.floatChannelData![0], count: n * 4)) }
  }
  // ponytail: deprecated in macOS 27, but its throwing replacement exists only in the macOS 27 SDK; switch once macOS 14-26 support is dropped.
  input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inFormat.sampleRate / 10), format: inFormat, block: tap)
  do { try engine.start() } catch { fail("Cannot start the microphone: \(error)") }
  dispatchMain()
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "keys":
  if args.count > 2, let code = Int64(args[2]) { keyCode = code }
  keys()
case "mic":
  mic()
default:
  fail("usage: helper keys [keycode] | helper mic")
}
