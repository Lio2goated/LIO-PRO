// Which Lio Tweaks services Lio Hub talks to.
//
// ONLY the test environment exists here: the separate test Supabase project and the store-test
// copy of the website (Stripe test mode). Production values are deliberately NOT in this file;
// they are added only for a release, with the owner's approval. Tests fail if a production
// project, key or the live site's API ever appears here.
//
// The publishable key is meant for apps and browsers (data is protected by the database's
// security rules). Secret keys never go in Lio Hub.

export const ENVIRONMENTS = Object.freeze({
  test: Object.freeze({
    id: "test",
    label: "Test environment",
    supabaseUrl: "https://qpjrlynldtnwbwazbtag.supabase.co",
    supabaseKey: "sb_publishable_Km_ymtpBnBEHpnfk7CUpTw_RZUaE7ZG",
    // Website copy that serves the server API (downloads) and the account / store pages
    siteUrl: "https://store-test--liostweaks.netlify.app",
  }),
});

export const ACTIVE_ENVIRONMENT = "test";

export function env() {
  return ENVIRONMENTS[ACTIVE_ENVIRONMENT];
}
