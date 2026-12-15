// The window: click-to-talk and the special words, as an Effect UI app served by src/server.ts.
import { Effect, Layer, Queue, Schema, Stream } from "effect"
import { AsyncResult } from "effect/reactivity"
import { Command, Component, Query, UiSchema } from "effect/ui"
import { BrowserHost, Html } from "effect/ui/html"
import { State } from "../protocol.ts"
import { parseWords } from "../words.ts"
// @ts-expect-error esbuild inlines it as a data: URL (--loader:.svg=dataurl)
import logo from "../../assets/icon.svg"
// @ts-expect-error esbuild inlines it as a string (--loader:.css=text)
import css from "./style.css"

const token = new URLSearchParams(location.search).get("t") ?? ""
const call = (method: string, path: string, body?: string) =>
  Effect.promise(() => fetch(`${path}?t=${token}`, body === undefined ? { method } : { method, body })).pipe(Effect.asVoid)

/** The daemon's State, pushed over server-sent events; EventSource reconnects by itself. */
class DaemonState extends Query.StreamService<DaemonState>()("dictate/DaemonState", { args: {}, success: State }) {
  static readonly layer = this.toLayer(Effect.succeed(() =>
    Stream.callback<State>((queue) =>
      Effect.acquireRelease(
        Effect.sync(() => {
          const source = new EventSource(`/events?t=${token}`)
          source.onmessage = (e) => Queue.offerUnsafe(queue, JSON.parse(e.data) as State)
          return source
        }),
        (source) => Effect.sync(() => source.close())
      )
    )
  ))
}

const Message = UiSchema.TaggedEnum({
  EditedText: { text: Schema.String },
  EditedWords: { text: Schema.String },
  SavedWords: { text: Schema.String },
  ClickedTalk: {},
  ClickedStop: {},
  ClickedCopy: {},
  Flashed: { what: Schema.Literals(["copied", "saved"]) },
  ClearedFlash: {},
  Finished: { done: Schema.Number, final: Schema.String }
})

class StartTalking extends Command.Service<StartTalking>()("dictate/StartTalking", { args: {}, success: Schema.Void }) {
  static readonly layer = this.toLayer(Effect.succeed(() => call("POST", "/start")))
}
class StopTalking extends Command.Service<StopTalking>()("dictate/StopTalking", { args: {}, success: Schema.Void }) {
  static readonly layer = this.toLayer(Effect.succeed(() => call("POST", "/stop")))
}
class SaveWords extends Command.Service<SaveWords>()("dictate/SaveWords", { args: { text: Schema.String }, success: Message }) {
  static readonly layer = this.toLayer(Effect.succeed(({ text }) => call("PUT", "/words", text).pipe(Effect.as(Message.Flashed({ what: "saved" })))))
}
class CopyText extends Command.Service<CopyText>()("dictate/CopyText", { args: { text: Schema.String }, success: Message }) {
  static readonly layer = this.toLayer(Effect.succeed(({ text }) => call("POST", "/copy", text).pipe(Effect.as(Message.Flashed({ what: "copied" })))))
}
/** "คัดลอกแล้ว" and "บันทึกแล้ว" show for a moment. */
class ClearFlash extends Command.Service<ClearFlash>()("dictate/ClearFlash", { args: {}, success: Message, mode: "switch" }) {
  static readonly layer = this.toLayer(Effect.succeed(() => Effect.sleep("1500 millis").pipe(Effect.as(Message.ClearedFlash()))))
}

/** Shown comma-separated in the field; the file keeps one per line. */
const wordList = (text: string) => parseWords(text).map((w) => (w.from === w.to ? w.to : `${w.from}=${w.to}`)).join(", ")
const join = (a: string, b: string) => (a && b ? `${a.trimEnd()} ${b}` : a || b)

const AppNoDeps = Html.component({
  name: "Dictate",
  model: Schema.Struct({
    text: Schema.String,
    /** The words field while edited; null shows the saved words. */
    words: Schema.NullOr(Schema.String),
    /** The last finished dictation already put in `text`. */
    done: Schema.Number,
    flash: Schema.Literals(["", "copied", "saved"])
  }),
  message: Message,
  queries: {
    state: {
      query: DaemonState,
      args: () => ({}),
      onChange: (result) =>
        AsyncResult.isSuccess(result) ? Message.Finished({ done: result.value.done, final: result.value.final }) : undefined
    }
  }
}).make({
  init: () => ({ text: "", words: null, done: -1, flash: "" as const }),
  update: {
    EditedText: ($, { text }) => $.evolve({ text: () => text }),
    EditedWords: ($, { text }) => $.evolve({ words: () => text }),
    // Saved on change (blur or Enter): the next dictation uses them.
    SavedWords: ($, { text }) => $.set({ ...$.model, words: null }).run(SaveWords.make({ text })),
    ClickedTalk: ($) => $.run(StartTalking.make({}).pipe(Command.asNoop)),
    ClickedStop: ($) => $.run(StopTalking.make({}).pipe(Command.asNoop)),
    ClickedCopy: ($) => $.run(CopyText.make({ text: $.model.text })),
    Flashed: ($, { what }) => $.set({ ...$.model, flash: what }).run(ClearFlash.make({})),
    ClearedFlash: ($) => $.evolve({ flash: () => "" as const }),
    // The first State only sets the count; each later finished dictation is appended to the text.
    Finished: ($, { done, final }) =>
      done === $.model.done ? $.model : $.evolve({ done: () => done, text: (t) => ($.model.done < 0 ? t : join(t, final)) })
  },
  view: (h, model) => {
    const state = AsyncResult.isSuccess(h.queries.state) ? h.queries.state.value : undefined
    const status = state?.status ?? "loading"
    const listeningHere = status === "listening" && state?.target === "window"
    const text = listeningHere ? join(model.text, state.text) : model.text
    const hotkey = state?.hotkey ?? "Right ⌥"
    const [tone, label] = status === "loading"
      ? ["wait", "กำลังโหลดโมเดล"]
      : status === "ready"
      ? ["ok", "พร้อม"]
      : listeningHere
      ? ["live", "กำลังฟัง"]
      : ["live", "กำลังพิมพ์ลงแอปที่เปิดอยู่"]
    return h.div(
      h.header(
        h.img.class("logo").attrs({ src: logo as string, alt: "" }),
        h.h1("Paxa Dictate ", h.span.class("tag").children("Unofficial")),
        h.span.class("pill", tone).attr("role", "status").children(label)
      ),
      h.main(
        h.p.class("lead").children("พูดไทยหรืออังกฤษแล้วได้ข้อความ เสียงไม่ออกจากเครื่องนี้"),
        h.div.class("card", listeningHere && "live").children(
          h.label.attr("for", "text").children("ข้อความของคุณ"),
          h.textarea
            .attrs({ id: "text", placeholder: "กด เริ่มพูด แล้วพูดได้เลย ข้อความจะขึ้นที่นี่และแก้ไขได้" })
            .prop("readOnly", listeningHere)
            .value(text)
            .on("input", ({ value }) => Message.EditedText({ text: value })),
          h.div.class("foot").children(
            h.span.class("hint").children("ในแอปอื่น: กด ", h.kbd(hotkey), " ค้างไว้แล้วพูด"),
            h.button.class("ghost").disabled(text === "" || listeningHere).on("click", Message.ClickedCopy())
              .children(model.flash === "copied" ? "คัดลอกแล้ว ✓" : "คัดลอก"),
            listeningHere
              ? h.button.class("primary live").on("click", Message.ClickedStop()).children("หยุด")
              : h.button.class("primary").disabled(status !== "ready").on("click", Message.ClickedTalk()).children("เริ่มพูด")
          )
        ),
        h.section(
          h.h2(
            "คำเฉพาะ",
            h.span.class("saved").attr("role", "status").children(model.flash === "saved" ? "บันทึกแล้ว ✓" : "")
          ),
          h.p.class("help").children("คำที่ต้องสะกดให้ถูก คั่นด้วยจุลภาค · เอไอ=AI แปลงคำไทยเป็นอังกฤษ · Enter บันทึก"),
          h.input
            .attrs({ "aria-label": "คำเฉพาะ", placeholder: "AI, TPS, LLM, Claude Code" })
            .value(model.words ?? wordList(state?.words ?? ""))
            .on("input", ({ value }) => Message.EditedWords({ text: value }))
            .on("change", ({ value }) => Message.SavedWords({ text: value }))
        ),
        h.section(
          h.h2("เกี่ยวกับ"),
          h.dl(
            h.div(h.dt("ภาษา"), h.dd("ไทยและอังกฤษ")),
            h.div(h.dt("ประมวลผล"), h.dd("บนเครื่องนี้ ไม่ต้องใช้เน็ต")),
            h.div(h.dt("โมเดล"), h.dd(h.code("paxa-poopeyasr-50m"))),
            h.div(h.dt("เครดิต"), h.dd("Paxa PoopeyASR by Paxa Labs"))
          )
        )
      )
    )
  }
})

const App = AppNoDeps.pipe(
  Component.provide(Layer.mergeAll(DaemonState.layer, StartTalking.layer, StopTalking.layer, SaveWords.layer, CopyText.layer, ClearFlash.layer))
)

document.head.append(Object.assign(document.createElement("style"), { textContent: css }))
Layer.launch(Layer.suspend(() => BrowserHost.mount(App, {}, document.getElementById("app")!))).pipe(Effect.runFork)
