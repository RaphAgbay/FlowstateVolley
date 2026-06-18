// FlowState — Send club-invite email (SendGrid)
//
// POST { email, clubName, role, inviterEmail } → fires a transactional
// email to the head coach (or assistant / director) telling them
// they've been added to a FlowState club and pointing them at
// flowstatevolley.com to sign in.
//
// Provider: SendGrid (sendgrid.com). Why SendGrid:
//   1. Modern HTTP API — no npm dependency needed, just fetch().
//   2. Free tier of 100 emails/day forever (≈3,000/month at cap).
//   3. Owned by Twilio, mature deliverability infrastructure.
//
// Environment variables (Netlify → Site settings → Environment):
//   SENDGRID_API_KEY        — required. Restricted-access key with
//                              Mail Send → Full Access permission.
//                              Get from https://app.sendgrid.com/settings/api_keys
//   SENDGRID_FROM_ADDRESS   — required for production. Format:
//                              'FlowStateVolley <invites@flowstatevolley.com>'
//                              The email address inside the angle brackets
//                              MUST be a verified Single Sender or live on
//                              a domain you've authenticated in SendGrid.
//
// API key lives only here (server-side). Never exposed to the browser.

'use strict';

const { checkLimit, clientIp, rateLimitResponse } = require('./rate-limiter');
const { withSentry, captureException } = require('./_sentry');

// Rate limit: 20 invites per IP per 15 min. Generous — admin sends
// invites manually, so the only reason to hit this ceiling is bulk
// onboarding a new club's coaching staff in one sitting.
const RL_MAX    = 20;
const RL_WINDOW = 15 * 60 * 1000;

const CORS = {
  'Access-Control-Allow-Origin':  '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type'
};

const ROLE_LABELS = {
  head_coach:      'Head Coach',
  assistant_coach: 'Assistant Coach',
  director:        'Director'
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

  const apiKey = process.env.SENDGRID_API_KEY;
  if (!apiKey) {
    return jsonResponse(500, {
      error: 'SENDGRID_API_KEY not configured. Add it in Netlify → Environment.'
    });
  }

  let body;
  try {
    body = JSON.parse(event.body || '{}');
  } catch {
    return jsonResponse(400, { error: 'Invalid JSON body' });
  }

  const { email, clubName, role, inviterEmail } = body;

  if (!email || typeof email !== 'string' || !email.includes('@')) {
    return jsonResponse(400, { error: 'Valid email required' });
  }
  if (!clubName || typeof clubName !== 'string') {
    return jsonResponse(400, { error: 'clubName required' });
  }
  if (role && !ROLE_LABELS[role]) {
    return jsonResponse(400, { error: 'Unknown role: ' + role });
  }

  // Parse the FROM env var into SendGrid's { email, name } shape.
  // Accepts either 'Name <email@domain>' or just 'email@domain'.
  // Without a verified address, SendGrid returns a 403 with a clear
  // message telling the admin which step they missed.
  const fromRaw  = process.env.SENDGRID_FROM_ADDRESS
    || 'FlowStateVolley <invites@flowstatevolley.com>';
  const fromObj  = parseFromAddress(fromRaw);

  const subject = `You've been invited to ${clubName} on FlowStateVolley`;
  const html    = buildEmailHtml({ email, clubName, role, inviterEmail });
  const text    = buildEmailText({ email, clubName, role, inviterEmail });

  try {
    const resp = await fetch('https://api.sendgrid.com/v3/mail/send', {
      method: 'POST',
      headers: {
        'Authorization': `Bearer ${apiKey}`,
        'Content-Type':  'application/json'
      },
      body: JSON.stringify({
        personalizations: [{ to: [{ email }] }],
        from:    fromObj,
        subject,
        // Order matters: SendGrid wants text/plain BEFORE text/html so
        // clients that only parse the first content block get readable text.
        content: [
          { type: 'text/plain', value: text },
          { type: 'text/html',  value: html }
        ]
      })
    });

    // SendGrid returns 202 Accepted with empty body on success. Any
    // other 2xx is unexpected but still treat as ok. 4xx/5xx → parse
    // JSON error and surface it.
    if (resp.status === 202) {
      return jsonResponse(200, { ok: true, provider: 'sendgrid' });
    }

    let errBody = {};
    try { errBody = await resp.json(); } catch (_) { /* sometimes plain text */ }
    console.error('[send-invite-email] SendGrid error:', resp.status, errBody);
    return jsonResponse(resp.status, {
      error: (errBody?.errors?.[0]?.message) || `SendGrid returned ${resp.status}`,
      details: errBody
    });
  } catch (e) {
    console.error('[send-invite-email] threw:', e);
    captureException(e, { fn: 'send-invite-email' });
    return jsonResponse(500, { error: e.message || 'send failed' });
  }
});

function jsonResponse(statusCode, payload) {
  return {
    statusCode,
    headers: { 'Content-Type': 'application/json', ...CORS },
    body: JSON.stringify(payload)
  };
}

// Parse 'Display Name <email@domain>' OR 'email@domain' into the
// { email, name? } shape SendGrid expects. Falls back to bare email
// if the angle-bracket format isn't present.
function parseFromAddress(raw) {
  const m = String(raw).trim().match(/^\s*(?:"?([^"<]*?)"?\s*)?<([^>]+)>\s*$/);
  if (m) {
    const name  = (m[1] || '').trim();
    const email = m[2].trim();
    return name ? { email, name } : { email };
  }
  // No angle brackets — assume the whole string is the email.
  return { email: String(raw).trim() };
}

// ─── Email templates ────────────────────────────────────────────────
// Inline-styled HTML so it renders consistently across Gmail, Outlook,
// iCloud, etc. — none of which fully honor <style> blocks.
function buildEmailHtml({ email, clubName, role, inviterEmail }) {
  const roleLabel = ROLE_LABELS[role] || 'Coach';
  const inviterLine = inviterEmail
    ? `${escapeHtml(inviterEmail)} added you as <strong>${roleLabel}</strong>`
    : `You've been added as <strong>${roleLabel}</strong>`;

  return `<!doctype html>
<html>
<body style="margin:0;padding:0;background:#f5f5f7;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI','Helvetica Neue',Arial,sans-serif;color:#111;">
  <div style="max-width:560px;margin:0 auto;padding:40px 20px;">
    <div style="background:#ffffff;border-radius:14px;padding:36px 32px;box-shadow:0 2px 12px rgba(0,0,0,0.04);">

      <!-- Brand row -->
      <div style="margin-bottom:24px;">
        <span style="display:inline-block;vertical-align:middle;width:44px;height:44px;border-radius:11px;background:linear-gradient(135deg,#1DB954,#A6FF4D);text-align:center;line-height:44px;">
          <svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="#0a0a0a" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" style="vertical-align:middle;">
            <circle cx="12" cy="12" r="10"/>
            <path d="M11.1 7.1a16.55 16.55 0 0 1 10.9 4"/>
            <path d="M12 12a12.6 12.6 0 0 1-8.7 5"/>
            <path d="M16.8 13.6a16.55 16.55 0 0 1-9 7.5"/>
            <path d="M20.7 17a12.8 12.8 0 0 0-8.7-5 13.3 13.3 0 0 1 0-10"/>
            <path d="M6.3 3.8a16.55 16.55 0 0 0 1.9 11.5"/>
          </svg>
        </span>
        <span style="font-size:18px;font-weight:800;letter-spacing:-0.02em;color:#111;margin-left:10px;vertical-align:middle;">FlowStateVolley</span>
      </div>

      <h1 style="font-size:24px;font-weight:800;color:#111;margin:0 0 16px;line-height:1.2;letter-spacing:-0.02em;">
        You're in at ${escapeHtml(clubName)}.
      </h1>

      <p style="font-size:15px;color:#444;line-height:1.6;margin:0 0 14px;">
        ${inviterLine} on FlowStateVolley — the real-time volleyball momentum
        tracker and AI-powered analytics platform.
      </p>

      <p style="font-size:15px;color:#444;line-height:1.6;margin:0 0 28px;">
        Sign in with this email address (<strong>${escapeHtml(email)}</strong>) using
        Google and your access activates automatically.
      </p>

      <div style="margin:0 0 30px;">
        <a href="https://flowstatevolley.com" style="display:inline-block;background:linear-gradient(135deg,#1DB954,#A6FF4D);color:#0a0a0a;text-decoration:none;font-weight:800;padding:14px 28px;border-radius:10px;font-size:15px;letter-spacing:-0.01em;">
          Sign in to FlowStateVolley →
        </a>
      </div>

      <p style="font-size:13px;color:#666;line-height:1.6;margin:0 0 6px;font-weight:700;text-transform:uppercase;letter-spacing:0.06em;">
        What FlowState gives you
      </p>
      <ul style="font-size:14px;color:#444;line-height:1.7;margin:0 0 28px;padding-left:18px;">
        <li>One-tap rally logging with real-time momentum tracking</li>
        <li>Per-player kill / block / pass-quality attribution</li>
        <li>AI-generated post-match reports for coaches and recruiters</li>
        <li>Side-out efficiency, rotation analytics, comeback probability</li>
      </ul>

      <hr style="margin:24px 0 18px;border:none;border-top:1px solid #eaeaea;">
      <p style="font-size:12px;color:#888;line-height:1.55;margin:0;">
        This invitation was sent to ${escapeHtml(email)}. If you don't recognize
        ${escapeHtml(clubName)}, you can safely ignore this email — nothing was
        created on your behalf.<br><br>
        FlowStateVolley · <a href="https://flowstatevolley.com" style="color:#1DB954;text-decoration:none;">flowstatevolley.com</a>
      </p>
    </div>
  </div>
</body>
</html>`;
}

function buildEmailText({ email, clubName, role, inviterEmail }) {
  const roleLabel = ROLE_LABELS[role] || 'Coach';
  const inviterLine = inviterEmail
    ? `${inviterEmail} added you as ${roleLabel}`
    : `You've been added as ${roleLabel}`;
  return [
    `You're in at ${clubName}.`,
    '',
    `${inviterLine} on FlowStateVolley — the real-time volleyball momentum`,
    `tracker and AI-powered analytics platform.`,
    '',
    `Sign in with this email address (${email}) using Google and your access`,
    `activates automatically.`,
    '',
    `Sign in: https://flowstatevolley.com`,
    '',
    `What FlowState gives you:`,
    `  • One-tap rally logging with real-time momentum tracking`,
    `  • Per-player kill / block / pass-quality attribution`,
    `  • AI-generated post-match reports for coaches and recruiters`,
    `  • Side-out efficiency, rotation analytics, comeback probability`,
    '',
    `This invitation was sent to ${email}. If you don't recognize ${clubName},`,
    `you can safely ignore this email.`,
    '',
    `FlowStateVolley · flowstatevolley.com`
  ].join('\n');
}

function escapeHtml(s) {
  return String(s || '').replace(/[&<>"']/g, c =>
    ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
}
