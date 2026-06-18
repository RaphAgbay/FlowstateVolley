# FlowState — Business Analysis Package

| Field | Value |
|---|---|
| Project | FlowState — Volleyball Momentum Tracker |
| Document Type | Business Analysis Package (Documentation, Workflows, BPMN, Use Cases) |
| Version | 1.0 |
| Date | 2026-05-09 |
| Status | Beta — Production Pilot |
| Prepared By | Senior Business Analyst |

---

## Table of Contents

1. **Product Documentation**
2. **Process Workflows**
3. **BPMN Diagrams**
4. **Use Case Scenarios**
5. **Glossary**
6. **Revision History**

---

# 1. Product Documentation

## 1.1 Product Overview

FlowState is a real-time volleyball momentum tracking web application designed for coaching staff. It captures rally-level match data, computes a proprietary momentum score using a five-factor weighted formula, and surfaces actionable insights both during live matches and across the season.

### Business Goals

- Provide quantitative visibility into momentum shifts during live volleyball matches
- Enable multi-coach collaboration on the same match across separate devices
- Build a season-long analytical record of rotation performance, run patterns, and pressure-point outcomes
- Reduce reliance on memory and gut-feel coaching decisions through data

### Target Users

| Persona | Goals | Frequency of Use |
|---|---|---|
| Head Coach | Track momentum live, review match patterns, manage staff access | Per-match (game day) |
| Assistant Coach | Log rallies, view live momentum from sideline tablet | Per-match (game day) |
| Statistician | Capture detailed rally tags for post-match analysis | Per-match (game day) |
| Team Manager | Audit completed match results across the season | Weekly |

### Value Proposition

> *"FlowState turns 90 minutes of intuition into 90 minutes of data — without slowing down the bench."*

---

## 1.2 System Architecture

FlowState is a single-page web application backed by a managed Backend-as-a-Service. The architecture is intentionally lean: no custom server, no proprietary infrastructure, and no DevOps overhead.

### Architectural Pattern

**Client-side rendering with cloud persistence and row-level authorization.**

### Component Diagram

```
┌─────────────────────────────────────────────────────────────────┐
│                     Browser (any device)                        │
│   HTML / CSS / Vanilla JavaScript SPA                           │
│   Loaded from Netlify CDN                                       │
└────────────────┬────────────────────────────────────────────────┘
                 │
                 │  HTTPS
                 │
                 ▼
┌─────────────────────────────────────────────────────────────────┐
│                     Supabase Platform                           │
│  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐ │
│  │  Auth (OAuth)   │  │  PostgREST API  │  │   Realtime      │ │
│  │  Google SSO     │  │  + RLS Policies │  │   (websockets)  │ │
│  └─────────────────┘  └────────┬────────┘  └─────────────────┘ │
│                                │                                │
│                                ▼                                │
│              ┌─────────────────────────────────┐                │
│              │   PostgreSQL 15 Database        │                │
│              │   - profiles                    │                │
│              │   - matches                     │                │
│              │   - rallies                     │                │
│              │   - rotation_stats              │                │
│              │   - match_collaborators         │                │
│              │   - match_invitations           │                │
│              └─────────────────────────────────┘                │
└─────────────────────────────────────────────────────────────────┘
                 ▲
                 │
                 │  OAuth flow
                 │
┌────────────────┴────────────────────────────────────────────────┐
│              Google Cloud Identity Services                     │
└─────────────────────────────────────────────────────────────────┘
```

### Deployment Topology

| Tier | Service | Purpose |
|---|---|---|
| Hosting | Netlify (free tier) | Static SPA delivery via global CDN |
| Backend | Supabase (free tier) | API gateway, auth, realtime, database |
| Database | PostgreSQL 15 (managed) | Persistent storage with RLS |
| Identity | Google OAuth 2.0 | User authentication |
| Domain | flowstatevolley.com | Production access URL |

### Operational Characteristics

| Concern | Approach |
|---|---|
| Scalability | Horizontal at CDN; Supabase handles DB scaling |
| Availability | Multi-region CDN; Supabase 99.9% SLA |
| Latency | Sub-100ms API; <50ms page paint |
| Disaster Recovery | Supabase point-in-time recovery (7 days on free tier) |
| Cost (current scale) | $0/month |

---

## 1.3 Technology Stack

| Layer | Technology | Rationale |
|---|---|---|
| Hosting | Netlify | Zero-config static site CDN, free SSL, custom-domain support |
| Frontend | Vanilla JavaScript ES2020+ | No framework overhead; single HTML deliverable |
| Styling | CSS3 with custom properties | Native theming; no preprocessor required |
| Auth | Supabase Auth + Google OAuth 2.0 | Industry-standard SSO; no password handling required |
| Backend | Supabase JS SDK | Direct browser-to-Postgres via PostgREST |
| Database | PostgreSQL 15 with Row-Level Security | Enterprise-grade with declarative authorization |
| Realtime | Supabase Realtime (planned v2.1) | WebSocket-based change feeds |

---

## 1.4 Data Model

### Entity-Relationship Overview

```
┌──────────────┐       ┌──────────────┐       ┌──────────────┐
│   profiles   │       │   matches    │◄──────│   rallies    │
│              │       │              │ 1:N   │              │
│  user_id PK  │  1:N  │  id PK       │       │  id PK       │
│  display_nm  │◄──────│  owner_user  │       │  match_id FK │
│  team_name   │       │  our_team    │       │  set_number  │
│  created_at  │       │  opp_team    │       │  rally_num   │
└──────────────┘       │  best_of     │       │  winner      │
                       │  status      │       │  rotation    │
                       │  sets_won    │       │  tags[]      │
                       │  current_*   │       │  momentum_*  │
                       │  completed_  │       │  reason      │
                       │  finished_at │       │  components  │
                       └──────┬───────┘       └──────────────┘
                              │
                              │ 1:N
                              ▼
                ┌─────────────────────────┐
                │  match_collaborators    │
                │                         │
                │  match_id  PK,FK        │
                │  user_id   PK,FK        │
                │  role      ('owner'|    │
                │            'editor')    │
                │  added_at               │
                └─────────────────────────┘

                ┌─────────────────────────┐
                │  match_invitations      │
                │                         │
                │  id        PK           │
                │  match_id  FK           │
                │  email                  │
                │  role                   │
                │  invited_by FK          │
                │  created_at             │
                └─────────────────────────┘

                ┌─────────────────────────┐
                │  rotation_stats         │
                │                         │
                │  user_id   PK,FK        │
                │  season    PK           │
                │  rotation  PK (1-6)     │
                │  wins                   │
                │  losses                 │
                └─────────────────────────┘
```

### Key Cardinalities

- A user **owns** zero-to-many matches
- A user can be a **collaborator** on zero-to-many matches
- A match has one owner and zero-to-many editors
- A match has zero-to-many rallies
- A user has exactly six rotation_stats rows per season (one per rotation 1-6, lazily created)

### Data Volume Estimates (per active team)

| Entity | Approx. rows / season | Approx. rows / 5 seasons |
|---|---|---|
| matches | 30 | 150 |
| rallies (avg 90 / match × 30 matches) | 2,700 | 13,500 |
| rotation_stats | 6 / season × 1 user | 30 |
| match_collaborators | 30 (1 per match) | 150 |

Well within free-tier Postgres limits (500MB → ~5M rows).

---

## 1.5 Authentication & Security Model

### Identity Layer

- **Provider:** Google OAuth 2.0 (configured via Supabase)
- **Flow:** PKCE (Authorization Code with Proof Key for Code Exchange)
- **Token Storage:** localStorage (managed by Supabase JS SDK)
- **Session Lifetime:** 1 hour access token, 30 days refresh token (auto-renewed)

### Authorization Layer

All authorization enforced **server-side** via PostgreSQL Row-Level Security (RLS) policies. Policies are declarative SQL conditions evaluated on every query. No business logic relies on client-side trust.

### Policy Summary

| Resource | Read | Write | Delete |
|---|---|---|---|
| profiles | Self only | Self only | N/A |
| matches | Self + collaborators | Self (new) + editors (update) | Owner only |
| rallies | Match members | Match editors | N/A |
| rotation_stats | Self only | Self only | N/A |
| match_collaborators | Self only (rows where you're listed) | Owner of match only | Self or owner |
| match_invitations | Invitee or owner | Owner only | Invitee or owner |

### Threat Model

| Threat | Mitigation |
|---|---|
| Session hijack | HTTPS-only; tokens scoped per device |
| Privilege escalation | RLS rejects unauthorized writes server-side |
| Cross-tenant data leak | RLS forces owner_user_id check on every read |
| OAuth token replay | Supabase rotates tokens on refresh; revocation propagates |
| SQL injection | Supabase JS SDK uses parameterized queries; no raw SQL on client |
| Account takeover | Google enforces 2FA; FlowState inherits |

---

## 1.6 Core Features

### 1.6.1 Live Match Logging

Two-button rally entry (WE WON / THEY WON), optional tag enrichment, manual score adjustment, automatic set-end detection (25 with 2-point margin), and automatic match completion at best-of-N.

### 1.6.2 Momentum Engine

Per-rally momentum score on a 0–100 scale, computed by a weighted formula:

| Component | Weight | Range |
|---|---|---|
| Rally Result | 40% | ±10 |
| Run Weight | 20% | 0 / +5 / +10 / +20 |
| Efficiency Delta | 15% | clamped ±10 |
| Rotation Advantage | 15% | ±5 (or 0 cold-start) |
| Pressure Weight | 10% | ±5 (only at score ≥ 23) |

Update formula:
```
M_new = clamp(0, 100, M_old + raw_delta − 0.05 × (M_old − 50))
```

The mean-reversion term prevents saturation at the extremes and keeps the score informative.

### 1.6.3 Visual Analytics

| Element | Purpose |
|---|---|
| Momentum Bar | Live tug-of-war fill, opponent left, your team right |
| Sparkline / Big Chart | 30-rally trajectory (mobile) / full-match chart (desktop & history) |
| Run Badge | Pulsing pill when consecutive points reach 2+ |
| Rotation Strip | 6-dot horizontal strip; auto-advances on sideout |
| Reason Text | Plain-English explanation per rally |
| Probability Gauge | Sigmoid-mapped momentum probability |

### 1.6.4 Match History

All completed matches accessible via a single tap on the History icon. Each match is clickable to reveal the Match Detail view: full momentum trajectory, complete rally log, and per-match rotation win rates.

### 1.6.5 Multi-Coach Collaboration

Email-based invitations create pending invitations that auto-claim when the invitee signs in with the matching Gmail. Owners can invite, remove, and view all members. Editors can log rallies and leave the match.

### 1.6.6 Cross-Device Sync

Cloud-persisted state allows seamless switching between phone, tablet, and laptop. A coach can start a match on their phone before warmup and finish it on a sideline tablet during the game.

---

## 1.7 User Roles & Permissions Matrix

| Action | Owner | Editor | Viewer (future) | Anonymous |
|---|:---:|:---:|:---:|:---:|
| Sign in with Google | ✓ | ✓ | ✓ | — |
| Create new match | ✓ | ✓ (own) | — | — |
| Log rally on shared match | ✓ | ✓ | — | — |
| Adjust score on shared match | ✓ | ✓ | — | — |
| View match data | ✓ | ✓ | ✓ | — |
| Invite teammate | ✓ | — | — | — |
| Remove teammate | ✓ | self only | self only | — |
| Cancel pending invitation | ✓ | — | — | — |
| Delete match | ✓ | — | — | — |
| Sign out | ✓ | ✓ | ✓ | — |

---

# 2. Process Workflows

## 2.1 Coach Onboarding Workflow

**Workflow ID:** WF-001
**Trigger:** New coach receives an invite to FlowState
**Outcome:** Coach is signed in and ready to log a match

### Steps

| # | Step | Actor | System Action |
|---|---|---|---|
| 1 | Coach receives admin email with FlowState URL | Coach | — |
| 2 | Admin adds Coach's Gmail to Google OAuth Test Users | Admin | — |
| 3 | Coach navigates to flowstatevolley.com | Coach | Loads SPA |
| 4 | Coach clicks "Sign in with Google" | Coach | Redirects to Google OAuth |
| 5 | Coach selects Google account, authorizes | Coach | Redirects back to FlowState with auth code |
| 6 | Supabase exchanges code for session | System | Creates auth.users row + profiles row |
| 7 | App runs claim_my_invitations RPC | System | Returns 0 for new user |
| 8 | App checks for in-progress match | System | Returns null |
| 9 | App opens Setup modal | System | Renders form |
| 10 | Coach is ready to start first match | Coach | — |

---

## 2.2 Match Setup & Live Logging Workflow

**Workflow ID:** WF-002
**Trigger:** Coach taps "+" or completes onboarding
**Outcome:** Complete match logged with all rallies persisted to cloud

### Steps

| # | Step | Actor | System Action |
|---|---|---|---|
| 1 | Coach opens Setup modal | Coach | Pre-fills team names from prior match |
| 2 | Coach enters team, opponent, date, format | Coach | — |
| 3 | Coach optionally enters teammate emails | Coach | — |
| 4 | Coach taps "Start match" | Coach | Inserts match row, auto-adds owner collaborator |
| 5 | App inserts pending invitations (if any) | System | Insert into match_invitations |
| 6 | Live Match screen renders | System | Score 0-0, rotation 1, momentum 50 |
| 7 | Coach observes rally outcome | Coach | — |
| 8 | Coach taps WE WON / THEY WON | Coach | Engine processes rally |
| 9 | App computes momentum delta, updates state | System | Saves rally + match-state to DB |
| 10 | UI updates bar, badge, rotation, reason | System | — |
| 11 | Steps 7-10 repeat for each rally | Coach + System | — |
| 12 | Score reaches 25 with 2-point lead | — | System detects set-end |
| 13 | Set banner appears | System | Replaces input row with "Start Set X" |
| 14 | Coach taps "Start Set X" | Coach | Resets set state, rotation back to 1 |
| 15 | Steps 7-13 repeat for sets 2 through 5 | Coach + System | — |
| 16 | setsWon reaches ceil(bestOf/2) | — | System auto-completes match |
| 17 | "MATCH WON" banner appears | System | Replaces input row with "+ New match" |

---

## 2.3 Multi-Coach Collaboration Workflow

**Workflow ID:** WF-003
**Trigger:** Owner wants to add an assistant coach to an active match
**Outcome:** Both coaches log rallies into the same match record

### Steps

| # | Step | Actor | System Action |
|---|---|---|---|
| 1 | Owner taps Members icon | Owner | Opens Members modal |
| 2 | App renders current member list | System | Calls get_match_members RPC |
| 3 | Owner enters assistant's Gmail | Owner | — |
| 4 | Owner taps "Invite" | Owner | Validates email, inserts invitation row |
| 5 | Pending invitation appears in modal | System | "PENDING — awaiting sign-in" |
| 6 | Owner notifies assistant out-of-band | Owner | — |
| 7 | Assistant navigates to flowstatevolley.com | Assistant | Loads SPA |
| 8 | Assistant signs in with invited Gmail | Assistant | OAuth flow completes |
| 9 | App runs claim_my_invitations RPC | System | Inserts collaborator row, deletes invitation |
| 10 | Toast: "Joined 1 shared match" | System | — |
| 11 | Shared match loads in assistant's browser | System | RLS now allows read |
| 12 | Either coach logs rallies | Either | Saves to shared match record |
| 13 | Other coach refreshes to see changes | Either | Latest data fetched |

---

## 2.4 Season Analytics Workflow

**Workflow ID:** WF-004
**Trigger:** Coach wants to review past matches
**Outcome:** Coach has reviewed momentum patterns, rally details, and rotation stats

### Steps

| # | Step | Actor | System Action |
|---|---|---|---|
| 1 | Coach taps History icon (≡) | Coach | Opens Match History modal |
| 2 | App queries completed matches | System | RLS scopes to user's accessible matches |
| 3 | App renders match list | System | Date, format, score, shared badge |
| 4 | Coach taps a match row | Coach | — |
| 5 | App opens Match Detail modal | System | Shows loading state |
| 6 | App fetches match + rallies in parallel | System | Two queries via Supabase JS |
| 7 | App renders header with team names, date, owner | System | — |
| 8 | App renders set scores breakdown | System | — |
| 9 | App draws full-match momentum chart | System | SVG path generated from rally momentum_after values |
| 10 | App renders complete rally log | System | Newest first, scrollable |
| 11 | App computes per-match rotation stats | System | Aggregates rally rotations |
| 12 | App renders rotation bars | System | Color-coded by win rate |
| 13 | Coach reviews data | Coach | — |
| 14 | Coach closes modal or opens another match | Coach | Returns to History or to live view |

---

# 3. BPMN Diagrams

> Note: BPMN diagrams are rendered in Mermaid syntax. They display correctly in any modern markdown viewer (GitHub, GitLab, VS Code, Obsidian, Notion). For circulation to non-technical stakeholders, export each diagram to PNG via mermaid.live.

## 3.1 BPMN — Sign-In & Onboarding Process

```mermaid
flowchart TD
  Start([Start: Coach navigates to URL]):::startEvent
  Start --> CheckSession{Active Supabase session?}
  CheckSession -->|Yes| LoadMatch[Task: Load in-progress match]
  CheckSession -->|No| ShowLogin[Task: Display Sign In screen]
  ShowLogin --> Click[Task: Coach taps Sign in with Google]
  Click --> Google[Task: Redirect to Google OAuth]
  Google --> Authorize{Coach authorizes?}
  Authorize -->|No| Cancel([End: Sign-in cancelled]):::endEvent
  Authorize -->|Yes| Exchange[Task: Supabase exchanges code for session]
  Exchange --> ClaimRPC[Task: Run claim_my_invitations RPC]
  ClaimRPC --> LoadMatch
  LoadMatch --> HasMatch{Match found?}
  HasMatch -->|Yes| Restore[Task: Restore match state]
  HasMatch -->|No| OpenSetup[Task: Open Setup modal]
  Restore --> LiveScreen[Task: Render Live Match screen]
  OpenSetup --> EnterDetails[Task: Coach enters match details]
  EnterDetails --> CreateMatch[Task: Insert match row]
  CreateMatch --> LiveScreen
  LiveScreen --> EndOK([End: Coach ready to log rally]):::endEvent

  classDef startEvent fill:#A6FF4D,stroke:#0F7A3E,color:#111
  classDef endEvent fill:#1DB954,stroke:#0F7A3E,color:#fff
```

---

## 3.2 BPMN — Rally Logging Process

```mermaid
flowchart TD
  Start([Start: Rally on court ends]):::startEvent
  Start --> Tap[Task: Coach taps WE WON or THEY WON]
  Tap --> UpdateScore[Task: Update score]
  UpdateScore --> UpdateRun[Task: Update run state]
  UpdateRun --> Sideout{Is this a sideout?}
  Sideout -->|Yes| Rotate[Task: Advance rotation +1]
  Sideout -->|No| Compute[Task: Compute momentum components]
  Rotate --> Compute
  Compute --> Delta[Task: Calculate raw_delta from weighted formula]
  Delta --> Momentum[Task: Update momentum 0-100 with mean reversion]
  Momentum --> RotStats[Task: Increment rotation_stats wins/losses]
  RotStats --> SaveRally[Task: INSERT rally row]
  SaveRally --> SaveMatch[Task: UPSERT match row]
  SaveMatch --> Render[Task: Update UI elements]
  Render --> SetEnd{Score 25+ with 2-point lead?}
  SetEnd -->|No| Ready([End: Coach ready for next rally]):::endEvent
  SetEnd -->|Yes| MarkSet[Task: Mark set ended]
  MarkSet --> ArchiveSet[Task: Push to completed_sets]
  ArchiveSet --> MatchEnd{setsWon ≥ ceil bestOf/2?}
  MatchEnd -->|Yes| MarkMatch[Task: Mark match completed]
  MatchEnd -->|No| ShowSetBanner[Task: Show set banner with Start Set X+1 button]
  MarkMatch --> ShowMatchBanner[Task: Show MATCH WON banner with New Match button]
  ShowSetBanner --> WaitNext([End: Awaiting next set start]):::endEvent
  ShowMatchBanner --> WaitNew([End: Match archived, awaiting new match]):::endEvent

  classDef startEvent fill:#A6FF4D,stroke:#0F7A3E,color:#111
  classDef endEvent fill:#1DB954,stroke:#0F7A3E,color:#fff
```

---

## 3.3 BPMN — Invitation & Claim Process

```mermaid
flowchart TD
  subgraph Owner["Lane: Match Owner"]
    OStart([Start: Owner opens Members modal]):::startEvent
    OStart --> EnterEmail[Task: Owner types invitee Gmail]
    EnterEmail --> Validate{Valid email format?}
    Validate -->|No| ShowErr[Task: Show inline error]
    ShowErr --> EnterEmail
    Validate -->|Yes| Insert[Task: INSERT into match_invitations]
    Insert --> Refresh[Task: Refresh members list]
    Refresh --> NotifyOOB[Task: Owner notifies invitee out-of-band]
    NotifyOOB --> OEnd([End: Invitation pending]):::endEvent
  end

  subgraph Invitee["Lane: Invitee"]
    IStart([Start: Invitee receives notification]):::startEvent
    IStart --> Navigate[Task: Navigate to FlowState]
    Navigate --> SignIn[Task: Sign in with invited Gmail]
    SignIn --> ClaimRPC[Task: claim_my_invitations RPC fires]
    ClaimRPC --> MatchFound{Pending invitation matches email?}
    MatchFound -->|No| NoOp([End: No claims]):::endEvent
    MatchFound -->|Yes| InsertCollab[Task: INSERT into match_collaborators]
    InsertCollab --> DeleteInv[Task: DELETE invitation]
    DeleteInv --> Toast[Task: Show 'Joined N matches' toast]
    Toast --> LoadShared[Task: Load shared match]
    LoadShared --> IEnd([End: Invitee on shared Live Match screen]):::endEvent
  end

  OEnd -.->|out-of-band notification| IStart

  classDef startEvent fill:#A6FF4D,stroke:#0F7A3E,color:#111
  classDef endEvent fill:#1DB954,stroke:#0F7A3E,color:#fff
```

---

## 3.4 BPMN — Match Lifecycle (State Diagram)

```mermaid
stateDiagram-v2
  [*] --> Setup: Coach taps + New match
  Setup --> InProgress: Match inserted (status=in_progress)
  InProgress --> InProgress: Rally logged
  InProgress --> InProgress: Score adjusted manually
  InProgress --> SetEnded: Score reaches 25 with 2-pt margin
  SetEnded --> InProgress: Coach taps Start Set X+1
  SetEnded --> Completed: setsWon reaches ceil(bestOf/2)
  InProgress --> Archived: Coach starts new match (manual archive)
  Completed --> [*]: Visible in History
  Archived --> [*]: Visible in History
```

---

## 3.5 BPMN — Match Review Process

```mermaid
flowchart TD
  Start([Start: Coach taps History icon]):::startEvent
  Start --> Query[Task: Query completed matches via RLS]
  Query --> ShowList[Task: Render match list with shared badges]
  ShowList --> Select[Task: Coach taps a match row]
  Select --> OpenDetail[Task: Open Match Detail modal in loading state]
  OpenDetail --> Parallel((Parallel split))
  Parallel --> FetchMatch[Task: Fetch match record]
  Parallel --> FetchRallies[Task: Fetch all rallies]
  FetchMatch --> Join((Synchronize))
  FetchRallies --> Join
  Join --> RenderHeader[Task: Render header & set scores]
  RenderHeader --> DrawChart[Task: Draw full-match momentum chart]
  DrawChart --> ListRallies[Task: List all rallies newest-first]
  ListRallies --> ComputeRot[Task: Compute per-match rotation win rates]
  ComputeRot --> ShowBars[Task: Render rotation bars]
  ShowBars --> Review[Task: Coach reviews data]
  Review --> Decision{Open another match?}
  Decision -->|Yes| Select
  Decision -->|No| Close([End: Coach closes modal]):::endEvent

  classDef startEvent fill:#A6FF4D,stroke:#0F7A3E,color:#111
  classDef endEvent fill:#1DB954,stroke:#0F7A3E,color:#fff
```

---

# 4. Use Case Scenarios

## UC-01 — Sign In as Head Coach

| Field | Value |
|---|---|
| **ID** | UC-01 |
| **Name** | Sign In as Head Coach |
| **Primary Actor** | Head Coach |
| **Secondary Actors** | Google Identity Service, Supabase Auth |
| **Goal** | Authenticate to FlowState and reach a usable application state |
| **Preconditions** | Coach has a Gmail; coach's email is in the Google OAuth Test Users list (during beta) |
| **Trigger** | Coach navigates to flowstatevolley.com |

### Main Success Flow

1. System displays the Sign In screen with Google sign-in button
2. Coach clicks "Sign in with Google"
3. System redirects to Google OAuth consent
4. Coach selects Gmail account and authorizes
5. System receives auth code; Supabase exchanges it for a session
6. System runs `claim_my_invitations` RPC (returns 0 for first-time user)
7. System checks for in-progress match (returns none)
8. System opens Setup modal
9. Use case ends with Coach on Setup screen

### Alternate Flows

**A1 — Returning user with active match:**
- 7a. System finds in-progress match via RLS-scoped query
- 7b. System restores state from match row + rallies
- 7c. System renders Live Match screen
- 7d. Use case ends successfully

**A2 — Returning user with shared match invite pending:**
- 6a. RPC returns N > 0 (claimed invitations)
- 6b. System shows toast "Joined N shared matches"
- 6c. Flow continues to step 7

### Exception Flows

**E1 — Email not in Test Users:**
- 4a. Google rejects with "Access blocked"
- 4b. Coach contacts admin to be added
- 4c. Use case ends in failure

**E2 — Network error during OAuth exchange:**
- 5a. System displays error in cloud-status pill
- 5b. Coach can retry by reloading

### Postconditions

- Coach is authenticated with a valid Supabase session
- Coach is either on the Live Match screen or the Setup modal
- Browser has session tokens persisted in localStorage

---

## UC-02 — Create New Match with Invitations

| Field | Value |
|---|---|
| **ID** | UC-02 |
| **Name** | Create New Match with Invitations |
| **Primary Actor** | Authenticated User (becomes Owner) |
| **Goal** | Create a new match in the database and optionally send teammate invitations |
| **Preconditions** | User is authenticated; Setup modal is open |
| **Trigger** | User taps "+" in topbar OR is in first-sign-in flow |

### Main Success Flow

1. System displays Setup modal with required fields: team name, opponent name, match date, format
2. User enters team name (e.g., "Frida Volleyball")
3. User enters opponent name (e.g., "Bulldogs")
4. User selects match date (defaults to today)
5. User selects format (Best of 3 or Best of 5)
6. User optionally types Gmail addresses in invite textarea (comma- or newline-separated)
7. User taps "Start match"
8. System validates team and opponent are non-empty
9. System inserts row into matches table with `owner_user_id = auth.uid()`
10. Database trigger auto-inserts caller as 'owner' in match_collaborators
11. Database trigger auto-fills `owner_email` from auth.users
12. If invite emails entered, system upserts rows into match_invitations
13. System closes Setup modal
14. System renders Live Match screen with score 0-0, rotation 1, momentum 50
15. Cloud-status pill displays "Match created · N invited"

### Alternate Flows

**A1 — User has an in-progress match:**
- 7a. Browser confirms: "End current match and save to history?"
- 7b. If confirmed, system archives current match before continuing
- 7c. If declined, use case ends without changes

**A2 — User invites themselves by mistake:**
- 12a. System filters out user's own email before insertion
- 12b. Flow continues without error

### Exception Flows

**E1 — Database insert fails (RLS, network):**
- 9a. System displays error inline in Setup modal
- 9b. Use case ends in failure; user can retry

**E2 — Invalid email format in invite list:**
- 12a. System silently skips malformed emails (filters by regex)
- 12b. Valid emails proceed normally

### Postconditions

- New match exists in DB with status='in_progress'
- User is recorded as 'owner' in match_collaborators
- Pending invitation rows exist for each valid email entered
- Live Match screen is active

---

## UC-03 — Log Rally During Live Match

| Field | Value |
|---|---|
| **ID** | UC-03 |
| **Name** | Log Rally During Live Match |
| **Primary Actor** | Owner or Editor |
| **Goal** | Capture a single rally outcome and update all derived state |
| **Preconditions** | Active match exists; user is on Live Match screen |
| **Trigger** | A rally on the court ends |

### Main Success Flow

1. User taps WE WON or THEY WON
2. System updates score (+1 winning side)
3. System updates run state (incremented if same side wins consecutively)
4. System detects sideout (winner != current server)
5. If sideout, system advances rotation by 1 (wraps 6 → 1) and updates serving
6. System computes five momentum components (Rally Result, Run, Efficiency, Rotation, Pressure)
7. System calculates `raw_delta = 0.40·rr + 0.20·rw + 0.15·ed + 0.15·ra + 0.10·pw`
8. System updates momentum: `M_new = clamp(0, 100, M_old + raw_delta − 0.05·(M_old − 50))`
9. System increments `rotation_stats[rotation].wins` or `.losses`
10. System builds rally record with all components and a generated reason text
11. System saves rally row to DB (INSERT into rallies)
12. System upserts match row with new state
13. System updates rotation_stats row in DB
14. UI updates: momentum bar, sparkline, run badge, rotation strip, reason text, probability gauge
15. System checks for set-end (score ≥ 25, 2-point lead)

### Alternate Flows

**A1 — User taps a tag chip after rally:**
- 16a. User taps Ace / Kill / Block / Error / Long Rally / Free Ball
- 16b. System adds tag to most recent rally's `tags` array
- 16c. System recomputes efficiency_delta and adjusts momentum
- 16d. UI re-renders affected elements

**A2 — Set ends:**
- 16a. System sets `setEnded = true`, `setWinner` populated
- 16b. System pushes set summary to `completed_sets` array
- 16c. System checks for match-end (UC-10)
- 16d. If match continues, system shows set banner and replaces input row with "Start Set X" button

### Exception Flows

**E1 — Rally save fails (network drop):**
- 11a. System displays "Rally save error: ..." in cloud-status pill
- 11b. Local state is updated optimistically
- 11c. User can retry implicitly on next rally

**E2 — Set has already ended:**
- 1a. Input buttons are no longer present (replaced with Start Set button)
- 1b. Tap on Start Set button proceeds to next set instead

### Postconditions

- Rally row exists in DB with all metadata
- Match row reflects updated score, momentum, rotation, run state
- rotation_stats reflects updated wins/losses for active rotation
- UI reflects new state

---

## UC-04 — Adjust Score Manually

| Field | Value |
|---|---|
| **ID** | UC-04 |
| **Name** | Adjust Score Manually |
| **Primary Actor** | Owner or Editor |
| **Goal** | Correct a mistapped rally or fast-forward to a known score |
| **Preconditions** | Active match exists |
| **Trigger** | User taps `+` or `−` adjacent to a team's score |

### Main Success Flow

1. User taps the `+` or `−` button under the team's score
2. System updates score (+1 or −1, clamped to ≥ 0)
3. System checks for set-end (now possibly satisfied)
4. System upserts match row with new state
5. UI updates score; danger color (red) triggers if score ≥ 20

### Alternate Flows

**A1 — Manual adjustment causes set-end:**
- 3a. System detects score ≥ 25 with 2-point lead
- 3b. System triggers full set-end logic (see UC-03 A2)

### Postconditions

- Score reflects manual adjustment in DB and UI
- Rally log is **not** modified (manual adjustments don't create rally rows)

---

## UC-05 — View Past Match Details

| Field | Value |
|---|---|
| **ID** | UC-05 |
| **Name** | View Past Match Details |
| **Primary Actor** | Any authenticated user |
| **Goal** | Review the analytics of a completed match |
| **Preconditions** | At least one completed match accessible to the user |
| **Trigger** | User taps the History icon (≡) in topbar |

### Main Success Flow

1. System opens Match History modal
2. System queries matches with `status='completed'` (RLS scopes to accessible matches)
3. System renders list with team names, date, format, set scores, final result, "SHARED" badge if applicable
4. User taps a match row
5. System opens Match Detail modal in loading state
6. System fetches match record + all rallies in parallel via Supabase
7. System renders header (teams, date, owner_email if shared)
8. System displays final score with set-by-set breakdown
9. System draws full-match momentum trajectory chart from `momentum_after` values
10. System lists all rallies in reverse chronological order (set + rally number, winner, reason, delta)
11. System aggregates per-rotation wins/losses from rally data
12. System renders rotation bars colored by win rate
13. User reviews data
14. User closes modal or selects another match

### Alternate Flows

**A1 — No completed matches:**
- 3a. List shows empty-state message: "Finish a match to see it here"
- 3b. Flow ends gracefully

**A2 — Match is shared (not owned):**
- 7a. System displays "shared by [owner_email]" in header

### Exception Flows

**E1 — Network error during fetch:**
- 6a. Modal displays error: "Could not load match: ..."
- 6b. User can retry by reopening

### Postconditions

- User has reviewed match insights
- No data is modified

---

## UC-06 — Invite Assistant Coach Mid-Match

| Field | Value |
|---|---|
| **ID** | UC-06 |
| **Name** | Invite Assistant Coach Mid-Match |
| **Primary Actor** | Match Owner |
| **Goal** | Add a collaborator to an active match |
| **Preconditions** | Owner has an active match; assistant's email is in Google Test Users |
| **Trigger** | Owner taps Members icon in topbar |

### Main Success Flow

1. System opens Members modal
2. System calls `get_match_members` RPC
3. RPC verifies caller is a member of the match
4. RPC returns active members + pending invitations
5. System renders member list (Owner sees Invite section)
6. Owner types assistant's Gmail in input field
7. Owner taps "Invite"
8. System validates email format (regex)
9. System inserts row into match_invitations (UPSERT with onConflict: match_id,email)
10. System refreshes member list (calls RPC again)
11. Pending invitation appears with "PENDING — awaiting sign-in" badge
12. Owner closes modal

### Alternate Flows

**A1 — Email already invited:**
- 9a. UPSERT updates the existing row (no duplicate)

### Exception Flows

**E1 — Invalid email format:**
- 8a. System displays "Please enter a valid email address" inline

**E2 — Owner tries to invite themselves:**
- 8a. System displays "You're already on this match"

**E3 — RLS rejects insert:**
- 9a. System displays the database error inline (rare; would indicate auth issue)

### Postconditions

- Pending invitation row exists in match_invitations
- Invitation will auto-claim when the invitee signs in with that Gmail (UC-07)

---

## UC-07 — Sign In as Invited Assistant

| Field | Value |
|---|---|
| **ID** | UC-07 |
| **Name** | Sign In as Invited Assistant |
| **Primary Actor** | Assistant Coach |
| **Goal** | Join a shared match by signing in with the invited email |
| **Preconditions** | Pending invitation exists for assistant's email; email is in Google Test Users |
| **Trigger** | Assistant navigates to flowstatevolley.com |

### Main Success Flow

1. System displays Sign In screen
2. Assistant clicks "Sign in with Google"
3. System redirects to Google OAuth; assistant authorizes
4. System establishes Supabase session
5. System runs `claim_my_invitations` RPC
6. RPC matches invitations by email (case-insensitive)
7. RPC inserts collaborator rows (one per claimed invitation)
8. RPC deletes claimed invitations
9. RPC returns count of claims (N)
10. System displays toast: "Joined N shared match(es)"
11. System loads most recently updated in-progress match (RLS now permits read)
12. Assistant lands on Live Match screen with shared match data

### Alternate Flows

**A1 — Multiple pending invitations:**
- 9a. RPC returns N > 1
- 10a. Toast says "Joined N shared matches"
- 11a. System loads most recent

**A2 — No pending invitations (user signed in but has no invites):**
- 9a. RPC returns 0
- 10a. Toast not displayed
- 11a. System loads own in-progress match or opens Setup modal

### Postconditions

- Assistant is recorded as 'editor' in match_collaborators for each claimed match
- Pending invitations are cleared
- Assistant has read+write access to the shared match(es)

---

## UC-08 — Leave a Match

| Field | Value |
|---|---|
| **ID** | UC-08 |
| **Name** | Leave a Match |
| **Primary Actor** | Editor (non-Owner) |
| **Goal** | Stop being a collaborator on a shared match |
| **Preconditions** | User is an editor on at least one shared match |
| **Trigger** | User opens Members modal and taps "Leave" |

### Main Success Flow

1. User opens Members modal
2. System renders user's row with "Leave" button (visible because user is editor)
3. User taps "Leave"
4. Browser prompts confirmation: "Leave this match? You can only rejoin if invited again."
5. User confirms
6. System DELETEs user's row from match_collaborators
7. System closes Members modal
8. System resets local state (matchId, rallies cleared)
9. System renders empty state and opens Setup modal
10. Cloud-status pill displays "Left match"

### Alternate Flows

**A1 — User is the Owner:**
- 2a. "Leave" button is **not** rendered (owners cannot leave their own match)
- 2b. To leave, owner must transfer ownership (future feature) or delete the match

### Exception Flows

**E1 — Delete fails (RLS, network):**
- 6a. System displays error in cloud-status pill
- 6b. State is not modified

### Postconditions

- User's row removed from match_collaborators
- User's past rally contributions remain in the rallies table (preserved for historical accuracy)
- User can be re-invited later via UC-06

---

## UC-09 — View Season Rotation Statistics

| Field | Value |
|---|---|
| **ID** | UC-09 |
| **Name** | View Season Rotation Statistics |
| **Primary Actor** | Any authenticated user |
| **Goal** | Identify rotation strengths and weaknesses across the season |
| **Preconditions** | User has logged ≥ 1 rally in any rotation |
| **Trigger** | User views the Live Match screen on a desktop browser |

### Main Success Flow

1. System renders Live Match screen with desktop layout (≥ 900px viewport)
2. Insights pane appears in right column
3. Rotation Win Rates card displays 6 bars (one per rotation 1–6)
4. Each bar shows: rotation number, fill percentage, win rate (e.g. "63%")
5. Bars are color-coded:
   - Lime fill + lime text: win rate > 55% (strong rotation)
   - Red text: win rate < 45% (weak rotation)
   - Grey text "cold (N)": total rallies < 20 (insufficient data)
6. The active rotation (current serving rotation) is highlighted
7. User observes which rotations are statistically strong or weak across the season

### Alternate Flows

**A1 — Mobile viewport:**
- 1a. Insights pane is hidden on mobile (display: none)
- 1b. User must use a tablet or desktop to see season rotation stats
- 1c. Match-specific rotation stats are still available via UC-05 (Match Detail)

### Postconditions

- User has visibility into rotation performance across the season
- No data is modified

---

## UC-10 — Auto-End Match on Best-of-N

| Field | Value |
|---|---|
| **ID** | UC-10 |
| **Name** | Auto-End Match on Best-of-N |
| **Primary Actor** | System (triggered by rally) |
| **Goal** | Automatically transition match to 'completed' state when one team wins enough sets |
| **Preconditions** | Match is in progress; format is Best of 3 or Best of 5 |
| **Trigger** | A rally is logged (UC-03) that pushes setsWon to ceil(bestOf/2) |

### Main Success Flow

1. System detects set-end during rally processing
2. System increments `setsWon` for the winning team
3. System pushes completed set summary to `completed_sets` JSONB array
4. System evaluates: `setsWon.us ≥ ceil(bestOf/2) || setsWon.them ≥ ceil(bestOf/2)`
5. Condition is TRUE
6. System sets `matchEnded = true`
7. System calls `archiveCurrentMatch` which UPDATES the match row:
   - status → 'completed'
   - finished_at → NOW()
   - sets_won_us, sets_won_them updated
8. UI displays "MATCH WON · TEAM-NAME · Sets X-Y" banner
9. Input row replaced with "+ Start new match" button
10. User can tap button → opens Setup modal for next match (UC-02)

### Alternate Flows

**A1 — Set ends but match continues:**
- 5a. Condition is FALSE (setsWon below threshold)
- 5b. System shows set banner with "Start Set X+1" button
- 5c. UC-10 ends; UC-03 continues for next set

### Postconditions

- Match status is 'completed'
- finished_at timestamp set
- Match appears in Match History (UC-05)
- User can start a new match

---

# 5. Glossary

| Term | Definition |
|---|---|
| **Sideout** | A rally won by the receiving team, who then earns the right to serve. Triggers rotation in volleyball rules. |
| **Rotation** | A position number 1–6 indicating which player is currently in the server's spot. Rotates clockwise. |
| **Run** | Two or more consecutive points won by the same team without interruption. |
| **Pressure Point** | Any rally played at a score of 23–23 or higher (i.e., near set-end). |
| **Cold Start** | A rotation that has fewer than 20 rallies of historical data — its win rate is treated as neutral until enough data is collected. |
| **Set-End** | The condition triggered when a team reaches 25 points with at least a 2-point lead. |
| **Best-of-N** | A match format where the first team to win `ceil(N/2)` sets wins the match. |
| **RLS (Row-Level Security)** | A PostgreSQL feature that filters query results based on the caller's identity. |
| **PKCE** | Proof Key for Code Exchange — a secure OAuth flow for browser-based clients. |
| **RPC** | Remote Procedure Call — a server-side database function callable from the client. |
| **Mean Reversion** | A statistical property where extreme values tend to drift back toward an average. Used in the momentum formula to prevent saturation. |
| **Owner** | The user who created a match. Has full administrative rights. |
| **Editor** | A user invited to a match. Can log rallies and view data, but cannot invite or delete. |
| **Collaborator** | Generic term for any active member of a match (Owner or Editor). |
| **Invitation** | A pending row in `match_invitations` waiting for the named email to sign in. |

---

# 6. Revision History

| Version | Date | Author | Changes |
|---|---|---|---|
| 1.0 | 2026-05-09 | Senior BA | Initial release covering MVP + Stage A collaboration features |

---

*End of FlowState Business Analysis Package v1.0*
