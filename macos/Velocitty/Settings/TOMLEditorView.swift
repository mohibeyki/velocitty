// SPDX-License-Identifier: GPL-3.0
import AppKit
import SwiftUI

/// The configuration file as text: a file picker, a monospaced editor and Save / Revert.
struct TOMLView: View {
  @ObservedObject var store: SettingsStore

  var body: some View {
    VStack(spacing: 0) {
      toolbar
      Divider()
      TOMLTextView(text: $store.tomlText)
        .accessibilityLabel("Configuration TOML")
      Divider()
      statusBar
    }
  }

  private var toolbar: some View {
    HStack(spacing: 10) {
      Picker("File", selection: Binding(get: { store.tomlFile }, set: { store.selectTOMLFile($0) })) {
        ForEach(store.tomlFiles, id: \.self) { file in
          Text(label(file)).tag(file)
        }
      }
      .labelsHidden()
      .frame(maxWidth: 360)
      .accessibilityLabel("Configuration file")
      Spacer()
      Button("Open in Editor") { store.backend.openInEditor(store.tomlFile) }
      Button("Revert") { store.revertTOML() }
        .disabled(!store.tomlDirty)
        .accessibilityHint("Discards unsaved changes")
      Button("Save") { store.saveTOML() }
        .keyboardShortcut("s", modifiers: .command)
        .buttonStyle(.borderedProminent)
        .disabled(!store.tomlDirty || store.tomlProblem != nil)
    }
    .padding(.horizontal, 16).padding(.vertical, 10)
  }

  private var statusBar: some View {
    HStack(spacing: 6) {
      if let problem = store.tomlProblem {
        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        Text(problem).lineLimit(2).textSelection(.enabled)
      } else if store.tomlDirty {
        Image(systemName: "pencil.circle.fill").foregroundStyle(.orange)
        Text(store.tomlStatus ?? "Unsaved changes").lineLimit(2)
      } else if let status = store.tomlStatus {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        Text(status)
      } else {
        Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
        Text("Valid TOML")
      }
      Spacer()
      Text((store.tomlFile.path as NSString).abbreviatingWithTildeInPath)
        .font(.system(.caption, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
    }
    .font(.callout).foregroundStyle(.secondary)
    .padding(.horizontal, 16).padding(.vertical, 8)
    .accessibilityElement(children: .combine)
  }

  private func label(_ file: URL) -> String {
    file == store.mainFile ? file.lastPathComponent + " (main)" : (file.path as NSString).abbreviatingWithTildeInPath
  }
}

/// A plain-text editor with light TOML highlighting.
struct TOMLTextView: NSViewRepresentable {
  @Binding var text: String

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.drawsBackground = true
    scroll.backgroundColor = .textBackgroundColor
    guard let view = scroll.documentView as? NSTextView else { return scroll }
    view.isRichText = false
    view.allowsUndo = true
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.usesFindBar = true
    view.font = Self.font
    view.textContainerInset = NSSize(width: 12, height: 10)
    view.delegate = context.coordinator
    view.setAccessibilityLabel("Configuration TOML")
    view.string = text
    Self.highlight(view)
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
    let selection = view.selectedRange()
    view.string = text
    view.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
    Self.highlight(view)
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: TOMLTextView
    init(_ parent: TOMLTextView) { self.parent = parent }
    func textDidChange(_ notification: Notification) {
      guard let view = notification.object as? NSTextView else { return }
      parent.text = view.string
      TOMLTextView.highlight(view)
    }
  }

  static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

  /// Colors comments, table headers, keys and strings. Only attributes change, never the text.
  static func highlight(_ view: NSTextView) {
    guard let storage = view.textStorage else { return }
    let full = NSRange(location: 0, length: storage.length)
    storage.beginEditing()
    storage.setAttributes([.font: font, .foregroundColor: NSColor.textColor], range: full)
    let rules: [(String, NSColor)] = [
      (#"^\s*\[\[?[^\]\n]+\]\]?"#, .systemPurple),
      (#"^\s*[A-Za-z0-9_\-"']+(?=\s*=)"#, .systemBlue),
      (#""(?:[^"\\\n]|\\.)*"|'[^'\n]*'"#, .systemGreen),
      (#"\b(?:true|false)\b"#, .systemOrange),
      (#"(?<==)\s*-?\d[\d_.]*\b"#, .systemOrange),
      (#"(?m)^\s*#.*$"#, .secondaryLabelColor),
    ]
    for (pattern, color) in rules {
      guard let expression = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) else { continue }
      for match in expression.matches(in: storage.string, range: full) {
        storage.addAttribute(.foregroundColor, value: color, range: match.range)
      }
    }
    storage.endEditing()
  }
}
