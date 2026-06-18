// FlowState build script — runs on Netlify before deploy.
// Injects environment variables into the HTML by replacing placeholders.
// No build tools required — plain Node.js, works on any Netlify plan.

const fs   = require('fs');
const path = require('path');

const HTML_FILE = path.join(__dirname, 'flowstate-live-match-mockup.html');

const POSTHOG_TOKEN     = process.env.POSTHOG_TOKEN;
const SENTRY_DSN_CLIENT = process.env.SENTRY_DSN_CLIENT;

if (!POSTHOG_TOKEN) {
  console.warn('[build] WARNING: POSTHOG_TOKEN is not set — PostHog will not initialise.');
  // Non-fatal: app works without analytics; just won't track anything.
}
if (!SENTRY_DSN_CLIENT) {
  console.warn('[build] WARNING: SENTRY_DSN_CLIENT is not set — client error monitoring disabled.');
  // Non-fatal: app works without Sentry; errors just won't be reported.
}

let html = fs.readFileSync(HTML_FILE, 'utf8');

// Replace the PostHog token placeholder
html = html.replace(
  'phc_REPLACE_WITH_YOUR_POSTHOG_TOKEN',
  POSTHOG_TOKEN || 'phc_missing_token'
);

// Replace the Sentry client DSN placeholder
html = html.replace(
  'SENTRY_DSN_CLIENT_PLACEHOLDER',
  SENTRY_DSN_CLIENT || 'SENTRY_DSN_CLIENT_PLACEHOLDER'
);

fs.writeFileSync(HTML_FILE, html, 'utf8');
console.log('[build] Tokens injected. Ready to deploy.');
