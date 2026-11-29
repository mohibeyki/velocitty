// SPDX-License-Identifier: GPL-3.0
import SwiftUI
import VelocittyConfiguration

/// An editable list for a repeatable setting such as keybindings, with add and remove.
struct EntriesEditor: View {
  struct Row: Identifiable, Equatable {
    let id = UUID()
    var left: String
    var right: String
  }

  let title: String
  let layout: EntryLayout
  let entries: [String]
  let onCommit: ([String]) -> Void
  @State private var rows: [Row] = []

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if layout.isPair, !rows.isEmpty {
        HStack(spacing: 8) {
          Text(layout.leftTitle ?? "").frame(maxWidth: .infinity, alignment: .leading)
          Text(layout.rightTitle ?? "").frame(maxWidth: .infinity, alignment: .leading)
          Spacer().frame(width: 22)
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
      }
      ForEach(rows) { row in
        HStack(spacing: 8) {
          field(row, left: true)
          if layout.isPair { field(row, left: false) }
          Button { remove(row) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
            .buttonStyle(.borderless)
            .help("Remove this entry")
            .accessibilityLabel("Remove \(display(row))")
            .frame(width: 22)
        }
      }
      Button { rows.append(Row(left: "", right: "")) } label: { Label("Add", systemImage: "plus") }
        .buttonStyle(.borderless)
        .accessibilityLabel("Add \(title) entry")
        .padding(.top, rows.isEmpty ? 0 : 2)
    }
    .onAppear(perform: sync)
    .onChange(of: entries) { _ in sync() }
  }

  private func field(_ row: Row, left: Bool) -> some View {
    let value = left ? row.left : row.right
    let name = layout.isPair ? (left ? layout.leftTitle : layout.rightTitle) ?? title : title
    return CommitTextField(placeholder: left ? placeholder : "", value: value, monospaced: true, label: name) { text in
      guard let index = rows.firstIndex(where: { $0.id == row.id }) else { return }
      if left { rows[index].left = text } else { rows[index].right = text }
      commit()
    }
  }

  private var placeholder: String {
    guard layout.isPair, let separator = layout.placeholder.firstIndex(of: "=") else { return layout.placeholder }
    return String(layout.placeholder[..<separator])
  }

  private func joined(_ row: Row) -> String {
    if layout.isPair {
      return row.left.isEmpty && row.right.isEmpty ? "" : SettingsCodec.join(left: row.left, right: row.right)
    }
    return row.left
  }

  private func display(_ row: Row) -> String { joined(row).isEmpty ? "empty entry" : joined(row) }

  private func commit() {
    let values = rows.map(joined).filter { !$0.isEmpty }
    guard values != entries else { return }
    onCommit(values)
  }

  private func remove(_ row: Row) {
    rows.removeAll { $0.id == row.id }
    commit()
  }

  /// Shows the entries from the file unless the drafts already say the same thing.
  private func sync() {
    guard rows.map(joined).filter({ !$0.isEmpty }) != entries else { return }
    rows = entries.map { entry in
      if layout.isPair { let (l, r) = SettingsCodec.split(entry: entry); return Row(left: l, right: r) }
      return Row(left: entry, right: "")
    }
  }
}
