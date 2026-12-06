<h1 align="center">
  <img src="docs/media/icon.png" width="96" alt="Closer app icon"><br>
  Closer
</h1>

<p align="center">See every app you have open and quit the ones you don't need, safely, from one window.</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green.svg" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14+">
  <a href="https://github.com/Parthmudgal15105/closer-releases/releases"><img src="https://img.shields.io/github/v/release/Parthmudgal15105/closer-releases?include_prereleases&label=release" alt="Latest release"></a>
  <a href="https://github.com/Parthmudgal15105/closer/stargazers"><img src="https://img.shields.io/github/stars/Parthmudgal15105/closer?style=social" alt="GitHub stars"></a>
</p>

<p align="center">
  <img src="docs/media/hero.png" width="720" alt="Closer: a little less open. See what's running. Keep what matters.">
  <!-- HERO: replace with a real screenshot of the Closer window taken with only demo apps open -->
</p>

## Why

After a day of work there are twenty apps open and quitting them one by one from the Dock is tedious. The usual shortcuts either force quit (and lose unsaved work) or quit everything, including the apps you wanted to keep. Closer asks each app to quit normally, lets it show its own save dialog, remembers which apps you always keep, and tells you exactly what happened.

## Features

- **One list of running apps**, including hidden ones, with search. Regular apps only, not background processes.
- **Quit one, a selection, or everything eligible.** Every batch shows the exact list for review before anything is sent.
- **Normal quit only.** Closer sends the same request as ⌘Q. Apps can ask to save or refuse. Closer never force quits.
- **Keep open.** Mark apps you always want running. Finder and Closer are always kept.
- **Honest results.** If an app refuses or is still open after about eight seconds, the batch stops and tells you which app needs attention. **Show** brings it forward so you can answer its dialog, and **Review remaining…** retries only the apps that did not finish.
- **Stop at any time.** **Stop remaining** (⌘.) prevents further requests in a running batch.
- **Menu bar access.** Close the window and reopen it from the menu bar icon.
- **Larger Text (200%)** mode for readability, native controls and full keyboard navigation.

## Install

**Homebrew**

```sh
brew tap parthmudgal15105/tap
brew trust parthmudgal15105/tap   # Homebrew 7+ asks once for any third-party tap
brew install --cask parthmudgal15105/tap/closer
```

**Download.** Get the notarized build from [closer-releases](https://github.com/Parthmudgal15105/closer-releases/releases) and move Closer to Applications.

**Build from source.** Requires macOS 14 or later and a Swift 6 toolchain (Xcode 16+ or the Command Line Tools).

```sh
git clone https://github.com/Parthmudgal15105/closer.git
cd closer
./scripts/build-app.sh      # builds build/Closer.app, ad-hoc signed
open build/Closer.app
```

The source build is signed ad hoc with the hardened runtime and no entitlements, so it runs on the Mac that built it. No Apple developer account or team ID is needed. You can also open `Package.swift` in Xcode.

## Usage

1. Open Closer. Every running app appears with **Quit**, **Show** and **Keep open**.
2. Tick a few rows and choose **Quit selected…**, or choose **Quit all eligible…**.
3. Review the list and confirm. Apps quit one by one; if one asks to save, answer it and continue.
4. Expand **App results** to see what happened to each app.

Search only filters what you see. "Quit all eligible" still includes eligible apps hidden by the search, and the confirmation tells you how many.

| Shortcut | Action |
| --- | --- |
| ⌘F | Search |
| ⌘R | Refresh the app list |
| ⌘. | Stop remaining quit requests, or cancel the review |
| Esc | Cancel the review |
| ⇧⌘L | Larger Text (200%) |
| ⌘Q | Quit Closer (from the Closer menu bar menu) |

## How it works

```
Sources/CloserCore       eligibility, batch planning and outcome rules (no AppKit)
Sources/CloserPlatform   NSWorkspace discovery and NSRunningApplication.terminate()
Sources/Closer           SwiftUI window, menu bar extra and the main-actor AppStore
Sources/CloserFixture    disposable test app used by tests and smoke checks
Sources/CloserSmoke      end-to-end smoke harness
Benchmarks/              read-only performance harness
scripts/                 packaging, icon, release and test scripts
```

A batch is planned in `CloserCore` from the exact `NSRunningApplication` instances shown in the review, so a relaunched app with the same name is never quit by mistake. Requests are sent in order; the store waits for each app to exit, stops on the first refusal or timeout, and records an outcome per app.

Closer is not sandboxed: `NSRunningApplication.terminate()` cannot quit other apps from inside the App Sandbox. That is also why it is not on the Mac App Store.

## Privacy

- No network access, accounts, analytics, screen capture, Accessibility permissions or login items.
- Closer stores two things in `UserDefaults`: your list of kept apps under `protectedApps.v1` (bundle IDs, or bundle paths as a fallback) and the Larger Text setting.
- Running-app names are held in memory only. Closer does not look inside documents or detect unsaved changes; each app handles its own saving.

## Tests

30 tests: 17 for the planning rules and 13 native integration tests that launch and quit disposable fixture apps, plus simulated-tool tests for the packaging, icon and release scripts. See [CONTRIBUTING.md](CONTRIBUTING.md) for what runs where.

```sh
swift test
./scripts/test-build-app.sh
./scripts/test-build-icon.sh
./scripts/test-build-release.sh
./scripts/smoke-test.sh
```

## Roadmap

- Optional global keyboard shortcut to open the window
- Saved "keep" sets for different kinds of work
- Show memory use per app to help decide what to quit
- Intel and older-macOS testing

Good places to start are in [docs/GOOD_FIRST_ISSUES.md](docs/GOOD_FIRST_ISSUES.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). The ground rules: never force quit, never quit something the user did not review, and keep the app free of network access and third-party dependencies.

## License

[MIT](LICENSE) © 2026 Parth Mudgal

---

<p align="center">
Part of <b><a href="https://parthmudgal.com/open">Open Workshop</a></b> — free apps by Parth Mudgal<br>
<a href="https://github.com/Parthmudgal15105/localvoice">localvoice</a> ·
<a href="https://github.com/Parthmudgal15105/loopstudio">loopstudio</a> ·
<a href="https://github.com/Parthmudgal15105/contextgatherer">contextgatherer</a> ·
<a href="https://github.com/Parthmudgal15105/localjudge">localjudge</a> ·
<a href="https://github.com/Parthmudgal15105/gym">gym</a> ·
<a href="https://github.com/Parthmudgal15105/threadmark">threadmark</a> ·
<a href="https://github.com/Parthmudgal15105/focus">focus</a> ·
<a href="https://github.com/Parthmudgal15105/closer">closer</a> ·
<a href="https://github.com/Parthmudgal15105/appcycle">appcycle</a>
</p>
