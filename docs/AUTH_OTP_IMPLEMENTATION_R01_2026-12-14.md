# PLATO LAND — Email OTP Confirmation

Status: implementation candidate, not released  
Task: PLATO-AUTH-OTP-20261214  
Revision: R01 · 2026-12-14

## Scope

Replace the new-account email confirmation screen with entry of a six-digit code. Verify it with Supabase Auth using the `signup` OTP type. Supabase returns the authenticated session after successful verification; the existing shared auth/profile provider continues loading the same profile and role data.

The sign-up form keeps the existing email, password, display name, Plato ID, redirect allowlist, and profile creation behavior. Unconfirmed accounts use the existing `resend({ type: 'signup' })` route and enter the newly sent code. No Auth user, profile, tournament, or rewards data is deleted or migrated.

## Email template prerequisite

For a Supabase confirmation email to contain a code, the project’s confirmation template must render `{{ .Token }}` instead of relying only on `{{ .ConfirmationURL }}`. This is a Supabase project setting and is not changed by this source patch. The template is shared by every site using that Supabase project, so release sequencing must preserve compatibility on all of them.

Before production release, verify the project’s template and SMTP eligibility, update the template only through the approved Supabase dashboard path, and complete a real email round-trip with an already authorized controlled inbox. Do not create a new test project or a new production account for this check.

## Verification

The CI workflow runs the existing auth redirect and profile regression tests plus OTP input normalization/validation tests, along with the existing TypeScript and production build checks. These automated checks do not prove SMTP delivery, live OTP verification, or automatic login; those remain required release checks.

The code candidate must pass the exact R114 release gate before any IR installation. No production database or tournament state is changed by this implementation.
