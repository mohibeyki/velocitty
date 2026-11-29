// SPDX-License-Identifier: GPL-3.0
import AppKit
import SwiftUI
import VelocittyConfiguration

/// The grouped form for one pane, or for the search results across all panes.
struct SettingsPaneView: View {
  @ObservedObject var store: SettingsStore

  var body: some View {
    Form {
      if store.isSearching {
        searchResults
      } else if store.pane == .connections {
        ConnectionsSection(store: store)
      } else {
        if store.pane == .advanced { ConfigurationFileSection(store: store) }
        paneSections(store.pane)
      }
    }
    .formStyle(.grouped)
  }

  @ViewBuilder
  private func paneSections(_ pane: SettingsPane) -> some View {
    ForEach(SettingsSchema.sections(for: pane), id: \.title) { section in
      Section(section.title) {
        ForEach(section.settings) { SettingRow(setting: $0, store: store) }
      }
    }
  }

  @ViewBuilder
  private var searchResults: some View {
    let results = store.searchResults
    if results.isEmpty {
      Section {
        VStack(spacing: 6) {
          Image(systemName: "magnifyingglass").font(.largeTitle).foregroundStyle(.secondary)
          Text("No Results").font(.headline)
          Text("No setting matches “\(store.query)”.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30)
        .accessibilityElement(children: .combine)
      }
    } else {
      ForEach(SettingsPane.allCases.filter { $0 != .connections }) { pane in
        let matches = results.filter { $0.pane == pane }
        if !matches.isEmpty {
          Section(pane.title) { ForEach(matches) { SettingRow(setting: $0, store: store) } }
        }
      }
    }
  }
}

/// Lists herdr connections with their state; editing them opens the connections window.
struct ConnectionsSection: View {
  @ObservedObject var store: SettingsStore

  var body: some View {
    let connections = store.backend.connections
    Section {
      if connections.isEmpty {
        Text("No connections configured.").foregroundStyle(.secondary)
      }
      ForEach(connections) { connection in
        HStack(spacing: 10) {
          Image(systemName: connection.isRemote ? "network" : "desktopcomputer")
            .frame(width: 24).foregroundStyle(.secondary)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(connection.name)
            Text(connection.detail).font(.callout).foregroundStyle(.secondary)
          }
          Spacer()
          Text(connection.status).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
        }
        .opacity(connection.enabled ? 1 : 0.55)
        .accessibilityElement(children: .combine)
      }
    } header: {
      Text("Herdr connections")
    } footer: {
      Text("Local servers start automatically. SSH connections use your keys and known hosts; start herdr on the destination first.")
    }
    Section {
      Button("Manage Connections…") { store.backend.manageConnections() }
    }
  }
}

/// Where the configuration lives, which files it includes, and shortcuts to work with them.
struct ConfigurationFileSection: View {
  @ObservedObject var store: SettingsStore

  var body: some View {
    let config = store.configuration
    Section("Configuration file") {
      LabeledContent("Main file") {
        Text(abbreviated(config.source)).font(.system(.callout, design: .monospaced)).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
      }
      let includes = config.sourceFiles.filter { $0.standardizedFileURL != config.source.standardizedFileURL }
      if !includes.isEmpty {
        LabeledContent("Included files") {
          VStack(alignment: .trailing, spacing: 2) {
            ForEach(includes, id: \.self) { file in
              Button(abbreviated(file)) { store.showTOML(file: file) }
                .buttonStyle(.link).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            }
          }
        }
      }
      HStack {
        Button("View TOML") { store.showTOML() }
        Button("Open in Editor") { store.backend.openInEditor(config.source) }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([config.source]) }
        Spacer()
        Button("Reload") { store.backend.reload(); store.refresh() }
      }
    }
  }

  private func abbreviated(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }
}
