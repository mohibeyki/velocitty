// SPDX-License-Identifier: GPL-3.0
import Foundation

/// App-owned settings, kept separate from the terminal engine's configuration.
public enum NamespaceAppearance {
  public static let defaults: [String: String] = [
    "theme": "dark",
    "agent_notifications": "true",
    "restore_session": "true",
    "header": "sidebar", "header_auto_hide": "false",
    "space_show_branch": "false", "space_show_location": "true", "space_location": "project",
    "chrome_background_color": "#131313", "chrome_foreground_color": "#DEDEDE",
    "chrome_selected_color": "#303030", "chrome_border_color": "#484848",
    "sidebar_width": "220", "agent_icon_size": "22", "agent_border_width": "1",
    "agent_animation_duration": "1.6",
    "running_color": "#69B578", "running_style": "animated",
    "waiting_color": "#BBA46A", "waiting_style": "solid",
    "idle_color": "#666666", "idle_style": "solid",
    "done_color": "#809B87", "done_style": "solid",
    "unknown_color": "#666666", "unknown_style": "dotted",
  ]

  /// Packed 0xRRGGBB from exactly six hex digits, with an optional leading "#".
  public static func rgb(_ value: String) -> UInt32? {
    let digits = value.hasPrefix("#") ? value.dropFirst() : Substring(value)
    guard digits.utf8.count == 6, digits.utf8.allSatisfy({ $0.isASCIIHexDigit }) else { return nil }
    return UInt32(digits, radix: 16)
  }

  public static func validate(_ value: String, for key: String) -> Bool {
    guard defaults[key] != nil else { return false }
    if key == "agent_notifications" || key == "restore_session" || key == "header_auto_hide"
      || key == "space_show_branch" || key == "space_show_location" {
      return ["true", "false"].contains(value)
    }
    if key == "header" { return HeaderLayout.Placement(rawValue: value) != nil }
    if key == "space_location" { return SpaceRowDisplay.Location(rawValue: value) != nil }
    if key == "theme" { return ["dark", "light", "auto"].contains(value) }
    if key.hasSuffix("_color") {
      return value.hasPrefix("#") && rgb(value) != nil
    }
    if key.hasSuffix("_style") { return ["solid", "dotted", "animated", "none"].contains(value) }
    guard let number = Double(value), number.isFinite else { return false }
    switch key {
    case "sidebar_width": return (160...400).contains(number)
    case "agent_icon_size": return (16...36).contains(number)
    case "agent_border_width": return (0.5...3).contains(number)
    case "agent_animation_duration": return (0.4...10).contains(number)
    default: return false
    }
  }
}

extension UInt8 {
  fileprivate var isASCIIHexDigit: Bool {
    (0x30...0x39).contains(self) || (0x41...0x46).contains(self) || (0x61...0x66).contains(self)
  }
}
