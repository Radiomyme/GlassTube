# GlassTube for Apple TV — agent guide

Native Swift/SwiftUI YouTube client for tvOS (26.6+), the main app (scheme `GlassTube tvOS`), with an
iPhone and iPad app (iOS/iPadOS 26+; layouts go by the window's width, never by the device) on the same layers: `GlassTubePhone.swiftpm/`, an app package (no project
file; scheme `GlassTube` in `GlassTube.xcworkspace`, builds with `just build-phone`) with the tvOS app's screens in iPhone form. (The earlier
iPhone/iPad/Mac app was removed at tag `ios-app-final`; its code doesn't come back as it was.)
Three local packages: `GlassTubeCore/` (Foundation-only models/API/stores and the feed view models; builds
for tvOS, iOS and, as the unit-test host, macOS), `GlassTubeKit/` (the app layer without views: the
player's view models, playback, sign-in, settings, services; tvOS and iOS; re-exports GlassTubeCore) and
`GlassTubeTV/` (the tvOS SwiftUI views; re-exports GlassTubeKit), plus the Xcode project `GlassTubeApp/`
(tvOS app and its UI-test target `GlassTubeTVUITests`). Shared services (the one `InnerTubeAPI`, auth, settings, the app-long view
models) are built once in `AppServices` and reach views through the environment; don't build another client.
Glossary: docs/glossary.md · Docs index: docs/README.md. Design docs, plans, specs and research are local only
(gitignored): never commit them or link to them from tracked files.

## Commands (always via `just`; run `just` to list)
- `just ci` — secrets check + doc links + format check + size caps + lint + unit tests + iPhone app build. Run before every commit.
- `just build-tvos` — simulator build, no signing needed; Swift compiler warnings fail it. `just build-tvos-release` — same, Release.
  `just build-phone` — the iPhone app for the iOS Simulator, same rules (part of `just ci`; builds GlassTubeKit for iOS, alone: `just build-kit-ios`).
- `just test-unit` — all unit tests (Swift Testing): `just test-core` (GlassTubeCore, `swift test` on the Mac),
  `just test-kit` (GlassTubeKit) and `just test-tv` (GlassTubeTV), both on the tvOS Simulator.
  Filters: `just test-unit-filter <Name>` (Core), `just test-kit-filter <Name>` (Kit), `just test-tv-filter <Name>` (TV).
- `just test-ui` / `just test-ui-one <id>` — tvOS UI tests (live ones need a signed-in simulator; 3 workers max, see docs/how-to/run-tests.md).
- To run the app in the Simulator and look at a change: the `verify` skill (`.claude/skills/verify/SKILL.md`).
- `just format` — swift-format in place. `just lint` — SwiftLint against the committed baseline
  (`just lint-baseline` rewrites it and refuses to let it grow). `just size-caps` — Swift files max 600 lines
  unless `lint/size-caps.txt` gives a file its own cap; raise a cap only with a reason in the commit message.

## Rules that differ from defaults
- Swift 6 strict concurrency everywhere. View models are `@MainActor @Observable`. No `ObservableObject`, `@Published`, Combine, `DispatchQueue`, completion handlers in new code: the codebase has fully moved off them, and `@Observable` works with SwiftUI's diffing without a Combine bridge.
- `GlassTubeCore` must stay Foundation-only (no SwiftUI/UIKit/AVFoundation/WebKit) so its tests keep running with `swift test` on the Mac, without a simulator. Put platform code in `GlassTubeKit`, views in `GlassTubeTV` (tvOS) or `GlassTubePhone.swiftpm` (iPhone). GlassTubeKit has no views and must keep building for iOS: no tvOS-only API there unless behind `#if os(tvOS)`, and no type of GlassTubeTV (pass a closure instead).
- One definition per constant/identifier/threshold. Accessibility identifiers come from `AccessibilityID`; SF Symbols from `AppSymbol` (in GlassTubeKit, for both apps); playback timeouts from `PlaybackTuning`.
- Never nest `NavigationStack`s: SwiftUI doesn't support it, and push/pop and the remote's Back button go wrong.
- Never hand-edit `project.pbxproj` (a hook blocks it): there is no project generator to recreate a broken file. New Swift files under synchronized folders are picked up automatically; UI-test files must be added in Xcode.
- Tests: Swift Testing for unit tests; no `Task.sleep`, no live network, fakes at protocol seams. UI tests use `AccessibilityID` and `waitForExistence`, never `sleep`. Sleeps and network calls make tests slow and flaky, above all on the CI runner, which is about twice as slow as a local Mac.
- Logging via `os.Logger` (subsystem `appSubsystem`; `AppLogger` in GlassTubeKit), never `print`: only the unified log can be collected from an Apple TV (docs/how-to/device-logs.md).
- Commits: Conventional Commits, e.g. `fix(player): …` (see `git log`), and `scripts/hooks/commit-msg.sh` checks the subject.

## Gotchas
- The Simulator cannot decode VP9/AV1; assert stream *selection* in tests, not decoding.
- Authenticated InnerTube calls use the TVHTML5 client on youtubei.googleapis.com with a Bearer token and no API key; the WEB client rejects Bearer tokens. Never call `/oauth2/v3/userinfo` for account info (the TV OAuth client isn't Data-API-v3-enabled) — use `account/accounts_list` with the TVHTML5 context instead.
- More than 3 parallel simulator clones stall a 16 GB Mac; `just` hardcodes 3.
- What is saved on the device keeps its pre-GlassTube `smarttube` name (UserDefaults keys such as `smarttube_app_settings`, the keychain service `com.smarttube.auth`): a new name would lose people's settings, history and sign-in. In-memory names (notifications, log categories, test folders) use `com.radiomyme.glasstube.…`.
- The playback fallback clients and their order live in `FallbackCascade`. Add a client as a `FallbackSource` case with its `profile` there, not as a new branch in `PlaybackViewModel+Fallback.swift`.

## Where things are
- Tests how-to: docs/how-to/run-tests.md · Device logs: docs/how-to/device-logs.md
- App icons, Top Shelf images and the README logo: rendered by `scripts/logo/generate.sh --install` from `scripts/logo/source.jpg`; change the generator, not the PNGs.
