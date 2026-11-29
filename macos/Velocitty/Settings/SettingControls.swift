// SPDX-License-Identifier: GPL-3.0
import AppKit
import SwiftUI
import VelocittyConfiguration

/// A text field that writes when the user presses Return or leaves the field, not on every keystroke.
struct CommitTextField: View {
  let placeholder: String
  let value: String
  var monospaced = false
  var alignment: TextAlignment = .leading
  let label: String
  let onCommit: (String) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    // An empty title with a prompt: in a grouped Form a titled field would draw its title as a row label.
    TextField("", text: $draft, prompt: Text(placeholder))
      .labelsHidden()
      .focused($focused)
      .multilineTextAlignment(alignment)
      .font(monospaced ? .system(.body, design: .monospaced) : .body)
      .textFieldStyle(.roundedBorder)
      .accessibilityLabel(label)
      .onSubmit(commit)
      .onChange(of: focused) { if !$0 { commit() } }
      .onChange(of: value) { draft = $0 }
      .onAppear { draft = value }
  }

  private func commit() {
    guard draft != value else { return }
    onCommit(draft)
  }
}

struct ToggleControl: View {
  let title: String
  let value: String
  let onCommit: (String) -> Void
  var body: some View {
    Toggle(title, isOn: Binding(get: { value == "true" }, set: { onCommit($0 ? "true" : "false") }))
      .labelsHidden()
      .toggleStyle(.switch)
  }
}

struct ChoiceControl: View {
  let title: String
  let choices: [SettingChoice]
  let value: String
  let onCommit: (String) -> Void
  var body: some View {
    let known = choices.contains { $0.value == value }
    Picker(title, selection: Binding(get: { value }, set: { onCommit($0) })) {
      if !known { Text(value.isEmpty ? "Default" : value).tag(value) }
      ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
    }
    .labelsHidden()
    .pickerStyle(.menu)
    .fixedSize()
  }
}

struct NumberControl: View {
  let title: String
  let value: String
  let minimum: Double, maximum: Double, step: Double
  let unit: String?
  let onCommit: (String) -> Void
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 4) {
      TextField("", text: $draft)
        .focused($focused)
        .multilineTextAlignment(.trailing)
        .textFieldStyle(.roundedBorder)
        .frame(width: 70)
        .accessibilityLabel(title)
        .onSubmit(commit)
        .onChange(of: focused) { if !$0 { commit() } }
      Stepper(title, onIncrement: { bump(1) }, onDecrement: { bump(-1) })
        .labelsHidden()
      if let unit { Text(unit).foregroundStyle(.secondary).frame(minWidth: 18, alignment: .leading) }
    }
    .onChange(of: value) { draft = $0 }
    .onAppear { draft = value }
  }

  private func commit() {
    guard draft != value else { return }
    onCommit(draft)
  }

  private func bump(_ direction: Double) {
    let current = Double(draft) ?? Double(value) ?? 0
    let next = min(maximum, max(minimum, current + direction * step))
    draft = SettingsNumber.format(next)
    commit()
  }
}

struct SliderControl: View {
  let title: String
  let value: String
  let minimum: Double, maximum: Double, step: Double
  let onCommit: (String) -> Void
  @State private var draft = 0.0
  var body: some View {
    HStack(spacing: 8) {
      Slider(value: $draft, in: minimum...maximum, step: step) { editing in
        if !editing { onCommit(SettingsNumber.format(draft)) }
      }
      .frame(width: 160)
      .accessibilityLabel(title)
      Text(String(format: "%.0f%%", draft * 100)).monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
    }
    .onChange(of: value) { draft = Double($0) ?? maximum }
    .onAppear { draft = Double(value) ?? maximum }
  }
}

struct ColorControl: View {
  let title: String
  let value: String
  let onCommit: (String) -> Void
  @State private var pending: Task<Void, Never>?

  var body: some View {
    HStack(spacing: 8) {
      CommitTextField(placeholder: "Default", value: value, monospaced: true, alignment: .trailing, label: title + " hex value", onCommit: onCommit)
        .frame(width: 96)
      ColorPicker(title, selection: Binding(get: { Self.color(value) }, set: { picked($0) }), supportsOpacity: false)
        .labelsHidden()
    }
  }

  static func color(_ hex: String) -> Color {
    guard let c = SettingsCodec.components(hex: hex) else { return Color(nsColor: .tertiaryLabelColor) }
    return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1)
  }

  /// The system color panel streams changes while it is dragged; write once it settles.
  private func picked(_ color: Color) {
    guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
    let hex = SettingsCodec.hex(red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    pending?.cancel()
    pending = Task { @MainActor in
      try? await Task.sleep(nanoseconds: 350_000_000)
      guard !Task.isCancelled, !SettingsCodec.equivalent(hex, value) else { return }
      onCommit(hex)
    }
  }
}

enum FontFamilies {
  /// Installed families with a fixed-pitch face, then every other family.
  static let monospaced: [String] = all.filter { family in
    guard let member = NSFontManager.shared.availableMembers(ofFontFamily: family)?.first, let name = member.first as? String else { return false }
    return NSFont(name: name, size: 12)?.isFixedPitch == true
  }
  static let all: [String] = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  static var others: [String] { let mono = Set(monospaced); return all.filter { !mono.contains($0) } }
}

struct FontFamilyControl: View {
  let title: String
  let value: String
  let onCommit: (String) -> Void
  var body: some View {
    Menu {
      Button("Default") { onCommit("") }
      Section("Monospaced") {
        ForEach(FontFamilies.monospaced, id: \.self) { family in Button(family) { onCommit(family) } }
      }
      Section("All Fonts") {
        ForEach(FontFamilies.others, id: \.self) { family in Button(family) { onCommit(family) } }
      }
    } label: {
      Text(value.isEmpty ? "Default" : value).font(value.isEmpty ? .body : Font.custom(value, size: 13))
    }
    .menuStyle(.borderlessButton)
    .fixedSize()
    .accessibilityLabel(title)
    .accessibilityValue(value.isEmpty ? "Default" : value)
  }
}

struct PathControl: View {
  let title: String
  let value: String
  let directory: Bool
  let onCommit: (String) -> Void
  var body: some View {
    HStack(spacing: 6) {
      CommitTextField(placeholder: "Default", value: value, monospaced: true, label: title, onCommit: onCommit)
        .frame(width: 220)
      Button("Choose…") { choose() }
        .accessibilityLabel("Choose \(title)")
    }
  }

  private func choose() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = directory
    panel.canChooseFiles = !directory
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let url = panel.url { onCommit(url.path) }
  }
}

struct ThemeControl: View {
  let value: String
  let choose: () -> Void
  var body: some View {
    HStack(spacing: 8) {
      Text(value.isEmpty ? "Default" : value).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220, alignment: .trailing)
      Button("Choose…", action: choose).accessibilityLabel("Choose terminal theme")
    }
  }
}
