// Browser stand-in for the Supabase library. window.__FAKE = { user: "ult" | "free" | "pro" | null, ... }
(function () {
  const CFG = window.__FAKE || {};
  const USERS = {
    free: { token: "tok-free", user: { id: "u-free", email: "free@test.local" }, profile: { membership: "free" }, purchases: [] },
    fps: { token: "tok-fps", user: { id: "u-fps", email: "fps@test.local" }, profile: { membership: "free" }, purchases: ["fps"] },
    ult: { token: "tok-ult", user: { id: "u-ult", email: "ult@test.local" }, profile: { membership: "free" }, purchases: ["ultimate"] },
    pro: { token: "tok-pro", user: { id: "u-pro", email: "pro@test.local" }, profile: { membership: "pro" }, purchases: [] }
  };
  let current = CFG.user ? USERS[CFG.user] : null;
  const listeners = [];
  const log = window.__SBLOG = [];
  const session = () => current ? { access_token: current.token, user: current.user } : null;
  const fire = (ev) => listeners.forEach(cb => cb(ev, session()));
  const tables = { ps5_results: CFG.ps5Table ? [] : null };
  function from(table) {
    const f = { table, op: "select", eq: {} };
    const q = {
      select(c) { if (f.op === "select") f.cols = c; return q; }, eq(k, v) { f.eq[k] = v; return q; }, in() { return q; },
      order() { return q; }, limit() { return q; }, maybeSingle() { f.single = true; return q; }, single() { f.single = true; return q; },
      insert(row) { f.op = "insert"; f.row = row; return q; }, update(row) { f.op = "update"; f.row = row; return q; }, delete() { f.op = "delete"; return q; },
      then(res, rej) { return Promise.resolve(run()).then(res, rej); }
    };
    function run() {
      log.push({ table, op: f.op, eq: f.eq });
      if (table === "profiles") return { data: current ? { ...current.profile } : null, error: null };
      if (table === "purchases") return { data: (current?.purchases || []).map(p => ({ product_id: p })), error: null };
      if (table === "saved_profiles") return { data: [], error: null };
      if (table === "pro_content") return { data: [], error: null };
      if (table === "ps5_results") {
        if (!tables.ps5_results) return { data: null, error: { message: 'relation "public.ps5_results" does not exist' } };
        if (f.op === "insert") { const r = { id: "a" + tables.ps5_results.length, created_at: new Date().toISOString(), ...f.row }; tables.ps5_results.unshift(r); return { data: r, error: null }; }
        if (f.op === "delete") { tables.ps5_results = tables.ps5_results.filter(r => r.id !== f.eq.id); return { data: null, error: null }; }
        return { data: tables.ps5_results, error: null };
      }
      return { data: [], error: null };
    }
    return q;
  }
  window.supabase = {
    createClient() {
      return {
        from, rpc: async () => ({ data: false, error: null }),
        auth: {
          onAuthStateChange(cb) { listeners.push(cb); setTimeout(() => cb("INITIAL_SESSION", session()), 0); return { data: { subscription: { unsubscribe() {} } } }; },
          async getSession() { return { data: { session: session() } }; },
          async signInWithPassword({ email, password }) {
            log.push({ auth: "signIn", email });
            const u = Object.values(USERS).find(x => x.user.email === email);
            if (!u || password !== "correct-horse") return { data: null, error: { message: "Invalid login credentials" } };
            current = u; setTimeout(() => fire("SIGNED_IN"), 0); return { data: { session: session() }, error: null };
          },
          async signUp({ email }) { log.push({ auth: "signUp", email }); return { data: { session: null }, error: null }; },
          async signOut() { log.push({ auth: "signOut" }); current = null; setTimeout(() => fire("SIGNED_OUT"), 0); return { error: null }; },
          async resetPasswordForEmail(email) { log.push({ auth: "reset", email }); return { error: null }; },
          async updateUser() { return { error: null }; }
        }
      };
    }
  };
})();
