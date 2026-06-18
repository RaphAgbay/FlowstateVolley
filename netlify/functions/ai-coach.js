// FlowState Coach AI proxy — keeps the Anthropic API key server-side.
// The browser POSTs { system, messages } here; we forward to Anthropic with the key.
// API key is read from the ANTHROPIC_API_KEY Netlify environment variable.

'use strict';

const { checkLimit, clientIp, rateLimitResponse } = require('./rate-limiter');
const { withSentry, captureException } = require('./_sentry');

// Rate limit: 20 AI coach queries per IP per 15 minutes.
// Enough for an active coaching session (~10–15 questions per set).
const RL_MAX    = 20;
const RL_WINDOW = 15 * 60 * 1000; // 15 min in ms

const CORS = {
  'Access-Control-Allow-Origin':  '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type'
};

exports.handler = withSentry(async (event) => {
  // CORS preflight
  if (event.httpMethod === 'OPTIONS') {
    return { statusCode: 200, headers: CORS, body: '' };
  }

  if (event.httpMethod !== 'POST') {
    return { statusCode: 405, body: 'Method Not Allowed' };
  }

  // Rate limiting — checked before any expensive work
  const rl = checkLimit(clientIp(event), RL_MAX, RL_WINDOW);
  if (!rl.allowed) return rateLimitResponse(rl.retryAfterSec, CORS);

  const apiKey = process.env.ANTHROPIC_API_KEY;
  if (!apiKey) {
    return {
      statusCode: 500,
      headers: { 'Content-Type': 'application/json', ...CORS },
      body: JSON.stringify({
        error: 'ANTHROPIC_API_KEY is not set. Add it in Netlify → Site settings → Environment variables, then redeploy.'
      })
    };
  }

  let body;
  try {
    body = JSON.parse(event.body || '{}');
  } catch {
    return { statusCode: 400, headers: { 'Content-Type': 'application/json', ...CORS }, body: JSON.stringify({ error: 'Invalid JSON body' }) };
  }

  const { system, messages } = body;
  if (!system || !Array.isArray(messages) || messages.length === 0) {
    return { statusCode: 400, headers: { 'Content-Type': 'application/json', ...CORS }, body: JSON.stringify({ error: 'Missing system prompt or messages' }) };
  }

  try {
    const upstream = await fetch('https://api.anthropic.com/v1/messages', {
      method: 'POST',
      headers: {
        'Content-Type':      'application/json',
        'x-api-key':         apiKey,
        'anthropic-version': '2023-06-01'
      },
      body: JSON.stringify({
        model:      'claude-sonnet-4-6',
        max_tokens: 400,
        system,
        messages
      })
    });

    const data = await upstream.json();

    if (!upstream.ok) {
      return {
        statusCode: upstream.status,
        headers:    { 'Content-Type': 'application/json', ...CORS },
        body:       JSON.stringify({ error: data.error?.message || `Anthropic API error (HTTP ${upstream.status})` })
      };
    }

    return {
      statusCode: 200,
      headers:    { 'Content-Type': 'application/json', ...CORS },
      body:       JSON.stringify(data)
    };
  } catch (err) {
    captureException(err, { fn: 'ai-coach' });
    return {
      statusCode: 500,
      headers:    { 'Content-Type': 'application/json', ...CORS },
      body:       JSON.stringify({ error: err.message || 'Coach AI proxy error' })
    };
  }
});
