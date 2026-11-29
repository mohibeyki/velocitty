// SPDX-License-Identifier: GPL-3.0
import Foundation
import SwiftUI
import VelocittyConfiguration

/// What the form shows for one setting.
struct SettingState: Equatable {
  /// The effective value as displayed (unquoted); empty when unset.
  var value: String
  var defaultValue: String
  /// Entries of a repeatable setting, in the file that holds them.
  var entries: [String] = []
  var control: SettingControl
  /// The file the effective value comes from; edits go there.
  var file: URL
  /// Whether `file` is not the main configuration.
  var fromOtherFile: Bool
  var isModified: Bool
  var diagnostics: [String]
}

/// The settings window's model. Form edits are written to the TOML file at once, so the file stays the
/// source of truth; the state shown is always re-derived from the configuration in effect.
@MainActor
final class SettingsStore: ObservableObject {
  enum Mode: Hashable { case form, toml }

  let backend: SettingsBackend
  @Published var pane: SettingsPane = .general
  @Published var query = ""
  @Published var mode: Mode = .form
  /// Bumped whenever the configuration was re-read, so drafts in text fields resynchronize.
  @Published private(set) var revision = 0
  @Published private(set) var states: [String: SettingState] = [:]
  @Published private(set) var errors: [String: String] = [:]
  @Published private(set) var warnings: [String] = []
  @Published var searchFocusTick = 0

  // The TOML view.
  @Published var tomlText = "" { didSet { if tomlText != oldValue { validateTOML() } } }
  @Published private(set) var tomlFile: URL
  @Published private(set) var tomlFiles: [URL] = []
  @Published private(set) var tomlProblem: String?
  @Published private(set) var tomlStatus: String?
  @Published var confirmingDiscard = false
  private var tomlDocument: ConfigurationDocument?
  private var tomlBaseline = ""
  private var discardAction: (() -> Void)?

  init(backend: SettingsBackend) {
    self.backend = backend
    tomlFile = backend.configuration.source
    refresh()
  }

  var configuration: AppConfiguration { backend.configuration }
  var mainFile: URL { configuration.source }

  // MARK: Reading

  /// Re-derives every setting's state from the configuration in effect.
  func refresh() {
    let config = configuration
    var documents: [URL: ConfigurationDocument] = [:]
    var next: [String: SettingState] = [:]
    let all = Array(Set(config.diagnostics + backend.diagnostics)).sorted()
    warnings = all
    for setting in SettingsSchema.all {
      let file = Self.sourceFile(of: setting, in: config) ?? config.source
      let defaultValue = Self.defaultValue(of: setting, backend: backend)
      let control = setting.resolvedControl(defaultValue: defaultValue)
      var state = SettingState(value: "", defaultValue: defaultValue, control: control, file: file,
        fromOtherFile: !Self.same(file, config.source), isModified: false,
        diagnostics: Self.diagnostics(for: setting, in: all))
      if control.isRepeatable {
        if documents[file] == nil { documents[file] = try? ConfigurationDocument(url: file) }
        state.entries = Self.entries(of: setting, in: config, document: documents[file], file: file)
        state.isModified = !state.entries.isEmpty
      } else {
        state.value = Self.effectiveValue(of: setting, in: config) ?? defaultValue
        state.isModified = !SettingsCodec.equivalent(state.value, defaultValue)
      }
      next[setting.id] = state
    }
    states = next
    revision += 1
    if mode == .toml, !tomlDirty { reloadTOMLFromDisk() }
    tomlFiles = Self.files(of: config, including: tomlFile)
  }

  func state(_ setting: SettingDescriptor) -> SettingState {
    states[setting.id] ?? SettingState(value: "", defaultValue: "", control: setting.control, file: mainFile, fromOtherFile: false, isModified: false, diagnostics: [])
  }

  /// Settings matching the search, in catalog order.
  var searchResults: [SettingDescriptor] { SettingsSchema.all.filter { $0.matches(query) } }
  var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

  var modifiedCount: Int { states.values.filter(\.isModified).count }

  private static func same(_ a: URL, _ b: URL) -> Bool {
    a.standardizedFileURL.resolvingSymlinksInPath() == b.standardizedFileURL.resolvingSymlinksInPath()
  }

  private static func sourceFile(of setting: SettingDescriptor, in config: AppConfiguration) -> URL? {
    setting.table == "interface" ? config.interfaceSources[setting.key]
      : config.options.last { $0.key == setting.engineKey }?.source
  }

  private static func defaultValue(of setting: SettingDescriptor, backend: SettingsBackend) -> String {
    if setting.table == "interface" { return NamespaceAppearance.defaults[setting.key] ?? "" }
    if setting.key == "theme" { return TerminalTheme.defaultSelection }
    return backend.defaultValue(table: setting.table, key: setting.key) ?? ""
  }

  private static func effectiveValue(of setting: SettingDescriptor, in config: AppConfiguration) -> String? {
    if setting.table == "interface" { return config.interface[setting.key] }
    return config.options.last { $0.key == setting.engineKey }?.value
  }

  private static func entries(of setting: SettingDescriptor, in config: AppConfiguration, document: ConfigurationDocument?, file: URL) -> [String] {
    if let literal = document?.value(table: setting.table, key: setting.key) { return SettingsCodec.entries(literal: literal).filter { !$0.isEmpty } }
    return config.options.filter { $0.key == setting.engineKey && !$0.value.isEmpty }.map(\.value)
  }

  private static func diagnostics(for setting: SettingDescriptor, in messages: [String]) -> [String] {
    let names = ["\(setting.table).\(setting.key)", "\(setting.table).\(setting.engineKey)"]
    return messages.filter { message in names.contains { name in
      guard let range = message.range(of: name) else { return false }
      // Avoid matching "terminal.font_size_extra" when looking for "terminal.font_size".
      let rest = message[range.upperBound...].first
      return rest.map { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") } ?? true
    } }
  }

  private static func files(of config: AppConfiguration, including extra: URL) -> [URL] {
    var files = [config.source] + config.sourceFiles.filter { !same($0, config.source) }
    if !files.contains(where: { same($0, extra) }) { files.append(extra) }
    return files
  }

  // MARK: Writing

  /// Writes a control's value to the file the setting comes from and applies it.
  func set(_ setting: SettingDescriptor, to value: String) {
    let state = state(setting)
    commit(setting, file: state.file) { document in
      try SettingsCodec.write(value, for: setting, control: state.control, into: document)
    }
  }

  func set(_ setting: SettingDescriptor, entries: [String]) {
    commit(setting, file: state(setting).file) { document in
      try SettingsCodec.write(entries: entries, for: setting, into: document)
    }
  }

  /// Removes the setting's override so the default (or an earlier file's value) applies again.
  func reset(_ setting: SettingDescriptor) {
    let file = state(setting).file
    do {
      let document = try ConfigurationDocument(url: file)
      try document.removeValue(table: setting.table, key: setting.key)
      if document.hasChanges { try document.save() }
      errors[setting.id] = nil
      backend.reload()
      refresh()
      let after = state(setting)
      if after.isModified, after.fromOtherFile || !SettingsCodec.equivalent(after.value, after.defaultValue) {
        errors[setting.id] = "Still set by " + after.file.lastPathComponent + "."
      }
    } catch { fail(setting, error) }
  }

  private func commit(_ setting: SettingDescriptor, file: URL, edit: (ConfigurationDocument) throws -> Void) {
    do {
      let document = try ConfigurationDocument(url: file)
      try edit(document)
      let literal = document.value(table: setting.table, key: setting.key) ?? ""
      let problems = backend.validate(table: setting.table, key: setting.key, literal: literal)
      guard problems.isEmpty else { throw ConfigurationError(problems.joined(separator: "\n")) }
      if document.hasChanges { try document.save() }
      errors[setting.id] = nil
      backend.reload()
      refresh()
    } catch { fail(setting, error) }
  }

  private func fail(_ setting: SettingDescriptor, _ error: Error) {
    errors[setting.id] = error.localizedDescription
    revision += 1
  }

  // MARK: TOML view

  var tomlDirty: Bool { tomlText != tomlBaseline }

  func showTOML(file: URL? = nil) {
    mode = .toml
    loadTOML(file ?? tomlFile)
  }

  func loadTOML(_ url: URL) {
    do {
      let document = try ConfigurationDocument(url: url)
      tomlDocument = document
      tomlFile = url
      tomlBaseline = document.text
      tomlText = document.text
      tomlStatus = nil
    } catch { tomlProblem = error.localizedDescription }
    tomlFiles = Self.files(of: configuration, including: url)
  }

  private func reloadTOMLFromDisk() { loadTOML(tomlFile) }

  func revertTOML() { loadTOML(tomlFile) }

  func saveTOML() {
    guard let document = tomlDocument else { return }
    do {
      document.text = tomlText
      try document.save()
      tomlBaseline = tomlText
      backend.reload()
      refresh()
      loadTOML(tomlFile)
      tomlStatus = warnings.isEmpty ? "Saved and applied." : "Saved with \(warnings.count) warning\(warnings.count == 1 ? "" : "s")."
    } catch {
      tomlProblem = error.localizedDescription
      tomlStatus = nil
    }
  }

  private func validateTOML() {
    do {
      let parsed = try AppConfiguration.parse(Data(tomlText.utf8), source: tomlFile)
      tomlProblem = nil
      if tomlDirty { tomlStatus = parsed.diagnostics.isEmpty ? nil : parsed.diagnostics.first }
    } catch { tomlProblem = error.localizedDescription }
  }

  /// Runs `proceed` now, or after the user agrees to drop the unsaved TOML changes.
  func confirmDiscard(_ proceed: @escaping () -> Void) {
    guard mode == .toml, tomlDirty else { proceed(); return }
    discardAction = proceed
    confirmingDiscard = true
  }

  func discardConfirmed() {
    let action = discardAction
    discardAction = nil
    revertTOML()
    action?()
  }

  func discardCancelled() { discardAction = nil }

  func switchMode(_ newMode: Mode) {
    guard newMode != mode else { return }
    confirmDiscard { [self] in
      if newMode == .toml { showTOML() } else { mode = .form }
    }
  }

  func selectTOMLFile(_ url: URL) {
    guard url != tomlFile else { return }
    confirmDiscard { [self] in loadTOML(url) }
  }

  func selectPane(_ pane: SettingsPane) {
    query = ""
    self.pane = pane
  }
}
