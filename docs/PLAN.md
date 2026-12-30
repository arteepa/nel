# nel - implementation plan and field notes

Later sections override earlier ones.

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
| Name / bundle id | `Nel`, `local.nel.app` (placeholder, no relation to any existing product) |
| Minimum iOS | 18.0 (needs `WKWebsiteDataStore(forIdentifier:)` iOS 17 [V: SDK header], `@Observable`, CSS `:has()`); built with Xcode 27.2 |
| Language | Swift, language mode 5 (avoids Swift 6 strict-concurrency friction with WebKit delegates); SwiftUI + `UIViewRepresentable` around `WKWebView` (not the newer SwiftUI `WebView`, which lacks the UI-delegate hooks we need) |
| Project | `xcodegen` is installed at `/opt/homebrew/bin/xcodegen` [V]. `project.yml` is the source of truth; `Nel.xcodeproj` is generated, never hand-edited. Fallback if xcodegen ever fails: hand-written project with file-system-synchronized groups |
| Structure | Local Swift package `NelCore` (pure logic + JS resources, testable with `swift test` on macOS in seconds) + thin app target |
| Filtering | One user script per site, injected at document start, main frame only, in an isolated `WKContentWorld` named `nel`. It injects one `<style>` and drives it with attributes on `<html>`. Swift owns navigation rules. No page-world code, no `WKContentRuleList` in v1 |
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

The filters are no longer in `instagram.js` and `x.js`: see section 17.

Owners: **C** = Core, **F** = Filters, **A** = App shell. Nobody edits a file they do not own.

```
project.yml                                   C in phase 1, then A
.gitignore                                    C   (Nel.xcodeproj, .build, DerivedData)
Packages/NelCore/
  Package.swift                               C   (platforms iOS 18, macOS 15; resources; swiftLanguageModes [.v5])
  Sources/NelCore/
    Site.swift  Filters.swift  SettingsStore.swift             C
    NavigationPolicy.swift  RouteTables.swift                   C
    Bridge.swift  ScriptBuilder.swift                           C
    Resources/engine.js  instagram.js  x.js                     C writes stubs in phase 1, then F
  Tests/NelCoreTests/*.swift                C
  Tests/FilterTests/                          F
    Harness.swift  EngineSafetyTests.swift  InstagramFilterTests.swift  XFilterTests.swift
    Fixtures/ig-*.html  x-*.html
App/                                          C writes a 10-line NelApp.swift stub in phase 1, then A owns the folder
  NelApp.swift  RootView.swift  TopBar.swift
  SiteSession.swift  WebViewFactory.swift  SiteCoordinator.swift  WebViewContainer.swift
  SettingsView.swift  DiagnosticsView.swift  DataManager.swift  Toast.swift
  Localizable.xcstrings (en, es)  Assets.xcassets
AppTests/WebShellTests.swift                  A   (hosted by the app, runs on the simulator)
```

`project.yml`: app target `Nel` (sources `App/`, package dependency `NelCore`, deployment target 18.0, iPhone only, generated Info.plist with the keys in section 7), unit-test bundle `NelAppTests` (sources `AppTests/`, host app `Nel`), scheme `Nel` that builds the app and runs `NelAppTests`.

## 4. Swift contract (`NelCore`, all `public`)

The catalog, the route tables and the rules now come from `filters.json`, and the types that read them take a `FilterSet`: see section 17.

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
    static let worldName = "nel", handlerName = "nel"
    static func userScriptSource(config: BridgeConfig) throws -> String   // engine.js + <site>.js + "__nel.boot(<json>);"
    static func updateCall(config: BridgeConfig) -> String                // "window.__nel&&__nel.update(<json>);"
    static func pauseCall(_ paused: Bool) -> String                       // "window.__nel&&__nel.setPaused(true|false);"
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

The rules are now data in `filters.json`, with the same shapes written as JSON, and named behaviours live in `engine.js`: see section 17.

Isolated-world global `window.__nel` (file `engine.js`, no dependencies, ES2020):

```js
__nel.register(site, rules, behaviors)   // called by instagram.js / x.js
__nel.boot(config)                       // once, at document start
__nel.update(config)                     // live toggle change, no reload
__nel.setPaused(bool)                    // escape hatch for the current page
```

Rule shapes (each has a unique `id`, a `filter`, and `on`: an array of route classes or `'*'`):

```js
{ id, filter, on, css: ['selector', ...] }                                   // tier 1: pure CSS, may use :has()
{ id, filter, on, match: 'selector', up: 'ancestor selector' }               // tier 2: find match, hide closest(up)
{ id, filter, on, match: 'selector', text: ['English', 'Español', ...], up } // tier 3: exact trimmed text of a small element, last resort
{ id, filter, on, behavior: 'name' }                                         // named function from the site pack
```

State lives on `<html>`: `data-nel-f` (space-separated enabled filter ids), `data-nel-r` (route class, or `blocked`), `data-nel-paused`. Tier 1 compiles to one CSS rule per selector, inserted individually with `insertRule` inside `try/catch` (one bad selector drops only itself):

```css
html[data-nel-f~="ig.reels"][data-nel-r="home"]:not([data-nel-paused]) a[href="/reels/"] { display: none !important }
```

Tiers 2 and 3 set `data-nel-hide="<filter>"` on the chosen ancestor; one static rule hides `[data-nel-hide~=F]` while `F` is enabled. Toggling a filter is therefore only an attribute change.

Route handling in JS: on boot and whenever `location.pathname + location.search` changes (checked inside the `MutationObserver` callback, on `popstate`, `hashchange`, `pageshow`, and a 400 ms timer as a fallback), classify with `config.routes`, set `data-nel-r`, post `route`. If the route is blocked, set `data-nel-r="blocked"` (CSS: `body { visibility: hidden }`), and if Swift has not navigated within 1500 ms, call `location.replace(config.home)` so the curtain can never stick.

JS -> Swift, via `webkit.messageHandlers.nel.postMessage(obj)`. Only these shapes, only pathnames (never query strings, text, attribute values or element content):

```js
{ v:1, type:'ready',    path }
{ v:1, type:'route',    path, cls, blocked }
{ v:1, type:'tripped',  path, reason, rule }   // reason: 'emptyMain' | 'ruleError' | 'guard'
{ v:1, type:'behavior', id, ok }
{ v:1, type:'stats',    counts: { ruleId: n } } // only when config.debug; counts of matched elements, nothing else
```

Swift accepts a message only if `message.frameInfo.isMainFrame` and the frame's host is in `site.appHosts`. Swift -> JS: only the three `ScriptBuilder` call strings, evaluated in the `nel` world. The app never evaluates JS that returns page data, never touches `httpCookieStore`, and logs nothing in release builds (DEBUG logs use paths only).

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
5. **Watchdog.** 4 s after each route settles on a non-blocked route: if `main, [role="main"]` (or `body` if neither exists) has a rendered height under 50 px while the document is complete, set `data-nel-paused` (all rules stop at once) and post `tripped/emptyMain`. Geometry only; no text is read.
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
- **UI**: a 44 pt top bar via `safeAreaInset(edge: .top)` with the wordmark on the left (changed 2026-12-29: it replaced the paste button of section 15), the current site's name, which opens the list of sites (changed 2026-12-25: a segmented control cut names off from the fourth site), and one menu button (Back, Reload, Home, Search X when on X, Pause filters on this page, Settings). No bottom bar, since both sites draw their own. Settings: one section per site with a toggle per `FilterCatalog` entry, "Sign out and clear data", and a Diagnostics screen (debug toggle; shows the last `stats` counts per rule id, last `tripped` reason, current route class).

## 8. Tests (no account needed)

| Suite | Runs on | Covers | Command (owner) |
|---|---|---|---|
| `NelCoreTests` | macOS, `swift test`, seconds | route tables for both sites as data-driven cases (allow / block / rewrite / external / auth / switch site / custom scheme / loop guard / pin); settings persistence in a throwaway `UserDefaults` suite; `BridgeMessage` rejects malformed, unknown-key and oversized bodies; `BridgeConfig` JSON keys; `ScriptBuilder` output passes `JSCheckScriptSyntax` | `cd "$ROOT/Packages/NelCore" && swift test --scratch-path $S/spm-core --filter NelCoreTests` (C) |
| `FilterTests` | macOS WKWebView, `swift test` | fixtures loaded with `loadHTMLString(baseURL: site URL)` and the real `ScriptBuilder` script; asserts computed `display` and received messages | `swift test --scratch-path $S/spm-filters --filter FilterTests` (F); splittable with `--filter InstagramFilterTests`, `XFilterTests`, `EngineSafetyTests`, each with its own `--scratch-path` if run at once |
| `NelAppTests` | iOS simulator, hosted by the app | the real `WebViewFactory` configuration: UA ends in `Safari/604.1`; a fixture is filtered on iOS WebKit; a fixture `pushState` to a blocked route is redirected; custom-scheme and app-store navigations are cancelled; `DataManager` clears a value the fixture stored in `localStorage` | `cd "$ROOT" && xcodegen generate && xcodebuild test -project Nel.xcodeproj -scheme Nel -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath $S/dd-app -only-testing:NelAppTests CODE_SIGNING_ALLOWED=NO` (A) |

Fixtures are hand-written minimal HTML that mimics structure only (hrefs, roles, data attributes, a few en/es labels); they contain no copied site code. Required fixtures: `ig-home` (nav bar, followed post, reel unit, suggested-accounts unit, suggested post in en and es), `ig-explore` (search input + tiles), `ig-dm` (thread list containing a `/reel/` link and a text input, must stay untouched), `ig-login` (form, with a deliberately matching `a[href="/reels/"]` that must stay visible), `ig-reel` (two stacked reels), `x-home-new` and `x-home-legacy` (tabs, cells, promoted cell, who-to-follow module), `x-status`, `x-login`, and `strict-csp` (CSP `style-src 'self'`).

`EngineSafetyTests` must prove: a rule with an invalid selector does not stop other rules; a rule whose `up` resolves to `main` is refused and reports `tripped/guard`; a rule set that empties `main` trips the watchdog and un-hides everything; auth and dm fixtures are unchanged with every filter on; toggling via `update` shows and hides without reload; a `pushState` in the fixture produces a `route` message and the blocked curtain lifts by itself when Swift does nothing.

Only the user can verify, after logging in themselves: every [U] selector above on real pages in both languages; which X client is served; whether `/reel/<id>/` is a single-reel view and whether a reel opened from a DM can still advance; whether `/?variant=following` works on mobile web; login, two-factor and challenge flows; Facebook login; uploads, camera and posting; DM typing with the keyboard; session survival across relaunch. Procedure: turn on Diagnostics, visit Home, a DM thread, a profile, and one reel on each site, and report the per-rule counts (numbers only) and any "filters paused" banner. Rules with zero matches get fixed in `instagram.js` / `x.js` only.

## 9. Work split

Two phases, three implementers. Core must finish first because the other two compile against it; after that Filters and App shell share no files.

**Phase 1 - Core (alone).** Writes everything marked C: package, all `NelCore` Swift types exactly as in section 4, route tables, `NelCoreTests`, `project.yml`, `.gitignore`, a stub `App/NelApp.swift` that shows a `Text`, and stub resources: `engine.js` defining `__nel` with no-op `register/update/setPaused` and a `boot` that posts `ready`; empty `instagram.js` / `x.js` that call `register` with no rules.
Acceptance: the `NelCoreTests` command passes; at least 40 route cases per site including every row of section 4's tables; and this builds:
`cd "$ROOT" && xcodegen generate && xcodebuild build -project Nel.xcodeproj -scheme Nel -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath $S/dd-core CODE_SIGNING_ALLOWED=NO`

**Phase 2a - Filters.** Owns `Resources/*.js` and `Tests/FilterTests/**`. Implements section 5 and 6 and the fixtures. Does not touch Swift sources outside `Tests/FilterTests`, nor `project.yml`, nor `App/`. If the Swift contract seems wrong, report it instead of editing it.
Acceptance: the `FilterTests` command passes in under a minute; all `EngineSafetyTests` items in section 8 exist and pass; every rule in section 5 has at least one fixture that hides and one that must not; no rule uses a generated class name; `engine.js` contains no `fetch`, `XMLHttpRequest`, `WebSocket`, `sendBeacon`, `document.cookie`, `localStorage`, `innerText`/`textContent` reads outside tier-3 comparison, and posts only the five message shapes.

**Phase 2b - App shell.** Owns `App/**`, `AppTests/**`, and `project.yml` from now on. Implements section 7. Works against the stub JS (it only needs `ready`/`route` messages, which the test fixtures can post themselves through the handler). Does not touch `Packages/`.
Acceptance: the `NelAppTests` command passes in about a minute after the first build; the app launches in the simulator and shows `https://www.instagram.com/` and `https://x.com/home` signed out (login pages) with no crash; toggles persist across relaunch; "Sign out and clear data" works; UI strings exist in en and es; no code reads cookies or page content; no `print`/`os_log` outside `#if DEBUG`.

**Integration (coordinator, after both).** Run all three test commands, then launch the app on the simulator and check signed-out behaviour by hand: `https://www.instagram.com/reels/` and `https://x.com/explore` typed through a debug "open URL" action redirect to home; login pages render unfiltered. Then hand to the user for the logged-in checks in section 8.

Parallel-build hygiene: each implementer uses only its own `--scratch-path` / `-derivedDataPath` under `$S` (`spm-core`, `spm-filters`, `dd-core`, `dd-app`); only App shell runs `xcodegen generate` in phase 2; only App shell uses the simulator in phase 2.

## 10. Deferred, kept open

- **Other platforms**: add a `Site` case, a route table and one `<site>.js`; nothing else is site-specific.
- **Screen Time locking**: done in section 23.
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
4. **Foreign hosts**: `classify`, `isBlocked` and `pinKey` ignore URLs outside `appHosts`. The user script also does nothing there, so `window.__nel` is undefined on a Facebook login page. `userScriptSource` wraps engine, site pack and boot in one function, so `engine.js` must assign `window.__nel` explicitly.
5. **Patterns tightened** to end in `(/|$)` where a prefix would match a username (`/searchlight`, `/popularguy`) or miss a missing trailing slash (`/direct`, `/reels/audio`). `/` on X is `other`, not `profile`.
6. **`BridgeMessage`** also rejects paths containing `?` or `#`, unknown `reason` values and negative or fractional counts. `rule` may be null or absent.
7. **`Package.swift` already declares the `FilterTests` target** with `.copy("Fixtures")`. `Tests/FilterTests/Harness.swift` and `Fixtures/placeholder.txt` are placeholders for Filters to replace.

## 14. First signed-in check (2026-12-23, iOS simulator)

- **X refuses the default web view after the sign-in attempt.** `/`, `/X`, `/notifications` and `/home` were each redirected to an `x-safari-https:` address (read on `/home`: `x-safari-https://redirect.x.com/home`). Without cookies the same pages load. nel now shows an explanation and an "Open in Safari" button. The user then approved identifying as Safari **on X only** (`applicationNameForUserAgent`, overriding section 12 for X). Result: no Safari redirect, but a Cloudflare "Verify you are human" check. Only the user completes it; the app does nothing to avoid it.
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

- **Paste button** (top bar, left; removed 2026-12-29 with `SiteLinks.target(in:)`, and the wordmark took its place): the system `PasteButton`, so there is no permission prompt and the clipboard is read only on a tap. `SiteLinks.target(in:)` takes the first Instagram or X link in the text. The navigation policy still applies, so a link to a blocked page goes Home.
- **Shortcuts action** `OpenSiteIntent` ("Open Site"): shows Instagram or X without reloading the page that is already there. Meant for an automation that runs when the real app opens.
- **X hang fixed**: loading a new X page over an open one left it on the splash screen for good. The log shows the old page being kept for Back with its shared worker suspended, and the new page then never finishing. X loads started by the app now use `location.replace`, so the old page is not kept. Cost: Back no longer returns to the page that was open before a paste, a search or Home. Instagram did not hang and keeps ordinary loads.
- **Signing**: a free Apple ID covers all of this. A real block screen needs the Family Controls capability, which needs a paid team.

## 16. First run on the iPhone (2026-12-24)

- **X sent the app to Safari when signed out.** Its page code runs an in-app browser check for signed-out visitors that goes beyond the user agent, and skips it on its sign-in paths. nel does not try to pass the check: the first time X asks for Safari, it opens `/i/flow/login`; if X asks again, the "won't open" screen appears.
- **Keyboard**: the floating field bar covered Instagram's message field, so the web view no longer shows it. Dragging down onto the keyboard closes it instead (`SiteWebView`).
- **Chat header**: the page now shrinks when the keyboard opens (no `.ignoresSafeArea(.keyboard)`). At full height WebKit scrolled the whole page up and Instagram's chat header left the screen.
- **Reply to a story** (2026-12-28): stories are the exception and keep the full height. A story does not get shorter with the page, so in the shrunken page its top was cut off and the reply field sat under the keyboard. At full height WebKit scrolls the field into view, as in Safari. Reproduced and checked in the simulator with a hand-written page.
- Installed with a free personal team (set in `Config/Local.xcconfig`); the profile lasts 7 days.
- **Instagram opens on its normal Home**: `ig.followingFeed` is now off by default (the user's decision), because `/?variant=following` has no stories. The toggle stays in Settings.
- **Instagram ads**: there was no such filter. `ig.ads` hides a post in Home whose label is exactly "Ad" (or the other listed words). Checked signed in, in the simulator, English interface: 3 ads hidden in a short scroll, stories visible. Spanish labels are guesses; ads inside stories are not covered.
- **Name and look (the user's decision)**: the app, its code, scheme and package are called nel. The icon is "nel" in Unbounded ExtraBold, orange (#FFA063) on near black (#141416). The interface is always dark with the same orange as accent; the sites still follow the iPhone's light or dark setting. The default bundle ID is `local.nel.app`. A phone that already has the app must keep the ID it was installed with (set it in `Config/Local.xcconfig`): iOS treats a new ID as another app and the logins are lost.

## 17. Over-the-air filter updates (designed 2026-12-25, built in the same change as this text)

Both sites change their markup without notice, and reinstalling is costly (a free Apple account expires every 7 days). The app downloads its filters as a signed data file, checks it against fixed limits, and uses it from the next page load. With no public keys in the app, updates are off: nothing would verify, so it makes no request.

### What is updated

Data only, never downloaded JavaScript. The script runs inside signed-in pages: downloaded code could read messages or act for the user, while a data file can only hide things. Apple's rules are not the constraint (App Review 2.5.2 forbids downloaded code that changes features; selectors in JSON are not code).

| Piece | Before | Now |
|---|---|---|
| 16 of the 19 rules (`css`, `match`, `up`, `unless`, `maxArticles`, `curtain`) | `instagram.js`, `x.js` | Data |
| Label texts of the 4 text rules | same | Data |
| Route rules: class, block, rewrite, pin | `RouteTables.swift` | Data, above a fixed floor in the app |
| Filter catalog and its English and Spanish texts | `Filters.swift`, `Localizable.xcstrings` | Data |
| `pinPager` (one reel or video at a time) | `engine.js` | Code in the app; the file turns it on by name |
| `preferFollowing` on X | `x.js` | Code in the app, moved into the engine. It clicks, and a click described by a remote file could like or follow |
| Guards, watchdog, hosts, navigation policy, user agent | engine and Swift | Never from the file |

Not fixable this way: anything that needs new behaviour (ads inside stories, since added in section 22, or a new site). Those need a new build.

### File format

Source of truth: `Packages/NelCore/Sources/NelCore/Resources/filters.json`, with its signature beside it in `filters.json.sig`. The same file is bundled in the app as the fallback, loaded by the tests and published, byte for byte. It is one file for both sites, so the request does not show which site a person uses.

It lives inside the package because SwiftPM cannot bundle a file from outside it. A build step that produced the file would need byte-identical output on the maintainer's Mac and in CI for the signature to hold.

```json
{
  "format": 1,
  "version": 2026122501,
  "sites": {
    "instagram": {
      "filters": [
        { "id": "ig.ads", "default": true,
          "title":  { "en": "Hide ads", "es": "Ocultar anuncios" },
          "detail": { "en": "Sponsored posts in Home", "es": "Publicaciones patrocinadas en Inicio" } }
      ],
      "routes": [
        { "pattern": "^/reels/?$", "cls": "reelsFeed", "blockedBy": "ig.reels", "redirect": "/" }
      ],
      "rules": [
        { "id": "ig.ads.label", "filter": "ig.ads", "on": ["home"],
          "match": "article :is(span, div, a)", "up": "article",
          "text": ["Ad", "Sponsored", "Anuncio", "Publicidad", "Patrocinado"] },
        { "id": "ig.reels.pin", "filter": "ig.reels", "on": ["reel"], "behavior": "pinPager" }
      ]
    }
  }
}
```

- `version` only goes up. The app refuses a file whose version is not higher than the one it uses. A remote rollback is a higher version with the old content.
- The format number is in the published path (`/filters/v1/`). An incompatible change is published under `/v2/`; older apps keep reading `v1`.
- A rule may carry `"engine": n`. An app whose engine level is lower skips that rule, not the file. Rules with unknown keys or an unknown behaviour name are skipped the same way.
- `note` on a rule is a comment for people: whether it was seen working on the real site, in which language, or "Unverified". The app ignores it and never sends it to the page.
- Settings toggles are built from `filters`. Texts come from the file, in the phone's language, English when missing, shown as plain text with a length limit. A filter the app has never seen follows its `default` and is marked as new in Settings (the user's decision).

### Hosting and publishing

Same repository, published to GitHub Pages by `.github/workflows/publish-filters.yml`, at `https://arteepa.github.io/nel/filters/v1/filters.json` and the same address with `.sig`. Pages has a soft limit of 100 GB a month and serves with a 10 minute cache; `raw.githubusercontent.com` rate-limits anonymous requests. Releases stay for the app itself.

A check is a plain GET for each of those two files, with no cookies, no identifier, no query string and a generic user agent, from a session that shares nothing with the web views. GitHub logs the IP address of whoever asks. This is the only request the app itself makes to a host other than the two sites, and the README says so.

### Trust

- The file has a detached Ed25519 signature (`filters.json.sig`), checked in the app with CryptoKit over the exact downloaded bytes. A file whose signature does not verify is dropped and tried again at the next check.
- **The private key lives on the user's Mac, with a backup in their password manager (the user's decision).** CI verifies the signature and publishes; it never signs. A stolen GitHub account is then not enough to reach phones. Cost: every update needs that Mac.
- The app ships two public keys, main and backup, from the first build that updates over the air. They are in `FilterSignature.publicKeys`. With no keys there, updates are off. Adding a key needs a new build.

Limits the app enforces whatever the file says:

1. Each site's hosts, home page and data store are fixed in the app.
2. Sign-in, settings and message routes are classified first by patterns in the app. The file cannot reclassify them, so rule 1 of section 6 holds. On X the same floor makes every `/i/...` page the app does not know `other`, so an unknown sign-in step gets no filters; a new `/i/...` page needs a build before it can have any. A rule may not name `auth`, `settings` or `dm` in `on`: unlike section 6, a file cannot ask for rules in messages at all.
3. Redirects go only to a path on the same site (starts with one `/`, resolves to the site's host), and never to a protected route, so a file cannot send anyone to a sign-out address. `$1` must be a whole path segment or sit in the query.
4. A rule can only hide, with the declarations the engine writes. Section 6 guards and the watchdog stay as they are.
5. Selectors may not contain `{`, `}`, `;`, `@` or a backslash. Filter ids, rule ids and route classes match a fixed pattern, since they are written into selectors.
6. Size limits: 256 KB, 200 rules a site, and a maximum length for selectors, texts and route patterns. Route patterns are limited to a subset without nested repetition.
7. Behaviours are asked for by name. The file describes no click, scroll or timing. `preferFollowing`, which clicks, runs only on X's Home; `pinPager` only on reel and media routes.
8. The bridge keeps its five message shapes. Nothing read from a page leaves the app.
9. Downloaded bytes are never spliced into the script. They are decoded into Swift types and encoded again by `ScriptBuilder`.

What remains: a correctly signed but hostile file could hide chosen things (one account's posts, for example) or break pages. It cannot read or send anything.

The validator (`FilterValidator`, with one `Failure` case per limit) refuses more than the engine does. A hiding selector may never have a direct child of `main`, `[role="main"]`, `body` or `html` as its subject, however specific, and a `css` rule may not end in a bare `div`, `section` or similar, because tier 1 has no runtime guard. Route patterns are a small subset: only single characters repeat, groups may only be optional, no backreferences or lookbehind. The engine's own check (`isSafeSubject`) is looser and is still worth tightening to match.

### App behaviour

- **When**: on launch or return to the foreground if 24 hours have passed, and sooner (at most once an hour) after a rule trips. Automatic updates are on by default, with a switch in Settings (the user's decision).
- **Cache**: the current file and the one before it, in Application Support. Without a network the app uses what it has. It uses the higher version of the cached file and the bundled one.
- **Swap**: written to temporary files, renamed, and applied at the next full page load, never in the middle of a page. Each session keeps the setup of the open page and the next one apart: route changes inside the page use the set its script was built from, full navigations use the new one. A page restored by Back with an older script is loaded again.
- **Redirects**: the download refuses a redirect to another host. Moving the published file to a custom domain would stop installed apps from updating.
- **Automatic rollback**: if the watchdog empties a page twice in the first 24 hours of a new version, the app goes back to the previous file and does not install that version again.
- **Settings**: the filter version and when it was last checked, "Check for updates", "Update automatically", and "Use the filters that came with the app".

### Tests and finding breakage

Since 2026-12-29 GitHub runs no tests and uses no Mac (the user's decision: no minutes spent, and a publication had failed after 20 minutes of waiting for one). On the maintainer's Mac:

- `scripts/test-and-push.sh`, before every push of a branch: `nel-filters validate` (the same validator the app uses), `nel-filters lint` (no generated class names, every text label in English and Spanish, unique ids), all package tests and the app tests.
- `scripts/publish-filters.sh`, for a new filter file: raises the version, runs the same checks and the comparison with the published file, signs, and pushes.

`publish-filters.yml` runs on Linux and repeats only what protects phones if the GitHub account is misused: `scripts/check-signed-filters.sh` checks the signature against the app's public keys, and that the version is higher than the published one. Without a valid signature it ends without publishing and says so. The app checks all of it again.

Without collecting data: Diagnostics already counts matches per rule, on screen only. A "Report a problem" button would open a GitHub issue filled in with the filter version, rule ids and counts, with no paths, which the user reads and edits before sending. Later, a local hint when a filter that used to match has been at zero for days.

### Flow

1. A pull request changes `filters.json` and its fixture. The tests run on the maintainer's Mac.
2. After the merge, the maintainer raises the version and signs on their Mac, and pushes both files.
3. The workflow verifies the signature and publishes to Pages.
4. The phone downloads, checks signature, version and limits, stores the file, and applies it at the next page load.

### Maintainer steps

Once, in the repository's settings: Pages, with GitHub Actions as the source.

Once, for the keys, from the repository root:

```sh
swift run --package-path Packages/NelCore nel-filters keygen main      # private key into the login Keychain, prints the public key
swift run --package-path Packages/NelCore nel-filters keygen backup
swift run --package-path Packages/NelCore nel-filters export-key main  # prints the private key: only into the password manager
swift run --package-path Packages/NelCore nel-filters export-key backup
```

Save both private keys in the password manager. Never commit them or paste them anywhere else. Paste the two public keys into `FilterSignature.publicKeys`, commit, and ship a build. Phones on an earlier build do not update.

For each update, on an up-to-date `main`:

```sh
scripts/publish-filters.sh   # after merging the pull request that edits filters.json
```

Sign last: any later change to the file, even a space, breaks the signature. The push starts `publish-filters.yml`, which can also be run by hand from the Actions tab.

### Build order

1. Move rules, routes and the catalog into `filters.json`, and `preferFollowing` into the engine. The app behaves the same and makes no request.
2. The validator with the limits above, shared by the app and CI.
3. Download, signature, cache, rollback and the Settings section.
4. The test workflow and the publishing workflow.

Later: the Following tab's selectors as parameters of the behaviour, the report button, the zero-match hint, a mirror, third-party lists, more languages.

## 18. X's search button stays (2026-12-25)

- **The user's decision**: the Explore button in X's bar is visible, because it is the way to search. This replaces the X Explore rows in sections 4, 5 and 14. "Search X" stays in the menu.
- `/explore` and its tabs open; `x.explore` now empties them (`x.explore.cells`: trends, news, posts, section tabs, spinner), as on Instagram. The search box and its suggestions stay. `/i/trends` is still blocked, and `/search` results only lose their ads.
- **Checked by the user on their iPhone, signed in (2026-12-25)**: the button and the emptied Explore page look right. Not measured: whether X keeps loading more items in the background once the list is empty, and how many elements each selector matches.

## 19. Videos start muted (2026-12-25)

The user's decision: on both sites every video is silent until they turn the sound on, also after opening it. Filters `ig.mute` and `x.mute`, on by default, each one rule with the engine behaviour `quietVideos` (rules `ig.mute.videos` and `x.mute.videos` in `filters.json`).

- It sets `muted = true` on `<video>` elements and does nothing else. It never clicks and never unmutes.
- An unmute is the person's, and is kept, when it follows a click within 1 s on a video that was on the page before that click, or when the video is in the system's full-screen player or Picture in Picture. A new video, a new source in the same element, or a new path starts muted again.
- Stories are the exception: one unmute lasts until the person leaves them, since every story is a new path.
- Left alone: `<audio>`, videos smaller than 40 px (nothing on the page could turn them back on), messages (section 6, rule 1), sign-in and settings pages, and everything while filters are paused.
- A page that unmutes the same video more than five times in a second wins; the behaviour lets that video go.
- Known cost: a site that remembers "sound on" may show its button as on while the video is muted, so the first tap on it mutes (nothing audible) and the second one gives sound.
- Unverified on signed-in pages. Tested on the fixture `sound.html` only.

## 20. Instagram's signed-out front page (2026-12-25)

The user's decision. Signed out, Instagram's front page shows a large "Open Instagram" button, which tries to leave for the app (nel refuses that, so it does nothing), above a small "Log in". Rule `ig.nags.landing` (filter `ig.nags`, route class `home`, behaviour `landing` in `engine.js`) hides the large button and gives its look to "Log in".

- **This is the one exception to section 6, rule 2**: it writes inline styles instead of only hiding. It touches the "Open Instagram" button (`display: none`), "Log in" and its descendants (size, background, radius, text colour and weight, all copied from the hidden button's computed style) and the line around "Log in" (centring). Nothing else. No class name is read or written.
- It acts only when it finds the "Open Instagram" label; "Log in" alone is left as it is, so a signed-in Home or any other page is not changed. Anything inside a `form` or `nav` is never a candidate, and sign-in pages (class `auth`) get no rule at all.
- Turning the filter off, pausing, or leaving the route puts the original `style` attributes back.
- **It then clicks "Log in" itself, once per document** (the user's decision), so the front page is only seen for a moment and the first thing shown is the sign-in page. Once only: coming Back from sign-in shows the front page with the large "Log in" and does not bounce. Like `preferFollowing`, it is a click on the page's own control; nel does not navigate, and reads nothing about whether the person is signed in.
- Labels are read with the same exact-text test as tier 3. They are fixed in `engine.js`, like the styles it writes: the filter file only names the behaviour, and the validator allows it on Instagram's `home` alone. An app without this behaviour skips the rule (section 17).
- **This also widens limit 4 and limit 7 of section 17**: `landing` writes styles and clicks once. A file still cannot describe either; it can only switch this one fixed behaviour on, on that one route.
- Seen signed out on iOS in the simulator, English interface. The Spanish labels ("Abrir Instagram", "Iniciar sesión", "Entrar") are guesses. Fixture: `ig-landing.html`.

## 21. TikTok (2026-12-25)

A third site, `Site.tiktok`, on `www.tiktok.com` as it is served to an iPhone. It needed a build (section 17): hosts, home page, data store and protected routes are fixed in the app.

### What others block

Looked at on 2026-12-25: three desktop extensions with public source (TikTok Feed Blocker, Sieve, FocusLayer), a few smaller ones, the App Store listings of iOS wrappers and Safari extensions (Dull, Scrollout, ScrollGuard, OpenClip), and AdGuard's mobile annoyance list.

- Nearly all block For You. Most block or offer Explore and LIVE.
- Following is split: some make it the safe home (Dull, Scrollout, Not for You), some can hide it too.
- Occasional switches: Friends, Shop, suggested accounts, comments, counts.
- Left alone: profiles, a video opened by its link, search, messages, upload.
- Nobody was found handling, on the phone layout, the grid under an opened video, swiping on to the next video, or suggested searches.
- **The desktop selectors do not apply.** An iPhone gets another web app; the hooks those projects use do not exist in it. Only AdGuard's app-prompt rules are for this layout.

### What the phone layout is (seen signed out)

Seen with a scratch tool outside the repository: a plain web view with an iPhone user agent and a throwaway data store, no sign-in. Nothing from those pages is in the repository; the fixtures are hand-written.

- `/` and `/foryou` are the For You pager: slides of one size, stacked and moved by script, with a single `<video>` beside them. `/explore`, `/friends` and `/messages` answer with a redirect to `/foryou`.
- A bar at the bottom: Home (`/`), Discover (`/discover`), a "+" that only opens the app, Inbox (`/inbox`), Profile (`/profile`). The header has "Open app", a menu and a link to `/search`.
- `/following` signed out: a Log in button and "Suggested accounts".
- `/search` with nothing typed: a "You may like" list of searches.
- A video opened by its address is another page: one video, then a "You may like" grid of other videos, with app banners above, below and in a sheet. It has no pager.
- A profile is a grid of that account's videos, with an app dialog over it.
- App prompts appear on every page.
- TikTok has no `<main>`. Its class names carry a readable part after a hash that changes (`css-…--DivTabContainer`); rules match that part with `[class*="…"]` and prefer `data-e2e` where there is one.
- Sign-in with WebKit's default user agent showed the same choices as with Safari's. So TikTok keeps the default (section 12); nobody has signed in yet.

### Decisions

| Filter | Default | What it does |
|---|---|---|
| `tt.forYou` | on | `/`, `/foryou` and `/friends` are blocked and go to Following |
| `tt.explore` | on | Discover, Explore, topic and channel pages, short drama and Shop are blocked; the Discover button is hidden. Search stays |
| `tt.live` | on | `/live` is blocked. `/@name/live` opens |
| `tt.oneVideo` | on | On an opened video: the "You may like" grid is hidden, `pinPager` holds a pager if there is one, and the address is pinned in Swift |
| `tt.suggested` | on | Suggested accounts in Following, suggested searches in Search and under an opened video |
| `tt.nags` | on | App dialogs, banners, the header's "Open app" and the "+" |
| `tt.mute` | on | `quietVideos`, as on the other sites (section 19) |

- **Home is `/following`**, in `Site.homeURL`. TikTok's front page is the feed being blocked, and a blocked page cannot be where blocked pages go. With `tt.forYou` off, Home in nel still opens Following; For You is one tap away on TikTok's own Home button.
- **Following is not filtered.** It is a pager too, but of accounts the person chose, like X's Following. The other projects are split on this; a switch can be added in the file alone.
- **Discover is blocked, not emptied** as on Instagram and X. There the page is also the way to search. On TikTok search has its own page and its own link, and Discover is only suggestions.
- Profiles, hashtag and sound pages, search results, comments and messages are left as they are. Ads have no filter: the only place they were expected is For You.
- **Protected routes** (`ProtectedRoutes`): sign-in (`/login`, `/signup`, `/logout`, `/passport`, `/auth`, `/oauth`, `/legal`, `/verify`, `/captcha`), settings (`/setting`, `/settings`, `/coin`, `/recharge`, `/feedback`) and messages (`/inbox`, `/messages`). Profiles start with `/@`, so these names cannot be somebody's account.
- **`pinPager` has a second way to find a pager**: a slide at least 60% of the screen tall, under the video, with a sibling of the same size one slide away. It then holds vertical drags and hides the neighbours, as before. Still only on `reel` and `media` routes.
- **Short links**: `vm.tiktok.com/<code>` and `vt.tiktok.com/<code>` are opened as `www.tiktok.com/t/<code>`. That the two are the same is not verified.
- **An older build refuses a file that has a `tiktok` site** (`unknownSite`), so it stops updating and keeps the filters it has. From this build on, a site the app does not know is skipped. The alternative was a second published file for old builds, signed separately.
- **The page ends above the home indicator** (2026-12-27), on TikTok only: its tab bar sits at the very bottom without leaving room for it. The strip below is black, like the rest of the app's interface.

### Not verified

- Everything signed in: whether Following and messages work on the phone layout at all, what Home looks like, whether an opened video becomes a pager, whether TikTok changes the address while one swipes (if it does in Following, the address pin would reload the page there; `RedirectLimiter` stops a loop).
- `pinPager` on TikTok's real pager. It is tested on a fixture of the same shape. Whether TikTok moves its slides on touch events, which the pin stops, or on pointer events, which it does not.
- Whether a hidden app dialog leaves the page unable to scroll (AdGuard removes a `tux-screen-lock` style for that; a filter file cannot remove anything).
- Whether TikTok keeps loading the hidden grid under an opened video.
- Spanish and other languages need no labels: no TikTok rule reads text.

Checked in the simulator, signed out, on 2026-12-26: Following as the start page with the app prompts, the Discover tab, the + and Suggested accounts hidden; Home sends back to Following; `/discover` is blocked with its notice; the search page shows only its field; an opened video plays muted with no sheet, no grid and, once it ends, only Watch again. Two things the first pass missed and this one fixed: the app dialogs sit in a container whose mask dims the page (`#cta-bottom-dialog`, and an unnamed parent of the sheet on an opened video, reached with `up`), and an ended video shows a carousel of other videos (`DivSwiperParent`, `DivFinishTip`).

## 22. Ads between stories are skipped (2026-12-26)

The user's decision: an ad between two stories is passed over by itself, to the next story, or to the previous one when the person is going back. Rule `ig.ads.stories` (filter `ig.ads`, "Hide ads", route class `stories`, behaviour `skipStoryAds` in `engine.js`). It is a new behaviour, so it needs a build; an app without it skips the rule (section 17).

- **An ad is a story with an ad label on screen in the top 30%**: `Ad`, `Sponsored`, `Anuncio`, `Publicidad` or `Patrocinado`, by the exact-text test of tier 3. "Paid partnership" on an account's own story is not one of them. Neighbouring stories that are in the page but off screen do not count.
- **Direction**: back when the last gesture, within 1.5 s before the ad, was a tap on the left third, a swipe to the right or the Previous button. Forwards otherwise, also when a story ends by itself. Several ads in a row keep the direction.
- **How it moves on**: it clicks the page's own Next or Previous button, or else sends the events of a tap at 8% or 92% of the width, half way down. It never taps a link, a form or a field, so it cannot open the ad.
- **Limits**: it waits until the ad stops sliding, while a finger is down, while the person writes and while a dialog is open. At most 5 tries on one ad and 8 steps in 10 s; after that the ad stays and can be passed by hand.
- Its own click does not count as the person's for `quietVideos` (section 19).
- **This widens limits 4 and 7 of section 17**, as `landing` does: it clicks. The validator allows it on Instagram's `stories` alone, and the labels are fixed in `engine.js`.
- **Not done**: uBlock Origin and Brave take these ads out of the data (`json-prune` on `data.xdt_injected_story_units.ad_media_items`), so they are never drawn. That means wrapping `JSON.parse` in the page's own world, where everything the page parses would pass through nel, messages included. Section 5 keeps the engine in an isolated world and the app does not read page content.
- Known costs: the ad is seen for a moment, and Instagram can tell that these taps are not a finger's (`isTrusted` is false).
- **Unverified on the real site**: which labels the phone layout shows, whether it has named buttons, whether it accepts these taps, and whether its tap zones are thirds. Tested on `ig-stories.html`, and with touch events in the app tests.

## 23. Blocking the real apps (2026-12-27)

The user's decision: opening the real Instagram, X or TikTok app shows a block screen whose main button opens nel on that site.

- **A target of its own, `NelLock`**: `Nel` plus `Lock/`, compiled with `APP_LOCK`. Family Controls needs a paid Apple team, and `Nel` must keep installing with a free one (section 16) and with SideStore. The release and the CI build only `Nel`. Both use the same bundle ID, so one replaces the other.
- **iOS 26.5 or later.** The button needs `ShieldActionResponse.openParentalControlsApp`, new in 26.5 [V: SDK header]. Before it, an extension had no supported way to open its app. `Nel` stays on iOS 18.
- **Two extensions**: `NelShieldScreen` writes the texts and colours, `NelShieldButtons` answers the buttons. They share an app group with nel, `group.<bundle ID>`.
- **Choosing the apps**: iOS does not let an app name another one, so the person picks the app for each site in the system picker. nel stores opaque tokens and never learns which app was chosen. An app belongs to one site; the last choice wins.
- **The picker is attached to the whole form, once.** On the `Section`, SwiftUI repeated it for every row and the copies closed each other: on the iPhone it opened and shut in under a second (2026-12-28).
- **Which site**: the button extension finds the token's site and leaves it in the app group (`SiteHandoff`). nel takes it once, when it becomes active, if it is under 30 s old. It switches site as `OpenSiteIntent` does, without reloading the page.
- **An app token with no known site** still opens nel, on the site it was showing.
- **Only apps are blocked, never web domains**: a blocked domain could also block the pages inside nel.
- **To unblock**: the switch in Settings, which keeps the choices. The block screen has no "open anyway".
- **Checked in the simulator**: the Settings section, refusing the permission, and switching site from a request in the app group (cold start, from the background, and an old one that is ignored).
- **Signing**: a free team that becomes paid keeps its team ID, so `NelLock` installs over `Nel` and the logins stay. With another team, iOS refuses the update: the old app has to be deleted and the logins are lost.
- **Look of the block screen** (seen on the iPhone, iOS 27.3): iOS draws its own dark grey over our background, so the logo has no background of its own. The glass button only keeps pure black text; other dark colours come out pale or white, also with a plain `UIButton` in the simulator. A long button label wraps to the left, so it is "Open in nel": the title already names the site.
- **Checked on the iPhone (2026-12-28)**: the app picker and the block screen, with Instagram.
- **Unverified**: that the button opens nel on the right site, and that nel's own pages still load while the apps are blocked.

## 24. Instagram's Home stopped loading (2026-12-29)

The user's report: Home sometimes stayed empty, moved about, or showed its spinner for a long time. Measured signed in, in the simulator, with a temporary probe that recorded heights, counts and times only (removed afterwards). Two causes, both from hiding whole posts, and both fixed in `engine.js`, with a third found while checking:

- **The spinner never ended.** Instagram asks for more posts only when the page scrolls. In one load the first batch was three posts and all three were hidden: nothing was left to scroll, so nothing asked for the next batch. Now, on Home, with a post hidden and less than a screen of posts left below, `keepFeedLoading` sends the page a `scroll` event. It does not move the page. It waits at least 0.5 s between two (Instagram ignores some), and stops after 10 that bring nothing or 12 batches with only hidden posts; a real scroll starts the count again.
- **Things moved, with large gaps.** Instagram measures each post to place the others and to drop the ones far away. With `display: none` a post has no box: 25 stayed in the page at once, against 6 to 16 with a box, and the page's height jumped by thousands of pixels. On Instagram a hidden `article` now keeps an invisible box of one pixel. The other sites, and anything that is not an `article`, still use `display: none`.

- **The page went back in a loop while scrolling.** WebKit now keeps the scroll position by itself (`overflow-anchor`), and so does Instagram. With posts of one pixel the two add up: each group dropped above moved the page back by its height, about 750 pixels, and the feed did not get past a point. On Home nel turns off WebKit's own (`overflow-anchor: none` on `main`).

What Home hides was also widened, at the user's request, from a sample of 200 posts:

- **Posts by accounts not followed** have a Follow button in the header, reposted by a friend or not. They were already hidden by "Suggested for you"; `ig.suggested.notFollowed` does not depend on that label. The repost bubble is not used: accounts the person follows have it too, and never with a Follow button.
- **Ads** all link to `facebook.com/ads/`, in any language: `ig.ads.link`.
- **The row "Suggestions for you"** is a plain `div` between the posts, so `up` did not find it. `ig.suggested.block`. Instagram did not show the row again after the change, so this one is tested on the fixture alone.

The event is not a finger's (`isTrusted` is false), like the taps of section 22. Tests: `InstagramFeedTests`, on `ig-feed.html`.

## 25. Time on each site, and daily limits (2026-12-29)

The user asked for the time spent on each site to be counted, with a limit and a way to ask for 15 more minutes, as Screen Time does.

- **Counted by nel, not by Screen Time.** An app cannot read Screen Time's numbers: it can only show them in a view that an extension draws. That needs Family Controls too, which `Nel` does not have. nel already knows which site is showing.
- **What counts.** A second counts when the app is in front, Settings is closed and the site is not covered. `RootView` calls `AppModel.tick` once a second; a gap of more than 5 s is dropped, since the app was suspended. Sound that plays with the app in the background is not counted.
- **What is stored.** `UsageStore` (NelCore) keeps seconds per site and day in `UserDefaults`, for 30 days, and nothing about the pages. A day is the iPhone's calendar day.
- **Limits are per site** (the user's decision), in minutes a day, set in Settings. No limit is the default.
- **When the time is up** `LimitView` covers the site and its media is suspended. A covered site loads nothing. The other sites stay open.
- **15 more minutes.** The button works 10 s after the screen appears, so that asking is a decision. The screen says how much extra time was added today. The extra time ends with the day. If the time used is already past the limit (the limit was lowered), the 15 minutes count from now.
- **The bar** shows the time left on a site with a limit, in the accent colour for the last 5 minutes, and the time spent today on one without.
- **Not done.** The limit holds inside nel only: Safari still opens the sites, and raising the limit in Settings has no wait.

Tests: `UsageStoreTests` (NelCore), `TimeLimitTests` (app).
