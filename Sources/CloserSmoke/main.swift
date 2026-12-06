import AppKit
import CloserCore
import CloserPlatform

@main struct Smoke {
    struct Failure: Error, CustomStringConvertible { let description: String }
    @MainActor static func main() async throws {
        guard CommandLine.arguments.count == 3 else { throw Failure(description: "Usage: CloserSmoke NORMAL_FIXTURE REFUSING_FIXTURE") }
        let normalURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let refusingURL = URL(fileURLWithPath: CommandLine.arguments[2])
        var owned: [NSRunningApplication] = []
        do {
            let normal = try await launchFixture(at: normalURL, refusing: false)
            owned.append(normal)
            let refusing = try await launchFixture(at: refusingURL, refusing: true)
            owned.append(refusing)
            try await exercise(normal: normal, refusing: refusing)
        } catch {
            if !(await cleanup(owned)) { print("Fixture cleanup timed out after test failure; inspect retained fixture directory.") }
            throw error
        }
        guard await cleanup(owned) else { throw Failure(description: "Fixture cleanup timed out") }
        print("PASS: discovery, stable object identity, keep protection, declined quit, stopped batch, verified normal exit, exited-app removal, Finder/self protection. Only owned fixture instances were targeted and cleanup completed.")
    }

    @MainActor private static func launchFixture(at url: URL, refusing: Bool) async throws -> NSRunningApplication {
        // Guardrail: tests may launch and terminate only these purpose-built bundles.
        guard Bundle(url: url)?.bundleIdentifier?.hasPrefix("local.closer.fixture.") == true else {
            throw Failure(description: "Refusing a non-fixture app")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = true
        if refusing { configuration.environment = ["CLOSER_FIXTURE_REFUSE": "1"] }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        guard app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL else {
            throw Failure(description: "Launch returned a different bundle; leaving it untouched")
        }
        return app
    }

    @MainActor private static func cleanup(_ apps: [NSRunningApplication]) async -> Bool {
        // Objects are owned only after exact bundle-path validation. Never look up by PID.
        for app in apps where !app.isTerminated { app.forceTerminate() }
        for _ in 0..<100 {
            if apps.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return apps.allSatisfy(\.isTerminated)
    }

    @MainActor private static func exercise(normal: NSRunningApplication, refusing: NSRunningApplication) async throws {
        let workspace = MacWorkspace()
        var list = workspace.applications()
        for _ in 0..<50 {
            if list.contains(where: { $0.application == normal }) && list.contains(where: { $0.application == refusing }) { break }
            try await Task.sleep(for: .milliseconds(100))
            list = workspace.applications()
        }
        guard let a = list.first(where: { $0.application == normal }),
              let b = list.first(where: { $0.application == refusing }) else { throw Failure(description: "Fixtures not discovered") }
        guard workspace.applications().first(where: { $0.application == normal })?.id == a.id else {
            throw Failure(description: "Application identity changed across refresh")
        }
        let kept = await QuitPlan.run([a], protectedKeys: { [a.info.protectionKey!] })
        guard kept.first?.outcome == .protected, !normal.isTerminated else { throw Failure(description: "Protection failed") }
        let paused = await QuitPlan.run([b, a], protectedKeys: { [] }, polls: 10)
        guard paused.map(\.outcome) == [.stillRunning, .notAttempted], !normal.isTerminated else {
            throw Failure(description: "Refusal was treated as success or batch did not pause")
        }
        let closed = await QuitPlan.run([a], protectedKeys: { [] })
        guard closed.first?.outcome == .quit, normal.isTerminated else { throw Failure(description: "Normal quit failed") }
        guard !workspace.applications().contains(where: { $0.application == normal }) else {
            throw Failure(description: "Exited fixture remained in inventory")
        }
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        if let finder {
            let protectedFinder = MacApplication(finder)
            guard protectedFinder.info.isEssential else { throw Failure(description: "Finder protection missing") }
        }
        guard MacApplication(.current).requestTermination() == false else { throw Failure(description: "Self protection failed") }
    }
}
