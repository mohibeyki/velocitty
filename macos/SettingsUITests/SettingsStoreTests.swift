// SPDX-License-Identifier: GPL-3.0
import XCTest
import VelocittyConfiguration
@testable import VelocittySettingsUI

@MainActor
final class SettingsStoreTests: XCTestCase {
  private var directory: URL!
  private var file: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    file = directory.appendingPathComponent("config.toml")
  }

  override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

  private func makeStore(_ text: String?) throws -> (SettingsStore, FakeBackend) {
    if let text { try text.write(to: file, atomically: true, encoding: .utf8) }
    let backend = FakeBackend(file: file, home: directory)
    return (SettingsStore(backend: backend), backend)
  }

  private func setting(_ table: String, _ key: String) -> SettingDescriptor { SettingsSchema.descriptor(table: table, key: key)! }
  private func fileText() throws -> String { try String(contentsOf: file, encoding: .utf8) }

  // MARK: The header setting that motivated the redesign

  func testHeaderShowsItsRealDefaultWhenUnset() throws {
    let (store, _) = try makeStore("[interface]\nheader_auto_hide = \"false\"\n")
    let header = store.state(setting("interface", "header"))
    XCTAssertEqual(header.value, "sidebar")
    XCTAssertFalse(header.isModified)
  }

  func testHeaderPickerWritesTopToInterfaceAndTheLayoutReadsIt() throws {
    let (store, backend) = try makeStore("[interface]\nheader_auto_hide = \"false\"\n")
    store.set(setting("interface", "header"), to: "top")
    XCTAssertTrue(try fileText().contains("header = \"top\""))
    XCTAssertEqual(backend.configuration.interface["header"], "top")
    XCTAssertEqual(HeaderLayout(interface: backend.configuration.interface).placement, .top)
    XCTAssertTrue(store.state(setting("interface", "header")).isModified)
    store.set(setting("interface", "header"), to: "sidebar")
    XCTAssertEqual(HeaderLayout(interface: backend.configuration.interface).placement, .sidebar)
    XCTAssertGreaterThanOrEqual(backend.reloads, 2)
  }

  func testHeaderIsWrittenIntoANewInterfaceTable() throws {
    let (store, backend) = try makeStore(nil)
    store.set(setting("interface", "header"), to: "top")
    XCTAssertTrue(try fileText().contains("[interface]\nheader = \"top\""))
    XCTAssertEqual(backend.configuration.interface["header"], "top")
    XCTAssertTrue(backend.configuration.diagnostics.isEmpty)
  }

  // MARK: Control types write real TOML types

  func testToggleWritesABareBooleanAndLegacyQuotedBooleansStillRead() throws {
    let (store, backend) = try makeStore("[interface]\nheader_auto_hide = \"false\"\n")
    XCTAssertEqual(store.state(setting("interface", "header_auto_hide")).value, "false")
    store.set(setting("interface", "header_auto_hide"), to: "true")
    let text = try fileText()
    XCTAssertTrue(text.contains("header_auto_hide = true"), text)
    XCTAssertFalse(text.contains("\"true\""))
    XCTAssertEqual(backend.configuration.interface["header_auto_hide"], "true")
    XCTAssertTrue(store.state(setting("interface", "header_auto_hide")).isModified)
  }

  func testTerminalToggleAndChoiceWithBooleanValue() throws {
    let (store, backend) = try makeStore("[terminal]\n")
    store.set(setting("terminal", "quit_after_last_window_closed"), to: "true")
    store.set(setting("terminal", "confirm_close_surface"), to: "false")
    store.set(setting("terminal", "cursor_style"), to: "bar")
    let text = try fileText()
    XCTAssertTrue(text.contains("quit_after_last_window_closed = true"))
    XCTAssertTrue(text.contains("confirm_close_surface = false"))
    XCTAssertTrue(text.contains("cursor_style = \"bar\""))
    XCTAssertEqual(backend.configuration.options.last { $0.key == "cursor-style" }?.value, "bar")
  }

  func testNumbersAreWrittenAsTomlNumbers() throws {
    let (store, backend) = try makeStore("[interface]\n[terminal]\n")
    store.set(setting("interface", "sidebar_width"), to: "240")
    store.set(setting("interface", "agent_animation_duration"), to: "1.6")
    store.set(setting("terminal", "font_size"), to: "14.5")
    store.set(setting("terminal", "background_opacity"), to: "0.85")
    let text = try fileText()
    XCTAssertTrue(text.contains("sidebar_width = 240\n"), text)
    XCTAssertTrue(text.contains("agent_animation_duration = 1.6\n"), text)
    XCTAssertTrue(text.contains("font_size = 14.5\n"), text)
    XCTAssertTrue(text.contains("background_opacity = 0.85\n"), text)
    XCTAssertEqual(backend.configuration.interface["sidebar_width"], "240")
    XCTAssertEqual(store.state(setting("terminal", "font_size")).value, "14.5")
  }

  func testInvalidNumberIsRejectedInlineAndLeavesTheFileAlone() throws {
    let (store, _) = try makeStore("[interface]\nsidebar_width = 220\n")
    store.set(setting("interface", "sidebar_width"), to: "9000")
    XCTAssertNotNil(store.errors["interface.sidebar_width"])
    XCTAssertTrue(try fileText().contains("sidebar_width = 220"))
    store.set(setting("interface", "sidebar_width"), to: "200")
    XCTAssertNil(store.errors["interface.sidebar_width"])
  }

  func testColorsAndTextAreQuoted() throws {
    let (store, backend) = try makeStore("[terminal]\n")
    store.set(setting("interface", "running_color"), to: "#AABBCC")
    store.set(setting("terminal", "background"), to: "#112233")
    store.set(setting("terminal", "undo_timeout"), to: "10s")
    let text = try fileText()
    XCTAssertTrue(text.contains("running_color = \"#AABBCC\""))
    XCTAssertTrue(text.contains("background = \"#112233\""))
    XCTAssertTrue(text.contains("undo_timeout = \"10s\""))
    XCTAssertEqual(backend.configuration.interface["running_color"], "#AABBCC")
  }

  func testEngineRejectionIsShownAndNothingIsWritten() throws {
    let (store, backend) = try makeStore("[terminal]\n")
    backend.rejected["cursor_style"] = ["not a cursor style"]
    store.set(setting("terminal", "cursor_style"), to: "wiggly")
    XCTAssertEqual(store.errors["terminal.cursor_style"], "not a cursor style")
    XCTAssertFalse(try fileText().contains("cursor_style"))
  }

  func testFontFamilyKeepsFallbacks() throws {
    let (store, _) = try makeStore("[terminal]\nfont_family = [\"Menlo\", \"Apple Color Emoji\"]\n")
    store.set(setting("terminal", "font_family"), to: "SF Mono")
    XCTAssertTrue(try fileText().contains("font_family = [\"SF Mono\", \"Apple Color Emoji\"]"))
    let (plain, _) = try makeStore("[terminal]\nfont_family = \"Menlo\"\n")
    plain.set(setting("terminal", "font_family"), to: "SF Mono")
    XCTAssertTrue(try fileText().contains("font_family = \"SF Mono\""))
  }

  func testRepeatableEntriesAreAnArrayAndRoundTrip() throws {
    let (store, backend) = try makeStore("[terminal]\n")
    let keybind = setting("terminal", "keybind")
    store.set(keybind, entries: ["super+shift+t=new_tab", "ctrl+a=select_all"])
    XCTAssertTrue(try fileText().contains("keybind = [\"super+shift+t=new_tab\", \"ctrl+a=select_all\"]"))
    XCTAssertEqual(store.state(keybind).entries, ["super+shift+t=new_tab", "ctrl+a=select_all"])
    XCTAssertEqual(backend.configuration.options.filter { $0.key == "keybind" }.count, 2)
    store.set(keybind, entries: ["ctrl+a=select_all"])
    XCTAssertEqual(store.state(keybind).entries, ["ctrl+a=select_all"])
    store.reset(keybind)
    XCTAssertTrue(store.state(keybind).entries.isEmpty)
    XCTAssertFalse(try fileText().contains("keybind"))
  }

  // MARK: Reset, comments, sources

  func testResetRemovesTheOverrideKeepingComments() throws {
    let (store, _) = try makeStore("# my config\n[interface]\nheader = \"top\" # prefer a toolbar\nsidebar_width = 260\n")
    XCTAssertTrue(store.state(setting("interface", "header")).isModified)
    store.reset(setting("interface", "header"))
    let text = try fileText()
    XCTAssertTrue(text.contains("# my config"))
    XCTAssertTrue(text.contains("# prefer a toolbar"))
    XCTAssertFalse(text.contains("header = "))
    XCTAssertTrue(text.contains("sidebar_width = 260"))
    XCTAssertEqual(store.state(setting("interface", "header")).value, "sidebar")
    XCTAssertFalse(store.state(setting("interface", "header")).isModified)
  }

  func testEditsGoToTheIncludedFileThatSuppliesTheValue() throws {
    let included = directory.appendingPathComponent("extra.toml")
    try "[terminal]\nfont_size = 18\n".write(to: included, atomically: true, encoding: .utf8)
    let (store, backend) = try makeStore("[terminal]\nconfig_file = [\"extra.toml\"]\nfont_size = 12\n")
    let fontSize = setting("terminal", "font_size")
    let state = store.state(fontSize)
    XCTAssertEqual(state.value, "18")
    XCTAssertTrue(state.fromOtherFile)
    XCTAssertEqual(state.file.lastPathComponent, "extra.toml")
    store.set(fontSize, to: "20")
    XCTAssertTrue(try String(contentsOf: included, encoding: .utf8).contains("font_size = 20"))
    XCTAssertTrue(try fileText().contains("font_size = 12"))
    XCTAssertEqual(backend.configuration.options.last { $0.key == "font-size" }?.value, "20")
  }

  func testDiagnosticsAreAttachedToTheirSetting() throws {
    let (store, _) = try makeStore("[interface]\nsidebar_width = 9000\n")
    XCTAssertFalse(store.warnings.isEmpty)
    XCTAssertFalse(store.state(setting("interface", "sidebar_width")).diagnostics.isEmpty)
    XCTAssertTrue(store.state(setting("interface", "header")).diagnostics.isEmpty)
  }

  // MARK: TOML view

  func testTOMLViewSavesAndRevertsAndValidates() throws {
    let (store, backend) = try makeStore("[terminal]\nfont_size = 12\n")
    store.showTOML()
    XCTAssertEqual(store.tomlText, "[terminal]\nfont_size = 12\n")
    XCTAssertFalse(store.tomlDirty)
    store.tomlText = "[terminal\n"
    XCTAssertNotNil(store.tomlProblem)
    store.revertTOML()
    XCTAssertNil(store.tomlProblem)
    store.tomlText += "# edited\n"
    XCTAssertTrue(store.tomlDirty)
    store.saveTOML()
    XCTAssertFalse(store.tomlDirty)
    XCTAssertTrue(try fileText().hasSuffix("# edited\n"))
    XCTAssertGreaterThan(backend.reloads, 0)
  }

  func testLeavingTheTOMLViewWithUnsavedChangesAsksFirst() throws {
    let (store, _) = try makeStore("[terminal]\n")
    store.switchMode(.toml)
    store.tomlText += "# draft\n"
    store.switchMode(.form)
    XCTAssertTrue(store.confirmingDiscard)
    XCTAssertEqual(store.mode, .toml)
    store.discardConfirmed()
    XCTAssertEqual(store.mode, .form)
    XCTAssertFalse(try fileText().contains("draft"))
  }

  func testFormEditsRefreshTheOpenTOMLView() throws {
    let (store, _) = try makeStore("[interface]\n")
    store.showTOML()
    store.mode = .toml
    store.set(setting("interface", "header"), to: "top")
    XCTAssertTrue(store.tomlText.contains("header = \"top\""))
  }

  func testSearchFindsSettingsByLabelKeyAndHelp() throws {
    let (store, _) = try makeStore(nil)
    store.query = "header position"
    XCTAssertTrue(store.searchResults.contains { $0.key == "header" })
    store.query = "header_auto_hide"
    XCTAssertTrue(store.searchResults.contains { $0.key == "header_auto_hide" })
    store.query = "font-size"
    XCTAssertTrue(store.searchResults.contains { $0.key == "font_size" })
    store.query = "zzzz-nothing"
    XCTAssertTrue(store.searchResults.isEmpty)
  }
}
