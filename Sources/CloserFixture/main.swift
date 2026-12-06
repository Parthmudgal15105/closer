import AppKit

/// Disposable app used only by scripts/smoke-test.sh. Never contains user documents.
@MainActor final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var policyTask: Task<Void, Never>?
    private var prompts: Bool {
        CommandLine.arguments.contains("--prompt") || Bundle.main.object(forInfoDictionaryKey: "CloserFixturePrompt") as? Bool == true
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opt-in integration control, confined to this document-free test executable.
        if let path = ProcessInfo.processInfo.environment["CLOSER_FIXTURE_POLICY_FILE"] {
            policyTask = Task {
                while !Task.isCancelled {
                    if let value = try? String(contentsOfFile: path, encoding: .utf8),
                       ["regular", "accessory"].contains(value) {
                        let policy: NSApplication.ActivationPolicy = value == "regular" ? .regular : .accessory
                        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
                    }
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        }
        guard prompts else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 140),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Closer Test App"
        let label = NSTextField(wrappingLabelWithString: "Disposable Closer fixture. Quit this app from Closer to test a confirmation dialog. No user documents are opened.")
        label.frame = NSRect(x: 24, y: 30, width: 390, height: 70)
        window.contentView?.addSubview(label)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if prompts {
            let alert = NSAlert()
            alert.messageText = "Keep this disposable test app open?"
            alert.informativeText = "This tests Closer’s handling of an app-owned confirmation. No documents or user data are involved."
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Quit Test App")
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
        return ProcessInfo.processInfo.environment["CLOSER_FIXTURE_REFUSE"] == "1" ? .terminateCancel : .terminateNow
    }
}

let app = NSApplication.shared
let delegate = FixtureDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
