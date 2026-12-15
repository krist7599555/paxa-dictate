// Hold the hotkey, speak Thai or English: the text is typed into the focused app as it is heard.
import { NodeHttpClient, NodeRuntime, NodeServices } from "@effect/platform-node"
import { isSea } from "node:sea"
import { Engine } from "@paxalabs/poopeyasr/engine"
import { MODEL_URL } from "@paxalabs/poopeyasr/fetch"
import { Config, Console, Deferred, Effect, FileSystem, Layer, Path, Queue, Ref, Stream, SubscriptionRef } from "effect"
import { HttpClient } from "effect/http"
import { ChildProcess, ChildProcessSpawner } from "effect/process"
import type { State } from "./protocol.ts"
import { serveUi } from "./server.ts"
import { boostOf, formatWords, parseWords, polish } from "./words.ts"

const HOTKEY_NAMES: Record<string, string> = { "61": "Right ⌥", "62": "Right ⌃", "54": "Right ⌘", "60": "Right ⇧" }

// Not exported by the package: the SHA-256 its fetchModel() checks MODEL_URL's weights against.
const WEIGHTS = "model.int8.safetensors"
const WEIGHTS_SHA256 = "7eab7579fcf01491119c088eccef7d009095bb6ff877d77f99d11ffaafef001a"

const sha256 = (bytes: Uint8Array) =>
  Effect.promise(() => crypto.subtle.digest("SHA-256", bytes as Uint8Array<ArrayBuffer>)).pipe(
    Effect.map((d) => Array.from(new Uint8Array(d), (x) => x.toString(16).padStart(2, "0")).join(""))
  )

/** A model file, from ~/.cache/paxa-poopeyasr or downloaded there once. */
const modelFile = Effect.fn("modelFile")(function*(name: string, expectedSha?: string) {
  const fs = yield* FileSystem.FileSystem
  const path = yield* Path.Path
  const dir = path.join(yield* Config.String("HOME"), ".cache", "paxa-poopeyasr")
  const file = path.join(dir, name)
  if (yield* fs.exists(file)) return yield* fs.readFile(file)
  yield* Console.log(`Downloading ${name}…`)
  const response = yield* HttpClient.get(MODEL_URL + name).pipe(Effect.flatMap((r) => r.status === 200 ? Effect.succeed(r) : Effect.fail(new Error(`${name}: HTTP ${r.status}`))))
  const bytes = new Uint8Array(yield* response.arrayBuffer)
  if (expectedSha && (yield* sha256(bytes)) !== expectedSha) return yield* Effect.fail(new Error(`${name}: SHA-256 differs from the published file`))
  yield* fs.makeDirectory(dir, { recursive: true })
  yield* fs.writeFile(file, bytes)
  return bytes
})

const loadEngine = Effect.gen(function*() {
  const config = JSON.parse(new TextDecoder().decode(yield* modelFile("config.json")))
  const weights = yield* modelFile(WEIGHTS, WEIGHTS_SHA256)
  const buffer = weights.buffer.slice(weights.byteOffset, weights.byteOffset + weights.byteLength) as ArrayBuffer
  return yield* Effect.tryPromise(() => Engine.create(config, buffer, "cpu"))
})

const DEFAULT_WORDS = "# Special words, one per line: written as you want them (AI, Claude Code),\n# or heard=written for Thai you say (เอไอ=AI). Edit here or in the window.\nAI\nLLM\nClaude Code\nไฟล์\nเทสต์\n"

/** ~/.config/paxa-dictate/words.txt, written with a few defaults on the first run. */
const wordsFile = Effect.gen(function*() {
  const fs = yield* FileSystem.FileSystem
  const path = yield* Path.Path
  const dir = path.join(yield* Config.String("HOME"), ".config", "paxa-dictate")
  const file = path.join(dir, "words.txt")
  if (!(yield* fs.exists(file))) {
    yield* fs.makeDirectory(dir, { recursive: true })
    yield* fs.writeFileString(file, DEFAULT_WORDS)
  }
  return file
})

/** Raw little-endian float32 bytes -> samples, carrying a split sample over to the next chunk. */
export const toSamples = <E, R>(bytes: Stream.Stream<Uint8Array, E, R>) =>
  bytes.pipe(
    Stream.mapAccum(() => new Uint8Array(0), (rest, chunk) => {
      const all = new Uint8Array(rest.length + chunk.length)
      all.set(rest)
      all.set(chunk, rest.length)
      const whole = all.length - (all.length % 4)
      return [all.slice(whole), [new Float32Array(all.slice(0, whole).buffer)]] as const
    })
  )

/** Keystrokes that turn `typed` into `text`: backspaces over where they differ, then the new tail. */
export const edits = (typed: string, text: string): Array<string> => {
  const a = Array.from(typed), b = Array.from(text)
  let same = 0
  while (same < a.length && same < b.length && a[same] === b[same]) same++
  const out: Array<string> = []
  // ponytail: counts code points; an app whose backspace deletes a whole Thai cluster would over-delete
  if (a.length > same) out.push(`b ${a.length - same}`)
  if (b.length > same) out.push(`t ${b.slice(same).join("")}`)
  return out
}

const program = Effect.gen(function*() {
  const fs = yield* FileSystem.FileSystem
  const path = yield* Path.Path
  const spawner = yield* ChildProcessSpawner.ChildProcessSpawner
  // In the app the bundle is the executable: Contents/MacOS/{PaxaDictate,helper}, Contents/Resources/{start.wav,app.js}
  const contents = path.dirname(path.dirname(process.execPath))
  const resource = (dev: string, app: string) => isSea() ? Effect.succeed(path.join(contents, app)) : path.fromFileUrl(new URL(dev, import.meta.url))
  const helper = yield* resource("../bin/helper", "MacOS/helper")
  const startSound = yield* resource("../sounds/start.wav", "Resources/start.wav")
  const appJs = yield* resource("../dist/ui/app.js", "Resources/app.js")
  const key = yield* Config.String("DICTATE_KEY").pipe(Config.withDefault("61"))
  const mode = yield* Config.String("DICTATE_MODE").pipe(Config.withDefault("stream"))

  const sound = (file: string) => spawner.exitCode(ChildProcess.make("afplay", [file])).pipe(Effect.ignore, Effect.forkDetach)

  // The helper first: its menu bar icon shows the model loading, and its Quit ends this program (stdout closes).
  const keys = yield* ChildProcess.make(helper, ["keys", key], { stderr: "inherit" })
  const commands = yield* Queue.unbounded<string>()
  yield* Stream.fromQueue(commands).pipe(Stream.map((c) => c + "\n"), Stream.encodeText, Stream.run(keys.stdin), Effect.forkScoped)

  const wordsPath = yield* wordsFile
  const state = yield* SubscriptionRef.make<State>({
    status: "loading", target: "type", text: "", done: 0, final: "",
    words: yield* fs.readFileString(wordsPath), hotkey: HOTKEY_NAMES[key] ?? `key ${key}`
  })
  const setState = (f: (s: State) => Partial<State>) => SubscriptionRef.update(state, (s) => ({ ...s, ...f(s) }))

  // The window comes up while the model loads; it shows "loading" until ready.
  const ui = yield* serveUi({ state, appJs, start: (target) => start(target), stop: () => stop("window"), copy: (text) => Queue.offer(commands, `c ${Buffer.from(text).toString("base64")}`), saveWords: (text) => saveWords(text) })
  yield* Queue.offer(commands, `u ${ui}`)

  yield* Console.log("Loading Paxa PoopeyASR…")
  const engine = yield* loadEngine
  yield* Queue.offer(commands, "r")
  yield* setState(() => ({ status: "ready" }))

  const saveWords = (text: string) =>
    fs.writeFileString(wordsPath, formatWords(parseWords(text))).pipe(
      Effect.andThen(setState(() => ({ words: text }))),
      Effect.orDie
    )

  /** One dictation: mic -> stream -> keystrokes or the window, until `released`, then the rest of the text. */
  const dictate = (released: Deferred.Deferred<void>, target: State["target"]) =>
    Effect.scoped(Effect.gen(function*() {
      yield* sound(startSound)
      const words = parseWords((yield* SubscriptionRef.get(state)).words)
      const boost = boostOf(words)
      const live = engine.stream(boost.length ? { boost } : {})
      let heard = ""
      let typed = ""
      const show = (raw: string) =>
        Effect.gen(function*() {
          heard = raw
          const text = polish(raw, words)
          if (target === "type" && mode === "stream") yield* Queue.offerAll(commands, edits(typed, text))
          typed = text
          yield* setState(() => ({ text }))
        })
      yield* setState(() => ({ status: "listening", target, text: "" }))
      const mic = yield* ChildProcess.make(helper, ["mic"], { stderr: "inherit" })
      yield* Deferred.await(released).pipe(Effect.andThen(mic.kill()), Effect.ignore, Effect.forkScoped)
      yield* mic.stdout.pipe(
        toSamples,
        Stream.mapEffect((samples) => Effect.tryPromise(() => live.feed(samples))),
        Stream.runForEach((r) => r.text === heard ? Effect.void : show(r.text))
      )
      yield* show((yield* Effect.tryPromise(() => live.finish())).text)
      if (target === "type" && mode !== "stream") yield* Queue.offerAll(commands, edits("", typed))
      if (target === "window") yield* setState((s) => ({ done: s.done + 1, final: typed, text: "" }))
      yield* sound("/System/Library/Sounds/Purr.aiff")
      yield* Console.log(typed ? `→ ${typed}` : "(nothing heard)")
    }))

  // One dictation at a time, from the hotkey or the window's button.
  const current = yield* Ref.make<{ released: Deferred.Deferred<void>; target: State["target"] } | undefined>(undefined)
  const scope = yield* Effect.scope
  const start = (target: State["target"]) =>
    Effect.gen(function*() {
      if (yield* Ref.get(current)) return
      const released = yield* Deferred.make<void>()
      yield* Ref.set(current, { released, target })
      yield* dictate(released, target).pipe(
        Effect.catchCause((cause) => Console.error("Dictation failed:", cause)),
        Effect.ensuring(Effect.andThen(Ref.set(current, undefined), setState(() => ({ status: "ready", text: "" })))),
        Effect.provideService(ChildProcessSpawner.ChildProcessSpawner, spawner),
        Effect.forkIn(scope)
      )
    })
  // Each source ends only its own dictation: tapping the hotkey (Option for a special character) keeps a window one going.
  const stop = (target: State["target"]) =>
    Effect.flatMap(Ref.get(current), (now) => now?.target === target ? Deferred.succeed(now.released, undefined) : Effect.void)

  yield* Console.log(`Ready. Hold key ${key} to talk (mode: ${mode}). Quit from the menu bar or Ctrl-C.`)
  yield* keys.stdout.pipe(
    Stream.decodeText,
    Stream.splitLines,
    Stream.runForEach((event) => event === "down" ? start("type") : event === "up" ? stop("type") : Effect.void)
  )
})

if (import.meta.main) {
  program.pipe(
    Effect.scoped,
    Effect.provide(Layer.mergeAll(NodeServices.layer, NodeHttpClient.layerUndici)),
    NodeRuntime.runMain
  )
}
