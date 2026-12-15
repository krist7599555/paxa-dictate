// Native side of the dictation daemon. src/main.ts spawns it in two modes:
//   helper keys <keycode>  stdout: "down"/"up" when the key is held/released
//                          stdin:  "t <text>" types text, "b <n>" presses backspace n times,
//                                  "r" model ready, "u <url>" the window's page (opened at once),
//                                  "c <base64>" copies UTF-8 text to the clipboard
//   helper mic             stdout: 16 kHz mono float32 little-endian samples until killed
import AVFoundation
import AppKit
import CoreGraphics
import Foundation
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
  // The non-deprecated form throws; Swift sees it only as __installTap (NS_REFINED_FOR_SWIFT, no overlay yet),
  // and since its NSError** is not the last parameter, the import keeps an empty `error: ()` argument.
  do { try input.__installTap(onBus: 0, bufferSize: AVAudioFrameCount(inFormat.sampleRate / 10), format: inFormat, error: (), block: tap) } catch {
    fail("Cannot read the microphone: \(error)")
  }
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
