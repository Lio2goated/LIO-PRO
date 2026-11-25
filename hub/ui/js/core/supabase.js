// Talks to the SAME Supabase project and accounts as the Lio Tweaks website, using Supabase's
// standard REST endpoints (Auth + database). Only the publishable key is used; the database's
// security rules decide what each signed-in user may read (their own profile and purchases,
// and Pro guides only for Pro members).

// Supabase Auth error codes (newer servers send error_code; older ones only a message)
export function errorCode(status, body) {
  const code = String(body?.error_code || "").toLowerCase();
  if (code) return code === "email_exists" ? "user_already_exists" : code === "email_provider_disabled" ? "signup_disabled" : code;
  const msg = String(body?.error_description || body?.msg || body?.message || body?.error || "").toLowerCase();
  // Specific messages first; the generic "invalid_grant" is only a last resort
  if (msg.includes("email not confirmed")) return "email_not_confirmed";
  if (msg.includes("refresh token")) return "refresh_token_not_found";
  if (msg.includes("already registered") || msg.includes("already been registered")) return "user_already_exists";
  if (msg.includes("invalid login") || msg.includes("invalid credentials")) return "invalid_credentials";
  if (msg.includes("signups not allowed") || msg.includes("signup is disabled")) return "signup_disabled";
  if (msg.includes("password should be") || msg.includes("weak password")) return "weak_password";
  if (status === 429) return "over_request_rate_limit";
  if (status === 401) return "unauthorized";
  if (status >= 500) return "server_error";
  if (body?.error === "invalid_grant") return "invalid_credentials";
  return "unknown";
}

export class SupabaseError extends Error {
  constructor(message, status, code) { super(message); this.status = status; this.code = code; }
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
      throw new SupabaseError("Couldn't reach the Lio Tweaks accounts server. Check your internet connection.", 0, "network");
    }
    const text = await res.text();
    let data = null; try { data = text ? JSON.parse(text) : null; } catch { data = text; }
    if (!res.ok) {
      const raw = data?.msg || data?.error_description || data?.message || (typeof data === "string" ? data : "") || `Request failed (${res.status}).`;
      throw new SupabaseError(String(raw), res.status, errorCode(res.status, data));
    }
    return data;
  }

  const auth = {
    signIn: (email, password) => call("/auth/v1/token?grant_type=password", { method: "POST", body: { email, password } }),
    // Same as the website's supabase.auth.signUp / resetPasswordForEmail
    signUp: (email, password) => call("/auth/v1/signup", { method: "POST", body: { email, password } }),
    recover: (email) => call("/auth/v1/recover", { method: "POST", body: { email } }),
    // Public project settings: is the server reachable, are sign-ups open, is email confirmation required
    settings: () => call("/auth/v1/settings"),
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
