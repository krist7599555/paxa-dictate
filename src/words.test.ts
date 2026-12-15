import assert from "node:assert/strict"
import { test } from "node:test"
import { boostOf, formatWords, parseWords, polish } from "./words.ts"

const words = parseWords("AI, TPS\nLLM\n# comment\nClaude Code\nเอไอเอ=AIA\nGPT4")

test("parseWords reads commas, lines, comments and aliases", () => {
  assert.deepEqual(words.map((w) => `${w.from}>${w.to}`), ["AI>AI", "TPS>TPS", "LLM>LLM", "Claude Code>Claude Code", "เอไอเอ>AIA", "GPT4>GPT4"])
  assert.deepEqual(parseWords(formatWords(words)), words)
})

test("polish spells listed words and spaces Thai from Latin", () => {
  assert.equal(polish("ช่วยใช้aiเพิ่มtpsของllmให้หน่อย", words), "ช่วยใช้ AI เพิ่ม TPS ของ LLM ให้หน่อย")
  assert.equal(polish("ส่ง email ให้ a i ด้วย", words), "ส่ง email ให้ AI ด้วย")
  assert.equal(polish("เปิดclaudecodeแล้ว", words), "เปิด Claude Code แล้ว")
  assert.equal(polish("ใช้ claude code", words), "ใช้ Claude Code")
  assert.equal(polish("ระบบเอไอเอดี", words), "ระบบ AIA ดี")
  assert.equal(polish("สวัสดีครับ", words), "สวัสดีครับ")
})

test("boostOf leaves out words with digits", () => {
  assert.deepEqual(boostOf(words), ["AI", "TPS", "LLM", "Claude Code", "เอไอเอ", "AIA"])
})
