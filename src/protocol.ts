// What the daemon tells the window: one State per change, over server-sent events.
import { Schema } from "effect"

export const State = Schema.Struct({
  status: Schema.Literals(["loading", "ready", "listening"]),
  /** Where the current dictation goes: typed into the focused app (hotkey) or shown in the window. */
  target: Schema.Literals(["type", "window"]),
  /** The current dictation so far, polished. */
  text: Schema.String,
  /** Counts finished window dictations; `final` is the last one's text. */
  done: Schema.Number,
  final: Schema.String,
  /** The special words file, as text. */
  words: Schema.String,
  hotkey: Schema.String
})
export type State = typeof State.Type
