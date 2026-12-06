# Good first issues

Each of these is small, self-contained and testable. Comment on the matching GitHub issue before you start so work is not duplicated. Read the architecture rules in [CONTRIBUTING.md](../CONTRIBUTING.md) first.

## 1. Make the quit timeout a named, documented constant

**Why.** The "about eight seconds" wait comes from `polls: Int = 80` times a 100 ms sleep in `QuitPlan.run` (`Sources/CloserCore/QuitPlan.swift`). The two numbers are separate defaults, so the effective timeout is easy to change by accident.
**Where.** `Sources/CloserCore/QuitPlan.swift`, `Tests/CloserCoreTests/QuitPlanTests.swift`.
**Done when.** One documented constant (a `Duration`) defines the timeout, the poll count is derived from it, and a core test pins the value.

## 2. Sort options for the app list

**Why.** Apps are always sorted by name (`MacApplication.swift`, `applications()`). Sorting by most recently launched would help find what you just opened.
**Where.** `Sources/CloserPlatform/MacApplication.swift` (expose `launchDate`), `Sources/Closer/ContentView.swift` (a picker), `Sources/Closer/AppStore.swift`.
**Done when.** A Name / Recently launched picker exists, the choice persists, and search and selection behave the same in both orders.

## 3. "Keep open" list in Settings

**Why.** Kept apps can only be un-kept while they are running. If an app is kept and not running, there is no way to see or remove it.
**Where.** `Sources/Closer/AppStore.swift` (`protectedKeys`, `toggleProtection`), a new Settings scene in `Sources/Closer/CloserApp.swift`.
**Done when.** A Settings window lists every kept bundle ID or path with a Remove button, and `Tests/CloserAppTests` covers removing a non-running entry.

## 4. Eligible count and review shortcut in the menu bar menu

**Why.** The menu bar extra (`MenuContent` in `CloserApp.swift`) shows "N running apps" but not how many can be quit, and offers no quick action.
**Where.** `Sources/Closer/CloserApp.swift`.
**Done when.** The menu shows "N running, M can be quit" and has a "Review all eligible…" item that opens the window with the review sheet, never quitting anything directly.

## 5. Keyboard shortcut to select all visible rows

**Why.** `AppStore.selectVisible()` exists but has no shortcut.
**Where.** `Sources/Closer/CloserApp.swift` commands, `Sources/Closer/ContentView.swift`.
**Done when.** ⌘A in the list (not in the search field) selects every visible eligible app, and the existing selection rules still hold.

## 6. VoiceOver pass and fixes

**Why.** Rows, results and the review sheet use native controls, but there has been no full VoiceOver walkthrough.
**Where.** `Sources/Closer/ContentView.swift`.
**Done when.** Every control has a meaningful label and value, the results disclosure announces outcomes, and a short note of what was tested is added to the pull request.

## 7. Localize user-facing strings

**Why.** All strings are English literals in `ContentView.swift` and `CloserApp.swift`.
**Where.** Add a String Catalog to the `Closer` target in `Package.swift` and move strings into it.
**Done when.** The app builds with the catalog, English output is unchanged, and adding a second language only needs a translated catalog.
