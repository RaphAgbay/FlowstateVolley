// FlowState AI Match Summary Generator
// POST { summaryType, matchData } → returns AI-generated narrative summary.
// Supports four audience types: coach, player, parent, recruiting.
// API key lives only here (server-side). Never exposed to the browser.

'use strict';

const { checkLimit, clientIp, rateLimitResponse } = require('./rate-limiter');
const { withSentry, captureException } = require('./_sentry');

// Rate limit: 5 summary requests per IP per 15 minutes.
// A full match generates at most 4 summary types — this allows one full
// regeneration cycle with a spare, while blocking abuse.
const RL_MAX    = 5;
const RL_WINDOW = 15 * 60 * 1000; // 15 min in ms

const CORS = {
  'Access-Control-Allow-Origin':  '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type'
};

// ─── Stat formatters (shared across prompt builders) ─────────────────────────

function fmtResult(d) {
  const sets = d.completedSets || [];
  const w = sets.filter(s => s.winner === 'us').length;
  const l = sets.filter(s => s.winner === 'them').length;
  return `${w}-${l} (${w > l ? 'WIN' : 'LOSS'})`;
}

function fmtSets(sets) {
  if (!sets || !sets.length) return 'No completed sets';
  return sets.map(s =>
    `Set ${s.setNumber}: ${s.ourScore}-${s.theirScore} (${s.winner === 'us' ? 'W' : 'L'})`
  ).join('  |  ');
}

function hitPct(kills, errors, attempts) {
  if (!attempts) return '.000';
  return (((kills - errors) / attempts)).toFixed(3);
}

function soPct(successes, attempts) {
  if (!attempts) return '0.0%';
  return ((successes / attempts) * 100).toFixed(1) + '%';
}

function fmtTeamStats(d) {
  const us = d.teamStats?.us || {};
  const th = d.teamStats?.them || {};
  const usHit = hitPct(us.kills || 0, us.attackErrors || 0, us.attackAttempts || 0);
  const thHit = hitPct(th.kills || 0, th.attackErrors || 0, th.attackAttempts || 0);
  const usSO  = soPct(us.sideoutSuccesses || 0, us.sideoutAttempts || 0);
  const thSO  = soPct(th.sideoutSuccesses || 0, th.sideoutAttempts || 0);
  return [
    `OUR TEAM    | Kills: ${us.kills||0}  Hit%: ${usHit}  Aces: ${us.aces||0}  Blks: ${us.blocks||0}  Digs: ${us.digs||0}  SO%: ${usSO}  SvcErr: ${us.serviceErrors||0}`,
    `OPPONENT    | Kills: ${th.kills||0}  Hit%: ${thHit}  Aces: ${th.aces||0}  Blks: ${th.blocks||0}  Digs: ${th.digs||0}  SO%: ${thSO}  SvcErr: ${th.serviceErrors||0}`
  ].join('\n');
}

function fmtTopPlayers(d, max = 6) {
  const players = (d.playerStats || [])
    .filter(p => p.team === 'us')
    .sort((a, b) =>
      (b.kills + b.aces + b.blocks + b.digs) -
      (a.kills + a.aces + a.blocks + a.digs)
    )
    .slice(0, max);
  if (!players.length) return 'No player stats logged this match.';
  return players.map(p => {
    const eff = hitPct(p.kills||0, p.attackErrors||0, p.attackAttempts||0);
    return [
      `${p.name} (#${p.jerseyNumber ?? '?'} ${p.position || ''})`,
      `K=${p.kills||0} A=${p.assists||0} B=${p.blocks||0} Aces=${p.aces||0}`,
      `Digs=${p.digs||0} Eff=${eff} ±${p.plusMinus > 0 ? '+':''}${p.plusMinus||0}`
    ].join('  ');
  }).join('\n');
}

function fmtMomentum(d) {
  const m = d.momentumData || {};
  return [
    `Peak: ${m.peak ?? 'N/A'}  Valley: ${m.valley ?? 'N/A'}  Final: ${m.final ?? 50}`,
    `Largest run: ${m.largestRun || 0} pts  Momentum swings: ${m.shifts || 0}`,
    `Win probability at finish: ${m.winProbability ? (m.winProbability * 100).toFixed(0) + '%' : 'N/A'}`
  ].join('\n');
}

function fmtKeyMoments(d) {
  const km = d.keyMoments || [];
  if (!km.length) return 'No key moments flagged.';
  return km.slice(0, 5).map(m =>
    `Set ${m.set} @ ${m.us}-${m.them}: ${m.desc}`
  ).join('\n');
}

// ─── Prompt builders (one per audience) ──────────────────────────────────────

function buildCoachPrompt(d) {
  return `You are an elite volleyball analytics engine producing a POST-MATCH COACHING REPORT. Be specific, tactical, and data-driven. Reference exact numbers.

MATCH: ${d.ourTeam} vs ${d.opponentTeam}
DATE: ${d.matchDate || 'Unknown'}  |  FORMAT: Best of ${d.bestOf || 3}
RESULT: ${fmtResult(d)}
SETS: ${fmtSets(d.completedSets)}

TEAM STATS:
${fmtTeamStats(d)}

TOP PERFORMERS:
${fmtTopPlayers(d)}

MOMENTUM:
${fmtMomentum(d)}

KEY MOMENTS:
${fmtKeyMoments(d)}

TASK: Write a 200-250 word post-match coaching summary. Structure it as:
1. Opening: Match narrative and decisive turning point
2. Serving & side-out: Efficiency trends across sets
3. Offense: Hitting percentage, kill distribution, error rate
4. Defense: Blocking and digging performance
5. Tactical note: One actionable recommendation for next match

Tone: professional, analytical, direct. Sound like a college head coach's scouting report.`;
}

function buildPlayerPrompt(d) {
  return `You are generating INDIVIDUAL PLAYER PERFORMANCE SUMMARIES for a volleyball team.

MATCH: ${d.ourTeam} vs ${d.opponentTeam}  |  RESULT: ${fmtResult(d)}
SETS: ${fmtSets(d.completedSets)}

PLAYER STATS:
${fmtTopPlayers(d, 8)}

TEAM CONTEXT:
- Total rallies: ${d.totalRallies || 0}
- Side-out%: ${soPct((d.teamStats?.us?.sideoutSuccesses)||0, (d.teamStats?.us?.sideoutAttempts)||0)}

TASK: Write a 150-200 word player-focused summary that:
1. Leads with the top performer's key statistics
2. Notes 2-3 other standout individual efforts with exact numbers
3. Mentions any player who stepped up in pressure moments (late-set points)
4. Identifies a specific area of improvement for the team
5. Uses first names only

Tone: honest but encouraging. Like a quality post-match team film session debrief.`;
}

function buildParentPrompt(d) {
  const us = d.teamStats?.us || {};
  const stars = (d.playerStats || [])
    .filter(p => p.team === 'us')
    .sort((a, b) => (b.kills + b.aces) - (a.kills + a.aces))
    .slice(0, 4)
    .map(p => `${p.name.split(' ')[0]} (${p.kills||0} kills, ${p.aces||0} aces, ${p.digs||0} digs)`)
    .join(', ');

  return `You are writing a FAMILY-FRIENDLY MATCH RECAP for volleyball parents and fans.

MATCH: ${d.ourTeam} vs ${d.opponentTeam}
RESULT: ${fmtResult(d)}
SETS: ${fmtSets(d.completedSets)}

TEAM HIGHLIGHTS:
- Total kills: ${us.kills || 0}  |  Aces: ${us.aces || 0}  |  Blocks: ${us.blocks || 0}  |  Digs: ${us.digs || 0}
- Standout players: ${stars || 'Great team effort all around!'}

TASK: Write a 150-175 word match recap that:
1. Tells the story of the match in plain, exciting language — no jargon
2. Celebrates specific player moments by first name
3. Explains any volleyball term you use (e.g., "a sideout — when the receiving team wins the rally to get the serve back")
4. Ends with a genuine team-focused note or what to look forward to next

Tone: warm, enthusiastic, accessible. Like a great article in a school newspaper. Parents and grandparents will read this.`;
}

function buildRecruitingPrompt(d) {
  // Focus on the highest-impact player on our team
  const players = (d.playerStats || []).filter(p => p.team === 'us');
  const star = players.sort((a, b) =>
    (b.kills + b.aces + b.blocks) - (a.kills + a.aces + a.blocks)
  )[0] || {};

  const eff = hitPct(star.kills||0, star.attackErrors||0, star.attackAttempts||0);
  const recRating = star.receptionAttempts > 0
    ? (star.receptionRating || 0).toFixed(2)
    : 'N/A';

  return `You are generating a RECRUITING PERFORMANCE PROFILE for a college prospect.

MATCH: ${d.ourTeam} vs ${d.opponentTeam}  |  RESULT: ${fmtResult(d)}
COMPETITION: ${d.competitionLevel || 'Club/HS'}  |  FORMAT: Best of ${d.bestOf || 3}

FEATURED PLAYER:
Name: ${star.name || 'Player'}
Position: ${star.position || 'N/A'}  |  Class: ${star.gradYear || 'N/A'}  |  Jersey: #${star.jerseyNumber || '?'}

PERFORMANCE:
- Kills: ${star.kills||0}  |  Errors: ${star.attackErrors||0}  |  Attempts: ${star.attackAttempts||0}  |  Efficiency: ${eff}
- Aces: ${star.aces||0}  |  Service Errors: ${star.serviceErrors||0}  |  Serve Eff: ${star.serveAttempts > 0 ? (((star.aces - star.serviceErrors) / star.serveAttempts) * 100).toFixed(1) + '%' : 'N/A'}
- Blocks: ${star.blocks||0}  |  Digs: ${star.digs||0}  |  Assists: ${star.assists||0}
- Reception Rating: ${recRating} / 3.0
- Plus/Minus: ${star.plusMinus > 0 ? '+':''}${star.plusMinus || 0}  |  Points Scored: ${(star.kills||0) + (star.aces||0) + (star.blocks||0)}

TEAM RESULT: ${fmtResult(d)} — ${fmtSets(d.completedSets)}

TASK: Write a 175-225 word recruiting performance summary that:
1. Leads with the single most impressive metric
2. Quantifies impact across serving, offense, and defense
3. Highlights clutch performance if supported by data
4. Notes position-specific strengths (e.g., for OH: swing variety; for S: distribution)
5. Closes with a one-sentence overall assessment recruiters can quote

Tone: neutral, professional, factual. No superlatives without data. Reads like a verified scouting report.`;
}

// ─── Prompt dispatcher ────────────────────────────────────────────────────────

const PROMPT_BUILDERS = {
  coach:      buildCoachPrompt,
  player:     buildPlayerPrompt,
  parent:     buildParentPrompt,
  recruiting: buildRecruitingPrompt
};

// ─── Minimal response validation ─────────────────────────────────────────────

function validateSummary(text, type) {
  if (!text || typeof text !== 'string') return 'Empty response from AI';
  if (text.length < 80) return 'Summary too short — insufficient content';
  // Reject obvious refusals
  const lower = text.toLowerCase();
  if (lower.startsWith("i'm sorry") || lower.startsWith("i cannot") || lower.startsWith("i apologize")) {
    return 'AI refused to generate summary';
  }
  return null; // valid
}

// ─── Lambda handler ───────────────────────────────────────────────────────────

exports.handler = withSentry(async (event) => {
  if (event.httpMethod === 'OPTIONS') {
    return { statusCode: 200, headers: CORS, body: '' };
  }
  if (event.httpMethod !== 'POST') {
    return { statusCode: 405, headers: CORS, body: 'Method Not Allowed' };
  }

  // Rate limiting — 5 requests per IP per 15 min, checked before any API calls
  const rl = checkLimit(clientIp(event), RL_MAX, RL_WINDOW);
  if (!rl.allowed) return rateLimitResponse(rl.retryAfterSec, CORS);

  const apiKey = process.env.ANTHROPIC_API_KEY;
  if (!apiKey) {
    return {
      statusCode: 500,
      headers: { 'Content-Type': 'application/json', ...CORS },
      body: JSON.stringify({ error: 'ANTHROPIC_API_KEY not set in environment variables' })
    };
  }

  // Parse body
  let body;
  try {
    body = JSON.parse(event.body || '{}');
  } catch {
    return {
      statusCode: 400,
      headers: { 'Content-Type': 'application/json', ...CORS },
      body: JSON.stringify({ error: 'Invalid JSON body' })
    };
  }

  const { summaryType, matchData } = body;

  // Validate inputs
  const VALID_TYPES = ['coach', 'player', 'parent', 'recruiting'];
  if (!summaryType || !VALID_TYPES.includes(summaryType)) {
    return {
      statusCode: 400,
      headers: { 'Content-Type': 'application/json', ...CORS },
      body: JSON.stringify({ error: `summaryType must be one of: ${VALID_TYPES.join(', ')}` })
    };
  }
  if (!matchData || typeof matchData !== 'object' || !matchData.ourTeam) {
    return {
      statusCode: 400,
      headers: { 'Content-Type': 'application/json', ...CORS },
      body: JSON.stringify({ error: 'matchData object with ourTeam is required' })
    };
  }

  const systemPrompt = PROMPT_BUILDERS[summaryType](matchData);

  // Retry loop (max 2 attempts — retries server errors only)
  let lastError = 'Unknown error';
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const res = await fetch('https://api.anthropic.com/v1/messages', {
        method: 'POST',
        headers: {
          'Content-Type':     'application/json',
          'x-api-key':        apiKey,
          'anthropic-version': '2023-06-01'
        },
        body: JSON.stringify({
          model:      'claude-sonnet-4-6',
          max_tokens: 700,
          system:     systemPrompt,
          messages: [{ role: 'user', content: `Generate the ${summaryType} summary now. Output ONLY the summary text — no preamble, no labels, no markdown headers.` }]
        })
      });

      const data = await res.json();

      if (!res.ok) {
        lastError = data.error?.message || `Anthropic API HTTP ${res.status}`;
        // 4xx = client error → no retry
        if (res.status < 500) break;
        continue;
      }

      const text = data.content?.[0]?.text || '';
      const validationError = validateSummary(text, summaryType);
      if (validationError) {
        lastError = validationError;
        continue; // retry
      }

      return {
        statusCode: 200,
        headers: { 'Content-Type': 'application/json', ...CORS },
        body: JSON.stringify({
          summary:       text,
          summaryType,
          model:         'claude-sonnet-4-6',
          promptVersion: 'v1',
          tokensUsed:    (data.usage?.input_tokens || 0) + (data.usage?.output_tokens || 0),
          generatedAt:   new Date().toISOString()
        })
      };

    } catch (err) {
      lastError = err.message || 'Network error';
      captureException(err, { fn: 'ai-summary', summaryType, attempt });
    }
  }

  return {
    statusCode: 502,
    headers: { 'Content-Type': 'application/json', ...CORS },
    body: JSON.stringify({ error: `Failed to generate ${summaryType} summary: ${lastError}` })
  };
});
