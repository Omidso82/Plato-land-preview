import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';
import { resendSignupEmailOptions, signupEmailRedirectTo } from '../src/authEmailRedirect.js';

const origin = 'https://platoland.ir';
const expectedRedirect = 'https://platoland.ir/account/';
const email = `work10-auth-${randomUUID()}@example.com`;
const password = `T3st-${randomUUID()}-LocalOnly`;
const apiUrl = process.env.SUPABASE_URL;
const anonKey = process.env.SUPABASE_ANON_KEY;
const mailpitUrl = process.env.MAILPIT_API_URL ?? 'http://127.0.0.1:54324';
assert.ok(apiUrl && anonKey, 'local Supabase URL and publishable key are required');

const supabase = createClient(apiUrl, anonKey, {
  auth: { autoRefreshToken: false, persistSession: false, detectSessionInUrl: false },
});
const stage = { value: 'signup' };

function recipientAddresses(message) {
  return (message.To ?? message.to ?? []).map((item) => {
    if (typeof item === 'string') return item.toLowerCase();
    return String(item.Address ?? item.address ?? '').toLowerCase();
  });
}

async function listMessages() {
  const response = await fetch(`${mailpitUrl}/api/v1/messages`);
  assert.equal(response.status, 200, 'Mailpit API must be reachable');
  const body = await response.json();
  return body.messages ?? [];
}

async function waitForMessages(expectedCount) {
  const deadline = Date.now() + 120_000;
  while (Date.now() < deadline) {
    const matches = (await listMessages())
      .filter((message) => recipientAddresses(message).includes(email.toLowerCase()))
      .sort((a, b) => String(a.Created ?? a.created ?? '').localeCompare(String(b.Created ?? b.created ?? '')));
    if (matches.length >= expectedCount) return matches;
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
  throw new Error('mail_delivery_timeout');
}

async function readConfirmationLink(summary) {
  const id = summary.ID ?? summary.Id ?? summary.id;
  assert.ok(id, 'Mailpit message ID is required');
  const response = await fetch(`${mailpitUrl}/api/v1/message/${encodeURIComponent(id)}`);
  assert.equal(response.status, 200, 'Mailpit message detail must be readable');
  const message = await response.json();
  const body = [message.HTML, message.Text, message.html, message.text]
    .filter((part) => typeof part === 'string')
    .join('\n')
    .replaceAll('&amp;', '&');
  const match = body.match(/https?:\/\/[^\s"'<>]*\/auth\/v1\/verify[^\s"'<>]*/i);
  assert.ok(match, 'confirmation link must be present in the captured email');
  return new URL(match[0]);
}

function assertConfirmationTarget(link) {
  assert.equal(link.pathname, '/auth/v1/verify');
  assert.equal(link.searchParams.get('type'), 'signup');
  assert.equal(link.searchParams.get('redirect_to'), expectedRedirect);
}

async function main() {
  const signupRedirect = signupEmailRedirectTo(origin);
  assert.equal(signupRedirect, expectedRedirect);

  const signup = await supabase.auth.signUp({
    email,
    password,
    options: { emailRedirectTo: signupRedirect },
  });
  assert.ifError(signup.error);
  assert.ok(signup.data.user, 'signup must create a synthetic local user');
  assert.equal(signup.data.session, null, 'email confirmation must be required before a session is issued');
  console.log('PASS: signup requested with email confirmation');

  stage.value = 'signup_email';
  const firstMessages = await waitForMessages(1);
  const signupLink = await readConfirmationLink(firstMessages[0]);
  assertConfirmationTarget(signupLink);
  console.log('PASS: signup confirmation email captured in Mailpit with exact IR redirect');

  await new Promise((resolve) => setTimeout(resolve, 1100));
  stage.value = 'resend';
  const resend = await supabase.auth.resend({
    type: 'signup',
    email,
    ...resendSignupEmailOptions(origin),
  });
  assert.ifError(resend.error);
  const messages = await waitForMessages(2);
  const resendLink = await readConfirmationLink(messages[messages.length - 1]);
  assertConfirmationTarget(resendLink);
  console.log('PASS: resend email captured in Mailpit with exact IR redirect');

  stage.value = 'confirmation';
  const response = await fetch(resendLink, { redirect: 'manual' });
  assert.ok([301, 302, 303, 307, 308].includes(response.status), 'confirmation link must redirect after verification');
  const location = response.headers.get('location');
  assert.ok(location, 'verification response must include a redirect target');
  const callback = new URL(location);
  assert.equal(`${callback.origin}${callback.pathname}${callback.search}`, expectedRedirect);
  const sessionValues = new URLSearchParams(callback.hash.slice(1));
  const accessToken = sessionValues.get('access_token');
  const refreshToken = sessionValues.get('refresh_token');
  assert.ok(accessToken && refreshToken, 'verification redirect must return a local session');

  const confirmedSession = await supabase.auth.setSession({ access_token: accessToken, refresh_token: refreshToken });
  assert.ifError(confirmedSession.error);
  assert.ok(confirmedSession.data.user?.email_confirmed_at, 'email must be confirmed by consuming the link');
  console.log('PASS: captured link confirmed the synthetic local account');

  stage.value = 'login';
  const login = await supabase.auth.signInWithPassword({ email, password });
  assert.ifError(login.error);
  assert.equal(login.data.user?.email, email);
  const user = await supabase.auth.getUser();
  assert.ifError(user.error);
  assert.equal(user.data.user?.email, email);
  assert.ok(user.data.user?.email_confirmed_at, 'login must return the confirmed synthetic user');
  console.log('PASS: confirmed account signed in with password');
}

main().catch(() => {
  console.error(`FAIL: local Auth + Mailpit integration stage=${stage.value}; sensitive email and tokens suppressed`);
  process.exitCode = 1;
});
