// SPDX-License-Identifier: GPL-3.0
import Foundation

/// Converts between what a settings control shows and the TOML literal stored in the file,
/// and writes controls' values into a configuration document.
public enum SettingsCodec {
  /// The TOML literal for a control's value. Booleans and numbers are written as real TOML types;
  /// everything else is a quoted string. Existing quoted booleans and numbers still parse.
  public static func literal(_ value: String, control: SettingControl) -> String {
    switch control {
    case .toggle:
      return value == "true" ? "true" : "false"
    case .number, .slider:
      if let number = Double(value), number.isFinite { return SettingsNumber.format(number) }
      return ConfigurationDocument.quote(value)
    case .choice:
      return ["true", "false"].contains(value) ? value : ConfigurationDocument.quote(value)
    default:
      return ConfigurationDocument.quote(value)
    }
  }

  public static func literal(entries: [String]) -> String {
    "[" + entries.map(ConfigurationDocument.quote).joined(separator: ", ") + "]"
  }

  /// The single value a TOML literal holds, as the parser reads it (strings unquoted, booleans and numbers as text).
  public static func display(literal: String) -> String? {
    guard let entries = try? AppConfiguration.entries(fromTOML: literal), entries.count == 1 else { return nil }
    return entries[0]
  }

  /// The entries a TOML literal holds: one for a scalar, each element for an array.
  public static func entries(literal: String) -> [String] {
    (try? AppConfiguration.entries(fromTOML: literal)) ?? []
  }

  /// "#RRGGBB" for sRGB components in 0...1.
  public static func hex(red: Double, green: Double, blue: Double) -> String {
    func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
  }

  /// Components in 0...1 of a "#RRGGBB" color.
  public static func components(hex: String) -> (red: Double, green: Double, blue: Double)? {
    guard let rgb = NamespaceAppearance.rgb(hex), hex.hasPrefix("#") else { return nil }
    return (Double((rgb >> 16) & 255) / 255, Double((rgb >> 8) & 255) / 255, Double(rgb & 255) / 255)
  }

  /// Whether two displayed values mean the same thing: numbers by value, colors without case.
  public static func equivalent(_ a: String, _ b: String) -> Bool {
    let a = a.trimmingCharacters(in: .whitespaces), b = b.trimmingCharacters(in: .whitespaces)
    if a == b { return true }
    if let x = Double(a), let y = Double(b) { return x == y }
    if a.hasPrefix("#"), b.hasPrefix("#") { return a.caseInsensitiveCompare(b) == .orderedSame }
    return false
  }

  /// The "left=right" halves of an entry; the right half is empty when there is no separator.
  public static func split(entry: String) -> (left: String, right: String) {
    guard let index = entry.firstIndex(of: "=") else { return (entry, "") }
    return (String(entry[..<index]), String(entry[entry.index(after: index)...]))
  }

  public static func join(left: String, right: String) -> String { left + "=" + right }

  /// The `font_family` literal for a primary family followed by its unchanged fallbacks.
  public static func fontFamilyLiteral(primary: String, fallbacks: [String]) -> String {
    primary.isEmpty && fallbacks.isEmpty ? "[]" : fallbacks.isEmpty ? ConfigurationDocument.quote(primary) : literal(entries: [primary] + fallbacks)
  }

  /// Writes one value into the document. Terminal font families keep their fallback entries.
  public static func write(_ value: String, for setting: SettingDescriptor, control: SettingControl, into document: ConfigurationDocument) throws {
    var toml = literal(value, control: control)
    if case .fontFamily = control {
      let current = document.value(table: setting.table, key: setting.key).map(entries(literal:)) ?? []
      toml = fontFamilyLiteral(primary: value, fallbacks: Array(current.dropFirst()))
    }
    try document.setValue(table: setting.table, key: setting.key, toml: toml)
  }

  public static func write(entries values: [String], for setting: SettingDescriptor, into document: ConfigurationDocument) throws {
    try document.setValue(table: setting.table, key: setting.key, toml: literal(entries: values))
  }
}
