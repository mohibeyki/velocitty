// SPDX-License-Identifier: GPL-3.0
import Foundation
import VelocittyConfiguration
@testable import VelocittySettingsUI

/// A backend over a real configuration file, standing in for the running application.
@MainActor
final class FakeBackend: SettingsBackend {
  let file: URL
  let home: URL
  private(set) var configuration: AppConfiguration
  var diagnostics: [String] = []
  var rejected: [String: [String]] = [:]
  var reloads = 0
  var connections: [SettingsConnection] = []
  var defaults: [String: String] = [
    "font_size": "13", "font_family": "", "cursor_style": "block", "background_opacity": "1",
    "confirm_close_surface": "true", "keybind": "", "background": "#282C34", "quit_after_last_window_closed": "false",
    "working_directory": "", "window_padding_x": "2", "undo_timeout": "5s",
  ]

  init(file: URL, home: URL) {
    self.file = file
    self.home = home
    configuration = AppConfiguration.load(from: file, home: home)
  }

  func defaultValue(table: String, key: String) -> String? { defaults[key] }
  func validate(table: String, key: String, literal: String) -> [String] { rejected[key] ?? [] }
  func reload() { reloads += 1; configuration = AppConfiguration.load(from: file, home: home) }
  func chooseTheme() {}
  func manageConnections() {}
  func openInEditor(_ url: URL) {}
}
