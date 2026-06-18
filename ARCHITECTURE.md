# FlowState — Architecture

This doc explains how the system fits together and *why* it's built this
way — including the trade-offs that look unusual at first glance but are
deliberate, not oversights.

## System overview

```
┌──────────────┐     ┌─────────────────────┐     ┌────────────────┐
│   Visitor    │────▶│  index.html (Netlify │     │                │
│  (no login)  │     │   static landing)     │     │                │
└──────────────┘     └──────────┬───────────┘     │                │
                                 │ "Launch FlowState"               │
                                 ▼                                  │
┌──────────────┐     ┌─────────────────────┐     ┌────────────────┴───┐
│ Coach/Director│───▶│ /app                 │────▶│ Supabase            │
│  (Google OAuth)│   │ flowstate-live-match- │     │ Postgres + Auth +   │
└──────────────┘     │ mockup.html (the app) │     │ Realtime + RLS      │
                      └──────────┬───────────┘     └─────────────────────┘
                                 │
                                 ▼
                      ┌─────────────────────┐     ┌─────────────────────┐
                      │ Netlify Functions     │────▶│ Anthropic Claude    │
                      │ (serverless proxy)     │     │ SendGrid            │
                      └─────────────────────┘     └─────────────────────┘
```

Three pieces, no servers to manage:

1. **The app is one static HTML file.** No bundler, no framework, no build
   pipeline beyond a single string-replace step (`build.js`). This is a
   deliberate constraint, not a starting point we never grew out of — see
   "Why a single file" below.
2. **Supabase is the backend.** Postgres for data, built-in Google OAuth for
   auth, Row-Level Security for every access-control decision, Realtime for
   multi-device sync during a live match.
3. **Netlify Functions are a thin secret-holding proxy.** Three things need
   a server-side secret (Anthropic API key, SendGrid key, admin password);
   everything else talks to Supabase directly from the browser.

## Why a single HTML file

The app started as a coaching tool used courtside on a phone, where the
priorities are: works offline-tolerant, loads instantly, deploys without a
CI pipeline, and any contributor can open one file and understand the whole
system. A framework + bundler would trade all of that for developer
ergonomics that don't pay for themselves at this scale (~12k lines, one
contributor). This is revisited if/when the team or codebase outgrows it —
documented as a known trade-off, not an accident.

**Consequence**: the CSP in `_headers` must allow `'unsafe-inline'` for
scripts and styles, because there's no per-request server to inject nonces
into one giant inline `<script>` block. Every other CSP directive is scoped
tight (specific third-party origins only); this is the one deliberate gap,
and it's the standard trade-off for static-file architectures without a
templating layer.

## Why the Supabase anon key is hardcoded

`SUPABASE_URL` and `SUPABASE_ANON_KEY` are inline constants in the HTML, not
pulled from an environment variable at runtime. This looks like a leaked
secret; it isn't one. Supabase's anon key is designed to be public — it
identifies your project, but it grants **zero** access on its own. Every
table has Row-Level Security policies (see `flowstate-schema*.sql`) that
check `auth.uid()` against ownership/club-membership before returning a
single row. The anon key without RLS would be a problem; RLS without the
anon key being public would just mean nothing works. This was tried the
other way (key served from a `get-config.js` Netlify Function) and reverted
— it added a network round-trip and a failure mode (sign-in breaks if the
function or its env vars misbehave) for no real security gain.

`get-config.js` still exists in the repo from that attempt. It's dead code,
kept (not deleted) because deleting working server code "just because it's
unused" isn't free — confirmed safe to remove whenever someone next touches
that file.

## Data model

Core entities, roughly in dependency order:

- `profiles` — one row per signed-in user
- `clubs` / `club_memberships` — multi-tenant boundary; every coach belongs
  to one or more clubs with a role (`head_coach`, `assistant_coach`,
  `director`)
- `matches` → `sets` → `rallies` — the live match log; `rallies` is the
  source of truth that everything else aggregates from
- `players` / `player_match_stats` — roster + per-match stat attribution,
  aggregated into career stats client-side
- `opponent_teams` / `opponent_players` — a persistent scouting roster,
  separate from `players` (your own roster) so the two never collide
- `match_summaries` — cached AI-generated reports, one row per
  `(match_id, summary_type)`

Every table enabling RLS follows the same two-tier pattern: an
`owner_user_id`-based policy for personal data, layered with a
`club_id`-based policy (via a `user_is_club_member()` SECURITY DEFINER
helper) for shared club data. Additive, never replacing — a legacy user
with no club membership still has full access to their own data through the
owner policy alone.

## Security model

| Layer | Mechanism |
|---|---|
| Authentication | Supabase Google OAuth |
| Authorization | Postgres Row-Level Security (every table, every policy) |
| Admin 2FA | A second password gate (`verify-admin-password.js`) on top of OAuth for the hardcoded admin account — defends against a stolen session or an unlocked laptop |
| Secrets | Anthropic/SendGrid/admin-password keys live only in Netlify env vars, read server-side by Functions; never shipped to the browser |
| Rate limiting | In-memory sliding window per Netlify Function (`rate-limiter.js`) — see limitation below |
| Transport | HSTS with preload, forced via `_headers` |
| XSS containment | CSP in `_headers`; `escapeHtml()` used at every user-content render site in the HTML |
| Error visibility | Sentry on both the client and every Function — a bug surfaces as a stack trace, not a silent failure a coach has to report manually |

**Known limitation — rate limiting is per-container, not distributed.** The
limiter (`netlify/functions/rate-limiter.js`) uses an in-memory `Map`, which
persists across warm Lambda invocations but resets on cold start and isn't
shared across concurrent containers. This gives solid protection against a
single rapid-fire abuser but not a coordinated multi-IP attack. The
documented upgrade path (in the file's own header comment) is swapping the
`Map` for an Upstash Redis client — one env var, no infrastructure change —
if abuse patterns ever justify it.

## Why Netlify Functions instead of a real backend

The only operations that need a secret are: calling Anthropic, calling
SendGrid, and checking the admin password. Everything else — reads, writes,
realtime subscriptions — goes straight from the browser to Supabase,
gated by RLS. Standing up a full backend service to wrap three thin proxy
endpoints would add a deployment target, a process to keep warm, and a
second place auth bugs could hide, for no functional gain over Netlify's
already-included serverless runtime.

## Observability

- **Sentry** (`SENTRY_DSN_CLIENT` for the browser, `SENTRY_DSN` for
  Functions) — every uncaught exception in a Netlify Function is reported
  via the `withSentry()` wrapper in `netlify/functions/_sentry.js`; the
  client reports at the failure points that actually break a coach's
  workflow (AI calls, match save, sign-out, delete operations) rather than
  every caught error indiscriminately — a bulk AI-summary backfill skipping
  a too-short match is expected, not an incident.
- **PostHog** — product usage, proxied through `/ingest` (see `netlify.toml`)
  so ad-blockers that target `*.posthog.com` directly don't silently drop
  every event.
- **Dependabot + CI audit** — `.github/dependabot.yml` opens PRs for
  vulnerable dependencies; `.github/workflows/dependency-audit.yml` fails
  CI on any high/critical finding on every push, not just weekly.

## Deliberate non-goals

- **No client-side framework.** Revisit only if the team grows or the
  codebase's size makes plain JS state management genuinely unmanageable —
  not because frameworks are trendy.
- **No server-rendered pages.** The landing page and the app are both
  static files; the only "routing" is two Netlify redirects.
- **No distributed rate limiting** until abuse patterns justify the
  Upstash Redis swap.
