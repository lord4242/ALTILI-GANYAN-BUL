# Build and validation operations

## Android CI

- `.github/workflows/validate.yml` runs Flutter dependency resolution, static analysis, and Flutter tests.
- `.github/workflows/android-build.yml` runs the same Flutter checks before building and validating the release APK.
- These workflows do not install or invoke Wrangler, run Cloudflare deployments, apply D1 migrations, inspect Worker bindings, or call a live Worker health endpoint.
- The APK is stored as the `altili-ganyan-bul-apk` Actions artifact.

## Data-integrity requirements

1. TJK remains the authoritative race-card source.
2. The six comparison sources are reference-only; date, venue, and runner matching must be established before using their information.
3. Missing, stale, inaccessible, or mismatched source data must be excluded rather than guessed.
4. Gemini selections must refer only to horses present in the TJK race card.
5. A sixli pool requires official TJK evidence and six complete consecutive legs with non-empty runner lists.
6. Never fabricate a second sixli, odds, AGF, form, or other missing race facts.
7. Coupon generation must stop when the selected sixli or any leg is not verified.

## Runtime boundary

The GitHub Actions workflows are independent of Cloudflare. This is a CI/build change only: the app's existing runtime Worker API integration has not been migrated by this change. A green Flutter CI run or successful APK build does not establish live TJK, Gemini, comparison-source, or coupon functionality without the current runtime API.
