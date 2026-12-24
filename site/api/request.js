// POST /api/request: saves one language request as its own JSON file in the project's private
// Blob store. One file per request, so simultaneous requests can't overwrite each other.
import { put } from "@vercel/blob";

const MAX_BODY = 16 * 1024;
const LIMITS = { language: 60, layout: 80, switchesFrom: 80, message: 1000, email: 200 };
const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;   // same rule as public/form.js
const CONTROL = /[\u0000-\u001f\u007f-\u009f]/;
const CONTROL_EXCEPT_NEWLINES = /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]/;

const reply = (status, body) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store" } });

export async function handle(request, save) {
  if (!/^application\/json\b/i.test(request.headers.get("content-type") || "")) {
    return reply(415, { success: false, error: "Expected JSON." });
  }
  // browsers always send Origin on a POST; refuse everything else
  const origin = request.headers.get("origin");
  if (origin !== new URL(request.url).origin) {
    return reply(403, { success: false, error: "Wrong origin." });
  }
  if (Number(request.headers.get("content-length")) > MAX_BODY) {
    return reply(413, { success: false, error: "Too long." });
  }

  let data;
  try {
    const text = await request.text();
    if (Buffer.byteLength(text) > MAX_BODY) return reply(413, { success: false, error: "Too long." });
    data = JSON.parse(text);
  } catch {
    return reply(400, { success: false, error: "Invalid JSON." });
  }
  if (data === null || typeof data !== "object" || Array.isArray(data)) {
    return reply(400, { success: false, error: "Invalid request." });
  }

  // honeypot: only bots tick it. Look successful, save nothing.
  if (data.botcheck) return reply(200, { success: true });

  const entry = {};
  for (const [field, max] of Object.entries(LIMITS)) {
    const value = data[field];
    if (value === undefined) continue;
    const control = field === "message" ? CONTROL_EXCEPT_NEWLINES : CONTROL;
    if (typeof value !== "string" || value.trim().length > max || control.test(value)) {
      return reply(400, { success: false, error: `Invalid ${field}.` });
    }
    if (value.trim()) entry[field] = value.trim();
  }
  if (!entry.language) return reply(400, { success: false, error: "Language is required." });
  if (entry.email && !EMAIL.test(entry.email)) return reply(400, { success: false, error: "Invalid email." });

  const at = new Date().toISOString();
  try {
    await save(`requests/${at.replace(/[:.]/g, "-")}.json`, JSON.stringify({ at, ...entry }, null, 2));
  } catch (error) {
    console.error("Could not save a language request:", error?.name, error?.message);
    return reply(502, { success: false, error: "Could not save the request." });
  }
  return reply(200, { success: true });
}

export function POST(request) {
  return handle(request, (path, body) =>
    put(path, body, { access: "private", addRandomSuffix: true, contentType: "application/json" }));
}
