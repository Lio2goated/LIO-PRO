// GET /api/ps5-full
// Sends the full-version code of Lio PS5 Optimizer ONLY to logged-in users
// who own the Ultimate Bundle or are Pro members. The code is stored inside
// this server function (netlify/lib/ps5-full-data.mjs), not on the public site.
import { supabaseAdmin, json, getUserFromRequest, missingEnv } from "../lib/server.mjs";
import { hasPs5FullAccess } from "../lib/ps5-access.mjs";
import { PS5_FULL } from "../lib/ps5-full-data.mjs";

export default async (req) => {
  if (req.method !== "GET") return json(405, { error: "Method not allowed" });

  const missing = missingEnv(["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]);
  if (missing.length) {
    console.error("Missing Netlify environment variables:", missing.join(", "));
    return json(500, { error: "The PS5 Optimizer full version isn't set up on the server yet." });
  }

  const user = await getUserFromRequest(req);
  if (!user) return json(401, { error: "Please log in to open the full PS5 Optimizer." });

  try {
    const access = await hasPs5FullAccess(supabaseAdmin(), user.id);
    if (!access.allowed) return json(403, { error: "The full PS5 Optimizer is included with Lio Tweaks Ultimate." });

    return new Response(PS5_FULL.source, {
      status: 200,
      headers: {
        "Content-Type": "application/javascript; charset=utf-8",
        "Cache-Control": "private, no-store",
        "X-Lio-PS5-Version": PS5_FULL.version
      }
    });
  } catch (err) {
    console.error("ps5-full failed:", err);
    return json(500, { error: "Couldn't open the full PS5 Optimizer right now. Please try again." });
  }
};

export const config = { path: "/api/ps5-full" };
