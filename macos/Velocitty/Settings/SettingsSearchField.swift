// SPDX-License-Identifier: GPL-3.0
import AppKit
import SwiftUI

/// The system search field, so it looks and behaves like the one in other macOS settings windows.
struct SettingsSearchField: NSViewRepresentable {
  @Binding var text: String
  var focusTick: Int

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.placeholderString = "Search"
    field.delegate = context.coordinator
    field.sendsSearchStringImmediately = true
    field.setAccessibilityLabel("Search settings")
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    if field.stringValue != text { field.stringValue = text }
    if context.coordinator.focusTick != focusTick {
      context.coordinator.focusTick = focusTick
      DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self, focusTick: focusTick) }

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    var parent: SettingsSearchField
    var focusTick: Int
    init(_ parent: SettingsSearchField, focusTick: Int) { self.parent = parent; self.focusTick = focusTick }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSSearchField else { return }
      parent.text = field.stringValue
    }
  }
}
