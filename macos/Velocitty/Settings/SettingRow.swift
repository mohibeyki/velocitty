// SPDX-License-Identifier: GPL-3.0
import SwiftUI
import VelocittyConfiguration

/// One setting in a grouped form: title and help on the left, its native control on the right,
/// and inline status (modified, other source file, problems) beneath.
struct SettingRow: View {
  let setting: SettingDescriptor
  @ObservedObject var store: SettingsStore

  var body: some View {
    let state = store.state(setting)
    let message = store.errors[setting.id]
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .center, spacing: 12) {
        labels(state, message: message)
        Spacer(minLength: 16)
        if !state.control.isRepeatable { control(state) }
        resetButton(state)
      }
      if case .entries(let layout) = state.control {
        EntriesEditor(title: setting.title, layout: layout, entries: state.entries) { store.set(setting, entries: $0) }
      }
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .contain)
  }

  private func labels(_ state: SettingState, message: String?) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 6) {
        Text(setting.title)
        if state.isModified {
          Circle().fill(Color.accentColor).frame(width: 6, height: 6)
            .help("Differs from the default")
            .accessibilityLabel("Modified")
        }
      }
      if !setting.summary.isEmpty {
        Text(setting.summary).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        Text(setting.key).font(.system(.caption, design: .monospaced)).foregroundStyle(.tertiary)
      }
      if state.fromOtherFile && state.isModified {
        Label("Set in " + state.file.lastPathComponent, systemImage: "doc.text")
          .font(.caption).foregroundStyle(.tertiary)
          .help(state.file.path)
      }
      if let message {
        Label(message, systemImage: "exclamationmark.octagon.fill").font(.caption).foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }
      ForEach(state.diagnostics, id: \.self) { warning in
        Label(Self.trimmed(warning, state.file), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  @ViewBuilder
  private func control(_ state: SettingState) -> some View {
    let title = setting.title
    let commit: (String) -> Void = { store.set(setting, to: $0) }
    switch state.control {
    case .toggle: ToggleControl(title: title, value: state.value, onCommit: commit)
    case .choice(let choices): ChoiceControl(title: title, choices: choices, value: state.value, onCommit: commit)
    case .number(let low, let high, let step, let unit):
      NumberControl(title: title, value: state.value, minimum: low, maximum: high, step: step, unit: unit, onCommit: commit)
    case .slider(let low, let high, let step):
      SliderControl(title: title, value: state.value, minimum: low, maximum: high, step: step, onCommit: commit)
    case .color: ColorControl(title: title, value: state.value, onCommit: commit)
    case .text(let placeholder):
      CommitTextField(placeholder: placeholder.isEmpty ? "Default" : placeholder, value: state.value, monospaced: !setting.curated, alignment: .trailing, label: title, onCommit: commit)
        .frame(width: 220)
    case .path(let directory): PathControl(title: title, value: state.value, directory: directory, onCommit: commit)
    case .fontFamily: FontFamilyControl(title: title, value: state.value, onCommit: commit)
    case .theme: ThemeControl(value: state.value) { store.backend.chooseTheme() }
    case .entries: EmptyView()
    }
  }

  private func resetButton(_ state: SettingState) -> some View {
    Button { store.reset(setting) } label: { Image(systemName: "arrow.uturn.backward") }
      .buttonStyle(.borderless)
      .help(state.defaultValue.isEmpty ? "Reset to default" : "Reset to default (\(state.defaultValue))")
      .accessibilityLabel("Reset \(setting.title) to default")
      .opacity(state.isModified ? 1 : 0)
      .disabled(!state.isModified)
      .accessibilityHidden(!state.isModified)
  }

  /// Warnings start with the file path; the row already says which file.
  private static func trimmed(_ warning: String, _ file: URL) -> String {
    warning.hasPrefix(file.path + ": ") ? String(warning.dropFirst(file.path.count + 2)) : warning
  }
}
