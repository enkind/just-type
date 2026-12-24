import assert from "node:assert/strict";
import { test } from "node:test";
import { handle } from "../api/request.js";

const URL_ = "https://site.example/api/request";
async function post(body, { headers = {}, save } = {}) {
  const saved = [];
  const response = await handle(
    new Request(URL_, {
      method: "POST",
      headers: { "Content-Type": "application/json", Origin: "https://site.example", ...headers },
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    save || (async (path, text) => { saved.push({ path, entry: JSON.parse(text) }); }),
  );
  return { status: response.status, body: await response.json(), saved };
}

test("saves a trimmed request and drops unknown fields", async () => {
  const r = await post({ language: " Ελληνικά ", layout: "Greek", message: "γεια", email: "a@b.co", extra: "x" });
  assert.equal(r.status, 200);
  assert.equal(r.body.success, true);
  assert.match(r.saved[0].path, /^requests\/[\dTZ-]+\.json$/);
  const { at, ...entry } = r.saved[0].entry;
  assert.ok(!Number.isNaN(Date.parse(at)));
  assert.deepEqual(entry, { language: "Ελληνικά", layout: "Greek", message: "γεια", email: "a@b.co" });
});

test("a ticked honeypot looks successful but saves nothing", async () => {
  const r = await post({ language: "Greek", botcheck: true });
  assert.deepEqual([r.status, r.body.success, r.saved.length], [200, true, 0]);
});

for (const [name, body, status, options] of [
  ["missing language", { language: "  " }, 400],
  ["too long language", { language: "a".repeat(61) }, 400],
  ["non-string field", { language: "Greek", message: { a: 1 } }, 400],
  ["bad email", { language: "Greek", email: "nope" }, 400],
  ["broken JSON", "{", 400],
  ["dotless email domain", { language: "Greek", email: "a@gmailcom" }, 400],
  ["terminal escape in language", { language: "\u001b]52;c;x\u0007" }, 400],
  ["C1 control in message", { language: "Greek", message: "\u009b31m" }, 400],
  ["null", "null", 400],
  ["array", "[]", 400],
  ["huge body", { language: "Greek", message: "я".repeat(9000) }, 413],
  ["form encoding", "language=Greek", 415, { headers: { "Content-Type": "text/plain" } }],
  ["another website", { language: "Greek" }, 403, { headers: { Origin: "https://evil.example" } }],
]) {
  test(`rejects ${name}`, async () => {
    const r = await post(body, options);
    assert.deepEqual([r.status, r.body.success, r.saved.length], [status, false, 0]);
  });
}

test("the longest allowed non-Latin request fits", async () => {
  const r = await post({ language: "ა".repeat(60), layout: "ა".repeat(80), switchesFrom: "ა".repeat(80), message: "ა".repeat(1000) });
  assert.equal(r.status, 200);
});

test("rejects a request without an origin", async () => {
  const saved = [];
  const r = await handle(new Request(URL_, { method: "POST", headers: { "Content-Type": "application/json" }, body: '{"language":"Greek"}' }), async (p) => saved.push(p));
  assert.deepEqual([r.status, saved.length], [403, 0]);
});

test("line breaks are fine in the message", async () => {
  const r = await post({ language: "Greek", message: "one\r\n\ttwo" });
  assert.equal(r.saved[0].entry.message, "one\r\n\ttwo");
});

test("a storage failure is reported, not hidden", async () => {
  const r = await post({ language: "Greek" }, { save: async () => { throw new Error("down"); } });
  assert.deepEqual([r.status, r.body.success], [502, false]);
});
