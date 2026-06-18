# FlowState — Volleyball Momentum Tracker · Spec v1

**Locked answers:** iOS + Android + Web · online · multi-user · season-persistent rotation stats · "Momentum Probability" (not Win Probability) until calibrated · App name: **FlowState** · Auth: Apple + Google SSO · Free tier: unlimited · Mobile UI lib: NativeWind.

---

## 1. Stack Decision

| Layer | Choice | Why |
|---|---|---|
| Mobile | React Native (Expo) | Single TS codebase for iOS + Android, fast OTA updates, mature charting/animation libs. |
| Web | Next.js 14 (App Router) | Same TS, same component logic via `react-native-web`. |
| Shared core | `@momentum/engine` (pure TS package) | Engine, types, validators — zero platform code. Identical math everywhere. |
| Backend | Supabase (Postgres + Realtime + Auth + RLS) | Realtime broadcast for multi-user, magic-link auth, row-level security per team. No server to maintain for MVP. |
| Realtime | Supabase channels per match | Sub-100ms rally → spectator latency. |
| Hosting | Vercel (web) + EAS (mobile) | Push-button deploys. |

Monorepo layout (Turborepo): `apps/mobile`, `apps/web`, `packages/engine`, `packages/ui`, `packages/db-types`.

---

## 2. Momentum Engine — Final Formula

### 2.1 Per-rally raw delta (signed, ~±10 range)

```
raw_delta =
    0.40 * rally_result        // ±10
  + 0.20 * run_weight          // 0, +5, +10, +20  (signed by who's running)
  + 0.15 * efficiency_delta    // clamped to ±10
  + 0.15 * rotation_advantage  // ±5, or 0 if cold-start (n < 20 rallies)
  + 0.10 * pressure_weight     // ±5, or 0 outside 23-23+
```

### 2.2 Score update (0–100, starts at 50)

```
M_new = clamp(0, 100, M_old + raw_delta − 0.05 * (M_old − 50))
```

The mean-reversion term `−0.05 * (M_old − 50)` pulls momentum back toward neutral when nothing's happening. Without it, the score saturates at 0 or 100 and stops being useful.

### 2.3 Direction label

- `raw_delta > +1` → **gaining**
- `raw_delta < −1` → **losing**
- otherwise → **stable**

### 2.4 Component definitions

**Rally Result** — `+10` if our team won the rally, `−10` if lost. Always signed from our team's POV.

**Run Weight** — based on the *active* run after this rally:
- 2 in a row → `±5`
- 3 in a row → `±10`
- 5 in a row → `±20`
- Run breaks → contribution is 0 (not negative; the rally_result already covered the loss).

**Efficiency Delta** — sum of three sub-signals, clamped to `[−10, +10]`:
- Attack %: `(current_set_attack% − season_attack%) * 0.1` per percentage point
- Serve: `+3` ace, `−3` service error, else `0`
- Pass: `+2` for a 3-pass, `−2` for a 1-pass, else `0`

**Rotation Advantage** — look up `(team_id, rotation_number)` in `rotation_stats`:
- If `total_rallies < 20` → `0` (cold start)
- If `win_rate > 0.55` → `+5`
- If `win_rate < 0.45` → `−5`
- else → `0`

**Pressure Weight** — only active when `max(our_score, their_score) >= 23`:
- Won the rally → `+5`
- Lost the rally → `−5`
- Outside that window → `0`

### 2.5 Momentum Probability (replaces "Next-Rally Win Probability")

```
P(next_rally_won) = sigmoid((M_current − 50) / 12)
```

Plain logistic mapping. Calibration deferred to V2 once we have ≥500 logged rallies to fit against actual outcomes. Until then, label it **"Momentum Probability"** in UI.

---

## 3. Data Model (Postgres)

```
users              (id, email, name, created_at)
teams              (id, name, owner_user_id, created_at)
team_members       (team_id, user_id, role: 'head_coach'|'assistant'|'spectator')
seasons            (id, team_id, name, start_date, end_date)
matches            (id, team_id, season_id, opponent, date, home_away, status)
sets               (id, match_id, set_number, our_score, their_score, status, started_at, ended_at)
rallies            (id, set_id, rally_number, winner: 'us'|'them',
                    our_score_after, their_score_after,
                    our_rotation: 1-6, opp_rotation: 1-6,
                    tags: text[],                       -- ['kill','ace','block','error','long_rally','free_ball']
                    momentum_before, momentum_after, momentum_delta,
                    momentum_reason text,                -- engine-generated, plain English
                    created_by, created_at)
rotation_stats     (team_id, season_id, rotation_number, rallies_won, rallies_lost)
                    -- updated atomically on every rally insert via trigger
advanced_stats     (rally_id PK, serve_result, pass_rating 0-3,
                    attack_outcome, block_touch, dig_quality)  -- 1:1 with rallies, optional
```

Row-level security: all `team_*` rows are visible only to `team_members` of that team. Spectators get `SELECT` only. Head coach + assistants get `INSERT` on rallies.

Realtime: subscribe to `rallies` filtered by `set_id`. Every insert pushes to all match viewers.

---

## 4. Screen-by-Screen (mobile-first; web mirrors)

| # | Screen | Purpose | MVP? |
|---|---|---|---|
| 1 | Sign-in | Magic link via Supabase | ✅ |
| 2 | Team Hub | Recent matches, season strip, "Start Match" CTA | ✅ |
| 3 | Match Setup | Opponent name, home/away, starting rotation, invite link | ✅ |
| 4 | **Live Match** | Momentum bar, rally input, run badge, rotation dial, score | ✅ |
| 5 | Advanced Stat Sheet | Swipe-up panel: serve/pass/attack/dig/block tagging | ❌ V2 |
| 6 | Match Replay | Momentum graph, scrub timeline, tap rally for detail | ✅ (read-only) |
| 7 | Season Analytics | Rotation heat map, run distribution, opponent compare | ❌ V2 |
| 8 | Spectator View | Read-only Live Match via shared link | ✅ |

### 4.1 Live Match — component layout (top → bottom)

1. **Score strip** — `US 14 — 11 OPP`, set indicator (e.g. "Set 2"), large numerals.
2. **Momentum Bar** — full-width horizontal. Fill from center; our team fills right, opponent left. `#1DB954` fill, `#A6FF4D` glow on swings >5 points.
3. **Run Indicator** — floating pill, top-right, only renders when run ≥2. Pulses on `#A6FF4D`.
4. **Rotation Strip** — 6-dot horizontal row, active rotation glows green. (Replacing the dial — faster scan, half the screen real estate.)
5. **Rally Reason** — single-line plain-English text: e.g. *"Momentum surge — 3-point run + ace"*.
6. **Primary Input** — two side-by-side full-width buttons:
   - **WE WON** (`#1DB954`, white text, 88pt height)
   - **THEY WON** (`#0F7A3E`, white text, 88pt height)
7. **Tag rail** — horizontal-scroll chips below the buttons: `Kill · Ace · Block · Error · Long Rally · Free Ball`. Tap modifies the *previous* rally (not the next one — never blocks the primary tap).

Thumb-zone rule: every primary action lives in the bottom 40% of the screen.

### 4.2 Designer's pushback (already incorporated)

- **Won/Lost labels are kept** because of explicit user expectation, but the colors carry the redundancy: vivid green = win, deep green = loss. Color + text together survive a stress mis-read.
- **Rotation dial → rotation strip.** A circle is decorative; a strip is legible at 2 feet in gym light.
- **Tags modify previous rally.** Coaches won't pre-tag mid-rally; they'll tap the result and characterize after.

---

## 5. MVP Cut Line (4–6 week build)

**In:**
- Auth, teams, matches, sets, rallies (CRUD)
- Live Match screen (full layout above)
- Momentum engine v1 with cold-start rotation handling
- Realtime multi-user (head coach writes, assistants write, spectators read)
- Match Replay (graph + rally list)
- Season-persistent rotation stats
- All three platforms

**Out (deferred):**
- Advanced stat sheet
- Season analytics
- Player-level momentum
- "Break the run" suggestions
- Energy pulse visualization
- AI video ingestion

---

## 6. Roadmap

### V2 (post-MVP, ~6 weeks)
- Advanced Stat Sheet (serve/pass/attack/dig/block) feeding richer Efficiency Delta
- Season Analytics screen (rotation heat map, opponent compare, run histogram)
- "Break the Run" suggestion engine — heuristic: when opp run ≥3 and our momentum drop ≥15 in last 4 rallies, surface "Consider timeout"
- Player-specific impact (requires player tagging on each rally)
- Calibrate Momentum Probability against real outcomes; relabel back to "Win Probability" if AUC > 0.65
- Energy pulse visualization (background gradient intensity tied to momentum velocity)

### V3 (long-horizon, requires capital)
- AI Video Input — fine-tuned vision model for rally boundary + outcome detection. Build vs. license decision (Hudl/Volleymetrics) needed before commit.
- AI post-match narrative report (LLM over rally log)
- Predictive opponent rotation matchup based on scouted data
- Mid-match LLM coaching cues (timeout/sub recommendations)

---

## 7. Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Coach mis-taps under stress | Side-coded color + 88pt buttons + haptic confirm + 2-second undo toast on every rally |
| Realtime hiccup in spotty gym wifi | Optimistic local writes with offline queue; reconcile on reconnect |
| Rotation cold-start gives nonsense advantage scores | Hard rule: contribution = 0 until n ≥ 20 rallies for that rotation |
| "Momentum Probability" mistaken for prediction | UI label is explicit; tooltip explains it's a momentum reflection, not an ML prediction |
| Spectator link leaks | Tokens are one-per-match, revocable from Match Setup |

---

## 8. Open Decisions — RESOLVED

1. ✅ App name: **FlowState**
2. ✅ Auth: **Apple + Google SSO** (Supabase OAuth providers)
3. ✅ Free tier: **unlimited**
4. ✅ Mobile UI lib: **NativeWind** (Tailwind for React Native)
