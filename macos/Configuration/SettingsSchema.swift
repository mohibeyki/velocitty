// SPDX-License-Identifier: GPL-3.0
import Foundation

/// One option of a choice control: the TOML value and the label shown for it.
public struct SettingChoice: Equatable, Sendable {
  public let value: String
  public let label: String
  public init(_ value: String, _ label: String? = nil) {
    self.value = value
    self.label = label ?? value.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").capitalized
  }
}

/// How a repeatable setting's entries are edited.
public struct EntryLayout: Equatable, Sendable {
  /// Column titles when entries are "left=right"; nil edits each entry as one text field.
  public let leftTitle: String?
  public let rightTitle: String?
  public let placeholder: String
  public init(left: String? = nil, right: String? = nil, placeholder: String = "") {
    leftTitle = left; rightTitle = right; self.placeholder = placeholder
  }
  public var isPair: Bool { leftTitle != nil }
  public static let plain = EntryLayout()
}

public enum SettingControl: Equatable, Sendable {
  case toggle
  case choice([SettingChoice])
  /// A number with a stepper. `unit` is shown after the field.
  case number(min: Double, max: Double, step: Double, unit: String?)
  case slider(min: Double, max: Double, step: Double)
  case color
  case text(placeholder: String)
  case path(directory: Bool)
  case fontFamily
  /// The terminal theme, chosen in the theme browser.
  case theme
  case entries(EntryLayout)

  public var isRepeatable: Bool { if case .entries = self { return true } else { return false } }
}

public struct SettingDescriptor: Identifiable, Equatable, Sendable {
  public let table: String
  /// Underscore spelling.
  public let key: String
  public let title: String
  public let summary: String
  public let pane: SettingsPane
  public let section: String
  public let control: SettingControl
  /// Whether the entry is hand-written, as opposed to generated for an engine option.
  public let curated: Bool
  public var id: String { table + "." + key }
  /// The spelling used by engine options.
  public var engineKey: String { key.replacingOccurrences(of: "_", with: "-") }

  /// Matches the query against title, key, summary, section and pane, ignoring case and separators.
  public func matches(_ query: String) -> Bool {
    func fold(_ text: String) -> String {
      text.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
    }
    let needle = fold(query.trimmingCharacters(in: .whitespaces))
    guard !needle.isEmpty else { return true }
    return [title, key, summary, section, pane.title].contains { fold($0).contains(needle) }
  }

  /// The control for a generic setting whose type is only known from its default value.
  public func resolvedControl(defaultValue: String?) -> SettingControl {
    guard case .text = control, let value = defaultValue else { return control }
    if ["true", "false"].contains(value) { return .toggle }
    if !value.isEmpty, let number = Double(value), number.isFinite {
      return .number(min: -SettingsNumber.limit, max: SettingsNumber.limit, step: value.contains(".") ? 0.1 : 1, unit: nil)
    }
    return control
  }
}

/// The catalog of every setting the window can edit.
public enum SettingsSchema {
  private static func make(_ table: String, _ key: String, _ title: String, _ summary: String, _ pane: SettingsPane, _ section: String, _ control: SettingControl) -> SettingDescriptor {
    SettingDescriptor(table: table, key: key, title: title, summary: summary, pane: pane, section: section, control: control, curated: true)
  }
  private static func t(_ key: String, _ title: String, _ summary: String, _ pane: SettingsPane, _ section: String, _ control: SettingControl) -> SettingDescriptor {
    make("terminal", key, title, summary, pane, section, control)
  }
  private static func i(_ key: String, _ title: String, _ summary: String, _ pane: SettingsPane, _ section: String, _ control: SettingControl) -> SettingDescriptor {
    make("interface", key, title, summary, pane, section, control)
  }
  private static let statusStyles: [SettingChoice] = [SettingChoice("solid"), SettingChoice("dotted"), SettingChoice("animated"), SettingChoice("none", "None")]
  private static let accessChoices: [SettingChoice] = [SettingChoice("ask", "Ask"), SettingChoice("allow"), SettingChoice("deny")]

  private static func status(_ name: String, _ meaning: String) -> [SettingDescriptor] {
    [i(name + "_color", name.capitalized + " color", "Indicator color while an agent is " + meaning + ".", .workspace, "Agent status", .color),
     i(name + "_style", name.capitalized + " style", "How the indicator is drawn while an agent is " + meaning + ".", .workspace, "Agent status", .choice(statusStyles))]
  }

  /// Settings with hand-written labels, help and controls.
  static let curatedSettings: [SettingDescriptor] = general + workspace + appearance + font + terminal + keyboard

  private static let general: [SettingDescriptor] = [
    t("quit_after_last_window_closed", "Quit after last window closes", "Herdr terminals keep running after the app quits.", .general, "Windows", .toggle),
    t("confirm_close_surface", "Confirm before closing", "Ask before closing a terminal that is running a process.", .general, "Windows", .choice([SettingChoice("true", "When a process is running"), SettingChoice("false", "Never"), SettingChoice("always", "Always")])),
    t("undo_timeout", "Undo close timeout", "How long an explicit terminal close can be undone, such as 5s.", .general, "Windows", .text(placeholder: "5s")),
    t("window_save_state", "Restore windows", "Whether window positions and tabs are restored at launch.", .general, "Windows", .choice([SettingChoice("default", "System setting"), SettingChoice("never"), SettingChoice("always")])),
    t("window_new_tab_position", "New tab position", "Where a new tab is inserted in the tab list.", .general, "Windows", .choice([SettingChoice("current", "After current tab"), SettingChoice("end", "At the end")])),
    i("restore_session", "Restore terminal history", "Save each terminal's recent output and recreate lost herdr terminals after a reboot. Running processes are not restored.", .general, "Sessions", .toggle),
    i("agent_notifications", "Agent notifications", "Notify when an agent needs input or finishes. Notifications focus its terminal when clicked.", .general, "Sessions", .toggle),
    t("working_directory", "Starting directory", "Where new terminals start when directory inheritance does not apply. Use a path, ~/…, home or inherit.", .general, "Directories", .path(directory: true)),
    t("window_inherit_working_directory", "New windows inherit directory", "Start new windows in the current terminal's directory.", .general, "Directories", .toggle),
    t("tab_inherit_working_directory", "New tabs inherit directory", "Start new tabs in the current terminal's directory.", .general, "Directories", .toggle),
    t("split_inherit_working_directory", "New splits inherit directory", "Start new splits in the current terminal's directory.", .general, "Directories", .toggle),
  ]

  private static let workspace: [SettingDescriptor] = [
    i("header", "Header position", "Where the sidebar toggle and workspace search live: the toolbar above the window, or the sidebar and the window's top edge.", .workspace, "Layout", .choice([SettingChoice("sidebar", "Sidebar"), SettingChoice("top", "Top toolbar")])),
    i("header_auto_hide", "Auto-hide header", "Hide the header until the pointer reaches the top edge of the window. In sidebar mode this applies while the sidebar is compact.", .workspace, "Layout", .toggle),
    i("space_show_location", "Show location", "Show the working directory or project on each space row.", .workspace, "Space rows", .toggle),
    i("space_location", "Location style", "Project shows the repository or directory name. Path shows the working directory.", .workspace, "Space rows", .choice([SettingChoice("project", "Project name"), SettingChoice("path", "Path")])),
    i("space_show_branch", "Show git branch", "Show the git branch on each space row.", .workspace, "Space rows", .toggle),
    i("sidebar_width", "Sidebar width", "Width of the workspace sidebar.", .workspace, "Layout", .number(min: 160, max: 400, step: 10, unit: "pt")),
    i("chrome_background_color", "Background", "Workspace chrome background.", .workspace, "Chrome colors", .color),
    i("chrome_foreground_color", "Text", "Workspace chrome text.", .workspace, "Chrome colors", .color),
    i("chrome_selected_color", "Selection", "Highlight for the selected workspace row.", .workspace, "Chrome colors", .color),
    i("chrome_border_color", "Border", "Dividers and outlines in the workspace chrome.", .workspace, "Chrome colors", .color),
    i("agent_icon_size", "Indicator size", "Size of agent status indicators.", .workspace, "Agent status", .number(min: 16, max: 36, step: 1, unit: "pt")),
    i("agent_border_width", "Indicator border", "Border width of agent status indicators.", .workspace, "Agent status", .number(min: 0.5, max: 3, step: 0.5, unit: "pt")),
    i("agent_animation_duration", "Animation duration", "Length of one animated indicator cycle.", .workspace, "Agent status", .number(min: 0.4, max: 10, step: 0.2, unit: "s")),
  ] + status("running", "running") + status("waiting", "waiting for input") + status("idle", "idle") + status("done", "done") + status("unknown", "in an unknown state")

  private static let appearance: [SettingDescriptor] = [
    i("theme", "Interface appearance", "Light, dark, or follow the system for the workspace chrome.", .appearance, "Theme", .choice([SettingChoice("auto", "Automatic"), SettingChoice("light"), SettingChoice("dark")])),
    t("theme", "Terminal theme", "A bundled theme, a file path, or light:Name,dark:Name for automatic appearance.", .appearance, "Theme", .theme),
    t("background", "Background", "Terminal background. Overrides the theme.", .appearance, "Colors", .color),
    t("foreground", "Text", "Terminal text color. Overrides the theme.", .appearance, "Colors", .color),
    t("cursor_color", "Cursor", "Cursor color. Overrides the theme.", .appearance, "Colors", .color),
    t("selection_background", "Selection background", "Background of selected text.", .appearance, "Colors", .color),
    t("selection_foreground", "Selection text", "Text color of selected text.", .appearance, "Colors", .color),
    t("minimum_contrast", "Minimum contrast", "Adjust text colors to reach this contrast ratio, from 1 to 21.", .appearance, "Colors", .number(min: 1, max: 21, step: 0.5, unit: nil)),
    t("palette", "ANSI palette", "Override ANSI colors by index.", .appearance, "Colors", .entries(EntryLayout(left: "Index", right: "Color", placeholder: "1=#ff5555"))),
    t("background_opacity", "Background opacity", "From transparent to opaque.", .appearance, "Window", .slider(min: 0, max: 1, step: 0.05)),
    t("background_blur", "Background blur", "Blur radius behind a translucent window, or true or false.", .appearance, "Window", .text(placeholder: "false")),
    t("window_padding_x", "Horizontal padding", "Space between the window edge and the terminal, in points.", .appearance, "Window", .text(placeholder: "2")),
    t("window_padding_y", "Vertical padding", "Space between the window edge and the terminal, in points.", .appearance, "Window", .text(placeholder: "2")),
    t("cursor_style", "Cursor shape", "Applications can request a different shape.", .appearance, "Cursor", .choice([SettingChoice("block"), SettingChoice("bar"), SettingChoice("underline"), SettingChoice("block_hollow", "Hollow block")])),
    t("cursor_style_blink", "Cursor blink", "Whether the cursor blinks.", .appearance, "Cursor", .toggle),
    t("cursor_opacity", "Cursor opacity", "From transparent to opaque.", .appearance, "Cursor", .slider(min: 0, max: 1, step: 0.05)),
  ]

  private static let font: [SettingDescriptor] = [
    t("font_family", "Font family", "Typeface for terminal text. Fallback fonts stay in the file.", .font, "Typeface", .fontFamily),
    t("font_size", "Font size", "Terminal font size.", .font, "Typeface", .number(min: 4, max: 72, step: 1, unit: "pt")),
    t("font_thicken", "Thicker text", "Draw text slightly heavier.", .font, "Typeface", .toggle),
    t("font_feature", "OpenType features", "Enable or disable features, such as -calt to turn off ligatures.", .font, "Typeface", .entries(EntryLayout(placeholder: "-calt"))),
    t("adjust_cell_height", "Line height", "Add or remove space between lines, such as 10% or -2.", .font, "Spacing", .text(placeholder: "0")),
    t("adjust_cell_width", "Character width", "Add or remove space between characters, such as 5% or -1.", .font, "Spacing", .text(placeholder: "0")),
  ]

  private static let terminal: [SettingDescriptor] = [
    t("command", "Command", "An explicit command creates standalone terminals instead of herdr sessions.", .terminal, "Shell", .text(placeholder: "Login shell")),
    t("initial_command", "Initial command", "Runs in the first terminal. An explicit command creates standalone terminals instead of herdr sessions.", .terminal, "Shell", .text(placeholder: "None")),
    t("shell_integration", "Shell integration", "Inject integration into the shell so directory and prompt tracking work.", .terminal, "Shell", .choice([SettingChoice("detect", "Detect"), SettingChoice("none", "None"), SettingChoice("bash"), SettingChoice("zsh"), SettingChoice("fish"), SettingChoice("elvish")])),
    t("env", "Environment variables", "Added to every new terminal.", .terminal, "Shell", .entries(EntryLayout(left: "Variable", right: "Value", placeholder: "NAME=value"))),
    t("term", "TERM value", "Value of the TERM environment variable.", .terminal, "Shell", .text(placeholder: "xterm-ghostty")),
    t("scrollback_limit_bytes", "Scrollback size", "Memory per terminal for history, in bytes.", .terminal, "Scrollback", .text(placeholder: "50000000")),
    t("scrollbar", "Scrollbar", "When to show the scrollbar.", .terminal, "Scrollback", .choice([SettingChoice("system", "System"), SettingChoice("never")])),
    t("mouse_hide_while_typing", "Hide pointer while typing", "Hide the mouse pointer until it moves.", .terminal, "Mouse", .toggle),
    t("mouse_scroll_multiplier", "Scroll speed", "Multiplier for mouse wheel scrolling.", .terminal, "Mouse", .text(placeholder: "1")),
    t("copy_on_select", "Copy on select", "Copy selected text automatically.", .terminal, "Clipboard", .choice([SettingChoice("false", "Off"), SettingChoice("true", "Selection clipboard"), SettingChoice("clipboard", "System clipboard")])),
    t("clipboard_read", "Applications read clipboard", "Whether terminal applications may read the clipboard.", .terminal, "Clipboard", .choice(accessChoices)),
    t("clipboard_write", "Applications write clipboard", "Whether terminal applications may write the clipboard.", .terminal, "Clipboard", .choice(accessChoices)),
    t("clipboard_trim_trailing_spaces", "Trim trailing spaces on copy", "Remove spaces at the end of copied lines.", .terminal, "Clipboard", .toggle),
  ]

  private static let keyboard: [SettingDescriptor] = [
    t("keybind", "Keybindings", "Keyboard shortcuts as shortcut=action.", .keyboard, "Shortcuts", .entries(EntryLayout(left: "Shortcut", right: "Action", placeholder: "super+shift+t=new_tab"))),
    t("key_remap", "Key remapping", "Remap modifier keys before shortcuts are matched.", .keyboard, "Shortcuts", .entries(EntryLayout(left: "From", right: "To", placeholder: "ctrl=super"))),
    t("macos_option_as_alt", "Option key as Alt", "Treat Option as Alt for terminal applications.", .keyboard, "Modifiers", .choice([SettingChoice("false", "Off"), SettingChoice("true", "Both"), SettingChoice("left", "Left only"), SettingChoice("right", "Right only")])),
  ]

  /// Every editable setting: curated ones first, then a generic entry for each remaining option.
  public static let all: [SettingDescriptor] = {
    var result = curatedSettings
    var known = Set(result.map(\.id))
    for key in TerminalSettings.supported.sorted() where key != "config-file" {
      let name = key.replacingOccurrences(of: "-", with: "_")
      guard known.insert("terminal." + name).inserted else { continue }
      let pane = SettingsPane.inferred(key: name)
      result.append(SettingDescriptor(table: "terminal", key: name, title: humanize(name), summary: "", pane: pane,
        section: pane == .advanced ? advancedSection(name) : "More options",
        control: TerminalSettings.repeatable.contains(key) ? .entries(.plain) : .text(placeholder: ""), curated: false))
    }
    for key in NamespaceAppearance.defaults.keys.sorted() where known.insert("interface." + key).inserted {
      result.append(SettingDescriptor(table: "interface", key: key, title: humanize(key), summary: "", pane: .workspace,
        section: "More options", control: .text(placeholder: ""), curated: false))
    }
    return result
  }()

  public static func descriptor(table: String, key: String) -> SettingDescriptor? {
    let key = key.replacingOccurrences(of: "-", with: "_")
    return all.first { $0.table == table && $0.key == key }
  }

  /// Descriptors of a pane grouped by section: authored sections in order, generic ones after, alphabetically.
  public static func sections(for pane: SettingsPane, in settings: [SettingDescriptor] = all) -> [(title: String, settings: [SettingDescriptor])] {
    var order: [String] = []
    var groups: [String: [SettingDescriptor]] = [:]
    for setting in settings where setting.pane == pane {
      if groups[setting.section] == nil { order.append(setting.section) }
      groups[setting.section, default: []].append(setting)
    }
    let authored = order.filter { section in groups[section]!.contains { $0.curated } }
    let generic = order.filter { !authored.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    return (authored + generic).map { ($0, groups[$0]!) }
  }

  private static let acronyms: [String: String] = ["osc": "OSC", "url": "URL", "vt": "VT", "ui": "UI", "ssh": "SSH", "kam": "KAM", "id": "ID", "macos": "macOS"]

  public static func humanize(_ key: String) -> String {
    let words = key.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
    return words.enumerated().map { index, word in
      acronyms[word] ?? (index == 0 ? word.prefix(1).uppercased() + word.dropFirst() : word)
    }.joined(separator: " ")
  }

  private static func advancedSection(_ key: String) -> String {
    let prefix = key.split(separator: "_").first.map(String.init) ?? key
    let siblings = TerminalSettings.supported.filter { $0.hasPrefix(prefix + "-") || $0 == prefix }.count
    return siblings > 1 ? humanize(prefix) : "Other"
  }
}
