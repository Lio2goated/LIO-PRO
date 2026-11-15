// GET /api/download?product=fps
// Sends a pack zip ONLY to logged-in users who bought it (or the
// Ultimate Bundle), or who are Pro members. The zips are stored inside
// this server code, so they can't be downloaded from the public website.
import { supabaseAdmin, json, getUserFromRequest, missingEnv } from "../lib/server.mjs";
import { DOWNLOADS } from "../lib/downloads-data.mjs";

const BUNDLED = ["fps", "input", "network"];   // included in the Ultimate Bundle

export default async (req) => {
  if (req.method !== "GET") return json(405, { error: "Method not allowed" });

  const missing = missingEnv(["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]);
  if (missing.length) {
    console.error("Missing Netlify environment variables:", missing.join(", "));
    return json(500, { error: `Downloads aren't fully set up yet. Missing in Netlify: ${missing.join(", ")}` });
  }

  const product = new URL(req.url).searchParams.get("product") || "";
  const file = DOWNLOADS[product];
  if (!file) return json(404, { error: "That download doesn't exist." });

  const user = await getUserFromRequest(req);
  if (!user) return json(401, { error: "Please log in to download your packs." });

  try {
    const db = supabaseAdmin();
    let { data: profile, error: pErr } = await db.from("profiles").select("membership, gift_pro_until").eq("id", user.id).maybeSingle();
    if (pErr && /gift_pro_until/.test(pErr.message || "")) ({ data: profile } = await db.from("profiles").select("membership").eq("id", user.id).maybeSingle());
    const giftActive = profile?.gift_pro_until && new Date(profile.gift_pro_until) > new Date();
    let allowed = profile?.membership === "pro" || !!giftActive;   // paid Pro or admin-gifted Pro

    if (!allowed) {
      const ids = BUNDLED.includes(product) ? [product, "ultimate"] : [product];
      const { data: owned, error } = await db.from("purchases").select("id").eq("user_id", user.id).in("product_id", ids).limit(1);
      if (error) throw error;
      allowed = (owned || []).length > 0;
    }
    if (!allowed) return json(403, { error: "You haven't bought this pack yet." });

    console.log(`Download ${product} by ${user.id}`);
    return new Response(Buffer.from(file.base64, "base64"), {
      status: 200,
      headers: {
        "Content-Type": "application/zip",
        "Content-Disposition": `attachment; filename="${file.filename}"`,
        "Cache-Control": "no-store"
      }
    });
  } catch (err) {
    console.error("download failed:", err);
    return json(500, { error: "Couldn't prepare your download: " + (err?.message || "unknown error") });
  }
};

export const config = { path: "/api/download" };
