# nel

iPhone app (iOS 18+) that shows Instagram, X and TikTok mobile web in a `WKWebView` and hides endless-feed surfaces. Visible name: nel. Target, scheme and Swift names: Nel. The interface is always dark; the sites follow the iPhone's light or dark setting. Public repository: never commit personal data, team IDs, device IDs, or content from a signed-in page.

- `project.yml` is the source of truth; run `xcodegen generate` after changing it or adding files. `Nel.xcodeproj` is generated and ignored.
- Two different builds never share a version number. Both numbers live in `project.yml`, and the change is committed before the build, so a number leads back to its code:
  - `CURRENT_PROJECT_VERSION` (build) goes up by one for every build installed on a phone or released. It never goes down or starts again.
  - `MARKETING_VERSION` goes up for every release and is the same as its tag (`v0.3.0` is `0.3.0`): the middle number for new features, the last one for fixes alone. It is never lower than the latest tag.
  - The filter file has its own `version`, raised only by the maintainer with `nel-filters bump`. It says nothing about the app's.
- Signing lives in `Config/Local.xcconfig` (ignored). Do not change the bundle ID or `Site.dataStoreID`: that signs users out.
- `NelLock` is `Nel` plus `Lock/` (blocks the real apps; Family Controls, paid team, iOS 26.5). `Nel` must keep building without any of it. Build both after changing `App/`.
- Filters: `Packages/NelCore/Sources/NelCore/Resources/filters.json` (rules, routes, catalog and its texts; data only), run by `engine.js` beside it. Only the maintainer raises `version` and signs. Read `docs/PLAN.md` sections 5 and 6 (safety rules) before touching them; sections 12 to 18 override earlier ones.
- The app must not read, log or send credentials, cookies, messages or page content. It does not bypass CAPTCHAs or sign-in checks.
- Fixtures are hand-written. Do not paste site markup.
- Read `docs/BRAND.md` before changing the look, the icon or UI text.
- UI strings exist in English and Spanish (`App/Localizable.xcstrings`). Code and docs are in English.

GitHub Actions never uses a Mac and runs no tests (the user's decision). Everything is checked on this Mac before it is pushed: `scripts/test-and-push.sh` for a branch, `scripts/publish-filters.sh` for the filters (maintainer only: it signs), `scripts/release.sh` for a release.

Tests: `cd Packages/NelCore && swift test` (`--filter NelCoreTests` or `--filter FilterTests`; give each its own `--scratch-path` when running both at once). App tests: scheme `Nel`, on a simulator, with `CODE_SIGNING_ALLOWED=NO`.
