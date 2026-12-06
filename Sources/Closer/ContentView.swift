import Accessibility
import CloserCore
import CloserPlatform
import SwiftUI

struct ContentView: View {
  @ObservedObject var store: AppStore
  @FocusState private var searchFocused: Bool
  @FocusState private var cancelFocused: Bool
  @AppStorage("largerText.v1") private var largerText = false
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var resultsExpanded = false
  @State private var hoveredApp: UUID?
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

  private var textScale: CGFloat { largerText ? 2 : 1 }
  private func textFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
    .system(size: size * textScale, weight: weight)
  }
  private var secondaryText: Color { contrast == .increased ? .primary : .secondary }
  private var feedbackLayout: AnyLayout {
    largerText
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
      : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
  }
  private var labelFont: Font { textFont(11, weight: .semibold) }

  var body: some View {
    Group {
      if largerText {
        ScrollView { mainContent }
      } else {
        mainContent
      }
    }
    .font(textFont(13))
    .background(CloserStyle.canvas)
    .tint(CloserStyle.accent)
    .sheet(
      isPresented: Binding(get: { store.pending != nil }, set: { if !$0 { store.pending = nil } })
    ) {
      confirmation
    }
    .background {
      Button("Focus search") { searchFocused = true }.keyboardShortcut("f").hidden()
    }
    .onChange(of: store.isWorking) { _, working in
      if working { resultsExpanded = false }
    }
    .onChange(of: store.resultSummary) { _, summary in
      if !store.isWorking && !store.results.isEmpty {
        AccessibilityNotification.Announcement(summary).post()
      }
    }
    .onChange(of: store.currentPosition) { _, position in
      if store.isWorking && position > 0 {
        AccessibilityNotification.Announcement(
          "\(position) of \(store.targetCount). Waiting for \(store.currentName). The app may ask you to save.")
          .post()
      }
    }
    .onChange(of: store.activationError) { _, error in
      if let error { AccessibilityNotification.Announcement(error).post() }
    }
    .task(id: store.query) {
      guard store.isFiltering else { return }
      do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
      AccessibilityNotification.Announcement(
        "Showing \(store.visible.count) of \(store.applications.count) apps. Search only filters the view."
      ).post()
    }
  }

  private var mainContent: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      Divider()
      searchBar
      if store.isFiltering || store.selectedCount > 0 {
        scopeSummary
      }
      listHeading
      if store.visible.isEmpty {
        VStack(spacing: 12) {
          Image(systemName: store.isFiltering ? "magnifyingglass" : "checkmark.circle")
            .font(.system(size: 32, weight: .light)).foregroundStyle(CloserStyle.accent)
            .accessibilityHidden(true)
          Text(store.isFiltering ? "No matching apps" : "All clear").font(
            textFont(15, weight: .semibold))
          Text(
            store.isFiltering
              ? "Try another name or clear your search." : "Newly opened apps will appear here."
          )
          .foregroundStyle(secondaryText)
          if store.isFiltering {
            Button("Clear search") { store.query = "" }
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(CloserStyle.list)
      } else {
        if largerText {
          applicationRows.background(CloserStyle.list)
        } else {
          ScrollView { applicationRows }
            .background(CloserStyle.list).scrollIndicators(.automatic)
        }
      }
      Divider()
      feedback
      footer
    }
  }

  private var applicationRows: some View {
    VStack(spacing: 0) {
      ForEach(store.visible) { app in appRow(app) }
    }.padding(.horizontal, 12).padding(.vertical, 4)
  }

  private var scopeSummary: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text("Showing \(store.visible.count) of \(store.applications.count) apps")
        Spacer()
        if store.selectedCount > 0 {
          Text(
            "\(store.selectedCount) selected"
              + (store.hiddenSelectedCount > 0
                ? " · \(store.hiddenSelectedCount) outside search" : ""))
        }
      }
      if store.eligibleOutsideSearchCount > 0 {
        Text(
          "Quit all eligible also includes \(store.eligibleOutsideSearchCount) outside this search."
        )
      }
    }
    .font(textFont(12)).foregroundStyle(secondaryText)
    .padding(.horizontal, CloserStyle.inset).padding(.bottom, 10)
  }

  private var header: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .center, spacing: 20) {
        headerTitle
        Spacer(minLength: 8)
        headerMetrics
      }
      VStack(alignment: .leading, spacing: 12) {
        headerTitle
        headerMetrics
      }
    }.padding(.horizontal, CloserStyle.inset).padding(.vertical, 16)
  }

  private var headerTitle: some View {
    Group {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 7) {
          Image(systemName: "rectangle.stack.badge.minus")
            .font(textFont(14, weight: .medium)).foregroundStyle(CloserStyle.accent)
            .accessibilityHidden(true)
          Text("CLOSER").font(labelFont).tracking(2)
            .foregroundStyle(secondaryText)
        }
        Text("A little less open.").accessibilityAddTraits(.isHeader)
          .font(textFont(26, weight: .semibold)).tracking(-0.7)
        Text("See what’s running. Keep what matters.")
          .font(textFont(13)).foregroundStyle(secondaryText)
      }
    }
  }

  private var headerMetrics: some View {
    HStack(spacing: 22) {
      metric(store.applications.count, label: "Running")
      Rectangle().fill(CloserStyle.line).frame(width: 1, height: 32)
      metric(store.applications.filter { store.isProtected($0) }.count, label: "Kept open")
    }
  }

  private func metric(_ count: Int, label: String) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text("\(count)").font(textFont(26, weight: .medium)).monospacedDigit()
      Text(label).font(textFont(12)).foregroundStyle(secondaryText)
    }.accessibilityElement(children: .combine)
  }

  private var searchBar: some View {
    HStack(spacing: 12) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(secondaryText).accessibilityHidden(
          true)
        TextField("Search running apps", text: $store.query)
          .textFieldStyle(.plain).focused($searchFocused)
          .accessibilityLabel("Search running apps")
        if !store.query.isEmpty {
          Button {
            store.query = ""
          } label: {
            Image(systemName: "xmark.circle.fill").frame(minWidth: 24, minHeight: 24)
          }
          .buttonStyle(.plain).foregroundStyle(secondaryText).accessibilityLabel("Clear search")
        } else {
          Text("⌘F").font(textFont(12)).foregroundStyle(secondaryText).accessibilityHidden(true)
        }
      }
      .padding(.horizontal, 10).padding(.vertical, 8)
      .background(CloserStyle.list, in: RoundedRectangle(cornerRadius: 8))
      .overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          searchFocused ? CloserStyle.accent : CloserStyle.line,
          lineWidth: searchFocused ? 2 : 1))
      Button {
        store.refresh()
      } label: {
        Image(systemName: "arrow.clockwise")
      }
      .buttonStyle(.borderless).frame(width: 28, height: 28)
      .accessibilityLabel("Refresh running apps").help("Refresh (⌘R)")
    }.padding(.horizontal, CloserStyle.inset).padding(.vertical, 10)
  }

  private var listHeading: some View {
    ViewThatFits(in: .horizontal) {
      HStack {
        listTitle
        selectionActions
      }
      VStack(alignment: .leading, spacing: 10) {
        listTitle
        selectionActions
      }
    }
    .padding(.horizontal, CloserStyle.inset).padding(.vertical, 10)
    .overlay(alignment: .bottom) { Divider() }
  }

  private var listTitle: some View {
    Text(
      store.isFiltering
        ? "SEARCH RESULTS · \(store.visible.count)" : "APPLICATIONS · \(store.visible.count)"
    )
    .font(labelFont).tracking(1).foregroundStyle(secondaryText).accessibilityAddTraits(.isHeader)
  }

  private var selectionActions: some View {
    HStack(spacing: 12) {
      Button("Select visible") { store.selectVisible() }
        .buttonStyle(.borderless).font(textFont(12))
        .disabled(!store.canSelectVisible || store.isWorking || store.pending != nil)
      if !store.selected.isEmpty {
        Button("Clear selection") { store.selected.removeAll() }
          .buttonStyle(.borderless).font(textFont(12)).disabled(store.isWorking)
      }
      Spacer(minLength: 4)
      if !largerText {
        Text("KEEP OPEN").font(labelFont).tracking(0.6).foregroundStyle(secondaryText)
          .frame(width: CloserStyle.keepWidth)
        Color.clear.frame(width: CloserStyle.quitWidth, height: 1).accessibilityHidden(true)
      }
    }
  }

  private func appRow(_ app: MacApplication) -> some View {
    let selected = store.selected.contains(app.id)
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        Toggle(
          "Select \(app.info.name)",
          isOn: Binding(
            get: { store.selected.contains(app.id) },
            set: { if $0 { store.selected.insert(app.id) } else { store.selected.remove(app.id) } }
          )
        ).toggleStyle(.checkbox).labelsHidden()
          .disabled(!store.canQuit(app) || store.isWorking || store.pending != nil)
        appIcon(app, size: 34)
        VStack(alignment: .leading, spacing: 3) {
          Text(app.info.name).font(textFont(14, weight: .medium)).fixedSize(
            horizontal: false, vertical: true
          )
          .help(app.info.name + "\n" + (app.application.bundleIdentifier ?? "Running application"))
          Text(rowDetail(app)).font(textFont(12)).foregroundStyle(secondaryText).fixedSize(
            horizontal: false, vertical: true
          )
          .help(rowDetail(app))
        }.frame(maxWidth: .infinity, alignment: .leading)
        if !largerText { rowActions(app) }
      }
      if largerText { rowActions(app) }
    }
    .padding(.horizontal, CloserStyle.rowInset).padding(.vertical, 8)
    .background {
      RoundedRectangle(cornerRadius: 8)
        .fill(
          selected
            ? CloserStyle.accent.opacity(0.12)
            : hoveredApp == app.id ? Color.primary.opacity(0.035) : .clear)
    }
    .overlay {
      if selected && (differentiateWithoutColor || contrast == .increased) {
        RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary, lineWidth: 2)
      }
    }
    .onHover { hoveredApp = $0 ? app.id : nil }
    .accessibilityElement(children: .contain)
  }

  private func rowActions(_ app: MacApplication) -> some View {
    HStack(spacing: 12) {
      Button("Show") { store.show(app) }
        .buttonStyle(.borderless).frame(minWidth: CloserStyle.showWidth, minHeight: 28)
        .accessibilityLabel("Show \(app.info.name)")
        .help("Bring this app forward to check its windows or save dialog.")
        .disabled(store.pending != nil)
      if app.info.isEssential {
        Label("Always", systemImage: "lock.fill").font(textFont(12)).foregroundStyle(secondaryText)
          .lineLimit(1).fixedSize()
          .frame(minWidth: CloserStyle.keepWidth, minHeight: 28)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("\(app.info.name) always stays open")
          .help("Finder stays open. Closer never quits itself or background processes.")
        // A fixed width keeps this row's Show column aligned with rows that have a Quit button.
        Color.clear.frame(width: CloserStyle.quitWidth, height: 28).accessibilityHidden(true)
      } else {
        keepControl(app)
          .frame(minWidth: CloserStyle.keepWidth, minHeight: 28)
          .accessibilityLabel("Keep \(app.info.name) open")
          .disabled(app.info.protectionKey == nil || store.isWorking || store.pending != nil)
          .help("Remember this app and exclude it from all quit actions.")
        Button("Quit") { store.quitOne(app) }
          .buttonStyle(.bordered).frame(minWidth: CloserStyle.quitWidth, minHeight: 28)
          .accessibilityLabel("Quit \(app.info.name)")
          .disabled(!store.canQuit(app) || store.isWorking || store.pending != nil)
      }
    }
  }

  @ViewBuilder private func keepControl(_ app: MacApplication) -> some View {
    let binding = Binding(
      get: { store.isProtected(app) }, set: { _ in store.toggleProtection(app) })
    if largerText {
      Toggle("Keep open", isOn: binding).toggleStyle(.checkbox)
    } else {
      Toggle("Keep open", isOn: binding).toggleStyle(.switch).labelsHidden()
    }
  }

  private func appIcon(_ app: MacApplication, size: CGFloat) -> some View {
    Group {
      if let icon = app.application.icon {
        Image(nsImage: icon).resizable().interpolation(.high)
      } else {
        Image(systemName: "app").resizable().scaledToFit().padding(4).foregroundStyle(secondaryText)
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }

  private func rowDetail(_ app: MacApplication) -> String {
    if let result = store.results.first(where: { $0.id == app.id }) {
      switch result.outcome {
      case .stillRunning: return "Still open — check its save dialog, then retry"
      case .rejected: return "Quit request wasn’t accepted — try opening the app"
      case .cancelled, .notAttempted: return "Not completed — still running"
      default: break
      }
    }
    if store.isProtected(app) {
      return app.info.isEssential ? "Always kept open" : "Kept open · remembered on this Mac"
    }
    return app.application.isHidden ? "Hidden · still running" : "Running"
  }

  private var feedback: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let error = store.activationError {
        feedbackLayout {
          Label(error, systemImage: "exclamationmark.triangle")
            .font(textFont(13)).textSelection(.enabled)
          Spacer()
          Button("Dismiss") { store.activationError = nil }
            .buttonStyle(.borderless).accessibilityLabel("Dismiss show app error")
        }
      }
      if store.isWorking {
        feedbackLayout {
          ProgressView().controlSize(.small).accessibilityHidden(true)
          Text(
            "\(store.currentPosition) of \(store.targetCount) · Waiting for \(store.currentName)…")
          Spacer()
          Button("Show app") { store.showCurrent() }
          Button("Stop remaining") { store.stop() }
            .help("Stop requests that have not been sent (⌘.). A request already sent cannot be undone.")
        }
        Text("An app may ask you to save. Stopping cannot undo requests already sent.")
          .font(textFont(12)).foregroundStyle(secondaryText)
      } else if !store.results.isEmpty {
        feedbackLayout {
          Text(store.resultSummary).font(textFont(13)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button("Dismiss") { store.results = [] }.buttonStyle(.borderless)
            .accessibilityLabel("Dismiss quit results")
        }
        feedbackLayout {
          DisclosureGroup("App results", isExpanded: $resultsExpanded) {
            ScrollView {
              VStack(alignment: .leading, spacing: 10) {
                ForEach(store.results) { result in
                  feedbackLayout {
                    VStack(alignment: .leading, spacing: 2) {
                      Text(result.app.name).fontWeight(.medium)
                      Text(resultDetail(result.outcome)).foregroundStyle(secondaryText)
                    }
                    Spacer()
                    if let app = store.resultTarget(result) {
                      Button("Show") { store.show(app) }
                        .accessibilityLabel("Show \(result.app.name) from results")
                    }
                  }
                }
              }.font(textFont(12)).padding(.top, 8).padding(.trailing, 8)
            }.frame(maxHeight: 120)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          if !store.remainingTargets.isEmpty {
            Button("Review remaining (\(store.remainingTargets.count))…") {
              store.prepareRemaining()
            }
            .disabled(store.pending != nil)
            .help("Review still-running apps from the last operation. No new apps are included.")
          }
        }
      } else {
        Label("Quits normally, so apps can ask you to save.", systemImage: "checkmark.shield")
          .font(textFont(13)).foregroundStyle(secondaryText)
      }
    }.padding(.horizontal, CloserStyle.inset).padding(.top, 14)
  }

  private func resultDetail(_ outcome: QuitOutcome) -> String {
    switch outcome {
    case .quit, .alreadyClosed: return "Closed"
    case .protected: return "Kept open"
    case .rejected: return "Quit request wasn’t accepted"
    case .stillRunning: return "Still open · check for a save dialog"
    case .cancelled: return "Stopped · still open"
    case .notAttempted: return "Not asked to quit"
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Regular apps only · Finder always stays open")
          .font(textFont(12)).foregroundStyle(secondaryText)
        Spacer()
        Text("\(store.eligible.count) eligible").font(textFont(12)).foregroundStyle(secondaryText)
          .monospacedDigit()
      }
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 10) { footerActions }
        VStack(alignment: .leading, spacing: 10) { footerActions }
      }.controlSize(.large)
    }.padding(.horizontal, CloserStyle.inset).padding(.top, 12).padding(.bottom, 20)
  }

  @ViewBuilder private var footerActions: some View {
    if store.selectedCount > 0 {
      Text("\(store.selectedCount) selected").font(textFont(13, weight: .medium)).monospacedDigit()
    } else {
      Text("Choose what to close.").font(textFont(13)).foregroundStyle(secondaryText)
    }
    Button("Quit selected (\(store.selectedCount))…") { store.prepare(selectedOnly: true) }
      .disabled(store.selectedCount == 0 || store.isWorking || store.pending != nil)
    Button("Quit all eligible (\(store.eligible.count))…") { store.prepare(selectedOnly: false) }
      .buttonStyle(.borderedProminent)
      .help(
        "Includes eligible apps outside the current search. Review the full list before quitting."
      )
      .disabled(store.eligible.isEmpty || store.isWorking || store.pending != nil)
  }

  // Sized to its content; only the details scroll when the list outgrows the maximum height,
  // so the buttons and Cancel's initial focus stay visible.
  private var confirmation: some View {
    VStack(spacing: 0) {
      ScrollView { confirmationContent }
      HStack(spacing: 10) {
        Spacer(minLength: 0)
        Button("Cancel") { store.pending = nil }.keyboardShortcut(.cancelAction)
          .focused($cancelFocused)
        Button("Quit \(store.pending?.count ?? 0) \(store.pending?.count == 1 ? "app" : "apps")")
        { store.confirm() }
        .buttonStyle(.borderedProminent)
      }.controlSize(.large).padding([.horizontal, .bottom], 24).padding(.top, 4)
    }
    .frame(width: largerText ? 560 : 440)
    .frame(maxHeight: largerText ? 620 : 550)
    .font(textFont(13)).tint(CloserStyle.accent)
    .defaultFocus($cancelFocused, true)
  }

  private var confirmationContent: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 12) {
        Image(systemName: "rectangle.stack.badge.minus")
          .font(.system(size: 24, weight: .light)).foregroundStyle(CloserStyle.accent)
          .frame(width: 44, height: 44)
          .background(CloserStyle.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text("REVIEW BEFORE QUITTING").font(labelFont).tracking(1).foregroundStyle(
            secondaryText)
          Text("Quit \(store.pending?.count ?? 0) \(store.pending?.count == 1 ? "app" : "apps")?")
            .font(textFont(23, weight: .semibold)).accessibilityAddTraits(.isHeader).tracking(
              -0.4)
        }
      }
      Text("Apps opened after this preview stay open. Kept apps and Finder are excluded.")
        .foregroundStyle(secondaryText).fixedSize(horizontal: false, vertical: true)
      if store.pendingOutsideSearchCount > 0 {
        Label(
          "Outside current search: \(store.pendingOutsideSearchCount) of \(store.pending?.count ?? 0).",
          systemImage: "magnifyingglass"
        )
        .font(textFont(13))
      }
      VStack(spacing: 0) {
        ForEach(store.pending ?? []) { app in
          HStack(spacing: 10) {
            appIcon(app, size: 28)
            VStack(alignment: .leading, spacing: 3) {
              Text(app.info.name).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
              Text(
                app.application.bundleIdentifier ?? app.application.bundleURL?.path
                  ?? "Running app"
              )
              .font(textFont(12)).foregroundStyle(secondaryText).fixedSize(
                horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
          }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
          if app.id != store.pending?.last?.id { Divider().padding(.leading, 48) }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Apps to quit")
      .background(CloserStyle.list, in: RoundedRectangle(cornerRadius: 10))
      .clipShape(RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(CloserStyle.line, lineWidth: 1))
      Label {
        Text(
          "Apps can ask you to save. If an app stays open, the batch stops; remaining apps are left alone."
        )
        .fixedSize(horizontal: false, vertical: true)
      } icon: {
        Image(systemName: "checkmark.shield").foregroundStyle(secondaryText)
      }.font(textFont(13))
    }.padding([.horizontal, .top], 24).padding(.bottom, 18)
  }
}
