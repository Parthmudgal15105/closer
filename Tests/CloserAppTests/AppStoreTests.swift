import AppKit
import Combine
import Testing
import CloserPlatform
@testable import Closer

private final class TestBundleToken: NSObject {}

/// Integration tests launch only a copy of our document-free fixture binary.
@Suite(.serialized) @MainActor struct AppStoreTests {
    struct Failure: Error { let message: String }

    private func withFixtures(
        refusing: Bool = false,
        refusingFirstOnly: Bool = false,
        policyControlled: Bool = false,
        _ test: @MainActor (AppStore, [NSRunningApplication], UserDefaults) async throws -> Void
    ) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("closer-store-tests-\(UUID())")
        let appURL = root.appendingPathComponent("Closer Store Fixture.app")
        let executable = appURL.appendingPathComponent("Contents/MacOS/CloserFixture")
        try FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        var cleanupSucceeded = true
        defer {
            if cleanupSucceeded { try? FileManager.default.removeItem(at: root) }
            else { print("Fixture cleanup timed out; artifacts retained at \(root.path)") }
        }
        // SwiftPM builds CloserFixture as a test dependency next to the test executable.
        var directory = Bundle(for: TestBundleToken.self).bundleURL.deletingLastPathComponent()
        while !FileManager.default.isExecutableFile(atPath: directory.appendingPathComponent("CloserFixture").path),
              directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        let fixture = directory.appendingPathComponent("CloserFixture")
        try FileManager.default.copyItem(at: fixture, to: executable)
        let identifier = "local.closer.fixture.store.\(UUID().uuidString.lowercased())"
        let plist: [String: Any] = ["CFBundleExecutable": "CloserFixture", "CFBundleIdentifier": identifier,
                                   "CFBundleName": "Closer Store Fixture", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: appURL.appendingPathComponent("Contents/Info.plist"))
        let suite = "local.closer.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var launched: [NSRunningApplication] = []
        cleanupSucceeded = false
        do {
            for index in 0..<2 {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                configuration.createsNewApplicationInstance = true
                var environment: [String: String] = [:]
                if refusing || (refusingFirstOnly && index == 0) { environment["CLOSER_FIXTURE_REFUSE"] = "1" }
                if policyControlled { environment["CLOSER_FIXTURE_POLICY_FILE"] = root.appendingPathComponent("policy.txt").path }
                if !environment.isEmpty { configuration.environment = environment }
                let app = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
                guard app.bundleURL?.resolvingSymlinksInPath() == appURL.resolvingSymlinksInPath() else {
                    throw Failure(message: "Launch returned a different bundle; leaving it untouched")
                }
                launched.append(app)
            }
            let store = AppStore(defaults: defaults)
            for _ in 0..<50 {
                store.refresh()
                if store.applications.filter({ $0.application.bundleIdentifier == identifier }).count == 2 { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard store.applications.filter({ $0.application.bundleIdentifier == identifier }).count == 2 else {
                throw Failure(message: "Both fixture instances must be discovered")
            }
            try await test(store, launched, defaults)
        } catch {
            cleanupSucceeded = await finishFixtures(launched)
            #expect(cleanupSucceeded, "Fixture cleanup must complete even after a test error")
            throw error
        }
        cleanupSucceeded = await finishFixtures(launched)
        #expect(cleanupSucceeded, "Fixture processes must exit before their bundle is removed")
    }

    private func finishFixtures(_ apps: [NSRunningApplication]) async -> Bool {
        for app in apps where !app.isTerminated { app.forceTerminate() }
        for _ in 0..<100 {
            if apps.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return apps.allSatisfy(\.isTerminated)
    }

    @Test func unchangedRefreshDoesNotRepublishSelectionOrOutcomes() async throws {
        try await withFixtures { store, launched, _ in
            let instance = try #require(store.applications.first { $0.application == launched[0] })
            store.selected = [instance.id]
            var selectionUpdates = 0
            var resultUpdates = 0
            var inventoryUpdates = 0
            let selection = store.$selected.dropFirst().sink { _ in selectionUpdates += 1 }
            let results = store.$results.dropFirst().sink { _ in resultUpdates += 1 }
            let inventory = store.$applications.dropFirst().sink { _ in inventoryUpdates += 1 }
            for _ in 0..<10 { store.refresh() }
            #expect(selectionUpdates == 0)
            #expect(resultUpdates == 0)
            #expect(inventoryUpdates == 10, "Native hidden/active/policy metadata must still invalidate the UI")
            #expect(store.selected == [instance.id])
            selection.cancel()
            results.cancel()
            inventory.cancel()
        }
    }

    @Test func keepingOneInstanceClearsEverySelectionForThatApp() async throws {
        try await withFixtures { store, launched, _ in
            let instances = store.applications.filter { app in launched.contains(app.application) }
            store.selected = Set(instances.map(\.id))
            store.toggleProtection(instances[0])
            #expect(instances.allSatisfy(store.isProtected))
            #expect(store.selected.isEmpty)
            store.toggleProtection(instances[0])
            #expect(store.selected.isEmpty, "Removing Keep must not silently restore old selections")
            #expect(store.selectedCount == 0)
        }
    }

    @Test func workspaceIdentitySurvivesTemporaryAccessoryPolicy() async throws {
        try await withFixtures(policyControlled: true) { _, launched, _ in
            let workspace = MacWorkspace()
            let original = try #require(workspace.applications().first { $0.application == launched[0] })
            let control = try #require(launched[0].bundleURL).deletingLastPathComponent().appendingPathComponent("policy.txt")
            try "accessory".write(to: control, atomically: true, encoding: .utf8)
            var hidden = false
            for _ in 0..<100 {
                hidden = !workspace.applications().contains { $0.application == launched[0] }
                if launched[0].activationPolicy == .accessory && hidden { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(launched[0].activationPolicy == .accessory)
            #expect(hidden)
            try "regular".write(to: control, atomically: true, encoding: .utf8)
            for _ in 0..<100 {
                if launched[0].activationPolicy == .regular,
                   workspace.applications().contains(where: { $0.application == launched[0] }) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(launched[0].activationPolicy == .regular)
            let restored = try #require(workspace.applications().first { $0.application == launched[0] })
            #expect(restored.id == original.id, "A visibility-policy change is not a new process instance")
        }
    }

    @Test func liveEligibilityRejectsAccessoryAppBeforeInventoryRefresh() async throws {
        try await withFixtures(policyControlled: true) { store, launched, _ in
            let original = try #require(store.applications.first { $0.application == launched[0] })
            let control = try #require(launched[0].bundleURL).deletingLastPathComponent().appendingPathComponent("policy.txt")
            try "accessory".write(to: control, atomically: true, encoding: .utf8)
            for _ in 0..<100 {
                if original.application.activationPolicy == .accessory { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(original.application.activationPolicy == .accessory)
            // Model the interval before the next inventory refresh using the retained object.
            store.applications = [original]
            store.selected = [original.id]
            #expect(store.eligible.isEmpty)
            #expect(store.selectedCount == 0)
            #expect(!store.canSelectVisible)
            store.selected = []
            #expect(!store.canSelectVisible)
            store.selectVisible()
            #expect(store.selected.isEmpty)
        }
    }

    @Test func inventoryFollowsPolicyChangesWithoutManualRefresh() async throws {
        try await withFixtures(policyControlled: true) { store, launched, _ in
            let original = try #require(store.applications.first { $0.application == launched[0] })
            let control = try #require(launched[0].bundleURL).deletingLastPathComponent().appendingPathComponent("policy.txt")
            try "accessory".write(to: control, atomically: true, encoding: .utf8)
            for _ in 0..<100 {
                if !store.applications.contains(where: { $0.id == original.id }) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.applications.contains { $0.id == original.id }, "Policy changes must update the displayed inventory without Refresh")
            try "regular".write(to: control, atomically: true, encoding: .utf8)
            for _ in 0..<100 {
                if store.applications.contains(where: { $0.id == original.id }) { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(store.applications.contains { $0.id == original.id }, "The same instance must return automatically with its original identity")
            #expect(launched.allSatisfy { !$0.isTerminated })
        }
    }

    @Test func keepRestoresFromPreferencesAndPreventsQuitAfterStoreRecreation() async throws {
        try await withFixtures { store, launched, defaults in
            let app = try #require(store.applications.first { $0.application == launched[0] })
            store.toggleProtection(app)
            let restored = AppStore(defaults: defaults)
            let kept = try #require(restored.applications.first { $0.application == launched[0] })
            #expect(restored.isProtected(kept))
            restored.quitOne(kept)
            #expect(!restored.isWorking)
            #expect(!launched[0].isTerminated)
            restored.toggleProtection(kept)
            #expect(defaults.stringArray(forKey: "protectedApps.v1") == [])
        }
    }

    @Test func filteredSelectionPreviewCancelAndConfirmHaveRealOutcomes() async throws {
        try await withFixtures { store, launched, _ in
            let app = try #require(store.applications.first { $0.application == launched[0] })
            store.selected = [app.id]
            store.query = "no matching apps \(UUID())"
            #expect(store.visible.isEmpty)
            store.prepare(selectedOnly: true)
            #expect(store.pending?.map(\.id) == [app.id])
            store.cancelCurrentOperation()
            #expect(launched.allSatisfy { !$0.isTerminated })
            store.prepare(selectedOnly: true)
            store.confirm()
            for _ in 0..<100 {
                if !store.isWorking { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(!store.isWorking)
            #expect(launched[0].isTerminated)
            #expect(!launched[1].isTerminated)
            #expect(store.results.first?.outcome == .quit)
            #expect(store.selected.isEmpty)
            #expect(store.resultSummary == "1 of 1 apps closed.")
            store.show(app)
            #expect(store.activationError?.contains("already closed") == true)
            #expect(launched[0].isTerminated, "Show must not relaunch a closed target")
        }
    }

    @Test func appExitingDuringPreviewRetainsItsIdentityAndReportsClosed() async throws {
        try await withFixtures { store, launched, _ in
            let app = try #require(store.applications.first { $0.application == launched[0] })
            let original = app.info
            store.selected = [app.id]
            store.prepare(selectedOnly: true)
            #expect(store.pending?.map(\.id) == [original.id])
            #expect(launched[0].terminate())
            for _ in 0..<100 {
                if launched[0].isTerminated { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(launched[0].isTerminated)
            #expect(app.info.name == original.name)
            #expect(app.info.protectionKey == original.protectionKey)
            store.confirm()
            for _ in 0..<100 {
                if !store.isWorking { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.isWorking)
            #expect(store.results.map(\.outcome) == [.alreadyClosed])
            #expect(store.results.first?.app.id == original.id)
            #expect(store.results.first?.app.name == original.name)
            #expect(store.resultSummary == "1 of 1 apps closed.")
            #expect(!launched[1].isTerminated)
        }
    }

    @Test func stopLeavesUnsentTargetRunningAndLateExitReconciles() async throws {
        try await withFixtures(refusing: true) { store, launched, _ in
            let first = try #require(store.applications.first { $0.application == launched[0] })
            let second = try #require(store.applications.first { $0.application == launched[1] })
            store.pending = [first, second]
            store.confirm()
            for _ in 0..<50 {
                if !store.currentName.isEmpty { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.currentName.isEmpty)
            store.cancelCurrentOperation()
            for _ in 0..<50 {
                if !store.isWorking { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.isWorking)
            #expect(store.results.map(\.outcome) == [.cancelled, .cancelled])
            #expect(launched.allSatisfy { !$0.isTerminated })
            // An external exit after cancellation must reconcile. The refusing fixture
            // has no documents; only this harness force-cleans its retained object.
            launched[0].forceTerminate()
            for _ in 0..<50 {
                store.refresh()
                if store.results.first?.outcome == .alreadyClosed { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(store.results.map(\.outcome) == [.alreadyClosed, .cancelled])
            #expect(!launched[1].isTerminated)
            #expect(store.resultSummary.contains("1 of 2 apps closed."))
        }
    }

    @Test func searchScopeCountsAndPreviewDoNotHideSelectedTargets() async throws {
        try await withFixtures { store, launched, _ in
            let instances = store.applications.filter { launched.contains($0.application) }
            store.query = try #require(launched[0].bundleIdentifier)
            store.selectVisible()
            #expect(store.visible.count == 2)
            #expect(store.selectedCount == 2)
            #expect(store.hiddenSelectedCount == 0)
            #expect(!store.canSelectVisible)
            store.query = "no matching apps \(UUID())"
            #expect(store.hiddenSelectedCount == 2)
            #expect(store.eligibleOutsideSearchCount == store.eligible.count)
            #expect(!store.canSelectVisible)
            store.prepare(selectedOnly: true)
            #expect(Set(store.pending?.map(\.id) ?? []) == Set(instances.map(\.id)))
            #expect(store.pendingOutsideSearchCount == 2)
            store.selected = [instances[0].id]
            store.query = "   \n"
            #expect(!store.isFiltering)
            #expect(store.hiddenSelectedCount == 0)
            #expect(store.eligibleOutsideSearchCount == 0)
            store.selectVisible()
            #expect(store.selected == [instances[0].id], "Selection cannot change behind an open preview")
            store.pending = nil
            store.toggleProtection(instances[0])
            #expect(store.selectedCount == 0)
            #expect(launched.allSatisfy { !$0.isTerminated })
        }
    }

    @Test func recoveryRetainsOriginalInstancesExcludesNewLaunchesAndRequiresReview() async throws {
        try await withFixtures(refusingFirstOnly: true) { store, launched, _ in
            let first = try #require(store.applications.first { $0.application == launched[0] })
            let second = try #require(store.applications.first { $0.application == launched[1] })
            let fixtureURL = try #require(launched[0].bundleURL)
            store.pending = [first, second]
            store.confirm()
            for _ in 0..<50 {
                if store.currentPosition == 1 { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(store.targetCount == 2)
            #expect(store.currentPosition == 1)
            store.stop()
            for _ in 0..<50 {
                if !store.isWorking { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.isWorking)
            #expect(store.currentPosition == 0)
            #expect(store.remainingTargets.map(\.id) == [first.id, second.id])
            // Close only our disposable fixture, then launch a replacement of the same bundle.
            launched[0].forceTerminate()
            for _ in 0..<50 {
                if launched[0].isTerminated { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.createsNewApplicationInstance = true
            let replacement = try await NSWorkspace.shared.openApplication(at: fixtureURL, configuration: configuration)
            guard replacement.bundleURL?.resolvingSymlinksInPath() == fixtureURL.resolvingSymlinksInPath() else {
                throw Failure(message: "Replacement launch returned an unexpected bundle")
            }
            do {
                for _ in 0..<50 {
                    store.refresh()
                    if store.applications.contains(where: { $0.application == replacement }) { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(store.applications.contains { $0.application == replacement })
                store.selected = []
                store.query = "no matches \(UUID())"
                store.prepareRemaining()
                #expect(store.pending?.map(\.id) == [second.id])
                #expect(store.pendingOutsideSearchCount == 1)
                #expect(!store.isWorking, "Recovery must preview, never automatically dispatch")
                #expect(!replacement.isTerminated)
                store.pending = nil
                store.toggleProtection(second)
                store.prepareRemaining()
                #expect(store.pending == nil, "Keep is rechecked before recovery")
                store.toggleProtection(second)
                store.prepareRemaining()
                #expect(store.pending?.map(\.id) == [second.id])
                store.confirm()
                for _ in 0..<100 {
                    if !store.isWorking { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                #expect(!store.isWorking)
                #expect(launched[1].isTerminated, "Only the approved remaining instance should close")
                #expect(!replacement.isTerminated, "A replacement with the same bundle must remain untouched")
                #expect(store.remainingTargets.isEmpty)
            } catch {
                #expect(await finishFixtures([replacement]))
                throw error
            }
            #expect(await finishFixtures([replacement]))
        }
    }

    @Test func realTimeoutStopsBatchAndRepeatedActionsCannotReplaceIt() async throws {
        try await withFixtures(refusingFirstOnly: true) { store, launched, defaults in
            let first = try #require(store.applications.first { $0.application == launched[0] })
            let second = try #require(store.applications.first { $0.application == launched[1] })
            store.selected = [first.id, second.id]
            store.pending = [first, second]
            store.confirm()
            // These represent rapid repeated actions before and during async dispatch.
            store.confirm()
            store.quitOne(second)
            store.prepare(selectedOnly: true)
            store.prepareRemaining()
            store.toggleProtection(second)
            store.selectVisible()
            #expect(store.pending == nil)
            #expect(store.targetCount == 2)
            #expect(store.protectedKeys.isEmpty)
            #expect(defaults.stringArray(forKey: "protectedApps.v1") == nil)
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(12))
            while store.isWorking && clock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.isWorking, "A refusal must resolve into a bounded failure state")
            #expect(store.results.map(\.outcome) == [.stillRunning, .notAttempted])
            #expect(launched.allSatisfy { !$0.isTerminated })
            #expect(store.remainingTargets.map(\.id) == [first.id, second.id])
            store.prepareRemaining()
            #expect(store.pending?.map(\.id) == [first.id, second.id])
            store.cancelCurrentOperation()
            #expect(store.pending == nil)
            #expect(launched.allSatisfy { !$0.isTerminated })
        }
    }

    @Test func policyChangeAfterPreviewIsRejectedAtNativeDispatch() async throws {
        try await withFixtures(policyControlled: true) { store, launched, _ in
            let first = try #require(store.applications.first { $0.application == launched[0] })
            store.selected = [first.id]
            store.prepare(selectedOnly: true)
            let control = try #require(launched[0].bundleURL).deletingLastPathComponent().appendingPathComponent("policy.txt")
            try "accessory".write(to: control, atomically: true, encoding: .utf8)
            for _ in 0..<100 {
                if first.application.activationPolicy == .accessory { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(first.application.activationPolicy == .accessory)
            #expect(store.pending?.map(\.id) == [first.id], "Inventory changes must not substitute frozen targets")
            #expect(!first.requestTermination(), "The platform adapter independently rejects nonregular targets")
            store.confirm()
            for _ in 0..<100 {
                if !store.isWorking { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(!store.isWorking)
            #expect(store.results.map(\.outcome) == [.protected])
            #expect(launched.allSatisfy { !$0.isTerminated })
        }
    }
}
