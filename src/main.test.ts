import assert from "node:assert/strict"
import { test } from "node:test"
import { Effect, Stream } from "effect"
import { edits, toSamples } from "./main.ts"

test("edits types only the new tail, backspacing over a rewrite", () => {
  assert.deepEqual(edits("", "สวัส"), ["t สวัส"])
  assert.deepEqual(edits("สวัส", "สวัสดีครับ"), ["t ดีครับ"])
  assert.deepEqual(edits("รันเทส", "รันเทสต์"), ["t ต์"])
  assert.deepEqual(edits("ในฝ่าย", "ในไฟล์"), ["b 4", "t ไฟล์"])
  assert.deepEqual(edits("abc", "abc"), [])
})

test("toSamples rejoins float32 samples split across chunks", async () => {
  const bytes = new Uint8Array(new Float32Array([0.5, -0.25, 1]).buffer)
  const chunks = [bytes.slice(0, 3), bytes.slice(3, 9), bytes.slice(9)]
  const out = await Effect.runPromise(Stream.runCollect(toSamples(Stream.fromIterable(chunks))))
  assert.deepEqual(out.flatMap((f) => Array.from(f)), [0.5, -0.25, 1])
})
