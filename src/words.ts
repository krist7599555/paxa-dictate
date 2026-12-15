// Special words: names and terms written the way you want them, such as "AI" or "Claude Code".
// The model hears "เอไอ" and writes "ai", lowercase and glued to the Thai around it, so a word list
// boosts recognition, and polish() rewrites what was heard into the listed spelling.

export interface Word {
  /** How it is written in the output. */
  readonly to: string
  /** What the model writes for it: the word itself, or a Thai alias given as "เอไอ=AI". */
  readonly from: string
}

/** One word per line or comma: "AI", "Claude Code", "เอไอ=AI". Lines starting with # are comments. */
export const parseWords = (text: string): Array<Word> =>
  text.split(/[\n,]/).map((w) => w.trim()).filter((w) => w && !w.startsWith("#")).map((w) => {
    const [from, to] = w.includes("=") ? w.split("=", 2).map((s) => s.trim()) : [w, w]
    return { from: from!, to: to! }
  }).filter((w) => w.from && w.to)

export const formatWords = (words: ReadonlyArray<Word>): string =>
  words.map((w) => (w.from === w.to ? w.to : `${w.from}=${w.to}`)).join("\n") + "\n"

/** Boost takes no digits (the model writes numbers as words). */
export const boostOf = (words: ReadonlyArray<Word>): Array<string> =>
  [...new Set(words.flatMap((w) => [w.from, w.to]))].filter((w) => !/\d/.test(w))

const LATIN = "A-Za-z0-9"
const THAI = "\u{E00}-\u{E7F}"
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")

/** A listed word, matched case-blind with any spaces, dots or hyphens between its letters,
 * and never inside a longer Latin word ("ai" in "email" stays). Thai aliases match as written. */
const pattern = (from: string): RegExp => {
  if (new RegExp(`[${THAI}]`, "u").test(from)) return new RegExp(escape(from), "gu")
  const letters = Array.from(from.replace(/[\s.\-]/g, "")).map(escape).join("[\\s.\\-]*")
  return new RegExp(`(?<![${LATIN}])${letters}(?![${LATIN}])`, "giu")
}

/** Listed words in their spelling, and a space between Thai and Latin text: "ใช้aiเพิ่ม" -> "ใช้ AI เพิ่ม". */
export const polish = (text: string, words: ReadonlyArray<Word>): string => {
  // Longest first, so "Claude Code" wins over a listed "Code".
  const sorted = [...words].sort((a, b) => b.from.length - a.from.length)
  let out = text
  for (const w of sorted) out = out.replace(pattern(w.from), w.to)
  return out
    .replace(new RegExp(`([${THAI}])([${LATIN}])`, "gu"), "$1 $2")
    .replace(new RegExp(`([${LATIN}])([${THAI}])`, "gu"), "$1 $2")
}
