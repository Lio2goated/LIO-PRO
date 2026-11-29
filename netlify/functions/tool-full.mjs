// GET /api/tool-full?tool=aim|controller|macro
// Sends the full-version code of Lio Aim Optimizer, Lio Controller Optimizer or
// Lio Macro Studio ONLY to logged-in users who own it (the product itself, the
// Ultimate Bundle) or are Pro members. Ownership is checked here, on the server.
import { supabaseAdmin, json, getUserFromRequest, missingEnv } from "../lib/server.mjs";
import { hasKey } from "../lib/entitlements.mjs";
import { TOOLS_FULL } from "../lib/tools-full-data.mjs";

const KEYS = { aim: "aim", controller: "controller", macro: "macro" };
const NAMES = { aim: "Lio Aim Optimizer", controller: "Lio Controller Optimizer", macro: "Lio Macro Studio" };

export default async (req) => {
  if (req.method !== "GET") return json(405, { error: "Method not allowed" });
  const tool = new URL(req.url).searchParams.get("tool") || "";
  if (!Object.hasOwn(KEYS, tool)) return json(404, { error: "Unknown tool." });

  const missing = missingEnv(["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]);
  if (missing.length) {
    console.error("Missing Netlify environment variables:", missing.join(", "));
    return json(500, { error: "Full versions aren't set up on the server yet." });
  }
  const user = await getUserFromRequest(req);
  if (!user) return json(401, { error: `Please log in to open the full ${NAMES[tool]}.` });
  try {
    const access = await hasKey(supabaseAdmin(), user.id, KEYS[tool]);
    if (!access.allowed) return json(403, { error: `Your account doesn't include ${NAMES[tool]} yet.` });
    return new Response(TOOLS_FULL[tool].source, {
      status: 200,
      headers: { "Content-Type": "application/javascript; charset=utf-8", "Cache-Control": "private, no-store", "X-Lio-Tool-Version": TOOLS_FULL[tool].version }
    });
  } catch (err) {
    console.error("tool-full failed:", err);
    return json(500, { error: "Couldn't open the full version right now. Please try again." });
  }
};

export const config = { path: "/api/tool-full" };
