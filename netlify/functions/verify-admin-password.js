// FlowState — Admin password verification gate
//
// POST { password } → { ok: true } if it matches ADMIN_PASSWORD env var,
//                     401 with { ok: false } otherwise.
//
// Used as a second factor on top of Google OAuth for the admin account
// (raphagbay@gmail.com). The password lives ONLY in a Netlify env var
// — never in the client JS, never in Supabase, never in git. Brute-force
// is rate-limited at 8 attempts per IP per 5 minutes via the shared
// rate-limiter module.
//
// Environment variable:
//   ADMIN_PASSWORD — required. Plain string. Set in Netlify → Site
//                    settings → Build & deploy → Environment.
//
// Threat model this addresses:
//   ✓ Stolen Google session / cookie → attacker still needs the password
//   ✓ Admin walked away from unlocked laptop with FlowState open in a
//     new tab → can't bypass the password gate
//   ✓ Casual snooping on the admin's personal browser
//
// What this does NOT defend against:
//   ✗ A determined attacker with full filesystem + network access
//     (they could intercept the password in transit if they MITM
//     Netlify's TLS — out of scope)
//   ✗ Anyone with access to the Netlify env var dashboard
//   ✗ Brute force via thousands of IPs (consider IP allowlisting if
//     this becomes a real threat)

'use strict';

const { checkLimit, clientIp, rateLimitResponse } = require('./rate-limiter');
const { withSentry } = require('./_sentry');

// Aggressive lockout: 8 attempts per IP per 5 minutes. The admin only
// ever types one password; anything beyond a typo retry is suspicious.
const RL_MAX    = 8;
const RL_WINDOW = 5 * 60 * 1000;

const CORS = {
  'Access-Control-Allow-Origin':  '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type'
};

exports.handler = withSentry(async (event) => {
  if (event.httpMethod === 'OPTIONS') {
    return { statusCode: 200, headers: CORS, body: '' };
  }
  if (event.httpMethod !== 'POST') {
    return { statusCode: 405, headers: CORS, body: 'Method Not Allowed' };
  }

  const rl = checkLimit(clientIp(event), RL_MAX, RL_WINDOW);
  if (!rl.allowed) return rateLimitResponse(rl.retryAfterSec, CORS);

  const expected = process.env.ADMIN_PASSWORD;
  if (!expected) {
    return jsonResponse(500, {
      error: 'ADMIN_PASSWORD not configured. Add it in Netlify → Environment.'
    });
  }

  let body;
  try {
    body = JSON.parse(event.body || '{}');
  } catch {
    return jsonResponse(400, { error: 'Invalid JSON body' });
  }

  const { password } = body;
  if (typeof password !== 'string' || password.length === 0) {
    return jsonResponse(400, { error: 'Password required' });
  }

  // Constant-time comparison so an attacker can't time the response
  // to infer matching prefix length (the textbook timing-attack defense).
  if (!constantTimeEqual(password, expected)) {
    // Slight delay on failure to further blunt brute-force attempts.
    // Combined with rate limiting this raises the per-attempt cost.
    await new Promise(r => setTimeout(r, 300));
    return jsonResponse(401, { ok: false, error: 'Incorrect password' });
  }

  return jsonResponse(200, { ok: true });
});

function jsonResponse(statusCode, payload) {
  return {
    statusCode,
    headers: { 'Content-Type': 'application/json', ...CORS },
    body: JSON.stringify(payload)
  };
}

// XOR-fold both strings into a single accumulator. The loop runs in
// constant time relative to the longer input, so the response time
// doesn't leak how many characters matched.
function constantTimeEqual(a, b) {
  const len = Math.max(a.length, b.length);
  let result = a.length === b.length ? 0 : 1;
  for (let i = 0; i < len; i++) {
    const ca = i < a.length ? a.charCodeAt(i) : 0;
    const cb = i < b.length ? b.charCodeAt(i) : 0;
    result |= ca ^ cb;
  }
  return result === 0;
}
