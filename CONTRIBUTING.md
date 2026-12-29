# Contributing to nel

Thanks for helping. nel is small and has one maintainer, so the most useful things are, in order: a clear report of a broken filter, a fix for one, a fix for a bug in the app.

Issues and pull requests can be in English or Spanish. Code, comments and docs are in English.

## Report a broken filter

The sites change their pages without notice, so a filter can stop hiding something, or hide too much.

1. In nel, open Settings, then Diagnostics, and turn on "Count filter matches".
2. Open the page where the filter fails and scroll a little.
3. Go back to Diagnostics and copy what it shows: the page type, and the rule names with their counts.
4. [Open a report](https://github.com/arteepa/nel/issues/new/choose) and paste those lines.

Do not attach screenshots of a signed-in page, page source, or addresses that name an account. They are public here for good, and nobody needs them: the rule names and counts say which rule missed. Describe what you saw in words ("a suggested post stayed in Home").

## Fix or add a filter

Filters are data. They live in one file, `Packages/NelCore/Sources/NelCore/Resources/filters.json`; `engine.js`, beside it, runs them. For each site the file lists the switches shown in Settings (`filters`), the page types (`routes`) and the `rules`.

A rule has an `id`, the `filter` it belongs to and the page types it runs `on`, plus one of these:

- `css`: selectors to hide.
- `match` and `up`: find an element, hide the ancestor. Add `text` to match only elements with that exact label.
- `behavior`: the name of something built into the app. A new behaviour is app code, not a filter.

Sections 5 and 17 of [`docs/PLAN.md`](docs/PLAN.md) have the details, and section 6 the safety rules. Read them first; sections 12 to 18 override earlier ones.

The rules that matter most:

- A filter only hides things. It never clicks for the user, reads text into the app, or sends anything anywhere.
- Sign-in, settings and message pages get no rules.
- Select by link address, role or data attribute. Never by generated class names; they change every week.
- Use a text label only when nothing else exists, and give it in English and Spanish. The `title` and `detail` of a filter also need both.
- Say in the rule's `note` whether you saw the rule work on the real site, signed in, and in which language. "Unverified" is an acceptable answer.
- Every rule change comes with a fixture and a test in `Packages/NelCore/Tests/FilterTests/`.
- Fixtures are written by hand and hold structure only. Do not paste markup, scripts or text from the sites, and nothing from your own account.
- Do not copy rules from other filter lists. Most use licenses that do not fit this one.

Check the file and run the tests before you open a pull request. No account is needed.

```sh
cd Packages/NelCore
swift run nel-filters validate Sources/NelCore/Resources/filters.json
swift run nel-filters lint Sources/NelCore/Resources/filters.json
swift test
```

Do not change `version` or `filters.json.sig`. The maintainer raises the version and signs the file after the merge, and only then does it reach phones. That does not block your pull request.

The app's own tests run on a simulator:

```sh
xcodegen generate
xcodebuild test -project Nel.xcodeproj -scheme Nel -destination 'platform=iOS Simulator,name=<a simulator you have>' CODE_SIGNING_ALLOWED=NO
```

GitHub runs both suites on a pull request, and skips the simulator when only documents change. With write access you can run them on your Mac instead: `scripts/test-and-push.sh` tests the current branch, pushes it, and marks that exact content as tested, so GitHub does not repeat it. A plain `git push` leaves the tests to GitHub.

## New sites

Not yet. Each site is permanent upkeep, and someone with an account has to check it by hand. TikTok is planned next. If you want another one, open an issue and say what you would hide; do not start with a pull request.

## What will not be merged

- Anything that reads, stores, logs or sends credentials, cookies, messages or page content.
- Anything that gets past a CAPTCHA, a sign-in check or a block the site puts up.
- Network code, analytics or third-party dependencies. The one request the app itself may make is the filter update check described in section 17 of [`docs/PLAN.md`](docs/PLAN.md).
- Downloading posts, photos or videos.
- A changed bundle ID or `Site.dataStoreID`: both sign people out.
- Personal data: team IDs, device IDs, account names.

## How review works

- Changes reach `main` through a pull request. GitHub runs no tests: run them on your Mac and say so in the pull request. The maintainer runs them again before merging. The exception is the maintainer's commit that raises the filter version and signs the file.
- The maintainer reads every line of JavaScript and every line of `filters.json`, because both act inside signed-in pages. Small pull requests get read sooner.
- User-facing text goes in `App/Localizable.xcstrings` (a filter's name and description, in `filters.json`), in English and Spanish, and follows the voice in [`docs/BRAND.md`](docs/BRAND.md).
- By contributing you agree that your work is released under the [MIT license](LICENSE).
