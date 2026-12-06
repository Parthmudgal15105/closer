import AppKit
import Combine
import CloserCore
import CloserPlatform

@MainActor final class AppStore: ObservableObject {
    @Published var applications: [MacApplication] = []
    @Published var selected: Set<UUID> = []
    @Published var query = ""
    @Published var protectedKeys: Set<String>
    @Published var pending: [MacApplication]? = nil
    @Published var isWorking = false
    @Published var currentName = ""
    @Published var currentPosition = 0
    @Published var results: [QuitResult] = []
    @Published var activationError: String?
    private let workspace = MacWorkspace()
    private let defaults: UserDefaults
    private var subscriptions: Set<AnyCancellable> = []
    private var policyObservations: [PolicyObservation] = []
    private var task: Task<Void, Never>?
    private var lastTargets: [MacApplication] = []
    private var currentID: UUID?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        protectedKeys = Set(defaults.stringArray(forKey: "protectedApps.v1") ?? [])
        NSWorkspace.shared.publisher(for: \.runningApplications)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification] {
            center.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in
                self?.refresh()
            }.store(in: &subscriptions)
        }
        refresh()
    }

    var isFiltering: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var visible: [MacApplication] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return applications.filter {
            term.isEmpty || $0.info.name.localizedCaseInsensitiveContains(term)
                || ($0.application.bundleIdentifier?.localizedCaseInsensitiveContains(term) == true)
        }
    }
    var eligible: [MacApplication] { applications.filter(canQuit) }
    var selectedCount: Int { eligible.filter { selected.contains($0.id) }.count }
    var hiddenSelectedCount: Int {
        let visibleIDs = Set(visible.map(\.id))
        return eligible.filter { selected.contains($0.id) && !visibleIDs.contains($0.id) }.count
    }
    var eligibleOutsideSearchCount: Int {
        let visibleIDs = Set(visible.map(\.id))
        return eligible.filter { !visibleIDs.contains($0.id) }.count
    }
    var canSelectVisible: Bool { visible.contains { canQuit($0) && !selected.contains($0.id) } }
    var pendingOutsideSearchCount: Int {
        let visibleIDs = Set(visible.map(\.id))
        return (pending ?? []).filter { !visibleIDs.contains($0.id) }.count
    }
    var targetCount: Int { lastTargets.count }
    /// Recovery is limited to still-running instances from the last operation.
    /// A new launch with the same bundle identifier must never be substituted.
    var remainingTargets: [MacApplication] {
        let unfinished = Set(results.filter {
            [.stillRunning, .rejected, .cancelled, .notAttempted].contains($0.outcome)
        }.map(\.id))
        return QuitPlan.targets(from: lastTargets, selected: unfinished, protectedKeys: protectedKeys)
            .compactMap { $0 as? MacApplication }
    }
    func isProtected(_ app: MacApplication) -> Bool { app.info.isProtected(by: protectedKeys) }
    func canQuit(_ app: MacApplication) -> Bool { app.info.canQuit(protectedKeys: protectedKeys) && !app.isTerminated }
    func refresh() {
        observePolicyChanges()
        applications = workspace.applications()
        let liveSelection = selected.intersection(Set(eligible.map(\.id)))
        if liveSelection != selected { selected = liveSelection }
        // A save prompt may be resolved after our bounded wait. Reconcile actual late exits.
        let reconciled = results.map { result in
            guard [.stillRunning, .rejected, .cancelled, .notAttempted].contains(result.outcome),
                  lastTargets.first(where: { $0.id == result.id })?.isTerminated == true else { return result }
            return QuitResult(app: result.app, outcome: .alreadyClosed)
        }
        if reconciled != results { results = reconciled }
    }
    /// NSWorkspace posts no list change or notification when an app switches between
    /// regular and accessory, so observe each running app's policy directly.
    private func observePolicyChanges() {
        let running = NSWorkspace.shared.runningApplications
        policyObservations.removeAll { $0.application.isTerminated || !running.contains($0.application) }
        for app in running where app != .current && !policyObservations.contains(where: { $0.application == app }) {
            policyObservations.append(PolicyObservation(app) { [weak self] in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
            })
        }
    }
    func toggleProtection(_ app: MacApplication) {
        guard !app.info.isEssential, let key = app.info.protectionKey, !isWorking, pending == nil else { return }
        if protectedKeys.contains(key) { protectedKeys.remove(key) } else { protectedKeys.insert(key) }
        // Keep applies to every instance of this bundle, not just the clicked row.
        selected.formIntersection(Set(eligible.map(\.id)))
        defaults.set(protectedKeys.sorted(), forKey: "protectedApps.v1")
    }
    func show(_ app: MacApplication) {
        activationError = nil
        guard !app.isTerminated else {
            activationError = "\(app.info.name) has already closed. Refresh the list and choose a running app."
            refresh()
            return
        }
        NSApplication.shared.yieldActivation(to: app.application)
        if !app.application.activate(from: .current, options: [.activateAllWindows]) && !app.application.isActive {
            activationError = "Couldn’t show \(app.info.name). Open it from the Dock or Command-Tab to check for a dialog."
        }
    }
    func showCurrent() {
        guard let app = lastTargets.first(where: { $0.id == currentID }) else { return }
        show(app)
    }
    func selectVisible() {
        guard !isWorking, pending == nil else { return }
        selected.formUnion(visible.filter(canQuit).map(\.id))
    }
    func prepareRemaining() {
        guard !isWorking, pending == nil else { return }
        refresh()
        let targets = remainingTargets
        pending = targets.isEmpty ? nil : targets
    }
    func resultTarget(_ result: QuitResult) -> MacApplication? {
        lastTargets.first { $0.id == result.id && !$0.isTerminated }
    }
    func prepare(selectedOnly: Bool) {
        guard !isWorking, pending == nil else { return }
        refresh()
        let targets = QuitPlan.targets(from: applications, selected: selectedOnly ? selected : nil, protectedKeys: protectedKeys)
        pending = targets.compactMap { $0 as? MacApplication }
        if pending?.isEmpty == true { pending = nil }
    }
    func quitOne(_ app: MacApplication) {
        guard !isWorking, pending == nil, canQuit(app) else { return }
        start([app])
    }
    func confirm() {
        guard let targets = pending else { return }
        pending = nil
        start(targets)
    }
    func stop() { task?.cancel() }
    /// Standard Cancel command: dismiss approval first, or stop unsent requests.
    func cancelCurrentOperation() {
        if pending != nil { pending = nil }
        else if isWorking { stop() }
    }
    private func start(_ targets: [MacApplication]) {
        guard !isWorking else { return }
        isWorking = true
        currentPosition = 0
        results = []
        activationError = nil
        lastTargets = targets
        task = Task { [weak self] in
            guard let self else { return }
            results = await QuitPlan.run(targets, protectedKeys: { self.protectedKeys }, progress: { info in
                self.currentName = info.name
                self.currentID = info.id
                self.currentPosition = (self.lastTargets.firstIndex(where: { $0.id == info.id }) ?? 0) + 1
            })
            isWorking = false
            currentName = ""
            currentPosition = 0
            currentID = nil
            refresh()
            task = nil
        }
    }
    var resultSummary: String {
        let closed = results.filter { $0.outcome == .quit || $0.outcome == .alreadyClosed }.count
        let unresolved = results.filter { $0.outcome == .stillRunning || $0.outcome == .rejected }.count
        let remaining = results.filter { $0.outcome == .cancelled || $0.outcome == .notAttempted }.count
        let kept = results.filter { $0.outcome == .protected }.count
        var parts = ["\(closed) of \(results.count) apps closed."]
        if unresolved > 0 { parts.append("\(unresolved) still open after a quit request. Check for a save dialog.") }
        if remaining > 0 { parts.append("\(remaining) stopped or not attempted.") }
        if kept > 0 { parts.append("\(kept) kept open.") }
        return parts.joined(separator: " ")
    }
}

/// Retains the observed app so its KVO registration always ends before the app can be released.
private final class PolicyObservation {
    let application: NSRunningApplication
    private var observation: NSKeyValueObservation?
    init(_ application: NSRunningApplication, onChange: @escaping @Sendable () -> Void) {
        self.application = application
        observation = application.observe(\.activationPolicy, options: [.new]) { _, _ in onChange() }
    }
    deinit { observation?.invalidate() }
}
