# nel

iPhone app (iOS 18+) that shows Instagram and X mobile web in a `WKWebView` and hides endless-feed surfaces. Visible name: nel. Code, scheme and default bundle ID: Sieve. Public repository: never commit personal data, team IDs, device IDs, or content from a signed-in page.

- `project.yml` is the source of truth; run `xcodegen generate` after changing it or adding files. `Sieve.xcodeproj` is generated and ignored.
- Signing lives in `Config/Local.xcconfig` (ignored). Do not change the bundle ID or `Site.dataStoreID`: that signs users out.
- Filters: `Packages/SieveCore/Sources/SieveCore/Resources/*.js`; catalog in `Filters.swift`. Read `docs/PLAN.md` sections 5 and 6 (safety rules) before touching them; sections 12 to 16 override earlier ones.
- The app must not read, log or send credentials, cookies, messages or page content. It does not bypass CAPTCHAs or sign-in checks.
- Fixtures are hand-written. Do not paste site markup.
- UI strings exist in English and Spanish (`App/Localizable.xcstrings`). Code and docs are in English.

Tests: `cd Packages/SieveCore && swift test` (`--filter SieveCoreTests` or `--filter FilterTests`; give each its own `--scratch-path` when running both at once). App tests: scheme `Sieve`, on a simulator, with `CODE_SIGNING_ALLOWED=NO`.
