// SPDX-License-Identifier: GPL-3.0
import AppKit
import VelocittyConfiguration

// The header holds the sidebar toggle and workspace search. `header = "top"` uses an
// NSToolbar; `"sidebar"` puts the same controls beside the window buttons. With
// `header_auto_hide` the content already extends under the titlebar, so revealing the header
// overlays the terminal instead of resizing its grid.

extension TerminalWindowController {
  var headerLayout: HeaderLayout { HeaderLayout(interface: session?.settings.interface ?? [:]) }

  /// The header settings, or nil for windows without one: standalone terminals and undecorated windows.
  var activeHeader: HeaderLayout? {
    guard let window, window.styleMask.contains(.titled), session?.herdrTerminal != nil else { return nil }
    return headerLayout
  }

  /// True while an auto-hiding header is out of sight.
  var headerHidden: Bool {
    guard let header = activeHeader else { return false }
    return header.hidesAtRest(sidebarCompact: workspaceView.isSidebarCompact) && headerRevealer?.isRevealed != true
  }

  /// Applies the toolbar, titlebar and window-button state the header settings call for. Every property
  /// is derived from the current settings, so any transition between modes ends in the state a fresh window has.
  func applyHeader() {
    guard let window else { return }
    let header = activeHeader
    let hidden = headerHidden
    if header?.hidesAtRest(sidebarCompact: workspaceView.isSidebarCompact) != true { headerRevealer?.reset() }
    if header?.extendsIntoTitlebar == true { window.styleMask.insert(.fullSizeContentView) }
    else { window.styleMask.remove(.fullSizeContentView) }
    let overContent = header?.extendsIntoTitlebar == true && (header?.placement == .sidebar || hidden)
    window.titlebarAppearsTransparent = overContent
    window.titleVisibility = native.titlebarStyle == "hidden" || overContent ? .hidden : .visible
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      window.standardWindowButton(button)?.isHidden = native.windowButtons == "hidden" || (hidden && header?.placement == .sidebar)
    }
    if header?.usesToolbar == true {
      if window.toolbar == nil {
        let toolbar = NSToolbar(identifier: "workspace")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.centeredItemIdentifier = .init("workspaceSearch")
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
      }
      window.toolbar?.isVisible = !hidden
    } else { window.toolbar = nil }
    workspaceView.needsLayout = true
  }

  /// Reveals an auto-hiding header; the pointer reached the top edge.
  func headerPointerReachedTop() {
    guard headerHidden else { return }
    if headerRevealer == nil { headerRevealer = HeaderRevealer(controller: self) }
    headerRevealer?.reveal()
  }

  /// The pointer is still over the revealed header's area.
  var pointerIsInHeaderZone: Bool {
    guard let window, window.isVisible else { return false }
    let point = window.mouseLocationOutsideOfEventStream
    let zone: CGFloat = activeHeader?.usesToolbar == true ? 64 : 40
    return point.x >= 0 && point.x <= window.frame.width && point.y <= window.frame.height && point.y >= window.frame.height - zone
  }

  /// Typing into the search field keeps the header open.
  var headerSearchHasFocus: Bool { (window?.firstResponder as? NSTextView)?.delegate is NSSearchField }
}

/// Shows an auto-hiding header while the pointer is near it and hides it shortly after it leaves.
final class HeaderRevealer {
  private weak var controller: TerminalWindowController?
  private(set) var isRevealed = false
  private var timer: Timer?
  private var pointerLeftAt: TimeInterval?
  private static let hideDelay: TimeInterval = 0.6

  init(controller: TerminalWindowController) { self.controller = controller }
  deinit { timer?.invalidate() }

  func reveal() {
    guard !isRevealed else { return }
    isRevealed = true
    pointerLeftAt = nil
    controller?.applyHeader()
    let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.poll() }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  /// Forgets the revealed state without touching the window.
  func reset() {
    timer?.invalidate()
    timer = nil
    isRevealed = false
  }

  private func poll() {
    guard let controller else { reset(); return }
    if controller.pointerIsInHeaderZone || controller.headerSearchHasFocus || controller.palette?.isVisible == true {
      pointerLeftAt = nil
      return
    }
    let now = ProcessInfo.processInfo.systemUptime
    let left = pointerLeftAt ?? now
    pointerLeftAt = left
    guard now - left >= Self.hideDelay else { return }
    reset()
    controller.applyHeader()
  }
}

/// Sidebar toggle and search buttons shown beside the window buttons in the "sidebar" header.
final class HeaderControls: NSView {
  private let toggle = NSButton()
  private let search = NSButton()

  init(toggle target: AnyObject, toggleAction: Selector, searchAction: Selector) {
    super.init(frame: .zero)
    for (button, symbol, label, action) in [
      (toggle, "sidebar.left", "Toggle Sidebar", toggleAction), (search, "magnifyingglass", "Search Workspace", searchAction),
    ] {
      button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
      button.toolTip = label
      button.setAccessibilityLabel(label)
      button.target = target
      button.action = action
      button.isBordered = false
      button.refusesFirstResponder = true
      addSubview(button)
    }
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  func setToggleLabel(_ label: String) {
    toggle.toolTip = label
    toggle.setAccessibilityLabel(label)
  }

  override func layout() {
    super.layout()
    toggle.frame = NSRect(x: 0, y: 0, width: 26, height: bounds.height)
    search.frame = NSRect(x: max(30, bounds.width - 26), y: 0, width: 26, height: bounds.height)
  }
}

/// The title row at the window's top edge: the active tab's icon and title on the terminal's background.
/// It spans the terminal column with the sidebar open and the whole window with it compact. Dragging it moves
/// the window and a double-click follows the system title-bar setting.
final class HeaderRow: NSView {
  private let icon = NSImageView()
  private let label = NSTextField(labelWithString: "")
  /// Where the icon starts, in this view's coordinates.
  var titleLeading: CGFloat = 12 { didSet { needsLayout = true } }
  /// The vertical centre of the icon and title, matching the window buttons.
  var titleCenterY: CGFloat = 14 { didSet { needsLayout = true } }
  var fill: NSColor = .clear { didSet { layer?.backgroundColor = fill.cgColor } }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.contentTintColor = .labelColor
    label.font = .systemFont(ofSize: 12, weight: .medium)
    label.textColor = .labelColor
    label.lineBreakMode = .byTruncatingTail
    addSubview(icon)
    addSubview(label)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  var titleFrame: NSRect { label.frame }
  var titleText: String { label.stringValue }

  func show(title: String, icon image: NSImage?) {
    label.stringValue = title
    label.setAccessibilityLabel(title)
    icon.image = image
    icon.isHidden = image == nil
    needsLayout = true
  }

  override func layout() {
    super.layout()
    let iconSize: CGFloat = 14
    var x = titleLeading
    if !icon.isHidden {
      icon.frame = NSRect(x: x, y: (titleCenterY - iconSize / 2).rounded(), width: iconSize, height: iconSize)
      x += iconSize + 6
    }
    let height = label.intrinsicContentSize.height
    label.frame = NSRect(x: x, y: (titleCenterY - height / 2).rounded(), width: max(0, bounds.width - x - 12), height: height)
  }

  override var mouseDownCanMoveWindow: Bool { false }
  override func mouseDown(with event: NSEvent) {
    guard event.clickCount == 2 else { window?.performDrag(with: event); return }
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize" {
    case "Minimize": window?.performMiniaturize(nil)
    case "None": break
    default: window?.performZoom(nil)
    }
  }
}

/// A strip along the top edge that reports the pointer arriving, without taking clicks.
final class HeaderHotZone: NSView {
  var onEnter: (() -> Void)?

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
  }

  override func mouseEntered(with event: NSEvent) { onEnter?() }
}
