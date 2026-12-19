# Build and validation operations

## Android CI

- `.github/workflows/validate.yml` runs Flutter dependency resolution, static analysis, and Flutter tests.
- `.github/workflows/android-build.yml` runs the same Flutter checks before building and validating the release APK.
- Cloudflare Worker deployment and D1 migrations are handled by the separate Worker workflow; a green Flutter CI run or successful APK build does not establish live TJK data availability.
- The APK is stored as the `altili-ganyan-bul-apk` Actions artifact.

## Data-integrity requirements

1. TJK is the only race-programme and official race-data source.
2. Do not fetch, configure, compare against, or use Ganyan Canavarı or any other third-party race-programme, prediction, or ready-coupon source.
3. Missing, stale, inaccessible, or mismatched TJK data must be excluded rather than guessed.
4. Gemini selections must refer only to horses present in the verified TJK race card.
5. A sixli pool requires official TJK evidence and six complete consecutive legs with non-empty runner lists.
6. Never fabricate a second sixli, odds, AGF, form, or other missing race facts.
7. Coupon generation must stop when the selected sixli or any leg is not verified.

## Runtime boundary

The Flutter CI workflows do not prove that the live Worker can fetch the current TJK programme or persist it to D1. Verify the Worker health endpoint, D1 table state, and a real date/venue TJK programme before declaring live data ingestion successful.
