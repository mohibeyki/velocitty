// SPDX-License-Identifier: GPL-3.0
import SwiftUI
import VelocittyConfiguration

/// The settings window's content: a category sidebar with search, and the form or TOML on the right.
struct SettingsRootView: View {
  @ObservedObject var store: SettingsStore
  @State private var showingWarnings = false

  var body: some View {
    HStack(spacing: 0) {
      sidebar.frame(width: 220)
      Divider()
      detail.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(minWidth: 780, minHeight: 540)
    .background(Color(nsColor: .windowBackgroundColor))
    .confirmationDialog("Discard unsaved TOML changes?", isPresented: $store.confirmingDiscard, titleVisibility: .visible) {
      Button("Discard Changes", role: .destructive) { store.discardConfirmed() }
      Button("Keep Editing", role: .cancel) { store.discardCancelled() }
    }
    .background(Button("") { store.searchFocusTick += 1 }.keyboardShortcut("f", modifiers: .command).opacity(0).accessibilityHidden(true))
  }

  // MARK: Sidebar

  private var sidebar: some View {
    VStack(spacing: 0) {
      SettingsSearchField(text: $store.query, focusTick: store.searchFocusTick)
        .frame(height: 22)
        .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 8)
      List(selection: Binding<SettingsPane?>(
        get: { store.isSearching ? nil : store.pane },
        set: { if let pane = $0 { store.selectPane(pane) } }
      )) {
        ForEach(SettingsPane.allCases) { pane in
          PaneLabel(pane: pane).tag(pane)
        }
      }
      .listStyle(.sidebar)
      .accessibilityLabel("Settings categories")
    }
    .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
  }

  // MARK: Detail

  private var detail: some View {
    VStack(spacing: 0) {
      header
      if !store.warnings.isEmpty { WarningsBanner(store: store, expanded: $showingWarnings) }
      Divider()
      switch store.mode {
      case .form: SettingsPaneView(store: store)
      case .toml: TOMLView(store: store)
      }
    }
  }

  private var header: some View {
    HStack(spacing: 12) {
      Text(title).font(.title2.weight(.semibold)).lineLimit(1)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      Picker("View", selection: Binding(get: { store.mode }, set: { store.switchMode($0) })) {
        Label("Settings", systemImage: "slider.horizontal.3").tag(SettingsStore.Mode.form)
        Label("TOML", systemImage: "curlybraces").tag(SettingsStore.Mode.toml)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .frame(width: 170)
      .accessibilityLabel("Show settings form or TOML source")
    }
    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
  }

  private var title: String {
    if store.mode == .toml { return "Configuration (TOML)" }
    return store.isSearching ? "Search Results" : store.pane.title
  }
}

/// A sidebar row styled like System Settings: a colored tile with the category symbol.
struct PaneLabel: View {
  let pane: SettingsPane

  var body: some View {
    Label {
      Text(pane.title)
    } icon: {
      Image(systemName: pane.symbol)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 22, height: 22)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint.gradient))
    }
    .padding(.vertical, 2)
    .accessibilityLabel(pane.title)
  }

  private var tint: Color {
    switch pane {
    case .general: return .gray
    case .workspace: return .blue
    case .appearance: return .pink
    case .font: return .indigo
    case .terminal: return .green
    case .keyboard: return .orange
    case .connections: return .teal
    case .advanced: return Color(nsColor: .systemGray)
    }
  }
}

/// A one-line summary of configuration problems that expands to list them.
struct WarningsBanner: View {
  @ObservedObject var store: SettingsStore
  @Binding var expanded: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        Text("\(store.warnings.count) configuration warning\(store.warnings.count == 1 ? "" : "s")")
          .font(.callout.weight(.medium))
        Spacer()
        Button(expanded ? "Hide Details" : "Show Details") { expanded.toggle() }.buttonStyle(.link)
        if store.mode != .toml { Button("View TOML") { store.switchMode(.toml) }.buttonStyle(.link) }
      }
      if expanded {
        ScrollView {
          Text(store.warnings.joined(separator: "\n\n"))
            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 110)
      }
    }
    .padding(.horizontal, 20).padding(.vertical, 8)
    .background(Color.orange.opacity(0.12))
    .accessibilityElement(children: .contain)
  }
}
