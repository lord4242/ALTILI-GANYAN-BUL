# ALTILI GANYAN BUL

Flutter Android starter and Cloudflare Worker API.

## Current state
- Flutter home screen styled after the approved Altılı Ganyan Sürpriz Avcısı reference, with city/date selectors, TL budget, six interactive legs, combination/cost calculation, and expandable ordered source links.
- Cloudflare Worker endpoints: `/health`, `/api/status`, `/api/races`, and `/coupon`.
- TJK daily venue discovery and a structured race-table parser (requires live-page validation for each venue).
- Optional OpenAI-compatible model analysis. AI picks are restricted to horse numbers present in the parsed TJK runner list; a transparent score-based fallback is used when AI is not configured or unavailable.
- GitHub Actions Android release build workflow.
- Ordered race research/reference links are stored in `config/race_sources.json` (TJK first; e-Bayi excluded).
- `config/race_sources.json` lists seven research sources. They are not yet seven live automated feeds; do not describe them as automatically compared.
- The parser must be verified against the live TJK HTML before relying on generated coupons. The current coupon path uses the first six parsed races and is not yet a verified 6'lı start-leg detector.

## Android build
GitHub Actions builds a release APK on each push to main and stores it as the `altili-ganyan-bul-apk` workflow artifact.

## Backend setup
1. Create a Cloudflare D1 database.
2. Apply `worker/schema.sql`.
3. Replace the D1 database ID in `worker/wrangler.toml`.
4. Deploy the Worker from `src/index.ts`.
5. For real AI analysis, add the model-provider key as a Worker secret: `npx wrangler secret put AI_API_KEY`.
6. Optional Worker variables: `AI_MODEL` (defaults to `gpt-4o-mini`) and `AI_BASE_URL` (defaults to `https://api.openai.com/v1`). For an OpenAI-compatible provider, set both to that provider's supported model and API base URL.
7. Set the Flutter API base URL to the deployed Worker URL.
8. Verify `/api/status` reports `aiConfigured: true`, then test `/api/races?date=YYYY-MM-DD&venueId=...` and confirm runner names/numbers before using `/coupon`.

The seven listed sites are reference sources only until individually integrated, access-reviewed, and validated. The AI model interprets only parsed race-card data; it cannot create missing race facts. Backtesting and validation of 6'lı start legs, budget/stake rules, and source agreement are still required before production use.
