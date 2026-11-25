// Plain-English messages for every sign-in / sign-up problem, naming the environment Lio Hub is
// connected to (so a real account used against the test environment isn't told "wrong password").

export function authMessage(err, env, action = "signin") {
  const where = env?.id === "test" ? "the test environment" : "Lio Tweaks";
  const testHint = env?.id === "test" ? " Lio Hub is connected to the test environment, so your normal Lio Tweaks account won't work here yet - use a test account, or create one." : "";
  switch (err?.code) {
    case "invalid_credentials": return `No account in ${where} matches that email and password.${testHint}`;
    case "email_not_confirmed": return "This account hasn't confirmed its email yet. Click the link in the confirmation email" + (env?.id === "test" ? ", or confirm the user in the test Supabase project (Authentication > Users)." : ".");
    case "user_already_exists": return `An account with that email already exists in ${where}. Sign in instead, or reset the password.`;
    case "weak_password": return "That password is too weak. Use at least 8 characters with a mix of letters and numbers.";
    case "signup_disabled": return `New accounts can't be created in ${where} right now (sign-ups are turned off).`;
    case "email_address_invalid": return "That email address can't be used. Check it and try again.";
    case "over_email_send_rate_limit": return "Too many emails were sent recently. Wait an hour and try again" + (env?.id === "test" ? " (Supabase's free email service only sends a few per hour)." : ".");
    case "over_request_rate_limit": return "Too many attempts. Wait a minute and try again.";
    case "validation_failed": return "Check the email and password and try again.";
    case "network": return `Can't reach the accounts server for ${where}. Check your internet connection and try again.`;
    case "server_error": return "The accounts server is having a problem right now. Try again in a few minutes.";
    case "refresh_token_not_found": case "refresh_token_already_used": case "session_not_found": case "unauthorized":
      return "Your sign-in has expired. Please sign in again.";
    default: return err?.message || (action === "signup" ? "Couldn't create the account." : "Couldn't sign in.");
  }
}
