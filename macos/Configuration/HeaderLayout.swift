// SPDX-License-Identifier: GPL-3.0
import Foundation

/// Where the window header (sidebar toggle and workspace search) lives and when it is visible.
public struct HeaderLayout: Equatable, Sendable {
  public enum Placement: String, Sendable {
    /// A toolbar row above the window content.
    case top
    /// Controls beside the window buttons; the sidebar and terminal extend to the window's top edge.
    case sidebar
  }

  /// Height of the band that holds the window buttons.
  public static let stripHeight: Double = 28

  public var placement: Placement
  public var autoHide: Bool

  /// Reads `header` and `header_auto_hide`; missing or invalid values use the defaults.
  public init(interface: [String: String]) {
    placement = Placement(rawValue: interface["header"] ?? "") ?? .sidebar
    autoHide = interface["header_auto_hide"] == "true"
  }

  public var usesToolbar: Bool { placement == .top }

  /// Whether content is laid out under the titlebar, so the header can appear without moving it.
  public var extendsIntoTitlebar: Bool { placement == .sidebar || autoHide }

  /// The header is shown only while the pointer is at the top edge.
  public func hidesAtRest(sidebarCompact: Bool) -> Bool {
    autoHide && (placement == .top || sidebarCompact)
  }

  /// Height of the tab bar that heads the terminal column, and with the sidebar compact shares the window buttons' row.
  public func contentInset(sidebarCompact: Bool) -> Double {
    placement == .sidebar && !hidesAtRest(sidebarCompact: sidebarCompact) ? Self.stripHeight : 0
  }

  /// Whether the header row is one row across the window (window buttons, toggle, search and tabs)
  /// rather than the tab bar heading only the terminal column.
  public func rowSpansWindow(sidebarCompact: Bool) -> Bool { placement == .sidebar && sidebarCompact }

  /// Space reserved above the sidebar list for the window buttons and header controls.
  public func sidebarInset(sidebarCompact: Bool) -> Double {
    placement == .sidebar && !hidesAtRest(sidebarCompact: sidebarCompact) ? Self.stripHeight : 0
  }
}
