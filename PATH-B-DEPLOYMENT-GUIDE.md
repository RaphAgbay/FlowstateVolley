# FlowState — Path B Deployment Guide

**Goal:** Eliminate the three "honest scope" limitations:
1. ❌ Each browser is its own season → ✅ Cloud-synced, accessible from any device
2. ❌ Clearing browser data wipes the season → ✅ Data lives in Postgres, survives browser resets
3. ❌ No auth → ✅ Sign in with Google or Apple, only authenticated users access the app

**What you end up with:** Same UI you have today, backed by a real cloud database with login. A coach on their phone and an assistant on a laptop see the same match data in real time.

**Cost:** $0–$114/year
- Supabase free tier (cloud database + auth): $0
- Hosting (Netlify/Vercel free tier): $0
- Google Sign-in: $0
- Apple Sign-in: $99/yr (Apple Developer Program — skip if Google-only is fine)
- Custom domain: $10–15/yr (optional)

**Time:** ~5–6 hours of focused work, split across:
- 1 hr account setup (you)
- 30 min database schema (you, with my SQL)
- 1 hr auth configuration (you)
- 2–3 hrs code integration (I write it; you paste API keys and test)
- 30 min testing (you)

---

## Phase 1 — Accounts you need (~1 hour, mostly you)

### 1.1 Supabase (10 min, free)

Supabase = free Postgres database + auth + realtime, all in one. This is the backbone.

1. Go to **https://supabase.com**
2. Click **Start your project** → sign up with GitHub or email
3. Verify email
4. Click **New project**
5. Settings:
   - Name: `flowstate-prod`
   - Database password: generate a strong one — **save it in a password manager, you'll need it later**
   - Region: closest to your users (e.g. `us-east-1` for US East Coast)
   - Pricing plan: **Free**
6. Click **Create new project** — provisioning takes ~2 minutes
7. Once it's green, you're in the project dashboard

✅ When done, you'll have: a Supabase project URL (looks like `https://abcd1234.supabase.co`) and an anon API key. You'll grab these in Phase 3.

### 1.2 Google Cloud (15 min, free)

For Sign in with Google.

1. Go to **https://console.cloud.google.com**
2. Top bar → "Select a project" → **New Project**
   - Name: `flowstate`
   - Click **Create**
3. Make sure the new project is selected (top bar)
4. Left menu → **APIs & Services** → **OAuth consent screen**
   - User Type: **External** → Create
   - App name: `FlowState`
   - User support email: your email
   - Developer contact information: your email
   - **Save and Continue** through the next 3 screens (you can skip optional fields)
5. **Test users** screen → **Add Users** → add your own email so you can test before publishing
6. Left menu → **APIs & Services** → **Credentials**
   - **Create Credentials** → **OAuth client ID**
   - Application type: **Web application**
   - Name: `FlowState Web Client`
   - **Authorized redirect URIs** → Add URI:
     `https://<YOUR-SUPABASE-PROJECT-ID>.supabase.co/auth/v1/callback`
     - Replace `<YOUR-SUPABASE-PROJECT-ID>` with the subdomain from your Supabase project URL
   - Click **Create**
7. A modal pops up with your **Client ID** and **Client Secret** — save both somewhere safe

✅ When done, you'll have: Google Client ID + Client Secret.

### 1.3 Apple Developer (optional, 30 min, $99/yr)

Skip if you're OK with Google-only sign-in for v1. Add Apple later if needed.

If you do want it now: enroll at https://developer.apple.com/programs ($99/yr), then follow Supabase's official guide at https://supabase.com/docs/guides/auth/social-login/auth-apple — it's 6–8 steps inside Apple's developer portal.

---

## Phase 2 — Wire up auth in Supabase (~15 min, you)

### 2.1 Enable Google provider

1. Supabase dashboard → **Authentication** (left menu) → **Providers**
2. Find **Google** → toggle **Enabled**
3. Paste your **Client ID** and **Client Secret** from Phase 1.2
4. Click **Save**

### 2.2 Enable Apple provider

Skip if you're not using Apple. Otherwise: same flow with Apple credentials.

### 2.3 Set the site URL + redirect URLs

This tells Supabase where to send users after sign-in.

1. **Authentication** → **URL Configuration**
2. **Site URL**: your Netlify URL (e.g. `https://flowstate-volleyball.netlify.app`)
3. **Redirect URLs**: add `https://flowstate-volleyball.netlify.app/**`
   - The `/**` wildcard matters — leave it
4. Save

---

## Phase 3 — Create the database schema (~10 min, you)

### 3.1 Run the schema SQL

1. Supabase dashboard → **SQL Editor** (left menu) → **New query**
2. Paste the entire contents of `flowstate-schema.sql` (in this folder — I'll create it for you)
3. Click **Run**
4. You should see "Success. No rows returned." — tables and policies are now live

### 3.2 Grab your API keys (these go to me)

1. **Settings** → **API**
2. Copy two values:
   - **Project URL**: `https://<your-id>.supabase.co`
   - **anon public** key: a long string starting with `eyJ...`
3. Paste both into our chat — I'll bake them into the front-end code

> **Safe to share?** Yes. The anon key is meant to be embedded in front-end code. It only works in combination with the Row-Level Security policies you just set up. Never share the **service role** key — that one bypasses security.

---

## Phase 4 — Integrate Supabase into the front end (~2–3 hrs, I do this)

After you give me the Project URL + anon key, I'll:

1. Add the Supabase JS client (one CDN script tag — no build step needed)
2. Build a **Sign In screen** that appears before the setup modal
3. Replace every `localStorage` call with Supabase calls:
   - `saveToStorage` → `supabase.from('matches').upsert(...)`
   - `readStorage` → `supabase.from('matches').select(...)`
   - `archiveCurrentMatch` → mark match as completed in Postgres
4. Add a **Sign out** option to the topbar (next to the new-match button)
5. Hook up realtime subscriptions so two devices on the same match stay synced live
6. Add error handling for offline/network drops (queue rallies locally, sync when online)

I'll deliver a new version of `flowstate-live-match-mockup.html`. Same structure, same UI, real backend.

---

## Phase 5 — Deploy (~5 min, you)

1. Drag the updated folder onto your Netlify Deploys tab
2. Open the URL → see the new Sign In screen → sign in with Google → arrive at your live match UI synced to your account

---

## Phase 6 — Multi-device test (~30 min, you)

1. Sign in on your phone (Safari)
2. Start a match, log 3 rallies
3. On a separate device or browser (laptop, incognito tab), sign in with the same Google account
4. You should see the same match — score, rallies, momentum, history all identical
5. Log a rally on one device → watch the other device update in real time within ~1 second
6. Sign out → sign in again → match restores

If something's off, send me a screenshot + which step failed.

---

## What you can share with users at the end

> **FlowState — volleyball momentum tracker.**
> Sign in with Google. Tap WE WON / THEY WON to log rallies. Cloud-synced — works on any device with the same account. Beta release.

---

## Schema preview

Here's the high-level shape of what Phase 3 creates. Full SQL in `flowstate-schema.sql`.

```
profiles          (user_id, display_name, head_coach_team)
matches           (id, owner_user_id, our_team, opponent, date, best_of,
                   sets_won_us, sets_won_them, status, created_at)
rallies           (id, match_id, set_number, rally_number,
                   winner, our_score_after, their_score_after,
                   tags[], rotation, momentum_before, momentum_after,
                   momentum_delta, momentum_reason, created_at)
rotation_stats    (user_id, rotation_number, wins, losses, season)
```

Row-Level Security: every row scoped to `owner_user_id = auth.uid()`. A user can only see/edit their own data. Spectator sharing comes in a v2 (per-match share tokens).

---

## When you're stuck

Most likely failure points:
- **Google OAuth callback mismatch** → double-check the redirect URI in Google Cloud matches your Supabase project URL exactly, including `https://` and trailing path
- **"Invalid login credentials"** when testing → make sure your test email is added under "Test users" in the Google OAuth consent screen
- **No data showing after sign-in** → check Row-Level Security policies in Supabase Table Editor, make sure they're enabled
- **CORS errors** → in Supabase Authentication → URL Configuration, make sure the Site URL matches your deployed Netlify domain

Send me a screenshot of any error and I can usually pinpoint it.
