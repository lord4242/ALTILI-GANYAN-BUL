# ALTILI GANYAN BUL

Flutter Android starter and Cloudflare Worker API.

## Current state
- Flutter home screen styled after the approved Altılı Ganyan Sürpriz Avcısı reference, with city/date selectors, TL budget, six interactive legs, combination/cost calculation, and expandable ordered source links.
- Cloudflare Worker endpoints: `/health`, `/api/status`, `/api/ai-check` (live Gemini API test), `/api/races`, and `/coupon`.
- TJK daily venue discovery and a structured race-table parser (requires live-page validation for each venue).
- Google Gemini API integration for race-card analysis using the free-tier `gemini-3.5-flash-lite` model by default. AI picks are validated against horse numbers present in the parsed TJK runner list; a transparent score-based fallback is used for legs Gemini cannot complete, but only when parsed TJK AGF, handicap, odds, or recent-form data supports a non-zero score. The API reports how many legs used Gemini and how many used fallback.
- GitHub Actions Android release build workflow.
- TJK is the first and authoritative race-card source. The coupon endpoint then checks seven configured public research sites (Puanlı Bülten, Beygir, Hipodrom, Altılı Ganyan, Bilyoner, TJK Bülten, GanyanTime) for matching date/city/runner material before sending the material to Gemini.
- Research-site requests are best-effort public-page reads only. Unavailable, stale, or date/city-mismatched pages are excluded and reported; no login, paywall, CAPTCHA, or access restriction is bypassed.
- The TJK HTML parser and sixli-start marker must pass live validation. Coupon generation refuses to return a coupon if the sixli start cannot be confirmed. If Gemini cannot return all six legs, only missing legs may use the transparent TJK-data score fallback; if those legs lack usable data, coupon generation still stops. This still requires live end-to-end validation and historical backtesting.

## Android build
GitHub Actions builds a release APK on each push to main and stores it as the `altili-ganyan-bul-apk` workflow artifact. The workflow can also be started manually from Actions > Android build > Run workflow.

## Backend setup
1. Create a Cloudflare D1 database.
2. Apply `worker/schema.sql`.
3. Replace the D1 database ID in `worker/wrangler.toml`.
4. Deploy the Worker from `src/index.ts`.
5. Create a Gemini API key in Google AI Studio and add it to Cloudflare Worker > Settings > Variables and Secrets as a **Secret** named `GEMINI_API_KEY`. Never put the key in Flutter code, GitHub, or chat.
6. Optional Worker variable: `GEMINI_MODEL` (defaults to `gemini-3.5-flash-lite`). The Gemini API free tier has usage limits and availability restrictions; check Google's current pricing and rate limits.
7. Set the Flutter API base URL to the deployed Worker URL.
8. Verify `/api/status` reports `aiConfigured: true`, then open `/api/ai-check` to make a real Gemini API request and confirm `aiConnected: true`. Next test `/api/races?date=YYYY-MM-DD&venueId=...` and confirm runner names/numbers before using `/coupon`.

The six configured sites are reference sources only until individually integrated, access-reviewed, and validated. The AI model interprets only parsed race-card data; it cannot create missing race facts. Backtesting and validation of 6'lı start legs, budget/stake rules, and source agreement are still required before production use.
