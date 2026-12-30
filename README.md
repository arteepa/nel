<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/nel-wordmark.svg">
  <img src="docs/brand/nel-wordmark-ink.svg" alt="" width="200">
</picture>

# nel

Instagram, X and TikTok on your iPhone, without the endless feeds.

nel opens each site's mobile web page inside an app and hides the parts built to keep you scrolling. You still get your messages, your friends' posts and stories, search and notifications.

**What it can hide** (each one has its own switch)

- **Instagram:** Reels, Reels in the feed, Explore, suggested posts and accounts, "use the app" prompts, ads. You can also open on Following.
- **X:** For You, Explore, Who to follow, moving on to the next video, app prompts, ads.
- **TikTok:** For You, Discover, LIVE, the grid under an opened video, suggested accounts and searches, app prompts. Opens on Following.

nel also counts the time you spend on each site. You can give a site a daily limit: when the time is up, nel covers the site until the next day, with a button for 15 more minutes.

Videos on all three sites start muted, also when you open one, until you turn the sound on. This has its own switch too.

> Early and experimental. The sites change often, so filters can stop working. nel is not affiliated with Instagram, Meta, X, TikTok or ByteDance, and changing how their pages look may go against their terms. You use it with your own account, at your own risk.

## Privacy

- You sign in on the site's own page. nel does not read your password, cookies, messages or anything else on the page.
- nel has no server, no analytics and no third-party code. Besides the sites you open, it connects only to GitHub Pages, to check for new filters.
- That check runs about once a day, and sooner if a filter breaks a page. It sends no cookies, no identifier and nothing about you or the sites you use. GitHub logs the IP address it comes from, as any web host does. You can turn it off in Settings.
- The filters report rule names and counts to the app, never text or addresses with their query. See section 5 of [`docs/PLAN.md`](docs/PLAN.md).
- The time you spend on each site is counted on your iPhone and stays there: seconds per site and day, kept for 30 days, with nothing about what you looked at.
- The code is small enough to read in an afternoon. Please do.

## How filters update

The sites change often, so nel can download new filters without a new install.

- The download is data: a list of what to hide and which pages to block. It is never code.
- It comes from this repository, through GitHub Pages, and is signed on the maintainer's Mac. nel drops a file whose signature or limits do not check out and keeps the filters it has.
- To stop the automatic checks, turn off "Update automatically" in Settings. A build with no public keys in it never checks.

Section 17 of [`docs/PLAN.md`](docs/PLAN.md) has the details.

## Where it stands

- One person maintains nel in their spare time. Fixes come when they can.
- It covers Instagram, X and TikTok. Other sites are not being added yet.
- The TikTok filters are new and have only been checked signed out so far.
- Filters are checked in English and Spanish. In other languages, the ones that depend on a label ("Suggested for you", "Ad") will miss.
- nel is not on the App Store or TestFlight. You install it with SideStore or build it yourself.

## Install it with SideStore

Each [release](https://github.com/arteepa/nel/releases) has a file called `nel.ipa`. It is not signed: [SideStore](https://sidestore.io) signs it on your iPhone with your own free Apple account, the same way Xcode would.

1. Set up SideStore with [its guide](https://docs.sidestore.io). This needs a computer once (Mac, Windows or Linux), and the VPN app the guide names. The VPN stays on your phone and sends nothing out.
2. On the iPhone, download `nel.ipa` from the latest release.
3. Turn the VPN on, open SideStore, go to My Apps, tap + and choose the file.

What to expect:

- Apple makes an app signed this way stop opening after 7 days. Open SideStore with the VPN on and tap Refresh All before then. You stay signed in to the sites.
- A free Apple account allows 3 such apps on a device, and SideStore is one of them.
- After an iOS update SideStore may ask you to pair with the computer again.
- To update nel, install the new `nel.ipa` over the old one.

SideStore is a separate project. You give it your Apple account, so read how it works before you trust it. The release notes give the file's SHA-256, and `scripts/build-ipa.sh` builds the file from the source if you would rather not trust a download.

## Build it yourself

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and iOS 18 or later.

```sh
brew install xcodegen
cp Config/Local.example.xcconfig Config/Local.xcconfig   # add your team ID and a bundle ID
xcodegen generate
open Nel.xcodeproj
```

Choose your iPhone and press Run. With a free Apple account the app stops opening after 7 days, and you have to install it again.

### Block the real apps

The scheme `NelLock` builds nel with one more section in Settings: it blocks the real apps, and the block screen has a button that opens the same site in nel. It needs iOS 26.5 and a paid Apple Developer account, because Apple does not give the Family Controls permission to free ones. That is why the `nel.ipa` in the releases does not have it.

You choose the apps in Apple's own list. nel gets a code for each one, not its name, and keeps it on the iPhone.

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
| `Lock/` | Blocking the real apps, only in the `NelLock` target |
| `Packages/NelCore/` | Navigation rules, settings, time limits, filter updates and the `nel-filters` command |
| `Packages/NelCore/Sources/NelCore/Resources/` | The filters (`filters.json`) and the engine that runs them (`engine.js`) |
| `docs/PLAN.md` | Design, limits and what has been checked on the real sites |
| `docs/BRAND.md` | Logo, colours, type, interface and voice |

## Help out

A filter stopped working? [Open a report](https://github.com/arteepa/nel/issues/new/choose): it asks for numbers from the Diagnostics screen, never for screenshots or page content. To fix one yourself, read [`CONTRIBUTING.md`](CONTRIBUTING.md). Security problems go through [`SECURITY.md`](SECURITY.md).

## License

[MIT](LICENSE). Use the code for anything.

The license does not cover the name. If you share a changed version, give it another name and icon, so people can tell whose app they are running.
