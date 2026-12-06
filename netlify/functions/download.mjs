// GET /api/download?product=fps
// Sends a pack zip ONLY to logged-in users whose purchases include it
// (see netlify/lib/entitlements.mjs), or who are Pro members. The zips are
// stored inside this server code, so they can't be downloaded from the public website.
import { supabaseAdmin, json, getUserFromRequest, missingEnv } from "../lib/server.mjs";
import * as DD from "../lib/downloads-data.mjs";
const { DOWNLOADS, INSTALLERS, INSTALLER_RELEASED } = DD;
const PAUSED = DD.PAUSED || [];   // only present while downloads are being rebuilt (see downloads-data.mjs)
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
  // No installer is released (INSTALLER_RELEASED is false in downloads-data.mjs). Code signing is not arranged or promised.
  if (installer && !INSTALLER_RELEASED) return json(404, { error: "The Windows installer isn't released yet. Download the zip version from your Dashboard." });
  const file = Object.hasOwn(installer ? INSTALLERS : DOWNLOADS, product) ? (installer ? INSTALLERS : DOWNLOADS)[product] : null;
  const paused = !file && !installer && PAUSED.includes(product);   // owned download that is being rebuilt
  if (!file && !paused) return json(404, { error: "That download doesn't exist." });

  const user = await getUserFromRequest(req);
  if (!user) return json(401, { error: "Please log in to download your packs." });

  try {
    const db = supabaseAdmin();
    const ent = await getEntitlements(db, user.id);
    const allowed = ent.keys.has(`pack:${product}`);
    if (!allowed) return json(403, { error: "You haven't bought this pack yet." });
    // Access is checked first, so owners see this message and everyone else still gets 403.
    if (paused) return json(503, { error: "This download is being rebuilt and isn't available right now. Your purchase is safe and stays on your account." });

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
