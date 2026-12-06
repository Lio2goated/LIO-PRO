# Real authentication check: NOT TESTED

This checks the real Supabase sign-up, email and session flow with the redesigned pages. The automated tests in this folder use a fake service, so they can't do this.

## Where to run it

- **Only on an approved test deploy** that uses the **test** Supabase project, built the same way as the existing `store-test` branch deploy (`tools/make_preview.py`, test keys only).
- **Never on production**, and never with real customer accounts.
- Use a new throwaway email address that you control.
- Deploying the test copy needs your approval first. It also uses Netlify credits.

## Before starting

1. Open the test deploy. The footer must say Void Gaming Tweaks, and the page must be loaded from the test deploy address, not `liostweaks.netlify.app`.
2. In the test Supabase project, check two settings:
   - **Authentication → URL Configuration** includes the test deploy address.
   - **Authentication → Email Templates** are the ones you expect.

## Steps (record pass or fail for each)

| # | Step | Expected |
|---|---|---|
| 1 | Header account button → **Create Account** with the new email and an 8+ character password | "Account created! Check your email…" |
| 2 | Open the confirmation email and click the link | Returns to the test deploy, logged in or ready to log in. No error message. |
| 3 | **Log In** with a wrong password | "Email or password is incorrect." |
| 4 | **Log In** with the right password | Dashboard opens. The header shows the email and FREE. |
| 5 | Reload the page | Still logged in (session kept) |
| 6 | Account page | Shows "Signed in as" with the email |
| 7 | **Log Out** | Back on the homepage, and the header says "Not logged in" |
| 8 | **Forgot Password** with the same email | "If that email has an account, a reset link is on its way." |
| 9 | Open the reset email link, set a new password | "Password updated." The new password works and the old one doesn't. |
| 10 | Test deploy on a phone: menu → Account → log in | Same as step 4 |
| 11 | In the test Supabase project → Authentication → Users | Exactly one new user with that email. No other accounts changed. |

## After

- Delete the throwaway user from the **test** project if you don't want to keep it.
- Write down the date, the test deploy commit and the result of each step.

Until this has been done, real authentication on the redesign is **NOT TESTED**.
