// SPDX-License-Identifier: GPL-3.0
import Foundation

/// The sidebar categories of the settings window.
public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
  case general, workspace, appearance, font, terminal, keyboard, connections, advanced

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .general: return "General"
    case .workspace: return "Workspace"
    case .appearance: return "Appearance"
    case .font: return "Font"
    case .terminal: return "Terminal"
    case .keyboard: return "Keyboard"
    case .connections: return "Connections"
    case .advanced: return "Advanced"
    }
  }

  /// SF Symbol name.
  public var symbol: String {
    switch self {
    case .general: return "gearshape"
    case .workspace: return "sidebar.left"
    case .appearance: return "paintpalette"
    case .font: return "textformat"
    case .terminal: return "terminal"
    case .keyboard: return "keyboard"
    case .connections: return "network"
    case .advanced: return "slider.horizontal.3"
    }
  }

  /// Pane for a terminal option that has no curated entry, derived from its name.
  public static func inferred(key: String) -> SettingsPane {
    func has(_ prefixes: [String]) -> Bool { prefixes.contains { key.hasPrefix($0) } }
    if has(["font", "adjust_"]) { return .font }
    if has(["keybind", "key_remap"]) || key == "macos_option_as_alt" { return .keyboard }
    if has(["theme", "background", "foreground", "palette", "cursor", "selection", "unfocused", "split_divider", "minimum_contrast", "bold_color", "faint"]) { return .appearance }
    if has(["mouse", "clipboard", "copy", "paste", "click", "link", "shell", "command", "initial_command", "working_directory", "env", "term", "scrollback", "bell", "notify", "wait_after", "abnormal"]) { return .terminal }
    if has(["window", "macos_titlebar", "tab", "resize", "focus", "split", "quit", "confirm", "undo", "title"]) { return .general }
    return .advanced
  }
}
