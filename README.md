# ALTILI GANYAN BUL

Flutter Android starter and Cloudflare Worker API.

## Current state
- Flutter home screen styled after the approved Altılı Ganyan Sürpriz Avcısı reference, with city/date selectors, TL budget, six interactive legs, combination/cost calculation, and expandable ordered source links.
- Cloudflare Worker status endpoint and D1 schema.
- GitHub Actions Android release build workflow.
- Ordered race research/reference links are stored in `config/race_sources.json` (TJK first; e-Bayi excluded).
- The source registry currently contains outbound links only; it does not activate scraping or live odds ingestion.
- Live TJK race data is intentionally disabled until an authorized, stable provider is connected. No sample odds or invented predictions are shown.

## Android build
GitHub Actions builds a release APK on each push to main and stores it as the `altili-ganyan-bul-apk` workflow artifact.

## Backend setup
1. Create a Cloudflare D1 database.
2. Apply `worker/schema.sql`.
3. Replace the D1 database ID in `worker/wrangler.toml`.
4. Configure and validate a lawful, stable race-data provider before enabling predictions.
5. Set the Flutter API base URL to the deployed Worker URL.

The current Worker is a safe placeholder, not a live TJK integration. The prediction model must be backtested chronologically before production use.
