# Adding Users to FlowState — Step-by-Step Guide

This guide covers how to give another coach access to FlowState and your matches. There are **two separate steps** — both are required.

| Step | What it does | Where you do it |
|---|---|---|
| **1. Allow sign-in** | Lets them log into FlowState with their Gmail at all | Google Cloud Console |
| **2. Invite to match** | Adds them to a specific match so they can see + log rallies | FlowState app |

If you skip step 1, they'll see a "Google blocked sign-in" error.
If you skip step 2, they can sign in but they won't see any matches.

---

## Before You Start

You'll need:
- The **Gmail address** of the person you're adding (e.g. `assistant@gmail.com`).
  - Must be a real Google account. iCloud, Yahoo, or work emails that aren't linked to Google won't work.
- Your own Google account already signed into FlowState as the **match owner**.
- A laptop or desktop browser. (Phone works but the Google Cloud Console is hard to navigate on a small screen.)

---

# STEP 1 — Allow them to sign in to FlowState

Until FlowState's OAuth app is published publicly, only Gmail addresses you've pre-authorized can sign in. Adding a person here is a one-time setup per teammate.

### 1.1 Open the OAuth consent screen

Direct link: **https://console.cloud.google.com/apis/credentials/consent**

If the page opens to the wrong Google project, look at the top-left next to the "Google Cloud" logo and click the project dropdown. Pick **`flowstate`**.

### 1.2 Find the "Test users" section

Google sometimes shows two slightly different layouts:

- **If you see tabs at the top of the page** (e.g. "Branding", "Audience"): click the **Audience** tab. Scroll down to find **Test users**.
- **If you see one long page**: scroll down. Test users is the second-to-last section before the Save buttons.

You'll see a list of emails (yours should already be there) and a **+ ADD USERS** button.

### 1.3 Add the teammate's email

1. Click **+ ADD USERS**
2. A side panel opens on the right
3. Paste their Gmail address — `assistant@gmail.com`
   - One per line if you're adding multiple at once (up to 100 total)
4. Click **SAVE** at the bottom of the side panel
5. The email appears in the list — that's your confirmation it's added

### 1.4 Tell them what to do

Send them a message like:

> Sign in to FlowState at https://flowstatevolley.com using your Gmail address.

When they sign in for the first time, Supabase auto-creates their account in the background. They land in FlowState but with no matches visible yet (because of step 2 below).

---

# STEP 2 — Invite them to a specific match

Two ways to do this — pick whichever fits where you are in your workflow.

## Option A — Invite while creating a new match

1. In FlowState, tap **+** (the new-match icon in the top right)
2. Fill in your team, opponent, date, format
3. In the **Invite teammates** field, paste their email — `assistant@gmail.com`
   - Comma-separated if you're inviting multiple coaches at once
4. Tap **Start match →**

The bottom of the screen flashes a green "**Match created · 1 invited**" pill confirming the invitation was saved.

## Option B — Invite during an existing match

1. Tap the **people icon** in the top right (small silhouette, leftmost of the three icons)
2. The Members panel opens
3. At the bottom you'll see **Invite by email** with an input field
4. Type their Gmail and tap **Invite**
5. A green pill confirms `Invited assistant@gmail.com`

The invitee's email now appears under **Pending invitations** with a `PENDING — awaiting sign-in` badge. They'll show up under Active members the moment they sign in to FlowState for the first time after the invite.

---

## What the teammate sees

After **both** steps are done, here's their experience:

1. They go to `https://flowstatevolley.com`
2. They see the FlowState sign-in screen
3. They tap **Sign in with Google** and pick `assistant@gmail.com`
4. They land on the live match — same teams, same score, same momentum as your view
5. The bottom of their screen briefly flashes "**Joined 1 shared match**"
6. They can tap **WE WON** or **THEY WON** on their device — those rallies sync back to your view (refresh to see them appear)

---

# Managing Members After the Match Starts

Once the match is live, anyone (owner or collaborator) can open the Members panel by tapping the people icon in the topbar.

## What the **owner** sees and can do

- **Every active member's email and role** (`OWNER` for you, `EDITOR` for everyone else)
- **Remove** button next to any non-owner — removes them from the match instantly
- **Pending invitations** section with **Cancel** buttons next to each unclaimed invite
- **Invite by email** field at the bottom to add more people anytime

## What **collaborators** see and can do

- The same list of members (but read-only on others' rows)
- A **Leave** button next to their own row — leaves the match, sends them back to the Setup screen
- No invite UI (only the owner can invite)

---

# Common Issues and Fixes

| Symptom | Fix |
|---|---|
| Teammate gets Google's "Access blocked" error after picking their account | Step 1 not done — add their email to Test users in Google Cloud Console |
| Teammate signs in successfully but the match doesn't appear | Step 2 not done — invite their exact Gmail in the Members panel or during Setup |
| You invited `coach@gmail.com` but the teammate is signed in as `coach.h@gmail.com` | The Gmail address must match exactly. Edit the invitation (Cancel it, re-invite with the correct address) |
| You invited them but they signed in BEFORE you added them to Test users | Have them sign out of FlowState and sign back in — the invitation will claim on the next sign-in |
| Teammate's `(you)` row shows as `EDITOR` but they thought they were owner | Only the person who created the match is owner. Roles cannot be changed after creation in v1 |
| Two teammates with the same Gmail (typo) | Cancel one and re-invite — duplicates are rejected by the database |

---

# How Many Teammates Can I Add?

- **Test users in Google Cloud Console**: 100 max (more than enough for a coaching staff)
- **Collaborators per match**: unlimited
- **Sign-ins per month**: unlimited on Supabase free tier
- **Matches in your season**: unlimited

When your usage grows beyond a private staff and you want to let anyone with a Gmail sign in (no allowlist), you'd "publish" the OAuth app under the same consent screen page. Until then, adding users individually via Test Users is the way to go.

---

# Quick Recap

1. **One time per teammate**: Add their Gmail to Test Users in Google Cloud Console
2. **Once per match** (or once at match creation): Invite their Gmail in the Members panel
3. **They sign in once** with that Gmail at flowstatevolley.com — that's it

After that, they're set forever for that match and every future match you invite them to.
