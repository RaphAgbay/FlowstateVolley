// FlowState public config endpoint.
// Serves Supabase connection details and the director email allowlist
// from Netlify environment variables — keeping them out of source code and git.
//
// The Supabase anon key is intentionally public (Supabase's design; RLS is the
// real security layer), but it must not be hard-coded in source or git history.
// Serving it from an env var here gives us key rotation without a code deploy.
//
// Called once at app startup by initConfig() in the HTML before Supabase init.
// Response is cached by the browser for 1 hour (Cache-Control: max-age=3600).

'use strict';

const { withSentry } = require('./_sentry');

exports.handler = withSentry(async () => {
  const supabaseUrl     = process.env.SUPABASE_URL;
  const supabaseAnonKey = process.env.SUPABASE_ANON_KEY;

  if (!supabaseUrl || !supabaseAnonKey) {
    console.error('[get-config] SUPABASE_URL or SUPABASE_ANON_KEY is not set');
    return {
      statusCode: 500,
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        error: 'App is misconfigured. Set SUPABASE_URL and SUPABASE_ANON_KEY in Netlify → Site settings → Environment variables.'
      })
    };
  }

  // Director emails: comma-separated list in DIRECTOR_EMAILS env var.
  // e.g.  DIRECTOR_EMAILS=director@club.com,headcoach@club.com
  const directorEmails = (process.env.DIRECTOR_EMAILS || '')
    .split(',')
    .map(e => e.trim().toLowerCase())
    .filter(Boolean);

  return {
    statusCode: 200,
    headers: {
      'Content-Type': 'application/json',
      // Cache for 1 hour — these values only change on deliberate reconfig.
      // The browser revalidates after the TTL, so a key rotation takes effect
      // within 1 hour without any action from the user.
      'Cache-Control': 'public, max-age=3600'
    },
    body: JSON.stringify({ supabaseUrl, supabaseAnonKey, directorEmails })
  };
});
