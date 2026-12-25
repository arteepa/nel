# nel - implementation plan and field notes

Written while the app was called Sieve; the code still uses that name. Later sections override earlier ones.

A personal-use iPhone app that shows Instagram and X mobile web in a `WKWebView` and removes the endless-feed surfaces with our own CSS/JS and navigation rules. Original code, name and design. No backend, no analytics, no third-party dependencies.

Legend: **[V]** verified during planning (how is stated), **[U]** unverified assumption that only a logged-in user can confirm.

Shell variables used below:

```sh
ROOT="$(git rev-parse --show-toplevel)"
S="${TMPDIR:-/tmp}/nel-build"
SIM=<simulator UDID>   # xcrun simctl list devices
```

## 1. Decisions

| Topic | Decision |
|---|---|
| Name / bundle id | `Sieve`, `local.sieve.app` (placeholder, no relation to any existing product) |
| Minimum iOS | 18.0 (needs `WKWebsiteDataStore(forIdentifier:)` iOS 17 [V: SDK header], `@Observable`, CSS `:has()`); built with Xcode 27.2 |
| Language | Swift, language mode 5 (avoids Swift 6 strict-concurrency friction with WebKit delegates); SwiftUI + `UIViewRepresentable` around `WKWebView` (not the newer SwiftUI `WebView`, which lacks the UI-delegate hooks we need) |
| Project | `xcodegen` is installed at `/opt/homebrew/bin/xcodegen` [V]. `project.yml` is the source of truth; `Sieve.xcodeproj` is generated, never hand-edited. Fallback if xcodegen ever fails: hand-written project with file-system-synchronized groups |
| Structure | Local Swift package `SieveCore` (pure logic + JS resources, testable with `swift test` on macOS in seconds) + thin app target |
| Filtering | One user script per site, injected at document start, main frame only, in an isolated `WKContentWorld` named `sieve`. It injects one `<style>` and drives it with attributes on `<html>`. Swift owns navigation rules. No page-world code, no `WKContentRuleList` in v1 |
| Route rules | Defined once in Swift (`NavigationPolicy.routeTable`) as regexes that are valid in both `NSRegularExpression` and JS `RegExp`; serialised into the script config so JS and Swift cannot drift |
| Third-party sign-in | v1 supports each site's own login form only. "Continue with Google/Apple" is not loaded in the web view (Google forbids embedded web views; we do not work around that); the app shows a short notice instead. Facebook login for Instagram is allowed in-view [U] |

Why no `WKContentRuleList`: it cannot be scoped to SPA routes, toggles would need an async recompile and reload, and failures are silent. Document-start CSS gives the same no-flash result. It stays available later for network-level blocking.

## 2. Verified facts and what they imply

- **[V] spike, `swift test` on macOS** (`$S/spike`): a `WKUserScript` at `.atDocumentStart` in a named content world runs before `<body>` exists; its `<style>` hides elements even when the page CSP is `style-src 'self'`; page globals are invisible to it; `webkit.messageHandlers` works from that world; `WKWebView.url` KVO fires on `history.pushState`; a `MutationObserver` that compares `location.pathname` detects SPA route changes; `loadHTMLString(_:baseURL:)` with an `https://www.instagram.com/...` base gives that `location.href` offline.
- **[V] same spike**: patching `history.pushState` from the isolated world does **not** intercept the page's calls, and the Navigation API event did not fire there. So route detection uses KVO (Swift) + observer/popstate/timer (JS), never history patching.
- **[V] same spike on the iOS simulator as a host-less package test hangs** (WKWebView never finishes loading). So WKWebView tests on iOS must be hosted by the app target; fixture tests run on macOS via `swift test`.
- **[V] curl, signed out**: both sites send CSP with `style-src ... 'unsafe-inline'`. Instagram answers 200 for `/reels/<id>/`, `/reel/<id>/`, `/p/<id>/`, `/<user>/reel/<id>/`; `/explore/search/` and `/direct/inbox/` exist (redirect to `/accounts/login/?next=`). `twitter.com` and `mobile.x.com` redirect to `x.com`. Static HTML of both sites is an empty JS shell, so no selector can be checked without rendering.
- **[V] X's signed-out bundle is a rewritten client** (`abs.twimg.com/x-web/...`, Tailwind classes, no `data-testid` at all). It contains `data-pinned-timeline="for-you" | "following"` on the home tabs, `[data-bottom-bar]`, a "Get the app" prompt, the flag `responsive_web_immersive_v2_enabled`, and a list of auth paths (`/i/flow/login`, `/login/*`, `/logout`, `/signup/*`, `/account/*`, `/i/oauth2/*`, `/oauth/*`, `/sessions/*`, `/settings/*`). Whether logged-in mobile web gets this client or the legacy one (`data-testid="primaryColumn"`, `cellInnerDiv`, `UserCell`, `placementTracking`) is **[U]**. Every X rule therefore ships two selector variants.
- **[V, incidental]** Seen on one public profile page (signed in, Android UA emulation, 375 px): bottom-nav anchors `a[href="/"]`, `a[href="/explore/"]` (this is the search/magnifier tab), `a[href="/reels/"]`, `a[href="/direct/inbox/"]`, `a[href="/<user>/"]`; profile grid tiles `a[href="/<user>/reel/<id>/"]`; roles `main`, `tablist`, `dialog`, `menu`. iOS Safari markup may differ [U].
- **[V] SDK headers**: `WKUserScript(... in: WKContentWorld)` iOS 14; `requestMediaCapturePermissionFor` iOS 15; `isInspectable` iOS 16.4; `runOpenPanelWith` is iOS 18.4 only and not needed (file inputs work without it).

## 3. File tree and ownership

Owners: **C** = Core, **F** = Filters, **A** = App shell. Nobody edits a file they do not own.

```
project.yml                                   C in phase 1, then A
.gitignore                                    C   (Sieve.xcodeproj, .build, DerivedData)
Packages/SieveCore/
  Package.swift                               C   (platforms iOS 18, macOS 15; resources; swiftLanguageModes [.v5])
  Sources/SieveCore/
    Site.swift  Filters.swift  SettingsStore.swift             C
    NavigationPolicy.swift  RouteTables.swift                   C
    Bridge.swift  ScriptBuilder.swift                           C
    Resources/engine.js  instagram.js  x.js                     C writes stubs in phase 1, then F
  Tests/SieveCoreTests/*.swift                C
  Tests/FilterTests/                          F
    Harness.swift  EngineSafetyTests.swift  InstagramFilterTests.swift  XFilterTests.swift
    Fixtures/ig-*.html  x-*.html
App/                                          C writes a 10-line SieveApp.swift stub in phase 1, then A owns the folder
  SieveApp.swift  RootView.swift  TopBar.swift
  SiteSession.swift  WebViewFactory.swift  SiteCoordinator.swift  WebViewContainer.swift
  SettingsView.swift  DiagnosticsView.swift  DataManager.swift  Toast.swift
  Localizable.xcstrings (en, es)  Assets.xcassets
AppTests/WebShellTests.swift                  A   (hosted by the app, runs on the simulator)
```

`project.yml`: app target `Sieve` (sources `App/`, package dependency `SieveCore`, deployment target 18.0, iPhone only, generated Info.plist with the keys in section 7), unit-test bundle `SieveAppTests` (sources `AppTests/`, host app `Sieve`), scheme `Sieve` that builds the app and runs `SieveAppTests`.

## 4. Swift contract (`SieveCore`, all `public`)

```swift
enum Site: String, CaseIterable, Codable, Sendable, Identifiable {
    case instagram, x
    var displayName: String            // "Instagram", "X"
    var homeURL: URL                   // https://www.instagram.com/   https://x.com/home
    var dataStoreID: UUID              // fixed constant per site, never changes
    var appHosts: Set<String>          // instagram: www.instagram.com, instagram.com   x: x.com, twitter.com, mobile.x.com, mobile.twitter.com
    var authHosts: Set<String>         // instagram: www.facebook.com, m.facebook.com   x: (empty)
    static func owning(host: String) -> Site?
}

struct FilterID: RawRepresentable, Hashable, Codable, Sendable { let rawValue: String }
extension FilterID {                   // all default ON
    static let igReels, igFeedReels, igExplore, igSuggested, igFollowingFeed, igNags: FilterID   // "ig.reels", "ig.feedReels", "ig.explore", "ig.suggested", "ig.followingFeed", "ig.nags"
    static let xForYou, xExplore, xWhoToFollow, xPromoted, xImmersive, xNags: FilterID           // "x.forYou", "x.explore", "x.whoToFollow", "x.promoted", "x.immersive", "x.nags"
}
struct FilterInfo: Identifiable, Sendable { let id: FilterID; let site: Site; let titleKey: String; let detailKey: String; let defaultOn: Bool }
enum FilterCatalog { static func filters(for site: Site) -> [FilterInfo] }

final class SettingsStore {            // UserDefaults-backed; key "filter.<rawValue>"
    init(defaults: UserDefaults = .standard)
    func isEnabled(_ id: FilterID) -> Bool
    func setEnabled(_ on: Bool, for id: FilterID)
    func enabled(for site: Site) -> Set<FilterID>
    var onChange: ((Site) -> Void)?
}

enum RouteClass: String, Codable, Sendable {
    case auth, settings, home, dm, post, reel, reelsFeed, explore, search, stories, notifications, compose, media, profile, other
}
struct RouteRule: Codable, Sendable {
    let pattern: String        // regex on URL path (+ "?query" only where stated); common NSRegularExpression/JS subset, anchored with ^
    let cls: RouteClass
    let blockedBy: FilterID?   // route is blocked while this filter is enabled
    let redirect: String?      // path to go to when blocked or rewritten (default: site home)
    let pinGroup: Int?         // capture group holding a media id; see "pinning"
}

enum NavDecision: Equatable { case allow, cancel, redirect(URL), reloadInPlace(URL), openExternally(URL), switchSite(Site, URL), notice(String) }
struct NavRequest { let url: URL; let isMainFrame: Bool; let isUserTap: Bool; let opensNewWindow: Bool; let currentURL: URL? }

struct NavigationPolicy {
    init(site: Site, enabled: Set<FilterID>)
    static func routeTable(for site: Site) -> [RouteRule]             // first match wins; no match = .other
    func classify(_ url: URL) -> RouteClass
    func isBlocked(_ url: URL) -> Bool
    func decide(_ r: NavRequest) -> NavDecision                        // full navigations (decidePolicyFor / createWebView)
    func decideSameDocument(from old: URL?, to new: URL) -> NavDecision // SPA changes seen through url KVO or a "route" message
    func pinKey(for url: URL) -> String?                               // e.g. "reel:<id>", "video:<statusId>"; nil when the governing filter is off
}

struct BridgeConfig: Codable, Equatable {   // JSON keys are exactly these names
    let v: Int                 // 1
    let site: String           // Site.rawValue
    let enabled: [String]      // FilterID raw values, sorted
    let routes: [RouteRule]
    let home: String           // path, e.g. "/" or "/home"
    let debug: Bool
    init(site: Site, enabled: Set<FilterID>, debug: Bool)
}
enum BridgeMessage: Equatable {
    case ready(path: String)
    case route(path: String, cls: RouteClass, blocked: Bool)
    case tripped(path: String, reason: String, rule: String?)
    case behavior(id: String, ok: Bool)
    case stats([String: Int])
    init?(body: Any)           // nil for anything malformed, any unknown key, or any string longer than 256 characters
}
enum ScriptBuilder {
    static let worldName = "sieve", handlerName = "sieve"
    static func userScriptSource(config: BridgeConfig) throws -> String   // engine.js + <site>.js + "__sieve.boot(<json>);"
    static func updateCall(config: BridgeConfig) -> String                // "window.__sieve&&__sieve.update(<json>);"
    static func pauseCall(_ paused: Bool) -> String                       // "window.__sieve&&__sieve.setPaused(true|false);"
}
```

`decide(_:)` order: (1) scheme not `http`/`https`/`about`/`blob`/`data` -> `.cancel` (kills `instagram://`, `twitter://`, `itms-apps://`, `intent://`); (2) not main frame -> `.allow` (challenge and embed iframes must keep working; the user solves any challenge themselves); (3) host `apps.apple.com` / `itunes.apple.com` / `play.google.com` -> `.cancel`; (4) host `accounts.google.com` / `appleid.apple.com` -> `.notice("sso")`; (5) host in `appHosts`: canonicalise to the site's main host, then blocked route -> `.redirect`, rewrite rule -> `.redirect`, user tap that changes host or opens a new window -> `.reloadInPlace(url)`, otherwise `.allow`; (6) host in `authHosts` -> `.allow`; (7) host owned by the other site -> `.switchSite`; (8) other host: user tap or new window -> `.openExternally`, otherwise `.cancel`. A redirect whose target equals `currentURL` or the request URL returns `.allow` (loop guard).

`decideSameDocument`: blocked -> `.redirect(home)`; `pinKey(old)` and `pinKey(new)` both non-nil and different -> `.reloadInPlace(old)`; otherwise `.allow`.

### Route tables (first match wins)

Instagram:

| Pattern | Class | Blocked by / rewrite |
|---|---|---|
| `^/(accounts\|challenge\|auth_platform\|oauth\|consent\|legal\|privacy\|terms)(/\|$)` | auth | - |
| `^/reels/?$`, `^/reels/(audio\|trending)/` | reelsFeed | `ig.reels` -> `/` |
| `^/reels/([A-Za-z0-9_-]+)/?$` | reel (pin group 1) | when `ig.reels` on, rewrite to `/reel/$1/` (single-post view [U]) |
| `^/reel/([A-Za-z0-9_-]+)/?$`, `^/[^/]+/reel/([A-Za-z0-9_-]+)/?$` | reel (pin group 1) | - |
| `^/explore/?$`, `^/popular/?` | explore | not blocked (it hosts search); grid is emptied by CSS |
| `^/explore/search/` | search | - |
| `^/direct/` | dm | - |
| `^/stories/` | stories | - |
| `^/p/`, `^/[^/]+/p/` | post | - |
| `^/$` | home | when `ig.followingFeed` on and query lacks `variant=`, rewrite to `/?variant=following` [U] |
| anything else | profile | - |

X:

| Pattern | Class | Blocked by |
|---|---|---|
| `^/(i/flow\|login\|logout\|signup\|account\|i/oauth2\|oauth\|sessions\|session)(/\|$)` | auth | - |
| `^/settings(/\|$)` | settings | - |
| `^/home/?$` | home | - |
| `^/(explore\|i/trends)(/\|$)` | explore | `x.explore` -> `/home` |
| `^/search` | search | - (query pages are user intent) |
| `^/(messages\|i/chat)(/\|$)` | dm | - |
| `^/notifications(/\|$)` | notifications | - |
| `^/(compose\|intent)/` | compose | - |
| `^/[^/]+/status/(\d+)/(video\|photo)/\d+`, `^/[^/]+/status/(\d+)/media[Vv]iewer`, `^/i/(videos\|video)/(\d+)` | media (pin = status id) [V mediaViewer, U the others] | pin only while `x.immersive` on |
| `^/[^/]+/status/\d+` | post | - |
| anything else | profile | - |

Because X's Explore tab is the only search entry and is blocked, the app's own menu offers "Search X", which loads `https://x.com/search?q=<encoded>&f=user`.

## 5. JS engine and message contract

Isolated-world global `window.__sieve` (file `engine.js`, no dependencies, ES2020):

```js
__sieve.register(site, rules, behaviors)   // called by instagram.js / x.js
__sieve.boot(config)                       // once, at document start
__sieve.update(config)                     // live toggle change, no reload
__sieve.setPaused(bool)                    // escape hatch for the current page
```

Rule shapes (each has a unique `id`, a `filter`, and `on`: an array of route classes or `'*'`):

```js
{ id, filter, on, css: ['selector', ...] }                                   // tier 1: pure CSS, may use :has()
{ id, filter, on, match: 'selector', up: 'ancestor selector' }               // tier 2: find match, hide closest(up)
{ id, filter, on, match: 'selector', text: ['English', 'Español', ...], up } // tier 3: exact trimmed text of a small element, last resort
{ id, filter, on, behavior: 'name' }                                         // named function from the site pack
```

State lives on `<html>`: `data-sieve-f` (space-separated enabled filter ids), `data-sieve-r` (route class, or `blocked`), `data-sieve-paused`. Tier 1 compiles to one CSS rule per selector, inserted individually with `insertRule` inside `try/catch` (one bad selector drops only itself):

```css
html[data-sieve-f~="ig.reels"][data-sieve-r="home"]:not([data-sieve-paused]) a[href="/reels/"] { display: none !important }
```

Tiers 2 and 3 set `data-sieve-hide="<filter>"` on the chosen ancestor; one static rule hides `[data-sieve-hide~=F]` while `F` is enabled. Toggling a filter is therefore only an attribute change.

Route handling in JS: on boot and whenever `location.pathname + location.search` changes (checked inside the `MutationObserver` callback, on `popstate`, `hashchange`, `pageshow`, and a 400 ms timer as a fallback), classify with `config.routes`, set `data-sieve-r`, post `route`. If the route is blocked, set `data-sieve-r="blocked"` (CSS: `body { visibility: hidden }`), and if Swift has not navigated within 1500 ms, call `location.replace(config.home)` so the curtain can never stick.

JS -> Swift, via `webkit.messageHandlers.sieve.postMessage(obj)`. Only these shapes, only pathnames (never query strings, text, attribute values or element content):

```js
{ v:1, type:'ready',    path }
{ v:1, type:'route',    path, cls, blocked }
{ v:1, type:'tripped',  path, reason, rule }   // reason: 'emptyMain' | 'ruleError' | 'guard'
{ v:1, type:'behavior', id, ok }
{ v:1, type:'stats',    counts: { ruleId: n } } // only when config.debug; counts of matched elements, nothing else
```

Swift accepts a message only if `message.frameInfo.isMainFrame` and the frame's host is in `site.appHosts`. Swift -> JS: only the three `ScriptBuilder` call strings, evaluated in the `sieve` world. The app never evaluates JS that returns page data, never touches `httpCookieStore`, and logs nothing in release builds (DEBUG logs use paths only).

### Site rules to implement (file `instagram.js`, `x.js`)

Instagram:

| Rule | Tier | Selector / behaviour | Status |
|---|---|---|---|
| `ig.reels` tab | 1 | `a[href="/reels/"]`, `on:'*'` (so not on auth, settings or dm; there the tab stays visible but tapping it is route-blocked) | [V incidental] |
| `ig.reels` pin | behavior | on class `reel`: lock vertical scroll of the reel scroller (`overflow:hidden`, cancel vertical `touchmove`/`wheel` on it), hide every sibling reel after the first; Swift pin reload is the backstop | [U] |
| `ig.feedReels` | 1 | class `home`: `article:has(a[href*="/reel/"])` | [U] |
| `ig.explore` | 1 | class `explore`: `main a[href*="/p/"]`, `main a[href*="/reel/"]` (tiles go, search field and account results stay) | [U] |
| `ig.suggested` accounts | 2 | class `home`: match `a[href^="/explore/people"]`, up `article, section, li` | [U] |
| `ig.suggested` posts | 3 | class `home`: text `Suggested for you`, `Suggested posts`, `Sugerencias para ti`, `Publicaciones sugeridas`, up `article` | [U] |
| `ig.followingFeed` | route | rewrite in the route table | [U] |
| `ig.nags` | 2 + nav | match `a[href*="apps.apple.com"], a[href*="itunes.apple.com"], a[href^="instagram://"]`, up `[role="dialog"], [role="banner"]`; app-store navigations are cancelled in Swift regardless | [U] DOM, [V] nav |

X (each row lists new-client selector, then legacy selector):

| Rule | Tier | Selector / behaviour | Status |
|---|---|---|---|
| `x.forYou` prefer Following | behavior | class `home`: find `[data-pinned-timeline="following"]`, else the second `[role="tab"]` in the first `[role="tablist"]`; if not `aria-selected="true"`, click it. Max 3 tries in 3 s, then post `behavior ok:false` | [V] attribute exists in new client; legacy [U] |
| `x.forYou` hide tab | 1 | `[data-pinned-timeline="for-you"]`; legacy: `[role="tablist"] > [role="presentation"]:first-child` on class `home` | [U] |
| `x.forYou` curtain | 1 + JS | class `home`, until the behaviour reports or 3 s pass: `main section { visibility: hidden }`; always lifted at 3 s | [U] |
| `x.explore` tab | 1 | `a[href="/explore"]` | [U] |
| `x.whoToFollow` | 1 | classes `home`, `post`, `profile`: `[data-testid="cellInnerDiv"]:has([data-testid="UserCell"])`, `[data-testid="cellInnerDiv"]:has(a[href^="/i/connect_people"])`; new client: tier 2 on `a[href^="/i/connect_people"]`, up `section, li, article` | [U] |
| `x.promoted` | 1 + 3 | `[data-testid="cellInnerDiv"]:has([data-testid="placementTracking"] article)`; tier 3 text `Ad`, `Anuncio`, `Promoted`, `Promocionado`, up `article` | [U] |
| `x.immersive` | behavior + pin | on class `media`: lock vertical scroll as for reels; Swift pin reload is the backstop | [U] |
| `x.nags` | 2 + nav | `[data-testid="BottomBar"]`; match `a[href*="apps.apple.com"]`, up `[role="dialog"], [data-bottom-bar]`; custom schemes cancelled in Swift | [U] DOM, [V] nav |

Localisation: tiers 1 and 2 use only hrefs, roles and data attributes, so they are language-independent. Tier 3 lists English and Spanish strings and is used only where no structural hook is known.

## 6. Failing safely, and no flashing

1. **Route scoping.** Classes `auth` and `settings` never receive any rule, even `on:'*'`. Class `dm` receives only rules that name `dm` explicitly (v1: none). So a stale selector cannot touch login or messages.
2. **Only `display:none` on specific matches.** No rule may name `html`, `body`, `main`, `[role="main"]`, `nav`, `form`, `input`, `textarea` or `[contenteditable]` as the hidden element; `register` rejects such rules.
3. **Ancestor guard (tiers 2, 3).** Refuse to hide an element that is or contains `main`, `[role="main"]`, `nav`, a form control, the focused element, or more than 3 `article` elements. Refusal posts `tripped/guard` and disables that rule for the page.
4. **Per-rule isolation.** Every rule runs in `try/catch`; a rule that throws twice is disabled for the page (`tripped/ruleError`).
5. **Watchdog.** 4 s after each route settles on a non-blocked route: if `main, [role="main"]` (or `body` if neither exists) has a rendered height under 50 px while the document is complete, set `data-sieve-paused` (all rules stop at once) and post `tripped/emptyMain`. Geometry only; no text is read.
6. **Timeouts on every curtain**: blocked-route curtain 1.5 s, For You curtain 3 s.
7. **User escape hatch.** The app menu has "Pause filters on this page" (`setPaused(true)` until the next full load), and a `tripped` message shows a small banner saying filters are paused with a "Resume" button. Settings toggles let any single filter be turned off for good.
8. **Flashing.** The style element and `<html>` attributes exist before the first paint (document start, verified to precede `<body>`). Tier 2/3 work is done synchronously inside the `MutationObserver` callback, scanning only added subtrees, so nodes are hidden before the frame they would appear in; no `requestAnimationFrame` or debounce on the hide path. Blocked full navigations are cancelled before any load.

## 7. WKWebView practicalities (App shell)

- **Data store**: `WKWebsiteDataStore(forIdentifier: site.dataStoreID)` per site; persistent and isolated between sites. "Sign out and clear data" calls `removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)` on that store, then loads `homeURL`, after a confirmation alert.
- **One web view per site**, created lazily, kept alive while the app runs so switching sites is instant.
- **User agent**: leave `customUserAgent` unset; set `configuration.applicationNameForUserAgent = "Version/<osMajor>.<osMinor> Mobile/15E148 Safari/604.1"` so the string matches Mobile Safari on the same OS, as third-party iOS browsers do. It describes the real engine. It is not used to get past sign-in providers that forbid embedded views (see SSO). Risk noted in section 11.
- **Popups / `target=_blank`**: `createWebViewWith` always returns `nil` and runs the URL through `NavigationPolicy.decide` with `opensNewWindow: true` (in-app URLs load in the same view, others open externally). Flows that need `window.opener` are unsupported by design.
- **Universal links**: programmatic `load(_:)` never triggers them. `.reloadInPlace(url)` is implemented as `decisionHandler(.cancel)` followed by `webView.load(URLRequest(url:))`. Custom schemes are cancelled.
- **External links**: `.openExternally` -> `UIApplication.shared.open(url)`; `.switchSite` -> select the other site and load the URL there (so an Instagram link inside X does not launch the native app).
- **`.notice("sso")`**: cancel and show an alert explaining that only the site's own login form is supported.
- **Uploads and camera**: file inputs work without delegate code. Info.plist: `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSPhotoLibraryAddUsageDescription` (long-press "save image" crashes without it), each with a plain sentence in en and es. `requestMediaCapturePermissionFor` returns `.prompt` for `appHosts`, `.deny` otherwise.
- **Media**: `allowsInlineMediaPlayback = true`, `mediaTypesRequiringUserActionForPlayback = .audio`, `allowsPictureInPictureMediaPlayback = true`. No background-audio mode.
- **Gestures**: `allowsBackForwardNavigationGestures = true`. Menu also has Back, Reload, Home.
- **Keyboard**: the container uses `.ignoresSafeArea(.keyboard)` (WebKit resizes its own visual viewport; SwiftUI avoidance would double it); `scrollView.keyboardDismissMode = .interactive`.
- **Process termination**: `webViewWebContentProcessDidTerminate` -> `reload()`; a second termination within 10 s shows a native error view with Retry. On foreground, a web view whose `url` is nil loads `homeURL`.
- **Load failures**: `didFailProvisionalNavigation` (except cancellations, code -999) shows the same error view.
- **Dark mode**: not forced. `isOpaque = false`, `backgroundColor` and `underPageBackgroundColor` = `.systemBackground` to avoid a white flash; native chrome follows the system.
- **JS dialogs**: implement alert / confirm / prompt panels with `UIAlertController` (they are silently dropped otherwise).
- **Other**: `isInspectable = true` in DEBUG only; responses WebKit cannot display are cancelled (no downloads in v1); `limitsNavigationsToAppBoundDomains` stays false.
- **Route enforcement**: `SiteCoordinator` observes `webView.url` (KVO) and also handles `route` messages; both call `decideSameDocument` and apply `.redirect` with `load`, `.reloadInPlace` with `load`. A blocked route shows a 2 s toast naming the filter.
- **Settings changes**: `SettingsStore.onChange` -> rebuild `BridgeConfig`, replace the user script (`removeAllUserScripts` + add) for future loads, and evaluate `updateCall` in the live page.
- **UI**: a 44 pt top bar via `safeAreaInset(edge: .top)` with a two-segment site switcher and one menu button (Back, Reload, Home, Search X when on X, Pause filters on this page, Settings). No bottom bar, since both sites draw their own. Settings: one section per site with a toggle per `FilterCatalog` entry, "Sign out and clear data", and a Diagnostics screen (debug toggle; shows the last `stats` counts per rule id, last `tripped` reason, current route class).

## 8. Tests (no account needed)

| Suite | Runs on | Covers | Command (owner) |
|---|---|---|---|
| `SieveCoreTests` | macOS, `swift test`, seconds | route tables for both sites as data-driven cases (allow / block / rewrite / external / auth / switch site / custom scheme / loop guard / pin); settings persistence in a throwaway `UserDefaults` suite; `BridgeMessage` rejects malformed, unknown-key and oversized bodies; `BridgeConfig` JSON keys; `ScriptBuilder` output passes `JSCheckScriptSyntax` | `cd "$ROOT/Packages/SieveCore" && swift test --scratch-path $S/spm-core --filter SieveCoreTests` (C) |
| `FilterTests` | macOS WKWebView, `swift test` | fixtures loaded with `loadHTMLString(baseURL: site URL)` and the real `ScriptBuilder` script; asserts computed `display` and received messages | `swift test --scratch-path $S/spm-filters --filter FilterTests` (F); splittable with `--filter InstagramFilterTests`, `XFilterTests`, `EngineSafetyTests`, each with its own `--scratch-path` if run at once |
| `SieveAppTests` | iOS simulator, hosted by the app | the real `WebViewFactory` configuration: UA ends in `Safari/604.1`; a fixture is filtered on iOS WebKit; a fixture `pushState` to a blocked route is redirected; custom-scheme and app-store navigations are cancelled; `DataManager` clears a value the fixture stored in `localStorage` | `cd "$ROOT" && xcodegen generate && xcodebuild test -project Sieve.xcodeproj -scheme Sieve -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath $S/dd-app -only-testing:SieveAppTests CODE_SIGNING_ALLOWED=NO` (A) |

Fixtures are hand-written minimal HTML that mimics structure only (hrefs, roles, data attributes, a few en/es labels); they contain no copied site code. Required fixtures: `ig-home` (nav bar, followed post, reel unit, suggested-accounts unit, suggested post in en and es), `ig-explore` (search input + tiles), `ig-dm` (thread list containing a `/reel/` link and a text input, must stay untouched), `ig-login` (form, with a deliberately matching `a[href="/reels/"]` that must stay visible), `ig-reel` (two stacked reels), `x-home-new` and `x-home-legacy` (tabs, cells, promoted cell, who-to-follow module), `x-status`, `x-login`, and `strict-csp` (CSP `style-src 'self'`).

`EngineSafetyTests` must prove: a rule with an invalid selector does not stop other rules; a rule whose `up` resolves to `main` is refused and reports `tripped/guard`; a rule set that empties `main` trips the watchdog and un-hides everything; auth and dm fixtures are unchanged with every filter on; toggling via `update` shows and hides without reload; a `pushState` in the fixture produces a `route` message and the blocked curtain lifts by itself when Swift does nothing.

Only the user can verify, after logging in themselves: every [U] selector above on real pages in both languages; which X client is served; whether `/reel/<id>/` is a single-reel view and whether a reel opened from a DM can still advance; whether `/?variant=following` works on mobile web; login, two-factor and challenge flows; Facebook login; uploads, camera and posting; DM typing with the keyboard; session survival across relaunch. Procedure: turn on Diagnostics, visit Home, a DM thread, a profile, and one reel on each site, and report the per-rule counts (numbers only) and any "filters paused" banner. Rules with zero matches get fixed in `instagram.js` / `x.js` only.

## 9. Work split

Two phases, three implementers. Core must finish first because the other two compile against it; after that Filters and App shell share no files.

**Phase 1 - Core (alone).** Writes everything marked C: package, all `SieveCore` Swift types exactly as in section 4, route tables, `SieveCoreTests`, `project.yml`, `.gitignore`, a stub `App/SieveApp.swift` that shows a `Text`, and stub resources: `engine.js` defining `__sieve` with no-op `register/update/setPaused` and a `boot` that posts `ready`; empty `instagram.js` / `x.js` that call `register` with no rules.
Acceptance: the `SieveCoreTests` command passes; at least 40 route cases per site including every row of section 4's tables; and this builds:
`cd "$ROOT" && xcodegen generate && xcodebuild build -project Sieve.xcodeproj -scheme Sieve -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath $S/dd-core CODE_SIGNING_ALLOWED=NO`

**Phase 2a - Filters.** Owns `Resources/*.js` and `Tests/FilterTests/**`. Implements section 5 and 6 and the fixtures. Does not touch Swift sources outside `Tests/FilterTests`, nor `project.yml`, nor `App/`. If the Swift contract seems wrong, report it instead of editing it.
Acceptance: the `FilterTests` command passes in under a minute; all `EngineSafetyTests` items in section 8 exist and pass; every rule in section 5 has at least one fixture that hides and one that must not; no rule uses a generated class name; `engine.js` contains no `fetch`, `XMLHttpRequest`, `WebSocket`, `sendBeacon`, `document.cookie`, `localStorage`, `innerText`/`textContent` reads outside tier-3 comparison, and posts only the five message shapes.

**Phase 2b - App shell.** Owns `App/**`, `AppTests/**`, and `project.yml` from now on. Implements section 7. Works against the stub JS (it only needs `ready`/`route` messages, which the test fixtures can post themselves through the handler). Does not touch `Packages/`.
Acceptance: the `SieveAppTests` command passes in about a minute after the first build; the app launches in the simulator and shows `https://www.instagram.com/` and `https://x.com/home` signed out (login pages) with no crash; toggles persist across relaunch; "Sign out and clear data" works; UI strings exist in en and es; no code reads cookies or page content; no `print`/`os_log` outside `#if DEBUG`.

**Integration (coordinator, after both).** Run all three test commands, then launch the app on the simulator and check signed-out behaviour by hand: `https://www.instagram.com/reels/` and `https://x.com/explore` typed through a debug "open URL" action redirect to home; login pages render unfiltered. Then hand to the user for the logged-in checks in section 8.

Parallel-build hygiene: each implementer uses only its own `--scratch-path` / `-derivedDataPath` under `$S` (`spm-core`, `spm-filters`, `dd-core`, `dd-app`); only App shell runs `xcodegen generate` in phase 2; only App shell uses the simulator in phase 2.

## 10. Deferred, kept open

- **Other platforms**: add a `Site` case, a route table and one `<site>.js`; nothing else is site-specific.
- **Screen Time locking**: a separate target later (needs the FamilyControls entitlement); no hook needed now.
- **App Store**: no private API is used; bundle id and name are placeholders; a privacy manifest and review of each site's terms would be needed first.
- **Network-level blocking** with `WKContentRuleList`, pull-to-refresh, downloads, third-party SSO.

## 11. Risks

1. **X markup is unknown for logged-in mobile web**, and X is mid-migration between two clients. Expect the first logged-in session to show unfiltered who-to-follow / promoted cells until selectors are calibrated. Route-level protection (Explore blocked, custom schemes, pins) does not depend on markup.
2. **Preferring Following on X relies on clicking a tab**; if it fails the user sees For You after a 3 s blank. Stated in the UI through a toast.
3. **Single reel from a DM**: both the `/reel/<id>/` rewrite and the scroll lock are unverified; the Swift pin (reload the original reel when the id changes) is the only markup-independent backstop and is visible as a reload.
4. **Instagram suggested posts** rest on text matching and on `?variant=following`; either may not hold on mobile web.
5. **Safari-equivalent user agent**: either site may still treat the view differently or show a challenge; the user completes any challenge themselves, and the app does nothing to avoid it.
6. **Both sites change markup without notice.** The design accepts this: filters degrade to "not hidden", never to a blank page, and fixes are confined to two JS files.
7. **Terms of the sites themselves**: modifying how a site renders in your own browser is personal use, but it is not something either site endorses; this matters before any public release.

## 12. Coordinator amendments (these override anything above)

1. **User agent**: leave WebKit's default. Do not set `applicationNameForUserAgent` or `customUserAgent`. This replaces the user-agent bullet in section 7, the "UA ends in `Safari/604.1`" test in section 8 (test instead that neither property is customised), and risk 5. Changing it is the user's decision.
2. **Redirect loop breaker** (Core owns the type, App shell uses it): add `struct RedirectLimiter` to `NavigationPolicy.swift` with `mutating func shouldApply(_ target: URL, now: Date) -> Bool`, returning false once the same target was applied 2 times within the last 10 s. `SiteCoordinator` consults one limiter per site before applying any policy `.redirect` or `.reloadInPlace` from a rewrite, block or pin (not user-tap reloads). When it returns false: for a rewrite or pin, allow the page; for a blocked route, load the site home once, and if that is also refused, show the native error view with Retry. Reason: the sites may rewrite `/reel/<id>/` back to `/reels/<id>/`, or drop `?variant=following`.
3. **JS fallback for blocked routes** (`location.replace(config.home)`) runs at most once per 10 s per page; after that it only lifts the curtain.
4. **Rewrites never run on same-document changes**, only on full navigations, as `decideSameDocument` already implies. Cover this with a test.
5. Nobody logs in, creates an account, or uses the built-in browser pane or the user's Chrome. Nobody commits or initialises git.

## 13. Core deviations

Phase 1 is implemented as in section 4 except for these fixes:

1. **`RouteRule` has three more optional fields**: `rewrittenBy`, `unlessQuery`, `pinnedBy`. With only `blockedBy`, JS would have treated the `/reels/<id>/` rewrite as a blocked route. JS needs only `pattern`, `cls` and `blockedBy`. Patterns are matched against `location.pathname` alone, never the query.
2. **Loop guard changed.** Returning `.allow` when the target equals `currentURL` would load `/explore` when tapped from `/home`. Now a blocked route whose target is the current page returns `.cancel`, and a rewrite always redirects (otherwise Home, pressed on `/?variant=following`, would load the unfiltered feed). `RedirectLimiter` breaks real loops.
3. **New windows**: own-host and `authHosts` URLs return `.reloadInPlace`, since `.allow` loads nothing when `createWebViewWith` returns nil. `about:`, `blob:` and `data:` return `.allow` in place and `.cancel` for a new window.
4. **Foreign hosts**: `classify`, `isBlocked` and `pinKey` ignore URLs outside `appHosts`. The user script also does nothing there, so `window.__sieve` is undefined on a Facebook login page. `userScriptSource` wraps engine, site pack and boot in one function, so `engine.js` must assign `window.__sieve` explicitly.
5. **Patterns tightened** to end in `(/|$)` where a prefix would match a username (`/searchlight`, `/popularguy`) or miss a missing trailing slash (`/direct`, `/reels/audio`). `/` on X is `other`, not `profile`.
6. **`BridgeMessage`** also rejects paths containing `?` or `#`, unknown `reason` values and negative or fractional counts. `rule` may be null or absent.
7. **`Package.swift` already declares the `FilterTests` target** with `.copy("Fixtures")`. `Tests/FilterTests/Harness.swift` and `Fixtures/placeholder.txt` are placeholders for Filters to replace.

## 14. First signed-in check (2026-12-23, iOS simulator)

- **X refuses the default web view after the sign-in attempt.** `/`, `/X`, `/notifications` and `/home` were each redirected to an `x-safari-https:` address (read on `/home`: `x-safari-https://redirect.x.com/home`). Without cookies the same pages load. Sieve now shows an explanation and an "Open in Safari" button. The user then approved identifying as Safari **on X only** (`applicationNameForUserAgent`, overriding section 12 for X). Result: no Safari redirect, but a Cloudflare "Verify you are human" check. Only the user completes it; the app does nothing to avoid it.
- **X system pages**: unknown `/i/...` paths are now `other` (no filters) instead of `profile`. Bookmarks, lists, communities and `/i/user` stay `profile`.
- **Instagram, seen working**: Following feed, Reels tab hidden, `/reels/` blocked, Explore tiles hidden, a Reel opened from a profile shows as a single post.
- **Instagram, fixed**: `ig.nags.bar` (the "Use the app" bar is a button, not a link); Explore's leftover spinner.
- **Still unverified**: every X rule on signed-in pages, `pinReel` on a real pager, suggested accounts and posts, Spanish labels.
- Diagnostics shows the last refused address, without its query.

### X, signed in (2026-12-23, after the user completed the Cloudflare check)

X loads and stays signed in with the Safari identity, across several app relaunches. Checked by looking and scrolling only.

| Filter | Result |
|---|---|
| For You | Home opens on Following; the tab is hidden |
| Explore | Button hidden; `/explore` goes to Home; search still works |
| Ads | A promoted post in Home was hidden, and came back when filters were paused |
| Who to follow | The whole block on a profile was hidden, heading included |
| One video at a time | **Was broken, fixed.** The player's address is `/<user>/status/<id>/mediaViewer`, which was classed as a post, so the pin never started. Two swipes now stay on the same video, and Back works |
| App prompts | None appeared. `BottomBar` matched an empty, zero-size box |

Second pass, same day, with a temporary counting probe (removed afterwards):

- Ads: Home, two searches and the replies under a post had 19 ads, all caught by `x.promoted.cell`; none visible. Two profiles had none. A longer Home scroll (170 posts) had 17 more, also all hidden.
- Who to follow: both profiles had one block, hidden. Its heading has a height only while it is below the screen, before its first account is added.
- X showed no account suggestions in Home or under the post, so those two places are still untested.
- End of a video: with filters paused X moves to the next video by itself. With the pin on, the video stops at its end, the pager stays put and the next video does not start.

Still unverified on X: Who to follow in Home and under posts; the text-label ad rule; app prompts.

Seen once, not reproduced: X's profile header sat partway down the page after scrolling while the page was still loading. Cause unknown.

## 15. Links and Shortcuts (2026-12-24)

- **Paste button** (top bar, left): the system `PasteButton`, so there is no permission prompt and the clipboard is read only on a tap. `SiteLinks.target(in:)` takes the first Instagram or X link in the text. The navigation policy still applies, so a link to a blocked page goes Home.
- **Shortcuts action** `OpenSiteIntent` ("Open Site"): shows Instagram or X without reloading the page that is already there. Meant for an automation that runs when the real app opens.
- **X hang fixed**: loading a new X page over an open one left it on the splash screen for good. The log shows the old page being kept for Back with its shared worker suspended, and the new page then never finishing. X loads started by the app now use `location.replace`, so the old page is not kept. Cost: Back no longer returns to the page that was open before a paste, a search or Home. Instagram did not hang and keeps ordinary loads.
- **Signing**: a free Apple ID covers all of this. A real block screen needs the Family Controls capability, which needs a paid team.

## 16. First run on the iPhone (2026-12-24)

- **X sent the app to Safari when signed out.** Its page code runs an in-app browser check for signed-out visitors that goes beyond the user agent, and skips it on its sign-in paths. Sieve does not try to pass the check: the first time X asks for Safari, it opens `/i/flow/login`; if X asks again, the "won't open" screen appears.
- **Keyboard**: the floating field bar covered Instagram's message field, so the web view no longer shows it. Dragging down onto the keyboard closes it instead (`SiteWebView`).
- **Chat header**: the page now shrinks when the keyboard opens (no `.ignoresSafeArea(.keyboard)`). At full height WebKit scrolled the whole page up and Instagram's chat header left the screen.
- Installed with a free personal team (set in `Config/Local.xcconfig`); the profile lasts 7 days.
- **Instagram opens on its normal Home**: `ig.followingFeed` is now off by default (the user's decision), because `/?variant=following` has no stories. The toggle stays in Settings.
- **Instagram ads**: there was no such filter. `ig.ads` hides a post in Home whose label is exactly "Ad" (or the other listed words). Checked signed in, in the simulator, English interface: 3 ads hidden in a short scroll, stories visible. Spanish labels are guesses; ads inside stories are not covered.
- **Name and colour (the user's decision)**: the app is shown as "nel", with a burnt orange accent (#B8400A, #FFA063 in dark mode). Code, scheme and bundle ID keep the name Sieve: changing the ID would make iOS treat it as another app and lose the logins.
