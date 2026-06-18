# FlowState Mockup — Deploy in 5 Minutes

The mockup is a single self-contained HTML file. No build step. Pick the path that matches what you have.

---

## ⚡ Fastest: Netlify Drop (30 seconds, no signup needed to start)

1. Open https://app.netlify.com/drop in your browser.
2. Drag the **entire `Momentum tracker` folder** (this folder) onto the page.
3. You'll get a live URL instantly, e.g. `https://random-name-123.netlify.app`.
4. Optionally sign up (free) to claim the site and rename it (e.g. `flowstate-mockup.netlify.app`).

**Done.** Share the URL with coaches today.

---

## 🟢 Recommended: Vercel CLI (1 minute, persistent)

Best if you want a project you can update with one command later.

```bash
# 1. Install Vercel CLI (one-time)
npm install -g vercel

# 2. From this folder
cd "C:\Users\Rapha\OneDrive\Desktop\MomentumTracker\Momentum tracker"
vercel

# 3. Follow prompts:
#    - Set up and deploy? Y
#    - Scope? (pick your account)
#    - Link to existing project? N
#    - Project name? flowstate-mockup
#    - Directory? ./ (just hit Enter)
#    - Want to override settings? N
```

Vercel will return a URL like `https://flowstate-mockup.vercel.app`. To redeploy after edits: `vercel --prod`.

---

## 🔁 Persistent: GitHub + Vercel auto-deploy (3-5 minutes)

Best if you want auto-deploys every time you edit the mockup.

```bash
# 1. From this folder, init a git repo
cd "C:\Users\Rapha\OneDrive\Desktop\MomentumTracker\Momentum tracker"
git init
git add .
git commit -m "FlowState mockup v1"

# 2. Create a new GitHub repo at https://github.com/new
#    Name it: flowstate-mockup  (private is fine)
#    Don't initialize with README

# 3. Push
git branch -M main
git remote add origin https://github.com/<your-username>/flowstate-mockup.git
git push -u origin main

# 4. Go to https://vercel.com/new
# 5. Import the GitHub repo, click Deploy.
# 6. Every git push to main now auto-deploys.
```

---

## What's in this deploy folder

| File | Purpose |
|---|---|
| `flowstate-live-match-mockup.html` | The actual mockup (source of truth — edit this) |
| `index.html` | Tiny redirect so `/` serves the mockup on any static host |
| `vercel.json` | Vercel config: clean URLs, security headers, root rewrite |
| `netlify.toml` | Same config for Netlify |
| `momentum-tracker-spec-v1.md` | Architecture spec (won't be visible on the deployed site) |
| `DEPLOY.md` | This file |

---

## After deploy — quick checks

- [ ] Open the live URL on your phone (the mockup is mobile-first)
- [ ] Tap WE WON / THEY WON a few times — verify momentum bar animates smoothly
- [ ] Tap +/− on the score, verify red coloring at 20+
- [ ] Use "Jump to set point" to confirm set-end transition
- [ ] Share the URL with one or two coaches for a 5-minute test

---

## What this does NOT include yet

This is a **front-end-only mockup with state living in browser memory.** It does not have:

- Real auth (Apple/Google SSO)
- Persistence (no Supabase yet — refresh wipes the match)
- Multi-user realtime sync
- Match history across sessions
- Mobile app builds (this is web only)

Those are path B from our planning conversation. When you're ready to start the real build, ping me with "start path B" and I'll scaffold the Turborepo + Supabase schema.

---

## Custom domain (optional)

Once deployed, both Netlify and Vercel let you point a custom domain (e.g. `flowstate.app`) at the site for free — DNS config takes ~10 minutes. Skip for now if you don't have a domain yet.
