// SPDX-License-Identifier: GPL-3.0
import AppKit
import SwiftUI
import VelocittyConfiguration

/// The Settings window: a SwiftUI form over the TOML configuration. Form edits are written at once;
/// the TOML view keeps an unsaved draft that is confirmed before it is lost.
final class SettingsWindow: NSWindowController, NSWindowDelegate {
  let store: SettingsStore

  init(appOwner: AppDelegate) throws {
    store = SettingsStore(backend: EngineSettingsBackend(owner: appOwner))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 660),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    super.init(window: window)
    window.title = "Settings"
    window.contentViewController = NSHostingController(rootView: SettingsRootView(store: store))
    window.setContentSize(NSSize(width: 920, height: 660))
    window.minSize = NSSize(width: 780, height: 540)
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.center()
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// Called after the configuration was reloaded elsewhere; the form re-reads it without resetting its state.
  func configurationReloaded() { store.refresh() }

  /// Unsaved TOML text is the only state that can be lost; offer to save it before quitting.
  func confirmQuit() -> Bool {
    guard store.mode == .toml, store.tomlDirty else { return true }
    let alert = NSAlert()
    alert.messageText = "Save the configuration before quitting?"
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Discard")
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      store.saveTOML()
      if store.tomlDirty { showWindow(nil); return false }
      return true
    case .alertThirdButtonReturn: return true
    default: return false
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard store.mode == .toml, store.tomlDirty else { return true }
    let alert = NSAlert()
    alert.messageText = "Discard unsaved TOML changes?"
    alert.addButton(withTitle: "Keep Editing")
    alert.addButton(withTitle: "Discard")
    alert.beginSheetModal(for: sender) { [weak self] response in
      guard response == .alertSecondButtonReturn, let self else { return }
      self.store.revertTOML()
      sender.close()
    }
    return false
  }
}
