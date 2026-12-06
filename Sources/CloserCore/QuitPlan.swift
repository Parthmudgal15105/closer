import Foundation

public struct AppInfo: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let protectionKey: String?
    public let isRegular: Bool
    public let isEssential: Bool

    public init(id: UUID = UUID(), name: String, protectionKey: String?, isRegular: Bool = true, isEssential: Bool = false) {
        self.id = id
        self.name = name
        self.protectionKey = protectionKey
        self.isRegular = isRegular
        self.isEssential = isEssential
    }

    public func isProtected(by keys: Set<String>) -> Bool {
        isEssential || protectionKey.map(keys.contains) == true
    }

    public func canQuit(protectedKeys: Set<String>) -> Bool {
        isRegular && !isProtected(by: protectedKeys)
    }
}

@MainActor public protocol QuitApplication: AnyObject {
    var info: AppInfo { get }
    var isTerminated: Bool { get }
    func requestTermination() -> Bool
}

public enum QuitOutcome: String, Sendable {
    case quit, alreadyClosed, protected, rejected, stillRunning, cancelled, notAttempted
}

public struct QuitResult: Identifiable, Equatable, Sendable {
    public let app: AppInfo
    public let outcome: QuitOutcome
    public var id: UUID { app.id }
    public init(app: AppInfo, outcome: QuitOutcome) { self.app = app; self.outcome = outcome }
}

/// Plans hold application objects, never PID lookups. A restarted app is a different target.
@MainActor public enum QuitPlan {
    public static func targets(from apps: [any QuitApplication], selected: Set<UUID>?, protectedKeys: Set<String>) -> [any QuitApplication] {
        var seen: Set<UUID> = []
        return apps.filter {
            let info = $0.info
            return seen.insert(info.id).inserted && info.canQuit(protectedKeys: protectedKeys)
                && !$0.isTerminated && (selected?.contains(info.id) ?? true)
        }
    }

    /// Stop after an unresolved request so a batch cannot pile up save dialogs.
    /// Protection is read again immediately before each request.
    public static func run(
        _ targets: [any QuitApplication],
        protectedKeys: () -> Set<String>,
        polls: Int = 80,
        wait: () async throws -> Void = { try await Task.sleep(for: .milliseconds(100)) },
        progress: (AppInfo) -> Void = { _ in }
    ) async -> [QuitResult] {
        var results: [QuitResult] = []
        var stopped = false
        for target in targets {
            let info = target.info
            let outcome: QuitOutcome
            if Task.isCancelled {
                outcome = .cancelled
            } else if stopped {
                outcome = .notAttempted
            } else if target.isTerminated {
                // After exit, native eligibility properties may no longer be meaningful.
                outcome = .alreadyClosed
            } else if !info.canQuit(protectedKeys: protectedKeys()) {
                outcome = .protected
            } else {
                progress(info)
                let accepted = target.requestTermination()
                if target.isTerminated {
                    outcome = .quit
                } else if !accepted {
                    outcome = .rejected
                    stopped = true
                } else {
                    for _ in 0..<max(0, polls) {
                        if target.isTerminated || Task.isCancelled { break }
                        do { try await wait() } catch { break }
                    }
                    if target.isTerminated { outcome = .quit }
                    else if Task.isCancelled { outcome = .cancelled }
                    else { outcome = .stillRunning }
                    stopped = outcome != .quit
                }
            }
            results.append(QuitResult(app: info, outcome: outcome))
        }
        return results
    }
}
