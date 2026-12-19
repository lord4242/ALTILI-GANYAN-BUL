# ALTILI GANYAN BUL

Flutter Android application for official TJK race-program analysis and budget-controlled six-leg coupon suggestions.

## Android validation

GitHub Actions validates the Flutter app with `flutter analyze` and `flutter test`, then builds a release APK. The APK is uploaded as the `altili-ganyan-bul-apk` workflow artifact.

## Race-data and analysis rules

- **TJK is the only race-program and runner-data source.** The app must not fetch, compare, or use third-party race-program, prediction, or ready-coupon sources.
- The Cloudflare Worker is an API transport and processing layer, not a separate race-data source. It must return race facts sourced from TJK only.
- If TJK data is unavailable, blocked, stale, incomplete, or cannot be validated, show an explicit error/blocked state. Never invent venues, races, horses, jockeys, odds, AGF, form, or other race facts.
- Gemini may analyze only the validated TJK race card. Every selected horse number must exist in the corresponding TJK race.
- Generate a six-leg coupon only when the official sixli start and all six consecutive legs are verified. Missing or incomplete data must stop coupon generation.
- Preserve the existing scoring, sorting, budget/column, combination, and first/second sixli separation behavior when changing data transport or parsing.

## Runtime and deployment

The Android app currently requests race data through the configured Cloudflare Worker. A successful Flutter build does not prove that the live Worker, D1 binding/schema, TJK upstream access, or Gemini requests are operational.

Do not deploy Worker changes until the required D1 binding and schema are configured and verified. Do not merge or deploy without explicit approval.
