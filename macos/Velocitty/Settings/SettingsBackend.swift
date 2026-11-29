// SPDX-License-Identifier: GPL-3.0
import Foundation
import VelocittyConfiguration

/// One herdr connection as the Connections pane lists it.
struct SettingsConnection: Identifiable, Equatable {
  let id: String
  let name: String
  let detail: String
  let status: String
  let enabled: Bool
  let isRemote: Bool
}

/// What the settings UI needs from the running application. The app implements it with the engine;
/// tests and the offscreen preview use a stand-in.
@MainActor
protocol SettingsBackend: AnyObject {
  /// The configuration currently in effect.
  var configuration: AppConfiguration { get }
  /// Warnings from applying the configuration, besides the parser's own.
  var diagnostics: [String] { get }
  /// The built-in default of a terminal setting, as a displayed value.
  func defaultValue(table: String, key: String) -> String?
  /// Engine complaints about a setting's TOML literal; empty when the engine accepts it.
  func validate(table: String, key: String, literal: String) -> [String]
  /// Loads the files again and applies them to open terminals without any alert.
  func reload()
  func chooseTheme()
  func manageConnections()
  func openInEditor(_ url: URL)
  var connections: [SettingsConnection] { get }
}
