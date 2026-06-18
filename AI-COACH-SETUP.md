# Coach AI — One-Time Setup

Coach AI uses the Anthropic API behind a Netlify serverless function so your API key is never exposed in the browser. Setup is two steps, takes ~5 minutes once.

## 1. Get an Anthropic API key

1. Go to **https://console.anthropic.com**
2. Sign up or sign in
3. Top-right → **API Keys** → **Create Key**
4. Name it `flowstate-prod`
5. Copy the key — it starts with `sk-ant-...`
6. You won't be able to view it again, so save it somewhere safe (password manager)

**Billing:** Add a payment method under **Billing** in the same console. Pay-as-you-go starts at $0 — typical Coach AI usage is fractions of a cent per response.

## 2. Add the key to Netlify

1. Go to **https://app.netlify.com**
2. Click your FlowState site
3. **Site configuration** (left menu) → **Environment variables**
4. **Add a variable**:
   - Key: `ANTHROPIC_API_KEY`
   - Value: paste your `sk-ant-...` key
   - Scopes: leave all checked (Production, Branch deploys, Previews)
   - Click **Create variable**

## 3. Redeploy

Environment variable changes only take effect after a redeploy. Two ways:

- **Drag-and-drop**: re-drag the `Momentum tracker` folder onto the Netlify Deploys tab.
- **Trigger from dashboard**: Deploys tab → **Trigger deploy** → **Deploy site**.

Once the redeploy is live, the Coach AI is ready.

---

## How it works

- The browser sends `{system, messages}` to `/.netlify/functions/ai-coach`.
- The function reads `ANTHROPIC_API_KEY` from environment variables (server-side, never sent to the browser).
- It forwards the request to `https://api.anthropic.com/v1/messages` with the key in the `x-api-key` header.
- The Anthropic response comes back to the function, which returns it to the browser.
- The browser shows the answer with a typing animation.

The API key never travels through the public HTML, the URL, or the user's browser — only the function code on Netlify's servers sees it.

## When the FAB appears

The "Ask Coach AI" button (bottom-left, green) only shows when there's meaningful data to ask about:

- During a live match: once you've logged **5+ rallies**
- After a match completes: anytime

Before the 5-rally threshold the AI would have nothing useful to say, so the button stays hidden.

## What the AI sees

Every time you send a message, the system prompt automatically includes:

- Both team names, set number, current set score, sets won, match status (in progress / between sets / complete)
- Current momentum value (0-100), direction (gaining / stable / losing), active run (e.g. "3-point run by US")
- Your current rotation + this rotation's season win rate
- Best and worst rotation by season win rate (min 20 rallies)
- The last 10 rallies in detail (winner, score after, momentum delta, tags, rotation)

The model is told to be "concise, 2-4 sentences max, no filler." Don't expect essays.

## Troubleshooting

| Error in chat | Fix |
|---|---|
| `Coach AI is not configured yet. Add ANTHROPIC_API_KEY...` | You missed step 2 OR didn't redeploy after adding the env var. Trigger a redeploy. |
| `HTTP 401` / `invalid x-api-key` | Your API key is wrong or revoked. Generate a new one in Anthropic console and update Netlify env var. |
| `HTTP 429` | Anthropic rate limit. Wait a few seconds and retry. |
| `HTTP 400` | Usually means the system prompt or messages are malformed — open DevTools Console for details. |
| No response, no error, just spins | Network issue. Check DevTools → Network tab → `ai-coach` request — what's the status? |

## Cost estimate

Each Coach AI question:
- Input: ~600–800 tokens (the live match data context + your question)
- Output: up to 300 tokens (the AI cap)

At Claude Sonnet 4 pricing (~$3 per million input tokens, ~$15 per million output tokens):
- One question ≈ $0.0024 + $0.0045 = **~$0.007** ($0.0070, less than a cent)
- 100 questions ≈ **~$0.70**
- 1000 questions ≈ **~$7**

You'd have to be very chatty mid-match for this to be a meaningful cost.
