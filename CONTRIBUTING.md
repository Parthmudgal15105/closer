# Contributing to Closer

Thanks for helping. Closer quits other people's apps, so correctness and caution matter more than features. Please read this whole page before opening a pull request.

## Set up

You need macOS 14 or later and a Swift 6 toolchain (Xcode 16+ or the Command Line Tools). There are no third-party packages.

```sh
git clone https://github.com/Parthmudgal15105/closer.git
cd closer
swift build
./scripts/build-app.sh      # builds build/Closer.app, ad-hoc signed
open build/Closer.app
```

You can also open `Package.swift` in Xcode.

## Checks

Run these before every pull request. CI runs the first group on `macos-latest`.

```sh
swift build
swift test --filter CloserCoreTests   # pure planning rules
./scripts/test-build-app.sh           # packaging failure paths, simulated tools
./scripts/test-build-icon.sh          # icon pipeline failure paths, simulated tools
./scripts/test-build-release.sh       # release pipeline, simulated signing and notarization
./scripts/build-app.sh && codesign --verify --strict build/Closer.app
```

These need a logged-in GUI session, so run them locally (CI cannot):

```sh
swift test                 # includes CloserAppTests: launches disposable fixture apps
./scripts/smoke-test.sh    # end-to-end discovery, normal quit and refusal on fixtures
```

The native tests and smoke test only launch and quit their own temporary fixture apps (`CloserFixture`) with isolated preference suites. They never quit anything you already have open.

Performance: `./scripts/benchmark.sh` (read-only, never sends quit requests). Compare runs on the same machine only.

## Architecture rules

| Module | Responsibility |
| --- | --- |
| `CloserCore` | Platform-independent eligibility, planning and outcome rules. No AppKit or SwiftUI. |
| `CloserPlatform` | AppKit discovery and normal termination via `NSRunningApplication`. |
| `Closer` | SwiftUI interface and the main-actor `AppStore`. |
| `CloserFixture`, `CloserSmoke` | Test-only executables. Never shipped in the app bundle. |

- **Never force quit in the product.** Only `terminate()` is allowed. `forceTerminate()` exists only in fixture cleanup.
- Identify an app by its retained `NSRunningApplication` instance, never by PID, name or bundle ID at the moment of quitting. An activation-policy change is not a new instance.
- Confirmations freeze the exact instances shown. Retries only target unfinished instances from the original request, never newly launched replacements.
- Search only filters the view. It never changes what "Quit all eligible" or the current selection includes.
- Finder and Closer itself are always protected. Keep choices are stored under `protectedApps.v1` keyed by bundle ID (bundle path as fallback); keep that format and the bundle identifier `local.parth.closer` stable.
- No network access, telemetry, Accessibility automation, screen capture or login items.

## Packaging and release scripts

`build-app.sh` stages a fresh bundle, validates the plist and signature, and only then replaces `build/Closer.app`. It uses `build/.closer-package.lock`; never delete another build's active lock.

`build-release.sh`, `verify-release.sh` and `notarize-release.sh` are the Developer ID pipeline used for official releases. They need your own Developer ID certificate and a `notarytool` keychain profile, write only to `release/`, and never upload anything without an explicit `--submit`. Contributors do not need to run them; `test-build-release.sh` covers them with simulated tools.

## Pull requests

- One topic per pull request, with tests for behaviour changes (`Tests/CloserCoreTests` for rules, `Tests/CloserAppTests` for store behaviour).
- UI changes: include before/after screenshots. Make sure they do not show apps or documents you would rather keep private.
- Keep accessibility: native controls, labels on icon-only buttons, and the Larger Text (200%) mode working.

By contributing you agree that your work is released under the [MIT License](LICENSE) and that you will follow the [Code of Conduct](CODE_OF_CONDUCT.md). Security issues: see [SECURITY.md](SECURITY.md).
