// SPDX-License-Identifier: GPL-3.0
import AppKit
import VeloKit
import VelocittyConfiguration

/// Connects the settings window to the running application and the terminal engine.
@MainActor
final class EngineSettingsBackend: SettingsBackend {
  private weak var owner: AppDelegate?
  private lazy var defaults: ConfigurationDocument? = try? Self.buildDefaultsDocument()

  init(owner: AppDelegate) { self.owner = owner }

  var configuration: AppConfiguration { owner?.runtime?.settings ?? AppConfiguration.load() }
  var diagnostics: [String] { owner?.runtime?.diagnostics ?? [] }

  func defaultValue(table: String, key: String) -> String? {
    defaults?.value(table: table, key: key).flatMap(SettingsCodec.display(literal:))
  }

  /// Parses the single setting and lets the engine build a configuration from it, as applying it would.
  func validate(table: String, key: String, literal: String) -> [String] {
    do {
      let fragment = try AppConfiguration.parseFragment(table: table, key: key, value: literal, source: configuration.source)
      var problems = fragment.diagnostics
      let prepared = try TerminalRuntime.makeConfig(fragment, diagnostic: { problems.append($0) })
      velokit_config_free(prepared)
      return problems
    } catch { return [error.localizedDescription] }
  }

  func reload() { owner?.reloadConfigurationQuietly() }
  func chooseTheme() { owner?.showThemePicker() }
  func manageConnections() { owner?.showConnections() }
  func openInEditor(_ url: URL) { ConfigurationEditor().open(url) { error in if let error { NSLog("Settings: %@", error.localizedDescription) } } }

  var connections: [SettingsConnection] {
    guard let owner else { return [] }
    let rows = owner.herdr == nil ? (owner.runtime?.settings.connections ?? [.local]) : owner.connections
    return rows.map { profile in
      SettingsConnection(id: profile.id, name: profile.label, detail: (profile.target ?? "Local") + " · " + profile.session,
        status: owner.connectionStatus[profile.id]?.description ?? (profile.enabled ? "Not connected" : "Disabled"),
        enabled: profile.enabled, isRemote: profile.target != nil)
    }
  }

  /// The engine's default value for each setting, as an unsaved document for lookups.
  private static func buildDefaultsDocument() throws -> ConfigurationDocument {
    let document = try ConfigurationDocument(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    guard let engine = velokit_config_new() else { throw ConfigurationError("Could not load setting defaults.") }
    defer { velokit_config_free(engine) }
    let template = try ConfigurationTemplate.render { key in
      guard let formatted = key.withCString({ velokit_config_format(engine, $0) }) else { throw ConfigurationError("Could not format \(key).") }
      return String(cString: formatted)
    }
    document.text = template.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      line.hasPrefix("# ") ? String(line.dropFirst(2)) : String(line)
    }.filter { line in
      line.hasPrefix("[") || line.contains(" = ") || line.hasPrefix("  ") || line == "]" || line.isEmpty
    }.joined(separator: "\n")
    return document
  }
}
