// SPDX-License-Identifier: GPL-3.0
import AppKit
import SwiftUI
import XCTest
import VelocittyConfiguration
@testable import VelocittySettingsUI

/// Renders the settings views to PNG files without showing a window. Runs only when
/// SETTINGS_SHOTS_DIR names an output directory.
@MainActor
final class SettingsSnapshotTests: XCTestCase {
  private func sampleStore(in directory: URL) throws -> SettingsStore {
    let included = directory.appendingPathComponent("work.toml")
    try "[terminal]\nfont_size = 15\n".write(to: included, atomically: true, encoding: .utf8)
    let file = directory.appendingPathComponent("config.toml")
    try """
    # Velocitty configuration
    [terminal]
    config_file = ["work.toml"]
    font_family = "JetBrains Mono"
    font_size = 13
    theme = "light:Rose Pine Dawn,dark:Rose Pine"
    background_opacity = 0.92
    cursor_style = "bar"
    cursor_style_blink = true
    quit_after_last_window_closed = true
    keybind = ["super+shift+t=new_tab", "ctrl+a=select_all", "super+d=new_split:right"]
    env = ["EDITOR=nvim"]
    palette = ["1=#ff5555"]
    background = "#1e1e2e"

    [interface]
    header = "top"
    header_auto_hide = "false"
    sidebar_width = 240
    running_color = "#34C759"
    agent_animation_duration = 1.2
    """.write(to: file, atomically: true, encoding: .utf8)
    let backend = FakeBackend(file: file, home: directory)
    backend.diagnostics = ["terminal.cursor_style: Unknown cursor style \"wiggly\"; using the default."]
    backend.connections = [
      SettingsConnection(id: "local", name: "Local", detail: "Local · velocitty", status: "Connected", enabled: true, isRemote: false),
      SettingsConnection(id: "dev", name: "Dev box", detail: "me@dev.example · velocitty", status: "Not connected", enabled: false, isRemote: true),
    ]
    return SettingsStore(backend: backend)
  }

  private func render(_ store: SettingsStore, dark: Bool, to url: URL) throws {
    let size = NSSize(width: 900, height: 640)
    let host = NSHostingView(rootView: SettingsRootView(store: store).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    // Let SwiftUI lay out and resolve its lists before capturing.
    for _ in 0..<6 {
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: Date().addingTimeInterval(0.08))
    }
    guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return XCTFail("no bitmap") }
    host.cacheDisplay(in: host.bounds, to: image)
    try image.representation(using: .png, properties: [:])!.write(to: url)
  }

  func testRenderPanes() throws {
    guard let path = ProcessInfo.processInfo.environment["SETTINGS_SHOTS_DIR"] else { throw XCTSkip("SETTINGS_SHOTS_DIR is not set") }
    _ = NSApplication.shared
    let output = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try sampleStore(in: directory)
    for dark in [false, true] {
      let suffix = dark ? "dark" : "light"
      store.query = ""; store.mode = .form
      for pane in [SettingsPane.general, .workspace, .appearance, .font, .terminal, .keyboard, .connections, .advanced] {
        store.selectPane(pane)
        try render(store, dark: dark, to: output.appendingPathComponent("\(pane.rawValue)-\(suffix).png"))
      }
      store.selectPane(.appearance)
      store.query = "cursor"
      try render(store, dark: dark, to: output.appendingPathComponent("search-\(suffix).png"))
      store.query = ""
      store.showTOML()
      try render(store, dark: dark, to: output.appendingPathComponent("toml-\(suffix).png"))
      store.mode = .form
    }
  }
}
