// SPDX-License-Identifier: GPL-3.0
import XCTest
@testable import VelocittyConfiguration

final class SettingsSchemaTests: XCTestCase {
  func testEverySupportedSettingHasExactlyOneDescriptor() {
    let ids = SettingsSchema.all.map(\.id)
    XCTAssertEqual(ids.count, Set(ids).count, "Descriptor ids must be unique")
    for key in TerminalSettings.supported where key != "config-file" {
      XCTAssertNotNil(SettingsSchema.descriptor(table: "terminal", key: key), key)
    }
    for key in NamespaceAppearance.defaults.keys {
      XCTAssertNotNil(SettingsSchema.descriptor(table: "interface", key: key), key)
    }
  }

  func testCuratedSettingsAreRealOptions() {
    for setting in SettingsSchema.curatedSettings {
      if setting.table == "interface" { XCTAssertNotNil(NamespaceAppearance.defaults[setting.key], setting.id) }
      else { XCTAssertTrue(TerminalSettings.supported.contains(setting.engineKey), setting.id) }
      XCTAssertFalse(setting.title.isEmpty)
    }
  }

  func testChoicesOfInterfaceSettingsAreAcceptedByTheParser() {
    for setting in SettingsSchema.curatedSettings where setting.table == "interface" {
      guard case .choice(let choices) = setting.control else { continue }
      for choice in choices { XCTAssertTrue(NamespaceAppearance.validate(choice.value, for: setting.key), setting.id + "=" + choice.value) }
    }
  }

  func testNumberRangesMatchTheValidator() {
    for setting in SettingsSchema.curatedSettings where setting.table == "interface" {
      guard case .number(let low, let high, _, _) = setting.control else { continue }
      XCTAssertTrue(NamespaceAppearance.validate(SettingsNumber.format(low), for: setting.key), setting.id)
      XCTAssertTrue(NamespaceAppearance.validate(SettingsNumber.format(high), for: setting.key), setting.id)
    }
  }

  func testRepeatableSettingsUseEntryControls() {
    // font-family is edited as a primary family that keeps its fallbacks.
    for key in TerminalSettings.repeatable where key != "config-file" && key != "font-family" {
      XCTAssertTrue(SettingsSchema.descriptor(table: "terminal", key: key)!.control.isRepeatable, key)
    }
  }

  func testEveryPaneButConnectionsHasSections() {
    for pane in SettingsPane.allCases where pane != .connections {
      XCTAssertFalse(SettingsSchema.sections(for: pane).isEmpty, pane.title)
    }
  }

  func testGenericControlsAreResolvedFromTheDefault() {
    let generic = SettingsSchema.descriptor(table: "terminal", key: "vt_kam_allowed")!
    XCTAssertEqual(generic.resolvedControl(defaultValue: "false"), .toggle)
    if case .number = generic.resolvedControl(defaultValue: "30") {} else { XCTFail("numeric default should give a number control") }
    XCTAssertEqual(generic.resolvedControl(defaultValue: "abc"), generic.control)
  }

  func testHumanTitles() {
    XCTAssertEqual(SettingsSchema.descriptor(table: "interface", key: "header")?.title, "Header position")
    XCTAssertEqual(SettingsSchema.humanize("link_url"), "Link URL")
    XCTAssertEqual(SettingsSchema.humanize("osc_color_report_format"), "OSC color report format")
  }
}

final class SettingsCodecTests: XCTestCase {
  func testLiteralsByControl() {
    XCTAssertEqual(SettingsCodec.literal("true", control: .toggle), "true")
    XCTAssertEqual(SettingsCodec.literal("nonsense", control: .toggle), "false")
    XCTAssertEqual(SettingsCodec.literal("220", control: .number(min: 0, max: 1000, step: 1, unit: nil)), "220")
    XCTAssertEqual(SettingsCodec.literal("0.30000000000000004", control: .slider(min: 0, max: 1, step: 0.1)), "0.3")
    XCTAssertEqual(SettingsCodec.literal("top", control: .choice([SettingChoice("top")])), "\"top\"")
    XCTAssertEqual(SettingsCodec.literal("false", control: .choice([SettingChoice("false")])), "false")
    XCTAssertEqual(SettingsCodec.literal("#AABBCC", control: .color), "\"#AABBCC\"")
    XCTAssertEqual(SettingsCodec.literal("a \"quoted\" path", control: .text(placeholder: "")), "\"a \\\"quoted\\\" path\"")
    XCTAssertEqual(SettingsCodec.literal("true", control: .text(placeholder: "")), "\"true\"", "A text value must stay a string")
  }

  func testDisplayReadsBothSpellings() {
    XCTAssertEqual(SettingsCodec.display(literal: "true"), "true")
    XCTAssertEqual(SettingsCodec.display(literal: "\"true\""), "true")
    XCTAssertEqual(SettingsCodec.display(literal: "1.6"), "1.6")
    XCTAssertEqual(SettingsCodec.display(literal: "'single'"), "single")
    XCTAssertEqual(SettingsCodec.entries(literal: "[\"a\", \"b\"]"), ["a", "b"])
  }

  func testColorHelpers() {
    XCTAssertEqual(SettingsCodec.hex(red: 1, green: 0.5, blue: 0), "#FF8000")
    let parts = SettingsCodec.components(hex: "#336699")!
    XCTAssertEqual(SettingsCodec.hex(red: parts.red, green: parts.green, blue: parts.blue), "#336699")
    XCTAssertNil(SettingsCodec.components(hex: "red"))
  }

  func testEquivalence() {
    XCTAssertTrue(SettingsCodec.equivalent("13", "13.0"))
    XCTAssertTrue(SettingsCodec.equivalent("#aabbcc", "#AABBCC"))
    XCTAssertFalse(SettingsCodec.equivalent("top", "sidebar"))
  }

  func testEntrySplitting() {
    XCTAssertEqual(SettingsCodec.split(entry: "ctrl+a=select_all").right, "select_all")
    XCTAssertEqual(SettingsCodec.split(entry: "ctrl+a=x=y").right, "x=y")
    XCTAssertEqual(SettingsCodec.split(entry: "bare").left, "bare")
    XCTAssertEqual(SettingsCodec.join(left: "a", right: "b"), "a=b")
  }

  func testWritesIntoADocument() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".toml")
    let document = try ConfigurationDocument(url: url)
    let header = SettingsSchema.descriptor(table: "interface", key: "header")!
    try SettingsCodec.write("top", for: header, control: header.control, into: document)
    let auto = SettingsSchema.descriptor(table: "interface", key: "header_auto_hide")!
    try SettingsCodec.write("true", for: auto, control: auto.control, into: document)
    XCTAssertTrue(document.text.contains("header = \"top\""))
    XCTAssertTrue(document.text.contains("header_auto_hide = true"))
    let parsed = try AppConfiguration.parse(Data(document.text.utf8), source: url)
    XCTAssertEqual(parsed.interface["header"], "top")
    XCTAssertEqual(parsed.interface["header_auto_hide"], "true")
    XCTAssertTrue(parsed.diagnostics.isEmpty)
  }
}
