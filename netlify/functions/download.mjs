// GET /api/download?product=fps
// Sends a pack zip ONLY to logged-in users whose purchases include it
// (see netlify/lib/entitlements.mjs), or who are Pro members. The zips are
// stored inside this server code, so they can't be downloaded from the public website.
import { supabaseAdmin, json, getUserFromRequest, missingEnv } from "../lib/server.mjs";
import { DOWNLOADS, INSTALLERS, INSTALLER_RELEASED } from "../lib/downloads-data.mjs";
import { getEntitlements } from "../lib/entitlements.mjs";

export default async (req) => {
  if (req.method !== "GET") return json(405, { error: "Method not allowed" });

  const missing = missingEnv(["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"]);
  if (missing.length) {
    console.error("Missing Netlify environment variables:", missing.join(", "));
    return json(500, { error: `Downloads aren't fully set up yet. Missing in Netlify: ${missing.join(", ")}` });
  }

  const q = new URL(req.url).searchParams;
  const product = q.get("product") || "";
  const installer = q.get("format") === "installer";
  // The Windows installer is only handed out once it's tested on Windows AND signed (packs-src/release.json)
  if (installer && !INSTALLER_RELEASED) return json(404, { error: "The Windows installer isn't released yet. Download the zip version from your Dashboard." });
  const file = Object.hasOwn(installer ? INSTALLERS : DOWNLOADS, product) ? (installer ? INSTALLERS : DOWNLOADS)[product] : null;
  if (!file) return json(404, { error: "That download doesn't exist." });

  const user = await getUserFromRequest(req);
  if (!user) return json(401, { error: "Please log in to download your packs." });

  try {
    const db = supabaseAdmin();
    const ent = await getEntitlements(db, user.id);
    const allowed = ent.keys.has(`pack:${product}`);
    if (!allowed) return json(403, { error: "You haven't bought this pack yet." });

    console.log(`Download ${product} by ${user.id}`);
    return new Response(Buffer.from(file.base64, "base64"), {
      status: 200,
      headers: {
        "Content-Type": installer ? "application/vnd.microsoft.portable-executable" : "application/zip",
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
