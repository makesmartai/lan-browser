# AGENTS.md

Guidance for coding agents working in this repository.

## What this is

LAN Browser is a small tabbed iPhone and iPad browser (SwiftUI + WebKit) for home-network web apps and captive-portal Wi-Fi. Plain HTTP is a feature, not a bug. There is no backend and no analytics. It is meant only for trusted home networks, as the first-use notice says. Minimum iOS and iPadOS is **26.0** (pinned at project and target level). The iPad app also runs on Apple silicon Macs with macOS 26 or later (“Designed for iPad”, `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = YES`, `SUPPORTS_MACCATALYST = NO`). That iPad build is the Mac App Store listing. Keep the macOS target and the App Store Connect macOS platform absent: releasing a native Mac app on the same record replaces this app on the Mac App Store. It builds with current Xcode; there are no dependencies to install.

This file doubles as the contributor guide: it describes the layout, commands and conventions that both people and coding agents should follow.

Before finishing all tasks, check this guide against the completed work and update any affected file descriptions, commands, conventions, or behavior rules.

## Files

All app code is in `LANBrowser/`:

| File | Purpose |
| --- | --- |
| `LANBrowserApp.swift` | App entry point and `BrowserCommands` (menu bar items and keyboard shortcuts) |
| `BrowserScreen.swift` | Main screen, toolbars (Safari-style floating compact bottom bar on iPhone, system bottom toolbar on unfolded iPhone Duo, top bar with an inline address field on iPad at regular width, and the fold bar with an inline address field below a half-folded iPhone Duo’s side-to-side fold), bookmark list, sheets (Page Info, bookmark editor, rename alert). Also `BrowserLayout`, `FoldSplit`, and `BrowserCommand`/`BrowserActions`, the focused scene value the menu commands act through |
| `AdaptiveLayout.swift` | `Fold` (the iPhone Duo’s fold from `reservedRegions(kind: .division)`, in window coordinates), `inFirstPane(of:)` and `leadingOfFold(_:)`, `KeyboardState` (the on-screen keyboard frame from the typed keyboard messages), `\.interfaceIdiom` (the idiom bridged from the view’s traits), and `\.hasVerticalBar` (whether the system uses a vertical bar on this display, from the `verticalBarEdge` trait) |
| `BrowserModel.swift` | `BrowserSession`: tabs, selection, downloads and export queue, tab saving, clear website data. Also `PageInfo` and debug-only `PageDiagnostics` |
| `BrowserTab.swift` | One tab: lazy `WKWebView`, navigation state, page errors, new-window links (open a new tab), JS dialogs, and in-memory `ListOrigin` (a page opened from the bookmark list, for Done and Back) |
| `FormInputBehavior.swift` | Disables automatic capitalization in page forms, including dynamically inserted fields |
| `PasswordPolicy.swift` / `PasswordStore.swift` / `PasswordCapture.swift` / `PasswordAutofill.swift` / `SavedPasswordsView.swift` | Password origin rules, device-only Keychain storage, isolated login-form capture and AutoFill, and Settings management |
| `TabStore.swift` | `SavedTab`/`SavedTabs` in tabs.json, `TabPolicy`, `OpenBookmarksIn` |
| `TabViews.swift` | Tab switcher grid |
| `Bookmarks.swift` | `Bookmark` model and `BookmarkStore` (JSON in Application Support), cached icon PNGs, duplicate prevention and backed-up deduplication on load |
| `FaviconPolicy.swift` / `FaviconLoader.swift` | Foundation-only same-origin icon discovery and bounded HTTP framing; native icon fetching, shared requests, cancellation and 64-pixel PNG thumbnails |
| `DeviceNames.swift` | `DeviceRecord`/`DeviceStore`: friendly names, last-seen IPs and reverse-lookup names per host (devices.json); `label(for:)` builds `name:port/path · IP:port`, including default ports; `endpointLabel` brackets IPv6 |
| `Address.swift` | `BrowserAddress.parse`: user input to http/https URL; `bookmarkKey` normalizes equivalent bookmark addresses |
| `ServiceCatalog.swift` | Bonjour types, service-to-URL mapping, duplicate merging, `isLocalHost` |
| `DiagnosticsLogic.swift` | Diagnostic step types, advice text (naming the `HostDevice`: iPhone, iPad or Mac), HTTP status/header/`<title>` parsing, report text; `PageResponse` (a non-200 main-page response with its headers), `HTTPStatus` (standard reason phrases), `ErrorText` (exact error domain/code/URL), `Redirects` and `BlockedPorts` (the Fetch “bad ports” WebKit drops silently) |
| `NetworkProbe.swift` | Native checks: TCP connect, raw HTTP GET (with TLS trust recording), DNS lookup, network snapshot, `localNetworkAccess` (a no-data UDP route check to the router that reports whether Local Network access is allowed), and `NetworkProbe.follow` for redirect chains (`Redirects.limit` = 5; used by diagnostics and the port scan’s page reading) |
| `Certificates.swift` | `CertificateSummary`, `CertificateIssue`: chain details (subject, common name, validity, key, serial, SHA-256 fingerprints) and report text for untrusted local certificates |
| `LocalNetwork.swift` | Opt-in Bonjour discovery (`NWBrowser`), started only from a scan the user chooses (`askingFirstScan` and `answerFirstScan(_:)` drive the Scan This Network? question), the Local Network permission wait (`waitForAccess`, which holds a chosen scan while `waitingForAccess` and sets `accessDenied` once access stays blocked while the app is active), the port scan’s connection phase (`openPorts`, off the main actor), every-selected-port checks on every address in a confirmed port scan, `customPorts` (the Custom list), bookmark reachability dots, and cancellable scan icon enrichment |
| `PortScan.swift` | Pure port-scan logic: `PortScanPreset` (including `custom` and `scanChoices(custom:)`), `PortRange` and `PortList` (merge, the 1,024-port limit, saved text, `problem(adding:)` messages), `IPv4Range` (capped at 1,024 addresses), `PortScanPlan` (a confirmed scan, with `ports`, `worstCaseSeconds` and `durationText`), `WebFinding` (a page that answered), `PortScan.collapse` and `PortScan.name` (result clean-up and row titles), and `PortScan.concurrentChecks` and `connectTimeout` |
| `DiscoveryCache.swift` | `DiscoveryScan` in discovered.json: the last On This Network scan, kept until the next scan or clear |
| `ConnectionDiagnostics.swift` | Runs the “Why can’t I connect?” steps |
| `NetworkViews.swift` | Opt-in card, On This Network section, cached `SiteIcon`, status dot, the scan-choice menu, `FirstScanSheet` (Scan This Network?, shown by the `firstScanPrompt` modifier), `CustomPortsView` (the Settings editor for Custom scan ports), diagnostics views, the response strip and details (`ResponseBanner`, `ResponseDetailsView`), and the certificate strip and details (`CertificateStrip`, `CertificateDetailsView`) |
| `SettingsView.swift` | Settings sheet, help page, privacy policy view, `TrustedNetworkNotice` (the first-use notice, also shown at the top of the help page), and the Public Wi-Fi section that adds the Wi-Fi Sign-In bookmark |

Other locations:
- `Tests/CoreChecks.swift` is a standalone `@main` executable using `precondition`. There is no XCTest target.
- `Tests/FaviconChecks.swift` checks bookmark/discovery isolation and, with a running fixture, icon requests, limits, cancellation and late responses. Run it with `Scripts/check_favicons.sh`.
- `Tests/PasswordSaveChecks.swift`, `Tests/password_capture_checks.js` and `Tests/password_autofill_checks.js` contain focused password checks.
- `Tests/serve_fixture.py` is a manual test server on port 8889, including icon fixtures under `/icons/`.
- `Scripts/make_icon.swift` renders the app icon (“LAN” in gold on dark gray) to `AppIcon.appiconset/AppIcon.png`. Edit and rerun it rather than editing the PNG by hand.
- `docs/TESTING.md` lists manual on-device checks.
- `docs/screenshots/` holds full-resolution simulator PNGs for the README’s clickable screenshot gallery; use descriptive device, fold-state, content and orientation names. Its README records capture details and device coverage.
- `LICENSE` is MIT.
- `.github/workflows/`: `ci.yml` (check.sh and an unsigned simulator build), `codeql.yml` (Swift, Actions, Python), `scorecard.yml`, `zizmor.yml` (workflow security audit), `dependency-review.yml`.
- `Scripts/policy_check.sh` (run by `check.sh`) fails if ATS gains an exception, the privacy manifest declares tracking or collected data, a package dependency appears, or `URLCredential(trust:)` is used outside `BrowserTab` or without the `isLocalHost` check. Changing those guarantees means changing this script and the docs together.
- `SECURITY.md` is the vulnerability policy; `.github/dependabot.yml` updates GitHub Actions.

## Commands

```sh
Scripts/check.sh   # compiles Foundation-only sources + CoreChecks for macOS, runs them, lints plists/pbxproj, runs policy_check.sh
Scripts/check_favicons.sh   # compiles native favicon/network code and runs bookmark/discovery isolation checks
# With Tests/serve_fixture.py running, also exercise icon requests:
Scripts/check_favicons.sh http://127.0.0.1:8889/
xcodebuild -project LANBrowser.xcodeproj -scheme LANBrowser \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build
```

To test discovery manually:
1. Run `python3 Tests/serve_fixture.py`.
2. Run `dns-sd -R "LAN Fixture" _http._tcp local 8889` on the Mac.
3. Turn on Local Network Features in the app and choose a scan in **Scan This Network?**.

The simulator sees the Mac’s LAN. The Local Network permission prompt only behaves realistically on a device.

### Testing without UI automation

There is no XCUITest target. When Device tools are available, use `device_list`, `device_open`, and the returned `agent-device` command for app launches, UI actions, settings and screenshots; use `device_screenshot` to inspect the display. Otherwise, test by setting state and taking screenshots:
- **Simulator state:** write JSON into the app container before launch. Get the folder with `xcrun simctl get_app_container <sim> com.jesse.lanbrowser data`, then use `Library/Application Support/LANBrowser/`:
  - `tabs.json` opens a given URL in the selected tab, which loads on launch.
  - `discovered.json` shows a saved scan.
  - Set preferences with `xcrun simctl spawn <sim> defaults write com.jesse.lanbrowser <key> …`, for example `localNetworkFeatures`, `localNetworkAutoScanned`, `trustedNetworkNoticeAccepted` or `portScanPreset`. `localNetworkAutoScanned` records that the Scan This Network? question was answered. `customScanPorts` holds the Custom list as text, such as `80-81,443,8000-8100`. `customScanPortsVisited` records that Custom Scan Ports has been opened; delete it to make **Set Up Custom Scan…** appear again.
  - Without Device tools, capture with `xcrun simctl io <sim> screenshot`. With Device tools, use the returned command’s `screenshot` action (`--pixel-density 3` for full-resolution iPhone captures and `--normalize-status-bar` for consistent status bars).
  - Check layout changes on an iPad simulator (top bar) and an iPhone simulator (bottom bar). Leave any simulator that is already booted alone; it may be in use.
- **Network code** (`LocalNetwork`, `ConnectionDiagnostics`, `NetworkProbe`) also compiles for macOS. Build it with a small `@main` runner under `build/` (gitignored) using the same `swiftc` flags as `Scripts/check.sh`, then run it against the real LAN.
- **Test servers:** a few lines of Python `http.server` can return a specific status or body, e.g. a blank 404 or a 404 sent as `application/octet-stream`.
- **zsh:** don’t name a shell loop variable `path`. In zsh it is tied to `PATH` and breaks every later command.

## Conventions

- **Xcode project:** `project.pbxproj` uses hand-numbered IDs, not synchronized folders. Every new file needs a PBXFileReference, a PBXBuildFile, a group child and a Sources (or Resources) entry. Continue the existing ID sequence.
- **Layouts:** gate iPad and Mac UI on `BrowserLayout.usesTopBar(idiom:sizeClass:)` (iPad idiom *and* regular width), never on size class alone, so every iPhone, including an unfolded iPhone Duo, keeps the bottom toolbar the system can move into the side strip. Read the idiom from `@Environment(\.interfaceIdiom)`, not `UIDevice`, so it follows the scene. Compact-width screens (`BrowserLayout.usesCompactBottomBar(idiom:sizeClass:)`) use a `safeAreaBar` with `GlassEffectContainer` (Back, a pill with the sandwich menu, address button, and Reload, and Tabs) so controls never spill into an overflow `...` menu, while unfolded iPhone Duo keeps the system `.bottomBar` items. Where the system has a vertical bar (`\.hasVerticalBar`, the closed iPhone Duo), the browser controls move out of the glass bar into system `.bottomBar` items so they appear in the side strip in the open Duo’s order (Back, Forward, Reload, Page Info, Bookmarks, Settings on pages, Tabs), and the glass bar keeps the menu and address. Back, Forward and Tabs have high `visibilityPriority`; with the keyboard up the strip only fits Back and the system’s “…” overflow. - **iPhone Duo fold:** the hinge APIs (`reservedRegions`, `onHingeChange`) need iOS 27.1, so keep them behind `#available` in `AdaptiveLayout.swift` and the `HingeWatch` modifier. Read the fold from a full-window view that ignores the safe areas, keep it while a keyboard covers it, and clear it when the hinge is no longer partially open. Half folded with the fold side to side, the page stays full screen until a keyboard is up or the address is being edited; then the page keeps the area above the fold and the fold bar (Back, the menu, an inline address field, Reload, Tabs, Hide Keyboard) sits just below it, above the keyboard. Change only frames between these layouts, never the view structure around `BrowserWebView`, or the web view loses keyboard focus. With an active fold, the error screen and the response and certificate strips stay in the first pane, and the tab grid keeps an even column count with gaps as wide as a fold that runs top to bottom. The simulator can only fold from Device Hub.
- **Host device:** name the running device with `HostDevice.current` (it checks `isiOSAppOnMac` first, because the Mac reports the iPad idiom); on a Mac, point to System Settings rather than `UIApplication.openSettingsURLString`. New browser actions that should have a shortcut go through `BrowserCommand`.
- **Testable logic:** keep pure logic in Foundation-only files (no UIKit, WebKit or SwiftUI) and add them to `Scripts/check.sh` with checks in `CoreChecks.swift`. It currently compiles `Address`, `Bookmarks`, `ServiceCatalog`, `DiagnosticsLogic`, `DeviceNames`, `TabStore`, `DiscoveryCache`, `PortScan`, `FaviconPolicy` and `PasswordPolicy`.
- **Concurrency:** use Swift 6 language mode (`SWIFT_VERSION = 6.0`; the check scripts pass `-swift-version 6 -target <arch>-apple-macos26.0`). Models are `@MainActor final class … : ObservableObject` with `@Published`; don’t switch to `@Observable`. `NetworkProbe` bridges Network.framework callbacks with `Once`, a resume-exactly-once continuation helper; it and `Box` guard their state with `Synchronization.Mutex`, not `@unchecked Sendable` locks.
- **No Swift macros in app code** (`@Entry`, `#Preview`, `@Observable`): CodeQL’s traced build can’t load macro plugins and fails with “Bad CPU type in executable”.
- **State wrapper:** in view files, use `@ViewState`, a private `typealias ViewState<Value> = SwiftUI.State<Value>` that avoids a same-named SDK macro. Redeclare it in each new view file.
- **Style:** comments are sparse and explain *why*. User-facing copy is full sentences with curly apostrophes (’). Errors shown to users are `String?` messages, not typed error UI.
- **README:** user-facing. Keep file names, UserDefaults keys, ATS key names, and scan internals in this guide or the privacy policy.
- **Bookmark schema:** `bookmarks.json` must keep decoding. Any new `Bookmark` field must be optional or decoded with `decodeIfPresent`, because a decode failure leaves the file untouched and shows an error.
- **Bookmark identity:** compare addresses with `BrowserAddress.bookmarkKey`, which normalizes scheme/host case, default ports and an empty root path while preserving distinct protocols, paths, queries and fragments. Adding an existing address opens its editor. On load, keep the first duplicate and back up the original JSON as `bookmarks-before-deduplication-<UUID>.json` before persisting deduplication. Read or migration failures disable writes to protect the original file. Discovery refreshes and clearing scan results must never remove saved bookmarks.
- **Wi-Fi Sign-In bookmark:** a fresh install has no bookmarks; `CoreChecks` asserts the store starts empty. The only first-use sheet is the notice. `Bookmark.wifiSignIn` is added only from Settings › Public Wi-Fi. `Bookmark.isWiFiSignIn(_:)` matches its address; the app never fetches its icon or status-checks it, so it is contacted only when opened. The site is HTTP-only; keep the bookmark and every link to it on `http://`.
- **Endpoint labels:** always show the effective port after a displayed host, device name or IP in bookmark/discovery labels and Page Info endpoint details, including HTTP 80 and HTTPS 443. Use `DeviceStore.endpointLabel(host:port:)` to bracket IPv6 addresses. Keep editable device names independent of ports.
- **Workflows:** pin every action to a full commit SHA with a `# vX.Y.Z` comment, set `permissions: {}` at the top level and grant the least each job needs, use `persist-credentials: false` on checkout, and never interpolate `${{ }}` expressions into `run:` scripts (pass them through `env:`). zizmor runs on every PR and must stay clean.

## Privacy and networking rules

- WebKit page loads are exempt from the iOS Local Network prompt. Native networking (`NWBrowser`, `NWConnection`, `getaddrinfo` on `.local`) triggers it.
- **Status dots** run only when the user has turned on **Local Network Features** (UserDefaults key `localNetworkFeatures`), the bookmark list is visible and the app is active. Don’t add background or automatic native probing. The Wi-Fi Sign-In bookmark is excluded.
- **Discovery** runs only when the user has turned on **Local Network Features**. Turning it on asks **Scan This Network?** when no scan is saved, and runs a scan only if the user chooses one; **No Scan** runs nothing. Afterward scans run only from a user action: the circular arrow on On This Network, or pull-to-refresh. Both ask which scan to run — **Common Web Apps**, **Custom** (when its list has ports), **Standard Web**, or **Bonjour Only** — before starting. Settings edits Custom ports (`customScanPorts`) but never starts a scan. Until Custom Scan Ports has been opened once (`customScanPortsVisited`), the Custom choice reads **Set Up Custom Scan…** and only opens that Settings page without scanning, including from the first-scan sheet. Don’t add automatic Bonjour or port scans. Choosing **Bonjour Only** turns the port scan off and runs Bonjour only. A chosen scan first waits for Local Network access (`LocalNetwork.waitForAccess`), so nothing runs and fails while the system prompt is on screen; the prompt makes the app inactive, and access still blocked for 3 seconds while active means it’s off. The scan starts on its own only when access turns on during that wait. Each port-scan choice shows its port count, address count and worst-case time, and choosing one starts it once any sheet has closed. Clear the discovered list from **Clear Discovered Services** in Settings; the On This Network row has no clear action.
- **Port scan** (`PortScan.swift`, run from `LocalNetwork.swift`): never port-scan without a confirmed `PortScanPlan`, only from a scan the user chose (in **Scan This Network?** or from the circular arrow or a pull down), and only addresses in the phone’s own network range (capped at 1,024). Check every port in the selected scan (a built-in preset or the Custom list) on every host in that range, skipping this device; never filter hosts by whether 80 or 443 responds or add Bonjour addresses outside the confirmed range. `PortScanPlan.targets` defines the endpoints, `PortScanPlan.ports` the ports, and `connectionCount` supplies the confirmation count. Keep concurrency bounded and scans cancellable; large scans can take several minutes.
- **Diagnostics** run only when the user opens them.
- **Site icons:** saving a bookmark without an icon may fetch one even with **Local Network Features** off; enabled discovery scans also fetch icons. Rendering lists must only use cached PNGs, and existing bookmarks get icons when saved again. The Wi-Fi Sign-In bookmark never gets an icon fetch. Use raw `NWConnection`, stay on the original scheme/host/port through links and redirects, send no browser cookies or saved passwords, and require normal HTTPS trust. Never use a third-party icon service or certificate override. Bound HTML to 256 KiB and images to 512 KiB, store thumbnails up to 64 pixels, and retain the network symbol when loading fails. Cancel discovery icon work when scanning is cancelled, results are cleared, the feature is disabled or the app leaves the foreground; late results must not restore deleted bookmarks or stale discoveries.
- **Never a blank page:** any main-frame HTTP response other than 200 must be shown, as the strip above the page or, if it can’t be displayed, as the error screen headed by the status.
  - Error responses are never turned into downloads.
  - Load failures show the exact error domain, code, underlying error and URL.
  - Browser-blocked ports are explained before WebKit drops them silently.
  - The status code and header values are shown verbatim. Reason phrases are the standard ones, because WebKit doesn’t expose the server’s, and the UI says so.
- **Device names** are keyed by `DeviceStore.key(host)`: the lowercased host name, or the IP when there is no host name. iOS doesn’t expose MAC addresses to apps, so don’t key names by hardware. IP and reverse-lookup learning runs only with **Local Network Features** on, from discovery, the port scan, status checks, or a user-opened Page Info sheet. Don’t add lookups that run otherwise.
- **Bonjour types:** `NSBonjourServices` in `Info.plist` must exactly match `ServiceCatalog.types`; `check.sh` enforces this. Only add types that serve a web page.
- **HTTP probes** use raw `NWConnection`, not `URLSession`. ATS only exempts WebKit content and local hosts, so URLSession would block public plain-HTTP hosts. Certificate overrides happen only in `BrowserTab`’s server-trust challenge handler and only for `ServiceCatalog.isLocalHost` hosts. Every override is recorded in `untrustedCertificates` and must stay visible (the red “!” strip and Page Info). Never extend it to internet hosts. Diagnostics only *report* trust.
- **Privacy manifest:** `PrivacyInfo.xcprivacy` declares UserDefaults (`CA92.1`). Update it if you use another required-reason API.
- **Docs:** when networking or privacy behavior changes, update all of these together:
  - `README.md`
  - `LANBrowser/privacy_policy.md`, which is bundled and shown in the app; bump its “Last updated” date
  - The Settings and help text in `SettingsView.swift`
  - The first-use notice text (“For Trusted Home Networks”, `TrustedNetworkNotice`), which must match the top of the Using LAN Browser help page
  - `SUPPORT.md`
  - `NSLocalNetworkUsageDescription`
  - `docs/TESTING.md`, when a manual check changes
