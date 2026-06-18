-- ═══════════════════════════════════════════════════════════════════════════════
-- FlowState Schema v11 — Stat Engine, Player Tracking, AI Summaries
-- Run in Supabase SQL editor AFTER applying v1 through v10.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ─── Players ─────────────────────────────────────────────────────────────────
-- Player profiles. One player can appear across many matches and seasons.
CREATE TABLE IF NOT EXISTS players (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id UUID REFERENCES auth.users NOT NULL,
  name          TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 60),
  jersey_number INTEGER CHECK (jersey_number BETWEEN 0 AND 99),
  position      TEXT CHECK (position IN ('OH','MB','S','L','OPP','DS','UTIL')),
  height_cm     INTEGER CHECK (height_cm BETWEEN 100 AND 250),
  grad_year     INTEGER CHECK (grad_year BETWEEN 2020 AND 2040),
  notes         TEXT,
  created_at    TIMESTAMPTZ DEFAULT NOW(),
  updated_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_players_owner ON players(owner_user_id, created_at DESC);

-- ─── Match Roster ─────────────────────────────────────────────────────────────
-- Links players to a specific match with their team assignment and starting rotation.
CREATE TABLE IF NOT EXISTS match_players (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id          UUID REFERENCES matches(id) ON DELETE CASCADE NOT NULL,
  player_id         UUID REFERENCES players(id) ON DELETE CASCADE NOT NULL,
  owner_user_id     UUID REFERENCES auth.users NOT NULL,
  team              TEXT NOT NULL CHECK (team IN ('us','them')),
  jersey_number     INTEGER CHECK (jersey_number BETWEEN 0 AND 99),
  position          TEXT CHECK (position IN ('OH','MB','S','L','OPP','DS','UTIL')),
  starting_rotation INTEGER CHECK (starting_rotation BETWEEN 1 AND 6),
  is_active         BOOLEAN DEFAULT TRUE,
  created_at        TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(match_id, player_id)
);

CREATE INDEX IF NOT EXISTS idx_match_players_match ON match_players(match_id, team);

-- ─── Rally Events ─────────────────────────────────────────────────────────────
-- Granular event log within each rally. Supports full stat attribution to players.
-- One rally can have many events (serve → receive → set → attack).
CREATE TABLE IF NOT EXISTS rally_events (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id       UUID REFERENCES matches(id) ON DELETE CASCADE NOT NULL,
  rally_id       UUID REFERENCES rallies(id) ON DELETE CASCADE NOT NULL,
  owner_user_id  UUID REFERENCES auth.users NOT NULL,
  set_number     INTEGER NOT NULL,
  rally_number   INTEGER NOT NULL,
  event_type     TEXT NOT NULL CHECK (event_type IN (
                   'serve', 'ace', 'service_error',
                   'receive', 'reception_error',
                   'set', 'set_error',
                   'attack', 'kill', 'attack_error',
                   'block', 'block_error',
                   'dig', 'dig_error',
                   'timeout', 'substitution',
                   'rotation_error', 'challenge'
                 )),
  event_team     TEXT NOT NULL CHECK (event_team IN ('us','them')),
  player_id      UUID REFERENCES players(id),
  outcome        TEXT CHECK (outcome IN ('success','error','in_play','neutral')),
  sequence_pos   INTEGER DEFAULT 0,   -- order of events within the rally
  metadata       JSONB DEFAULT '{}',  -- flexible: {touch_quality, target_zone, speed_kmh}
  created_at     TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_rally_events_match   ON rally_events(match_id, set_number, rally_number);
CREATE INDEX IF NOT EXISTS idx_rally_events_player  ON rally_events(player_id, match_id);
CREATE INDEX IF NOT EXISTS idx_rally_events_rally   ON rally_events(rally_id);

-- ─── Player Match Stats ───────────────────────────────────────────────────────
-- Per-player aggregated stats for a single match. Upserted after every tagged rally.
-- Computed server-side by the JS engine; stored here for fast query and AI context.
CREATE TABLE IF NOT EXISTS player_match_stats (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id             UUID REFERENCES matches(id) ON DELETE CASCADE NOT NULL,
  player_id            UUID REFERENCES players(id) ON DELETE CASCADE NOT NULL,
  owner_user_id        UUID REFERENCES auth.users NOT NULL,
  team                 TEXT NOT NULL CHECK (team IN ('us','them')),
  -- Serving
  serve_attempts       INTEGER DEFAULT 0,
  aces                 INTEGER DEFAULT 0,
  service_errors       INTEGER DEFAULT 0,
  -- Receiving (0-3 quality scale)
  reception_attempts   INTEGER DEFAULT 0,
  reception_errors     INTEGER DEFAULT 0,
  reception_zeros      INTEGER DEFAULT 0,   -- shanked / out of system
  reception_ones       INTEGER DEFAULT 0,   -- kept in play
  reception_twos       INTEGER DEFAULT 0,   -- good
  reception_threes     INTEGER DEFAULT 0,   -- perfect
  -- Setting
  assists              INTEGER DEFAULT 0,
  set_errors           INTEGER DEFAULT 0,
  -- Attacking
  attack_attempts      INTEGER DEFAULT 0,
  kills                INTEGER DEFAULT 0,
  attack_errors        INTEGER DEFAULT 0,
  -- Blocking
  blocks               INTEGER DEFAULT 0,
  block_errors         INTEGER DEFAULT 0,
  block_assists        INTEGER DEFAULT 0,
  -- Digging
  digs                 INTEGER DEFAULT 0,
  dig_errors           INTEGER DEFAULT 0,
  -- Impact
  points_scored        INTEGER DEFAULT 0,   -- aces + kills + blocks
  plus_minus           INTEGER DEFAULT 0,   -- +1 when on court for our point, -1 for theirs
  updated_at           TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(match_id, player_id)
);

CREATE INDEX IF NOT EXISTS idx_player_stats_match ON player_match_stats(match_id, team);
CREATE INDEX IF NOT EXISTS idx_player_stats_player ON player_match_stats(player_id);

-- ─── Team Match Stats ─────────────────────────────────────────────────────────
-- Aggregated team stats per match. Updated after every tagged rally.
CREATE TABLE IF NOT EXISTS team_match_stats (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id             UUID REFERENCES matches(id) ON DELETE CASCADE NOT NULL,
  owner_user_id        UUID REFERENCES auth.users NOT NULL,
  team                 TEXT NOT NULL CHECK (team IN ('us','them')),
  -- Serving
  serve_attempts       INTEGER DEFAULT 0,
  aces                 INTEGER DEFAULT 0,
  service_errors       INTEGER DEFAULT 0,
  -- Attacking
  attack_attempts      INTEGER DEFAULT 0,
  kills                INTEGER DEFAULT 0,
  attack_errors        INTEGER DEFAULT 0,
  -- Blocking
  blocks               INTEGER DEFAULT 0,
  block_errors         INTEGER DEFAULT 0,
  -- Digging
  digs                 INTEGER DEFAULT 0,
  -- Setting
  assists              INTEGER DEFAULT 0,
  -- Side-out (receiving team winning the rally while opponent serves)
  sideout_attempts     INTEGER DEFAULT 0,
  sideout_successes    INTEGER DEFAULT 0,
  -- Serving runs
  max_serving_run      INTEGER DEFAULT 0,
  total_points         INTEGER DEFAULT 0,
  updated_at           TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE(match_id, team)
);

CREATE INDEX IF NOT EXISTS idx_team_stats_match ON team_match_stats(match_id);

-- ─── Momentum Snapshots ───────────────────────────────────────────────────────
-- Point-in-time momentum state. Used for AI analysis, historical charting,
-- and win probability calibration. Written after momentum swings > 5 pts.
CREATE TABLE IF NOT EXISTS momentum_snapshots (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id        UUID REFERENCES matches(id) ON DELETE CASCADE NOT NULL,
  owner_user_id   UUID REFERENCES auth.users NOT NULL,
  rally_id        UUID REFERENCES rallies(id),
  set_number      INTEGER NOT NULL,
  rally_number    INTEGER NOT NULL,
  momentum_score  NUMERIC(5,2) NOT NULL,
  win_probability NUMERIC(5,4),
  our_score       INTEGER,
  their_score     INTEGER,
  trigger_event   TEXT,
  snapshot_data   JSONB DEFAULT '{}',
  created_at      TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_snapshots_match ON momentum_snapshots(match_id, set_number, rally_number);

-- ─── AI Match Summaries ───────────────────────────────────────────────────────
-- Cached AI-generated summaries. One row per (match, summary_type).
-- On re-generation: UPDATE (upsert), not INSERT — cache_key detects stale content.
CREATE TABLE IF NOT EXISTS match_summaries (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id          UUID REFERENCES matches(id) ON DELETE CASCADE NOT NULL,
  owner_user_id     UUID REFERENCES auth.users NOT NULL,
  summary_type      TEXT NOT NULL CHECK (summary_type IN ('coach','player','parent','recruiting')),
  summary_text      TEXT NOT NULL,
  key_moments       JSONB DEFAULT '[]',
  player_highlights JSONB DEFAULT '[]',
  tactical_insights JSONB DEFAULT '[]',
  stat_snapshot     JSONB DEFAULT '{}',
  model_used        TEXT DEFAULT 'claude-sonnet-4-6',
  prompt_version    TEXT DEFAULT 'v1',
  tokens_used       INTEGER,
  is_cached         BOOLEAN DEFAULT TRUE,
  cache_key         TEXT,                          -- hash of stat snapshot; stale if mismatch
  generated_at      TIMESTAMPTZ DEFAULT NOW(),
  expires_at        TIMESTAMPTZ,
  UNIQUE(match_id, summary_type)
);

CREATE INDEX IF NOT EXISTS idx_summaries_match ON match_summaries(match_id, summary_type);

-- ═══════════════════════════════════════════════════════════════════════════════
-- Row-Level Security
-- All tables: users can only see and modify their own data.
-- ═══════════════════════════════════════════════════════════════════════════════

ALTER TABLE players             ENABLE ROW LEVEL SECURITY;
ALTER TABLE match_players       ENABLE ROW LEVEL SECURITY;
ALTER TABLE rally_events        ENABLE ROW LEVEL SECURITY;
ALTER TABLE player_match_stats  ENABLE ROW LEVEL SECURITY;
ALTER TABLE team_match_stats    ENABLE ROW LEVEL SECURITY;
ALTER TABLE momentum_snapshots  ENABLE ROW LEVEL SECURITY;
ALTER TABLE match_summaries     ENABLE ROW LEVEL SECURITY;

-- Players
CREATE POLICY "players_owner_all"
  ON players FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- Match roster
CREATE POLICY "match_players_owner_all"
  ON match_players FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- Rally events
CREATE POLICY "rally_events_owner_all"
  ON rally_events FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- Player stats
CREATE POLICY "player_stats_owner_all"
  ON player_match_stats FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- Team stats
CREATE POLICY "team_stats_owner_all"
  ON team_match_stats FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- Momentum snapshots
CREATE POLICY "snapshots_owner_all"
  ON momentum_snapshots FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- AI summaries
CREATE POLICY "summaries_owner_all"
  ON match_summaries FOR ALL
  USING (owner_user_id = auth.uid())
  WITH CHECK (owner_user_id = auth.uid());

-- ═══════════════════════════════════════════════════════════════════════════════
-- Realtime — broadcast new stat rows to live coaching sessions
-- ═══════════════════════════════════════════════════════════════════════════════

ALTER PUBLICATION supabase_realtime ADD TABLE player_match_stats;
ALTER PUBLICATION supabase_realtime ADD TABLE team_match_stats;
ALTER PUBLICATION supabase_realtime ADD TABLE match_summaries;

-- ═══════════════════════════════════════════════════════════════════════════════
-- Helper Views — pre-computed hitting percentage and reception rating
-- ═══════════════════════════════════════════════════════════════════════════════

CREATE OR REPLACE VIEW player_stats_computed AS
SELECT
  pms.*,
  p.name,
  p.position,
  p.jersey_number AS player_jersey,
  p.grad_year,
  -- Hitting percentage: (K - E) / TA  (NCAA standard)
  CASE WHEN pms.attack_attempts > 0
    THEN ROUND(((pms.kills - pms.attack_errors)::NUMERIC / pms.attack_attempts), 3)
    ELSE 0
  END AS hitting_percentage,
  -- Reception rating: weighted avg (0*r0 + 1*r1 + 2*r2 + 3*r3) / total
  CASE WHEN pms.reception_attempts > 0
    THEN ROUND(
      (pms.reception_ones + 2*pms.reception_twos + 3*pms.reception_threes)::NUMERIC
      / pms.reception_attempts, 2
    )
    ELSE 0
  END AS reception_rating,
  -- Serve efficiency: (aces - errors) / attempts
  CASE WHEN pms.serve_attempts > 0
    THEN ROUND(((pms.aces - pms.service_errors)::NUMERIC / pms.serve_attempts), 3)
    ELSE 0
  END AS serve_efficiency,
  -- Points contributed
  (pms.aces + pms.kills + pms.blocks) AS total_points_scored
FROM player_match_stats pms
JOIN players p ON p.id = pms.player_id;

CREATE OR REPLACE VIEW team_stats_computed AS
SELECT
  tms.*,
  m.our_team,
  m.opponent_team,
  m.match_date,
  -- Side-out percentage
  CASE WHEN tms.sideout_attempts > 0
    THEN ROUND((tms.sideout_successes::NUMERIC / tms.sideout_attempts) * 100, 1)
    ELSE 0
  END AS sideout_percentage,
  -- Hitting percentage
  CASE WHEN tms.attack_attempts > 0
    THEN ROUND(((tms.kills - tms.attack_errors)::NUMERIC / tms.attack_attempts), 3)
    ELSE 0
  END AS hitting_percentage
FROM team_match_stats tms
JOIN matches m ON m.id = tms.match_id;
