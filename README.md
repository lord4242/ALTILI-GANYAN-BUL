# ALTILI GANYAN BUL

Flutter Android starter and Cloudflare Worker API.

## Current state
- Flutter home screen styled after the approved Altılı Ganyan Sürpriz Avcısı reference, with city/date selectors, TL budget, six interactive legs, combination/cost calculation, and expandable ordered source links.
- Cloudflare Worker endpoints: `/health`, `/api/status`, `/api/races`, and `/coupon`.
- TJK daily venue discovery and a structured race-table parser (requires live-page validation for each venue).
- Google Gemini API integration for race-card analysis using the free-tier `gemini-2.5-flash` model by default. AI picks are validated against horse numbers present in the parsed TJK runner list; a transparent score-based fallback is used when Gemini is not configured or unavailable.
- GitHub Actions Android release build workflow.
- Ordered race research/reference links are stored in `config/race_sources.json` (TJK first; e-Bayi excluded).
- `config/race_sources.json` lists seven research sources. They are not yet seven live automated feeds; do not describe them as automatically compared.
- The parser must be verified against the live TJK HTML before relying on generated coupons. The current coupon path uses the first six parsed races and is not yet a verified 6'lı start-leg detector.

## Android build
GitHub Actions builds a release APK on each push to main and stores it as the `altili-ganyan-bul-apk` workflow artifact. The workflow can also be started manually from Actions > Android build > Run workflow.

## Backend setup
1. Create a Cloudflare D1 database.
2. Apply `worker/schema.sql`.
3. Replace the D1 database ID in `worker/wrangler.toml`.
4. Deploy the Worker from `src/index.ts`.
5. Create a Gemini API key in Google AI Studio and add it to Cloudflare Worker > Settings > Variables and Secrets as a **Secret** named `GEMINI_API_KEY`. Never put the key in Flutter code, GitHub, or chat.
6. Optional Worker variable: `GEMINI_MODEL` (defaults to `gemini-2.5-flash`). The Gemini API free tier has usage limits and availability restrictions; check Google's current pricing and rate limits.
7. Set the Flutter API base URL to the deployed Worker URL.
8. Verify `/api/status` reports `aiConfigured: true`, then test `/api/races?date=YYYY-MM-DD&venueId=...` and confirm runner names/numbers before using `/coupon`.

The seven listed sites are reference sources only until individually integrated, access-reviewed, and validated. The AI model interprets only parsed race-card data; it cannot create missing race facts. Backtesting and validation of 6'lı start legs, budget/stake rules, and source agreement are still required before production use.
