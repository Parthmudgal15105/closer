import AppKit
import CloserCore

@MainActor public final class MacApplication: QuitApplication, Identifiable {
    public let id = UUID()
    public let application: NSRunningApplication
    public init(_ application: NSRunningApplication) { self.application = application }

    public var info: AppInfo {
        AppInfo(id: id, name: application.localizedName ?? "Unnamed app",
                protectionKey: application.bundleIdentifier.map { "bundle:\($0)" }
                    ?? application.bundleURL.map { "path:\($0.standardizedFileURL.path)" },
                isRegular: application.activationPolicy == .regular,
                isEssential: application == .current || application.bundleIdentifier == "com.apple.finder")
    }
    public var isTerminated: Bool { application.isTerminated }
    public func requestTermination() -> Bool {
        guard info.canQuit(protectedKeys: []), !isTerminated else { return false }
        return application.terminate()
    }
}

@MainActor public final class MacWorkspace {
    private var cache: [MacApplication] = []
    public init() {}
    public func applications() -> [MacApplication] {
        let running = NSWorkspace.shared.runningApplications
        // Identity belongs to a live process, not to its current visibility policy.
        // Keep previously visible adapters while accessory; discard them on exit.
        cache.removeAll { $0.isTerminated || !running.contains($0.application) }
        let visible = running.filter { !$0.isTerminated && $0.activationPolicy == .regular && $0 != .current }.map { app in
            if let existing = cache.first(where: { $0.application == app }) { return existing }
            let observed = MacApplication(app)
            cache.append(observed)
            return observed
        }
        // Read each sort key once per refresh. Building full AppInfo for every
        // comparison also reads protection and policy metadata the sort never uses.
        return visible.map { (app: $0, name: $0.application.localizedName ?? "Unnamed app") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map(\.app)
    }
}
