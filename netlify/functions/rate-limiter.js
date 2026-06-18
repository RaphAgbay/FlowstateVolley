// FlowState — shared in-memory rate limiter for Netlify serverless functions.
//
// State persists within a single Lambda container instance (warm invocations).
// This gives solid protection against rapid bursts from one IP.
// For fully distributed limiting across all cold-start instances, swap the
// _store Map for an Upstash Redis client (one env var, no infra).
//
// Usage:
//   const { checkLimit, clientIp } = require('./rate-limiter');
//   const result = checkLimit(clientIp(event), 20, 15 * 60 * 1000);
//   if (!result.allowed) return rateLimitResponse(result.retryAfterSec, CORS);

'use strict';

const _store = new Map();
let _tick = 0;

// Prune expired entries every 200 calls to prevent unbounded memory growth.
function _prune() {
  if (++_tick % 200 !== 0) return;
  const now = Date.now();
  for (const [key, entry] of _store) {
    if (now > entry.resetAt) _store.delete(key);
  }
}

/**
 * Record a request hit and return whether it is within the allowed limit.
 *
 * @param {string} key      Client identifier (typically IP address)
 * @param {number} max      Maximum requests allowed within the window
 * @param {number} windowMs Window duration in milliseconds
 * @returns {{ allowed: boolean, remaining: number, retryAfterSec: number }}
 */
function checkLimit(key, max, windowMs) {
  _prune();
  const now = Date.now();
  let entry = _store.get(key);

  if (!entry || now > entry.resetAt) {
    // New or expired window — start fresh
    entry = { count: 1, resetAt: now + windowMs };
    _store.set(key, entry);
    return { allowed: true, remaining: max - 1, retryAfterSec: 0 };
  }

  if (entry.count >= max) {
    return {
      allowed:       false,
      remaining:     0,
      retryAfterSec: Math.ceil((entry.resetAt - now) / 1000)
    };
  }

  entry.count++;
  return { allowed: true, remaining: max - entry.count, retryAfterSec: 0 };
}

/**
 * Extract the real client IP from a Netlify event, respecting proxy headers.
 *
 * @param {object} event Netlify Lambda event object
 * @returns {string}
 */
function clientIp(event) {
  const headers = event.headers || {};
  // x-forwarded-for may contain a comma-separated list; take the first (client) IP.
  const xff = (headers['x-forwarded-for'] || '').split(',')[0].trim();
  return (
    xff ||
    headers['x-nf-client-connection-ip'] ||
    headers['client-ip'] ||
    'unknown'
  );
}

/**
 * Build a standard 429 Too Many Requests response.
 *
 * @param {number} retryAfterSec Seconds until the window resets
 * @param {object} corsHeaders   CORS headers to include in the response
 * @returns {object} Netlify response object
 */
function rateLimitResponse(retryAfterSec, corsHeaders = {}) {
  return {
    statusCode: 429,
    headers: {
      'Content-Type': 'application/json',
      'Retry-After':  String(retryAfterSec),
      ...corsHeaders
    },
    body: JSON.stringify({
      error: `Rate limit exceeded. Please wait ${retryAfterSec} second${retryAfterSec === 1 ? '' : 's'} before trying again.`
    })
  };
}

module.exports = { checkLimit, clientIp, rateLimitResponse };
