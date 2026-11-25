// Talks to the SAME Supabase project and accounts as the Lio Tweaks website, using Supabase's
// standard REST endpoints (Auth + database). Only the publishable key is used; the database's
// security rules decide what each signed-in user may read (their own profile and purchases,
// and Pro guides only for Pro members).

const friendly = (status, body) => {
  const msg = String(body?.error_description || body?.msg || body?.message || body?.error || "").toLowerCase();
  if (msg.includes("invalid login") || msg.includes("invalid_grant") || msg.includes("invalid credentials")) return "That email or password isn't right.";
  if (msg.includes("email not confirmed")) return "Please confirm your email first - check your inbox for the Lio Tweaks email.";
  if (status === 429) return "Too many attempts. Please wait a minute and try again.";
  if (status >= 500) return "Lio Tweaks accounts are having a problem right now. Please try again later.";
  return body?.error_description || body?.msg || body?.message || `Request failed (${status}).`;
};

export class SupabaseError extends Error {
  constructor(message, status) { super(message); this.status = status; }
}

export function createSupabase({ url, key, fetchImpl = globalThis.fetch?.bind(globalThis) }) {
  const base = url.replace(/\/$/, "");
  async function call(path, { method = "GET", body, token, headers = {} } = {}) {
    let res;
    try {
      res = await fetchImpl(base + path, {
        method,
        headers: { apikey: key, "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
        body: body === undefined ? undefined : JSON.stringify(body),
      });
    } catch {
      throw new SupabaseError("Couldn't reach Lio Tweaks. Check your internet connection.", 0);
    }
    const text = await res.text();
    let data = null; try { data = text ? JSON.parse(text) : null; } catch { data = text; }
    if (!res.ok) throw new SupabaseError(friendly(res.status, data), res.status);
    return data;
  }

  const auth = {
    signIn: (email, password) => call("/auth/v1/token?grant_type=password", { method: "POST", body: { email, password } }),
    refresh: (refreshToken) => call("/auth/v1/token?grant_type=refresh_token", { method: "POST", body: { refresh_token: refreshToken } }),
    user: (token) => call("/auth/v1/user", { token }),
    signOut: (token) => call("/auth/v1/logout", { method: "POST", token }).catch(() => null),
  };

  // Minimal stand-in for the Supabase client's query builder, so the website's own
  // entitlements.mjs (getEntitlements) runs unchanged: from().select().eq().maybeSingle()
  function db(token) {
    return {
      from(table) {
        const q = { table, select: "*", filters: [], single: false };
        const builder = {
          select(cols) { q.select = String(cols).replace(/\s+/g, ""); return builder; },
          eq(col, val) { q.filters.push(`${encodeURIComponent(col)}=eq.${encodeURIComponent(val)}`); return builder; },
          maybeSingle() { q.single = true; return builder; },
          then(resolve, reject) {
            const path = `/rest/v1/${encodeURIComponent(table)}?select=${encodeURIComponent(q.select)}${q.filters.map((f) => "&" + f).join("")}`;
            return call(path, { token })
              .then((rows) => ({ data: q.single ? (Array.isArray(rows) ? rows[0] ?? null : rows) : rows, error: null }))
              .catch((e) => ({ data: null, error: { message: e.message, status: e.status } }))
              .then(resolve, reject);
          },
        };
        return builder;
      },
    };
  }

  // Pro guides: the database only returns rows to Pro members (others get an empty list)
  const proGuides = (token) => call("/rest/v1/pro_content?select=id,kind,title,summary,body,sort&kind=eq.guide&order=sort", { token });

  return { auth, db, proGuides, url: base };
}
