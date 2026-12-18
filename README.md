# ALTILI GANYAN BUL

Flutter Android application for TJK race-program analysis and budget-controlled six-leg coupon suggestions.

## Android build and validation

GitHub Actions validates the Flutter app with `flutter analyze` and `flutter test`, then builds a release APK. The workflow does not install Wrangler, run Cloudflare commands, access D1, call a Worker health endpoint, or require Cloudflare secrets.

The APK is uploaded as the `altili-ganyan-bul-apk` workflow artifact. The workflow can also be started manually from Actions.

## Race-data and analysis rules

- TJK remains the primary and authoritative race-card source.
- The six configured comparison sources remain reference-only inputs and must match the race date, venue, and relevant runners before their information can be considered.
- Unavailable, stale, or mismatched source pages must be excluded; no login, paywall, CAPTCHA, or access restriction is bypassed.
- Horse numbers and race-card facts must be validated against TJK. Gemini must not invent missing race facts, odds, AGF, form, or other values.
- A six-leg coupon is allowed only when the official sixli start and all six legs are verified. Missing or incomplete race data must stop coupon generation.
- Gemini picks must be restricted to runners actually present in the parsed TJK race card. Any score-based fallback may use only real parsed numeric/form data and must not invent values.

## Runtime note

This workflow change removes Cloudflare/Wrangler/D1 from GitHub Actions build and test jobs. It does not by itself migrate the current app's runtime API calls away from the existing Worker. Do not treat a successful APK build as proof that live TJK, comparison-source, Gemini, or coupon requests work without that runtime service.
