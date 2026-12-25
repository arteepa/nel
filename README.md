<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/nel-wordmark.svg">
  <img src="docs/brand/nel-wordmark-ink.svg" alt="" width="200">
</picture>

# nel

Instagram and X on your iPhone, without the endless feeds.

nel opens each site's mobile web page inside an app and hides the parts built to keep you scrolling. You still get your messages, your friends' posts and stories, search and notifications.

**What it can hide** (each one has its own switch)

- **Instagram:** Reels, Reels in the feed, Explore, suggested posts and accounts, ads, "use the app" prompts. You can also open on Following.
- **X:** For You, Explore, Who to follow, ads, moving on to the next video, app prompts.

You sign in on the site's own page. nel has no server, no analytics and no third-party code, and it does not read your password, cookies or messages.

> Early and experimental. The sites change often, so filters can stop working. nel is not affiliated with Instagram, Meta or X, and changing how their pages look may go against their terms.

## Run it

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and iOS 18 or later.

```sh
brew install xcodegen
cp Config/Local.example.xcconfig Config/Local.xcconfig   # add your team ID and a bundle ID
xcodegen generate
open Nel.xcodeproj
```

Choose your iPhone and press Run. With a free Apple account the app stops opening after 7 days, and you have to install it again.

## Test it

No account is needed: the tests use small hand-written pages.

```sh
cd Packages/NelCore && swift test
```

The app's own tests run in the simulator from Xcode (scheme `Nel`).

## How it is organised

| Path | What it holds |
|---|---|
| `App/` | The iPhone app (SwiftUI and `WKWebView`) |
| `Packages/NelCore/` | Filter list, navigation rules and settings |
| `Packages/NelCore/Sources/NelCore/Resources/` | The filters: `instagram.js`, `x.js` and the engine that runs them |
| `docs/PLAN.md` | Design, limits and what has been checked on the real sites |
| `docs/BRAND.md` | Logo, colours, type, interface and voice |
