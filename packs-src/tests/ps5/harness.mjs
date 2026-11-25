// Local test server: serves public/ and runs the REAL /api/ps5-full function
// (with the fake database). Usage: node --import ./register.mjs harness.mjs 8765
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
process.env.SUPABASE_URL = "https://fake.supabase.co";
process.env.SUPABASE_SERVICE_ROLE_KEY = "fake";
const { default: handler } = await import("../../../netlify/functions/ps5-full.mjs");
const { default: toolHandler } = await import("../../../netlify/functions/tool-full.mjs");
const ROOT = new URL("../../../public", import.meta.url).pathname;
const TYPES = { ".html": "text/html", ".js": "application/javascript", ".css": "text/css", ".json": "application/json", ".txt": "text/plain" };
export const hits = [];
http.createServer(async (req, res) => {
  const url = new URL(req.url, "http://localhost");
  if (url.pathname === "/api/ps5-full") {
    hits.push(req.headers.authorization || "");
    const r = await handler(new Request(url, { method: req.method, headers: req.headers }));
    res.writeHead(r.status, Object.fromEntries(r.headers)); res.end(Buffer.from(await r.arrayBuffer())); return;
  }
  if (url.pathname === "/api/tool-full") {
    hits.push("tool:" + (req.headers.authorization || ""));
    const r = await toolHandler(new Request(url, { method: req.method, headers: req.headers }));
    res.writeHead(r.status, Object.fromEntries(r.headers)); res.end(Buffer.from(await r.arrayBuffer())); return;
  }
  if (url.pathname === "/__hits") { res.writeHead(200, { "Content-Type": "application/json" }); res.end(JSON.stringify(hits)); return; }
  let file = path.join(ROOT, decodeURIComponent(url.pathname));
  if (!file.startsWith(ROOT)) { res.writeHead(403); res.end(); return; }
  if (fs.existsSync(file) && fs.statSync(file).isDirectory()) file = path.join(file, "index.html");
  if (!fs.existsSync(file)) { res.writeHead(404); res.end("not found"); return; }
  res.writeHead(200, { "Content-Type": TYPES[path.extname(file)] || "application/octet-stream", "Cache-Control": "no-store" });
  fs.createReadStream(file).pipe(res);
}).listen(+process.argv[2] || 8765, () => console.log("ready"));
