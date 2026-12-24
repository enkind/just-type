// Prints every language request, most wanted first. Needs a linked project and credentials:
//   vercel link && vercel env pull .env.local
//   npm run requests
import { get, list } from "@vercel/blob";

try { process.loadEnvFile(".env.local"); } catch { /* fall back to the shell's environment */ }

// requests are written by strangers: never let control characters reach the terminal
const safe = (text) => text.replace(/[\u0000-\u001f\u007f-\u009f]/g, " ");

const entries = [];
let cursor;
do {
  const page = await list({ prefix: "requests/", cursor });
  for (const blob of page.blobs) {
    const file = await get(blob.pathname, { access: "private" });
    if (file?.statusCode === 200) entries.push(await new Response(file.stream).json());
  }
  cursor = page.hasMore ? page.cursor : undefined;
} while (cursor);

const groups = Map.groupBy(entries, (e) => e.language.toLowerCase());
for (const group of [...groups.values()].sort((a, b) => b.length - a.length)) {
  console.log(`\n${group.length} x ${safe(group[0].language)}`);
  for (const e of group) {
    const details = [e.layout, e.switchesFrom && `from ${e.switchesFrom}`, e.email, e.message].filter(Boolean);
    console.log(`  ${e.at.slice(0, 10)}  ${details.map((d) => `"${safe(d)}"`).join("  ")}`);
  }
}
console.log(`\n${entries.length} requests in total`);
