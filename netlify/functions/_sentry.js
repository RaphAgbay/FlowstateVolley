// FlowState — shared Sentry init for Netlify Functions.
//
// Lazy singleton: Sentry.init() runs once per warm Lambda container, not
// once per request. Reads SENTRY_DSN from env — if unset, every export
// becomes a no-op so local dev and forks without a DSN never crash.
//
// Usage:
//   const { withSentry, captureException } = require('./_sentry');
//   exports.handler = withSentry(async (event) => { ... });

'use strict';

let Sentry = null;
let initialized = false;

function init() {
  if (initialized) return;
  initialized = true;
  const dsn = process.env.SENTRY_DSN;
  if (!dsn) return; // no-op mode — DSN not configured
  try {
    Sentry = require('@sentry/node');
    Sentry.init({
      dsn,
      environment: process.env.CONTEXT || process.env.NODE_ENV || 'production',
      tracesSampleRate: 0, // error tracking only — no perf tracing overhead
    });
  } catch (e) {
    // @sentry/node failed to load (e.g. not installed) — degrade silently,
    // a monitoring outage must never take the app down with it.
    console.error('[sentry] init failed:', e.message);
    Sentry = null;
  }
}

function captureException(err, context) {
  init();
  if (Sentry) {
    Sentry.captureException(err, context ? { extra: context } : undefined);
  } else {
    console.error('[sentry:noop]', err, context || '');
  }
}

// Wraps a Netlify Function handler so any uncaught throw is reported to
// Sentry before re-throwing as a clean 500 — callers don't need their own
// top-level try/catch just for crash reporting.
function withSentry(handler) {
  return async (event, context) => {
    init();
    try {
      return await handler(event, context);
    } catch (err) {
      captureException(err, { path: event?.path, method: event?.httpMethod });
      return {
        statusCode: 500,
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ error: 'Internal server error' })
      };
    }
  };
}

module.exports = { withSentry, captureException };
