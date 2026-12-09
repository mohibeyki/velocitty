// SPDX-License-Identifier: GPL-3.0
import Foundation
import XCTest

@testable import VelocittyConfiguration

final class AppConfigurationTests: XCTestCase {
  func parse(_ text: String) throws -> AppConfiguration {
    try AppConfiguration.parse(Data(text.utf8))
  }

  func testInterfaceSettingsAreValidatedSeparatelyFromTerminalOptions() throws {
    let config = try parse("""
      [interface]
      theme = "light"
      chrome_background_color = "#112233"
      agent_icon_size = 18
      waiting_color = "#998877"
      waiting_style = "dotted"
      idle_style = "invalid"
      agent_border_width = -1
      restore_session = false
      [terminal]
      font_size = 14
      """)
    XCTAssertEqual(config.interface["theme"], "light")
    XCTAssertEqual(config.interface["restore_session"], "false")
    XCTAssertEqual(NamespaceAppearance.defaults["restore_session"], "true")
    XCTAssertFalse(NamespaceAppearance.validate("maybe", for: "restore_session"))
    XCTAssertEqual(config.interface["chrome_background_color"], "#112233")
    XCTAssertEqual(config.interface["agent_icon_size"], "18")
    XCTAssertEqual(config.interface["waiting_color"], "#998877")
    XCTAssertEqual(config.interface["waiting_style"], "dotted")
    XCTAssertNil(config.interface["idle_style"])
    XCTAssertNil(config.interface["agent_border_width"])
    XCTAssertEqual(config.diagnostics.count, 2)
    XCTAssertEqual(config.options.map(\.key), ["font-size"])
  }

  func testSpaceRowSettingsParseValidateAndFallBack() throws {
    XCTAssertEqual(SpaceRowDisplay(interface: [:]), SpaceRowDisplay(interface: ["space_show_branch": "false", "space_show_location": "true", "space_location": "project"]))
    XCTAssertFalse(SpaceRowDisplay(interface: [:]).showsBranch)
    XCTAssertTrue(NamespaceAppearance.validate("path", for: "space_location"))
    XCTAssertFalse(NamespaceAppearance.validate("name", for: "space_location"))
    XCTAssertFalse(NamespaceAppearance.validate("yes", for: "space_show_branch"))
    let config = try parse("""
      [interface]
      space-show-branch = true
      space_location = "path"
      space_show_location = "maybe"
      """)
    let display = SpaceRowDisplay(interface: config.interface)
    XCTAssertTrue(display.showsBranch)
    XCTAssertTrue(display.showsLocation)
    XCTAssertEqual(display.location, .path)
    XCTAssertEqual(config.diagnostics.count, 1)
  }

  func testProjectNameUsesRepositoryRootThenLastComponent() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let nested = base.appendingPathComponent("project/macos/App")
    let worktree = base.appendingPathComponent("tree/src")
    let plain = base.appendingPathComponent("plain/dir")
    for url in [nested, worktree, plain] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    try FileManager.default.createDirectory(at: base.appendingPathComponent("project/.git"), withIntermediateDirectories: true)
    try Data("gitdir: elsewhere".utf8).write(to: base.appendingPathComponent("tree/.git"))
    defer { try? FileManager.default.removeItem(at: base) }
    let home = base.appendingPathComponent("home").path
    XCTAssertEqual(ProjectName.name(for: nested.path, home: home, isLocal: true), "project")
    XCTAssertEqual(ProjectName.name(for: worktree.path, home: home, isLocal: true), "tree")
    XCTAssertEqual(ProjectName.name(for: plain.path, home: home, isLocal: true), "dir")
    XCTAssertEqual(ProjectName.name(for: nested.path, home: home, isLocal: false), "App")
    XCTAssertEqual(ProjectName.name(for: home, home: home, isLocal: true), "~")
  }

  func testHeaderSettingsParseValidateAndFallBack() throws {
    XCTAssertEqual(NamespaceAppearance.defaults["header"], "sidebar")
    XCTAssertEqual(NamespaceAppearance.defaults["header_auto_hide"], "false")
    XCTAssertTrue(NamespaceAppearance.validate("top", for: "header"))
    XCTAssertFalse(NamespaceAppearance.validate("bottom", for: "header"))
    XCTAssertFalse(NamespaceAppearance.validate("yes", for: "header_auto_hide"))
    let config = try parse("""
      [interface]
      header = "top"
      header-auto-hide = true
      """)
    XCTAssertEqual(HeaderLayout(interface: config.interface), HeaderLayout(interface: ["header": "top", "header_auto_hide": "true"]))
    let invalid = try parse("""
      [interface]
      header = "floating"
      header_auto_hide = "sometimes"
      """)
    XCTAssertNil(invalid.interface["header"])
    XCTAssertNil(invalid.interface["header_auto_hide"])
    XCTAssertEqual(invalid.diagnostics.count, 2)
    XCTAssertEqual(HeaderLayout(interface: invalid.interface), HeaderLayout(interface: [:]))
    XCTAssertEqual(HeaderLayout(interface: [:]).placement, .sidebar)
    XCTAssertFalse(HeaderLayout(interface: [:]).autoHide)
    XCTAssertFalse(SettingsSchema.descriptor(table: "interface", key: "header")!.summary.isEmpty)
    XCTAssertFalse(SettingsSchema.descriptor(table: "interface", key: "header_auto_hide")!.summary.isEmpty)
  }

  func testHeaderLayoutPlansToolbarTitlebarAndInsets() {
    let top = HeaderLayout(interface: ["header": "top"])
    XCTAssertTrue(top.usesToolbar)
    XCTAssertFalse(top.extendsIntoTitlebar)
    XCTAssertFalse(top.hidesAtRest(sidebarCompact: true))
    XCTAssertEqual(top.contentInset(sidebarCompact: true), 0)
    XCTAssertEqual(top.sidebarInset(sidebarCompact: false), 0)

    let hiddenTop = HeaderLayout(interface: ["header": "top", "header_auto_hide": "true"])
    XCTAssertTrue(hiddenTop.usesToolbar)
    XCTAssertTrue(hiddenTop.extendsIntoTitlebar)
    XCTAssertTrue(hiddenTop.hidesAtRest(sidebarCompact: false))

    let sidebar = HeaderLayout(interface: [:])
    XCTAssertFalse(sidebar.usesToolbar)
    XCTAssertTrue(sidebar.extendsIntoTitlebar)
    XCTAssertEqual(sidebar.sidebarInset(sidebarCompact: false), HeaderLayout.stripHeight)
    XCTAssertEqual(sidebar.contentInset(sidebarCompact: false), HeaderLayout.stripHeight)
    XCTAssertFalse(sidebar.rowSpansWindow(sidebarCompact: false))
    XCTAssertTrue(sidebar.rowSpansWindow(sidebarCompact: true))
    XCTAssertFalse(top.rowSpansWindow(sidebarCompact: true))
    XCTAssertEqual(sidebar.contentInset(sidebarCompact: true), HeaderLayout.stripHeight)
    XCTAssertEqual(sidebar.sidebarInset(sidebarCompact: true), HeaderLayout.stripHeight)

    let hiddenSidebar = HeaderLayout(interface: ["header_auto_hide": "true"])
    XCTAssertFalse(hiddenSidebar.hidesAtRest(sidebarCompact: false))
    XCTAssertEqual(hiddenSidebar.sidebarInset(sidebarCompact: false), HeaderLayout.stripHeight)
    XCTAssertTrue(hiddenSidebar.hidesAtRest(sidebarCompact: true))
    XCTAssertEqual(hiddenSidebar.contentInset(sidebarCompact: true), 0)
    XCTAssertEqual(hiddenSidebar.contentInset(sidebarCompact: false), HeaderLayout.stripHeight)
    XCTAssertEqual(hiddenSidebar.sidebarInset(sidebarCompact: true), 0)
  }

  func testConfigurationTemplateRoundTrip() throws {
    let template = try ConfigurationTemplate.render { key in
      switch key {
      case "title": return "title = a \"quote\" \\ path\t雪\n"
      case "font-family": return "font-family = Menlo\nfont-family = Monaco\n"
      default: return "\(key) = \n"
      }
    }
    XCTAssertEqual(try parse(template).options, [])
    let active = template.split(separator: "\n", omittingEmptySubsequences: false).map {
      $0.hasPrefix("# ") && ($0.contains(" = ") || $0.hasPrefix("#   ") || $0 == "# ]")
        ? String($0.dropFirst(2)) : String($0)
    }.joined(separator: "\n")
    let settings = try parse(active)
    XCTAssertEqual(Set(settings.options.map(\.key)), TerminalSettings.supported)
    XCTAssertEqual(settings.interface, NamespaceAppearance.defaults)
    XCTAssertEqual(settings.options.first { $0.key == "title" }?.value, "a \"quote\" \\ path\t雪")
    XCTAssertEqual(
      settings.options.filter { $0.key == "font-family" }.map(\.value), ["Menlo", "Monaco"])
    XCTAssertEqual(
      settings.options.first { $0.key == "theme" }?.value, TerminalTheme.defaultSelection)
  }

  func testDefaultsAndMissingFile() throws {
    let home = try makeTemporaryDirectory()
    XCTAssertEqual(AppConfiguration.defaults(home: home).workingDirectory, home)
    let workspace = home.appendingPathComponent("workspace", isDirectory: true)
    try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    let source = home.appendingPathComponent("missing.toml")
    let defaults = AppConfiguration.defaults(home: home, source: source)
    XCTAssertEqual(defaults.workingDirectory, workspace)
    XCTAssertEqual(AppConfiguration.load(from: source, home: home), defaults)
    XCTAssertEqual(try AppConfiguration.parse(Data(), home: home, source: source), defaults)
  }

  func testIncludesNativeOrderAndCycles() throws {
    let root = try makeTemporaryDirectory()
    let parent = root.appendingPathComponent("config.toml")
    let child = root.appendingPathComponent("colors.toml")
    try Data("[terminal]\nfont_size = 18\nforeground = '#ffffff'".utf8).write(to: child)
    try Data("[terminal]\nconfig_file = ['colors.toml', '?absent.toml']\nfont_size = 14".utf8)
      .write(to: parent)
    let config = AppConfiguration.load(from: parent)
    XCTAssertEqual(config.options.filter { $0.key == "font-size" }.map(\.value), ["14", "18"])
    XCTAssertEqual(config.options.first { $0.key == "foreground" }?.source, child)
    XCTAssertFalse(config.options.contains { $0.key == "config-file" })
    try Data("[terminal]\nconfig_file = 'config.toml'".utf8).write(to: child)
    let cycle = AppConfiguration.load(from: parent)
    XCTAssertTrue(cycle.diagnostics.contains { $0.contains("cycle") })
    XCTAssertEqual(cycle.options.first { $0.key == "font-size" }?.value, "14")
    try Data("[terminal]\nconfig_file = 'absent.toml'".utf8).write(to: parent)
    XCTAssertTrue(
      AppConfiguration.load(from: parent).diagnostics.contains { $0.contains("absent.toml") })
  }

  func testIncludeQueueAndRepeatableValues() throws {
    let root = try makeTemporaryDirectory()
    let file = root.appendingPathComponent("config.toml")
    try Data("[terminal]\nconfig_file=['a.toml','b.toml']\nfont_family=['Menlo']".utf8).write(to: file)
    try Data("[terminal]\nconfig_file='c.toml'\nfont_family=['Monaco']".utf8).write(to: root.appendingPathComponent("a.toml"))
    try Data("[terminal]\nfont_family=[]".utf8).write(to: root.appendingPathComponent("b.toml"))
    try Data("[terminal]\nfont_family=['Courier']".utf8).write(to: root.appendingPathComponent("c.toml"))
    let config = AppConfiguration.load(from: file)
    XCTAssertTrue(config.diagnostics.isEmpty)
    XCTAssertEqual(config.options.map(\.value), ["Menlo", "Monaco", "", "Courier"])
  }

  func testInterfaceIncludesAndOptionalRequiredFile() throws {
    let root = try makeTemporaryDirectory()
    let file = root.appendingPathComponent("config.toml")
    try Data("[interface]\nagent-icon-size=20\n[terminal]\nconfig_file=['?missing.toml','missing.toml','child.toml']".utf8).write(to: file)
    try Data("[interface]\nagent_icon_size=24\n".utf8).write(to: root.appendingPathComponent("child.toml"))
    let config = AppConfiguration.load(from: file)
    XCTAssertEqual(config.interface["agent_icon_size"], "24")
    XCTAssertEqual(config.diagnostics.count, 1)
    XCTAssertFalse(config.diagnostics[0].contains("cycle"))
    let duplicate = try AppConfiguration.parse(Data("[interface]\nagent_icon_size=20\nagent-icon-size=24".utf8))
    XCTAssertNil(duplicate.interface["agent_icon_size"])
    XCTAssertFalse(duplicate.diagnostics.isEmpty)
  }

  func testIncludeResets() throws {
    let root = try makeTemporaryDirectory()
    func write(_ name: String, _ body: String) throws {
      try Data(("[terminal]\n" + body).utf8).write(to: root.appendingPathComponent(name))
    }
    try write("a.toml", "font_size=12")
    try write("b.toml", "font_size=18")
    try write("config.toml", "config_file=['a.toml','','b.toml','?']")
    var loaded = AppConfiguration.load(from: root.appendingPathComponent("config.toml"))
    XCTAssertTrue(loaded.diagnostics.isEmpty)
    XCTAssertEqual(loaded.options.map(\.value), ["18"])
    // A nested reset ends the pending queue but retains settings already applied.
    try write("config.toml", "config_file=['a.toml','b.toml']")
    try write("a.toml", "config_file=[]\nfont_size=12")
    loaded = AppConfiguration.load(from: root.appendingPathComponent("config.toml"))
    XCTAssertTrue(loaded.diagnostics.isEmpty)
    XCTAssertEqual(loaded.options.map(\.value), ["12"])
    // Like the native loader, a nested reset does not rewind the queue cursor.
    try write("a.toml", "config_file=['','missing.toml','b.toml']\nfont_size=12")
    loaded = AppConfiguration.load(from: root.appendingPathComponent("config.toml"))
    XCTAssertTrue(loaded.diagnostics.isEmpty)
    XCTAssertEqual(loaded.options.map(\.value), ["12", "18"])
  }

  func testPortableDefaultsAndInjectedThemeHome() throws {
    let root = try makeTemporaryDirectory()
    let color: [String: Any] = ["Red Component": 0.0, "Green Component": 0.0,
      "Blue Component": 0.0, "Color Space": "sRGB"]
    try PropertyListSerialization.data(fromPropertyList: ["Background Color": color,
      "Foreground Color": color], format: .xml, options: 0)
      .write(to: root.appendingPathComponent("home.itermcolors"))
    let config = try AppConfiguration.parse(Data("[terminal]\ntheme='~/home.itermcolors'".utf8), home: root)
    var diagnostics: [String] = []
    let colors = try TerminalTheme.options(for: config, dark: true) { diagnostics.append($0) }
    XCTAssertTrue(diagnostics.isEmpty)
    XCTAssertEqual(colors.first { $0.key == "background" }?.value, "#000000")
    let template = try ConfigurationTemplate.render { "\($0) = \n" }
    XCTAssertTrue(template.contains("# working_directory = \"\""))
    XCTAssertFalse(template.contains(FileManager.default.homeDirectoryForCurrentUser.path))
  }

  func testBundledThemesAndAppearance() throws {
    for name in TerminalTheme.names {
      let config = try parse("[terminal]\ntheme = '\(name)'")
      let colors = try TerminalTheme.options(for: config, dark: true)
      XCTAssertEqual(colors.filter { $0.key == "palette" }.count, 16, name)
    }
    let defaults = AppConfiguration.defaults()
    XCTAssertNotEqual(
      try TerminalTheme.options(for: defaults, dark: true),
      try TerminalTheme.options(for: defaults, dark: false))
    let config = try parse("[terminal]\nbackground = '#123456'")
    XCTAssertEqual(
      try TerminalTheme.options(for: config, dark: true).filter { $0.key == "background" }.map(
        \.value), ["#123456"])
    var diagnostics: [String] = []
    let fallback = try TerminalTheme.options(
      for: parse("[terminal]\ntheme = 'missing-theme'"), dark: true,
      diagnostic: { diagnostics.append($0) })
    XCTAssertEqual(fallback, try TerminalTheme.options(for: defaults, dark: true))
    XCTAssertTrue(diagnostics.first?.contains("missing-theme") == true)
  }

  func testCustomThemeColorSpacesAndInvalidColors() throws {
    let source = URL(fileURLWithPath: "/tmp/custom.itermcolors")
    let white: [String: Any] = [
      "Red Component": 1.0, "Green Component": 1.0, "Blue Component": 1.0, "Color Space": "sRGB",
    ]
    let orange: [String: Any] = [
      "Red Component": 1.0, "Green Component": 0.5, "Blue Component": 0.0, "Color Space": "P3",
    ]
    let data = try PropertyListSerialization.data(
      fromPropertyList: ["Background Color": orange, "Foreground Color": white], format: .xml,
      options: 0)
    let options = try TerminalTheme.decode(data, source: source)
    XCTAssertEqual(options.first { $0.key == "foreground" }?.value, "#ffffff")
    XCTAssertNotEqual(options.first { $0.key == "background" }?.value, "#ff8000")
    let invalid = try PropertyListSerialization.data(
      fromPropertyList: ["Background Color": ["Red Component": 2.0], "Foreground Color": white],
      format: .xml, options: 0)
    XCTAssertThrowsError(try TerminalTheme.decode(invalid, source: source))
    XCTAssertTrue(TerminalSettings.supported.isDisjoint(with: TerminalSettings.unavailable.keys))
    XCTAssertTrue(TerminalSettings.repeatable.isSubset(of: TerminalSettings.supported))
  }

  func testInvalidThemesUseBundledDefaultsAndKeepOverrides() throws {
    let directory = try makeTemporaryDirectory()
    let themes = directory.appendingPathComponent("themes")
    try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
    // A broken custom theme shadowing the default must not break fallback too.
    try Data("broken plist".utf8).write(to: themes.appendingPathComponent("Rose Pine.itermcolors"))
    for selection in ["Rose Pine", "light:Rose Pine Dawn", "dark:,light:Rose Pine Dawn"] {
      var diagnostics: [String] = []
      let config = try AppConfiguration.parse(
        Data("[terminal]\ntheme = '\(selection)'\nbackground = '#123456'".utf8),
        source: directory.appendingPathComponent("config.toml"))
      let colors = try TerminalTheme.options(for: config, dark: true) { diagnostics.append($0) }
      XCTAssertEqual(diagnostics.count, 1)
      XCTAssertEqual(colors.first { $0.key == "background" }?.value, "#123456")
      XCTAssertEqual(colors.filter { $0.key == "palette" }.count, 16)
    }
  }

  func testConfigLocation() {
    let home = URL(fileURLWithPath: "/example")
    XCTAssertEqual(
      AppConfiguration.fileURL(environment: [:], home: home).path,
      "/example/.config/velocitty/config.toml")
    XCTAssertEqual(
      AppConfiguration.fileURL(environment: ["XDG_CONFIG_HOME": "/custom"], home: home).path,
      "/custom/velocitty/config.toml")
    XCTAssertEqual(
      AppConfiguration.fileURL(environment: ["XDG_CONFIG_HOME": "relative"], home: home).path,
      "/example/.config/velocitty/config.toml")
  }

  func testNativeValuesAndRepeatedOptions() throws {
    let config = try parse(
      """
      [terminal]
      font_family = ["Menlo", "Monaco"]
      font_size = 14.5
      cursor_style_blink = false
      palette = ["0=#112233", "1=#445566"]
      env = ["FOO=a=b", "BAR=line one\\nline two"]
      font_feature = ["-calt", "-liga"]
      keybind = ["ctrl+a=text:hello", "ctrl+b=text:world"]
      scrollback_limit_bytes = 50_000_000
      focus_follows_mouse = true
      unfocused_split_opacity = 0.55
      split_divider_color = "#112233"
      split_preserve_zoom = "navigation"
      split_inherit_working_directory = false
      window_inherit_working_directory = false
      window_inherit_font_size = false
      window_show_tab_bar = "always"
      """)
    XCTAssertTrue(config.diagnostics.isEmpty)
    XCTAssertEqual(
      config.options.filter { $0.key == "font-family" }.map(\.value), ["Menlo", "Monaco"])
    XCTAssertEqual(config.options.first { $0.key == "font-size" }?.value, "14.5")
    XCTAssertEqual(config.options.first { $0.key == "cursor-style-blink" }?.value, "false")
    XCTAssertEqual(
      config.options.filter { $0.key == "env" }.map(\.value), ["FOO=a=b", "BAR=line one\nline two"])
    XCTAssertEqual(config.options.first { $0.key == "scrollback-limit-bytes" }?.value, "50000000")
    for key in ["focus-follows-mouse", "unfocused-split-opacity", "split-divider-color", "split-preserve-zoom",
      "split-inherit-working-directory", "window-inherit-working-directory", "window-inherit-font-size", "window-show-tab-bar"] {
      XCTAssertEqual(config.options.filter { $0.key == key }.count, 1, key)
    }
  }

  func testAliasesAndReset() throws {
    XCTAssertEqual(
      try parse("[terminal]\nfont-size = 14").options,
      try parse("[terminal]\nfont_size = 14").options)
    let duplicate = try parse("[terminal]\nfont-size = 14\nfont_size = 15")
    XCTAssertTrue(duplicate.options.isEmpty)
    XCTAssertTrue(duplicate.diagnostics.allSatisfy { $0.contains("Duplicate setting aliases") })
    XCTAssertEqual(duplicate.diagnostics.count, 2)
    XCTAssertEqual(try parse("[terminal]\nfont_family = []").options.first?.value, "")
    XCTAssertEqual(try parse("[terminal]\nfont_size = ''").options.first?.value, "")
  }

  func testRepeatableEntriesRoundTripWithoutResolvingPaths() throws {
    let values = ["shaders/crt.glsl", "~/a/b.glsl", "quote \" and \\ slash"]
    let literal = "[" + values.map(ConfigurationDocument.quote).joined(separator: ", ") + "]"
    XCTAssertFalse(literal.contains("\\/"))
    XCTAssertEqual(try AppConfiguration.entries(fromTOML: literal), values)
    XCTAssertEqual(try AppConfiguration.entries(fromTOML: "[]"), [])
    XCTAssertEqual(try AppConfiguration.entries(fromTOML: "[\"a\", true, 2]"), ["a", "true", "2"])
    XCTAssertEqual(try AppConfiguration.entries(fromTOML: "\"single\""), ["single"])
    XCTAssertThrowsError(try AppConfiguration.entries(fromTOML: "[\"unterminated"))
    XCTAssertThrowsError(try AppConfiguration.entries(fromTOML: "[\"a\\/b\"]"))
  }

  func testDirectoryValues() throws {
    let home = FileManager.default.temporaryDirectory.standardizedFileURL
    for value in ["~", "home", home.path] {
      XCTAssertEqual(
        try AppConfiguration.parse(
          Data("[terminal]\nworking_directory = '\(value)'".utf8), home: home
        ).workingDirectory, home)
    }
    XCTAssertEqual(
      try parse("[terminal]\nworking_directory = 'inherit'").workingDirectory.path,
      FileManager.default.currentDirectoryPath)
  }

  func testSkipsInvalidValues() throws {
    for source in [
      "unknown = true", "[terminal]\nfont_siz = 14", "[terminal]\nfont_size = [14]",
      "[terminal]\nfont_size = nan", "[terminal]\nfont_size = inf",
      "[terminal]\nfont_family = { name = 'Menlo' }", "[terminal]\nfont_family = [['Menlo']]",
      "[terminal]\nworking_directory = 'relative'",
      "[terminal]\nworking_directory = '/nonexistent-velocitty-test-directory'",
      "[terminal]\nenv = ['BAD=\\u0000']".replacingOccurrences(of: "'", with: "\""),
      "[terminal]\nfont_size = 2026-09-06",
    ] {
      let config = try parse(source)
      XCTAssertTrue(config.options.isEmpty, source)
      XCTAssertFalse(config.diagnostics.isEmpty, source)
    }
  }

  func testMalformedDocumentsFallBackWhenLoaded() throws {
    let directory = try makeTemporaryDirectory()
    let file = directory.appendingPathComponent("config.toml")
    for source in ["[terminal]\nfont_size = 12\nfont_size = 14", "[terminal", "terminal = 1"] {
      XCTAssertThrowsError(try parse(source), source)
      try Data(source.utf8).write(to: file)
      let config = AppConfiguration.load(from: file, home: directory)
      XCTAssertTrue(config.options.isEmpty)
      XCTAssertEqual(config.workingDirectory, directory)
      XCTAssertTrue(config.diagnostics.first?.hasPrefix(file.path) == true)
    }
  }

  func testValidNeighborsSurviveInvalidValues() throws {
    let config = try parse(
      """
      unknown = true
      [terminal]
      font_size = { invalid = 12 }
      font_family = ["Menlo", ["invalid"], 2026-09-06, "Monaco"]
      background_opacity = 0.5
      working_directory = "relative"
      """)
    XCTAssertEqual(
      config.options.filter { $0.key == "font-family" }.map(\.value), ["Menlo", "Monaco"])
    XCTAssertEqual(config.options.first { $0.key == "background-opacity" }?.value, "0.5")
    XCTAssertEqual(config.diagnostics.count, 5)
    XCTAssertEqual(config.workingDirectory, AppConfiguration.defaults().workingDirectory)
  }

  func testUnavailableOptionsExplainMissingBehavior() throws {
    for (key, reason) in TerminalSettings.unavailable {
      let config = try parse("[terminal]\n\(key) = ''")
      XCTAssertTrue(config.options.isEmpty, key)
      if TerminalSettings.otherPlatformKeys.contains(key) {
        XCTAssertTrue(config.diagnostics.isEmpty, key)
      } else {
        XCTAssertTrue(config.diagnostics.first?.contains(reason) == true, key)
      }
    }
    XCTAssertNoThrow(try parse("[terminal]\nclipboard_write = 'ask'"))
  }

  func testErrorsIdentifyKeyAndFile() throws {
    let file = try makeTemporaryDirectory().appendingPathComponent("config.toml")
    try Data("[terminal]\nfont_siz = 12".utf8).write(to: file)
    let config = AppConfiguration.load(from: file)
    XCTAssertTrue(config.diagnostics.first?.contains(file.path) == true)
    XCTAssertTrue(config.diagnostics.first?.contains("terminal.font_siz") == true)
  }
}

extension AppConfigurationTests {
  func testConnectionDefinitions() throws {
    let settings = try parse("""
      [[connections]]
      id = "local"
      [[connections]]
      id = "gpu"
      name = "GPU"
      host = "me@cluster"
      session = "work"
      enabled = false
      [terminal]
      font_size = 14
      """)
    XCTAssertTrue(settings.diagnostics.isEmpty)
    XCTAssertEqual(settings.connections?.count, 2)
    XCTAssertEqual(settings.connections?.last?.target, "me@cluster")
    XCTAssertEqual(settings.connections?.last?.enabled, false)
    XCTAssertEqual(try parse("connections = []").connections, [])
    XCTAssertNil(try parse("").connections)
    let duplicate = try parse("[[connections]]\nid='local'\n[[connections]]\nid='local'")
    XCTAssertNil(duplicate.connections)
    XCTAssertEqual(duplicate.diagnostics.count, 1)
    let malformed = try parse("[[connections]]\nid='gpu'\nenabled='wrong'\n[terminal]\nfont_size=17")
    XCTAssertNil(malformed.connections)
    XCTAssertEqual(malformed.options.first?.value, "17")
    XCTAssertEqual(malformed.diagnostics.count, 1)
  }

  func testIncludedConnectionsReplaceWholeList() throws {
    let directory = try makeTemporaryDirectory()
    let file = directory.appendingPathComponent("config.toml")
    try "[[connections]]\nid='local'\n[terminal]\nconfig_file='included.toml'".write(to: file, atomically: true, encoding: .utf8)
    try "connections=[]".write(to: directory.appendingPathComponent("included.toml"), atomically: true, encoding: .utf8)
    XCTAssertEqual(AppConfiguration.load(from: file).connections, [])
  }
}
