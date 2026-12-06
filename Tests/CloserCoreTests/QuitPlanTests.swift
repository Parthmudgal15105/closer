import Foundation
import Testing
@testable import CloserCore

@MainActor final class FakeApp: QuitApplication {
    var info: AppInfo
    var isTerminated = false
    var accepts = true
    var exitsOnRequest = true
    var requests = 0
    init(_ name: String = "Test", key: String? = "bundle:test", regular: Bool = true, essential: Bool = false) {
        info = AppInfo(name: name, protectionKey: key, isRegular: regular, isEssential: essential)
    }
    func requestTermination() -> Bool {
        requests += 1
        if accepts && exitsOnRequest { isTerminated = true }
        return accepts
    }
}

@Suite @MainActor struct QuitPlanTests {
    @Test func eligibilityExcludesProtectedSystemBackgroundAndExitedApps() {
        let normal = FakeApp(key: "bundle:normal")
        let protected = FakeApp()
        let essential = FakeApp(essential: true)
        let background = FakeApp(regular: false)
        let closed = FakeApp(); closed.isTerminated = true
        let targets = QuitPlan.targets(from: [normal, protected, essential, background, closed, normal], selected: nil, protectedKeys: ["bundle:test"])
        #expect(targets.map(\.info.id) == [normal.info.id])
    }

    @Test func selectedPlanOnlyContainsSelectedInstances() {
        let a = FakeApp(), b = FakeApp()
        #expect(QuitPlan.targets(from: [a, b], selected: [a.info.id], protectedKeys: []).map(\.info.id) == [a.info.id])
        #expect(QuitPlan.targets(from: [a], selected: [], protectedKeys: []).isEmpty)
    }

    @Test func verifiesExitAndDoesNotCountAcceptedRequestAsSuccess() async {
        let app = FakeApp(); app.exitsOnRequest = false
        let results = await QuitPlan.run([app], protectedKeys: { [] }, polls: 1, wait: {})
        #expect(results.first?.outcome == .stillRunning)
        #expect(app.requests == 1)
    }

    @Test func unresolvedRequestStopsFollowingApps() async {
        let a = FakeApp(), b = FakeApp(); a.exitsOnRequest = false
        let results = await QuitPlan.run([a, b], protectedKeys: { [] }, polls: 0)
        #expect(results.map(\.outcome) == [.stillRunning, .notAttempted])
        #expect(b.requests == 0)
    }

    @Test func rejectedRequestStopsFollowingApps() async {
        let a = FakeApp(), b = FakeApp(); a.accepts = false
        let results = await QuitPlan.run([a, b], protectedKeys: { [] })
        #expect(results.map(\.outcome) == [.rejected, .notAttempted])
        #expect(b.requests == 0)
    }

    @Test func alreadyExitedIsNotRequestedAgain() async {
        let app = FakeApp(); app.isTerminated = true
        let result = await QuitPlan.run([app], protectedKeys: { [] })
        #expect(result.first?.outcome == .alreadyClosed)
        #expect(app.requests == 0)
    }

    @Test func exitedAppWithChangedActivationPolicyIsClosedRatherThanProtected() async {
        let app = FakeApp()
        let original = app.info
        let targets = QuitPlan.targets(from: [app], selected: nil, protectedKeys: [])
        // AppKit properties can change or become unavailable after the process exits.
        app.isTerminated = true
        app.info = AppInfo(id: original.id, name: original.name, protectionKey: original.protectionKey, isRegular: false)
        let result = await QuitPlan.run(targets, protectedKeys: { [] })
        #expect(result.first?.outcome == .alreadyClosed)
        #expect(app.requests == 0)
    }

    @Test func protectionIsRecheckedAfterPreview() async {
        let app = FakeApp()
        let targets = QuitPlan.targets(from: [app], selected: nil, protectedKeys: [])
        let result = await QuitPlan.run(targets, protectedKeys: { ["bundle:test"] })
        #expect(result.first?.outcome == .protected)
        #expect(app.requests == 0)
    }

    @Test func essentialAndBackgroundAppsCannotBeRequestedEvenWithHandmadePlan() async {
        let a = FakeApp(essential: true), b = FakeApp(regular: false)
        let results = await QuitPlan.run([a, b], protectedKeys: { [] })
        #expect(results.map(\.outcome) == [.protected, .protected])
        #expect(a.requests + b.requests == 0)
    }

    @Test func exitsObservedDuringWaitCountAsSuccess() async {
        let app = FakeApp(); app.exitsOnRequest = false
        let result = await QuitPlan.run([app], protectedKeys: { [] }, polls: 2, wait: { app.isTerminated = true })
        #expect(result.first?.outcome == .quit)
    }

    @Test func cancellationStopsRequestsAndDoesNotClaimUndo() async {
        let a = FakeApp(), b = FakeApp(); a.exitsOnRequest = false
        let task = Task { @MainActor in
            await QuitPlan.run([a, b], protectedKeys: { [] }, wait: { try await Task.sleep(for: .seconds(30)) })
        }
        while a.requests == 0 { await Task.yield() }
        task.cancel()
        let results = await task.value
        #expect(results.map(\.outcome) == [.cancelled, .cancelled])
        #expect(a.requests == 1)
        #expect(b.requests == 0)
    }

    @Test func frozenPlanDoesNotIncludeAppsOpenedLater() async {
        let first = FakeApp(), later = FakeApp()
        let targets = QuitPlan.targets(from: [first], selected: nil, protectedKeys: [])
        let results = await QuitPlan.run(targets, protectedKeys: { [] })
        #expect(results.map(\.outcome) == [.quit])
        #expect(later.requests == 0)
    }

    @Test func planningPreservesScopeAcross512InputCombinations() {
        let apps = [FakeApp("A", key: "bundle:a"), FakeApp("B", key: "bundle:b"),
                    FakeApp("Essential", essential: true), FakeApp("Accessory", regular: false),
                    FakeApp("Closed"), FakeApp("No bundle", key: nil)]
        apps[4].isTerminated = true
        for selectionMask in 0..<64 {
            let selected = Set(apps.indices.filter { selectionMask & (1 << $0) != 0 }.map { apps[$0].info.id })
            for protectionMask in 0..<4 {
                var keys: Set<String> = []
                if protectionMask & 1 != 0 { keys.insert("bundle:a") }
                if protectionMask & 2 != 0 { keys.insert("bundle:b") }
                for reversed in [false, true] {
                    let ordered = reversed ? Array(apps.reversed()) : apps
                    let expected = ordered.filter { app in
                        let allowed = (app === apps[0] && protectionMask & 1 == 0)
                            || (app === apps[1] && protectionMask & 2 == 0) || app === apps[5]
                        return allowed && selected.contains(app.info.id)
                    }.map(\.info.id)
                    let actual = QuitPlan.targets(from: ordered + ordered, selected: selected, protectedKeys: keys)
                    #expect(actual.map(\.info.id) == expected,
                            "selection=\(selectionMask), protection=\(protectionMask), reversed=\(reversed)")
                }
            }
        }
    }

    @Test func laterTargetsRecheckPolicyProtectionAndExitAfterEarlierWait() async {
        let first = FakeApp(), accessory = FakeApp(), kept = FakeApp(key: "bundle:kept")
        let closed = FakeApp(), last = FakeApp()
        first.exitsOnRequest = false
        let targets = QuitPlan.targets(from: [first, accessory, kept, closed, last], selected: nil, protectedKeys: [])
        var keys: Set<String> = []
        let results = await QuitPlan.run(targets, protectedKeys: { keys }, polls: 1, wait: {
            first.isTerminated = true
            let old = accessory.info
            accessory.info = AppInfo(id: old.id, name: old.name, protectionKey: old.protectionKey, isRegular: false)
            keys.insert("bundle:kept")
            closed.isTerminated = true
        })
        #expect(results.map(\.outcome) == [.quit, .protected, .protected, .alreadyClosed, .quit])
        #expect([first, accessory, kept, closed, last].map(\.requests) == [1, 0, 0, 0, 1])
    }

    @Test func cancellationBeforeTaskStartsSendsNoRequests() async {
        let first = FakeApp(), second = FakeApp()
        let task = Task { @MainActor in await QuitPlan.run([first, second], protectedKeys: { [] }) }
        task.cancel()
        #expect(await task.value.map(\.outcome) == [.cancelled, .cancelled])
        #expect(first.requests + second.requests == 0)
    }

    @Test func observedExitWinsCancellationButFollowingRequestsStop() async {
        let first = FakeApp(), second = FakeApp()
        first.exitsOnRequest = false
        let task = Task { @MainActor in
            await QuitPlan.run([first, second], protectedKeys: { [] }, polls: 1, wait: {
                first.isTerminated = true
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        #expect(await task.value.map(\.outcome) == [.quit, .cancelled])
        #expect(first.requests == 1 && second.requests == 0)
    }

    @Test func failedWaitStopsBatchWithoutReportingSuccess() async {
        struct WaitFailure: Error {}
        let first = FakeApp(), second = FakeApp()
        first.exitsOnRequest = false
        let results = await QuitPlan.run([first, second], protectedKeys: { [] }, wait: { throw WaitFailure() })
        #expect(results.map(\.outcome) == [.stillRunning, .notAttempted])
        #expect(first.requests == 1 && second.requests == 0)
    }
}
