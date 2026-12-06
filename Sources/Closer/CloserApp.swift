import AppKit
import SwiftUI

@main struct CloserApp: App {
  @StateObject private var store = AppStore()
  @AppStorage("largerText.v1") private var largerText = false
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  var body: some Scene {
    Window("Closer", id: "main") {
      ContentView(store: store)
        .frame(minWidth: 660, minHeight: 520)
        .background(ReopenSupport(delegate: delegate))
    }
    .defaultSize(width: 760, height: 680)
    .commands {
      CommandGroup(after: .toolbar) {
        Toggle("Larger Text (200%)", isOn: $largerText)
          .keyboardShortcut("l", modifiers: [.command, .shift])
      }
      CommandGroup(after: .newItem) {
        Button("Refresh Applications") { store.refresh() }.keyboardShortcut("r")
        Button(store.pending != nil ? "Cancel Quit Preview" : "Stop Remaining Quit Requests") {
          store.cancelCurrentOperation()
        }
        .keyboardShortcut(".")
        .disabled(store.pending == nil && !store.isWorking)
      }
    }
    MenuBarExtra("Closer", systemImage: "rectangle.stack.badge.minus") {
      MenuContent(store: store)
    }
  }
}

private struct ReopenSupport: View {
  @Environment(\.openWindow) private var openWindow
  let delegate: AppDelegate
  var body: some View {
    Color.clear.onAppear {
      delegate.reopenMainWindow = { openWindow(id: "main") }
    }
  }
}

struct MenuContent: View {
  @ObservedObject var store: AppStore
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Text("\(store.applications.count) running apps")
    Button("Open Closer") {
      openWindow(id: "main")
      NSApp.activate(ignoringOtherApps: true)
    }
    Divider()
    Text("Review and quit apps in Closer.")
    Button("Quit Closer") { NSApp.terminate(nil) }.keyboardShortcut("q")
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  var reopenMainWindow: (() -> Void)?
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    reopenMainWindow?()
    sender.activate(ignoringOtherApps: true)
    return false
  }
}
