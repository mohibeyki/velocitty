// SPDX-License-Identifier: GPL-3.0
import AppKit
import QuartzCore
import VelocittyConfiguration

// Window navigation is independent of the terminal views inside each tab.
final class TerminalWorkspaceView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSplitViewDelegate {
  weak var controller: TerminalWindowController?
  var muxEnabled: Bool { controller?.session?.herdrTerminal != nil }
  var chromeIsDark: Bool {
    switch controller?.session?.settings.interface["theme"] ?? "dark" {
    case "light": return false
    case "auto": return NSApp.effectiveAppearance.isDark
    default: return true
    }
  }
  var appearanceValues: [String: String] {
    var defaults = NamespaceAppearance.defaults
    if !chromeIsDark {
      defaults.merge(["chrome_background_color": "#F0F0F0", "chrome_foreground_color": "#242424",
        "chrome_selected_color": "#FFFFFF", "chrome_border_color": "#BBBBBB"]) { _, new in new }
    }
    return defaults.merging(controller?.session?.settings.interface ?? [:]) { _, custom in custom }
  }
  func chromeColor(_ key: String) -> NSColor {
    NSColor(hex: appearanceValues[key]) ?? NSColor(hex: NamespaceAppearance.defaults[key]) ?? NSColor(rgb: 0)
  }
  func metric(_ key: String) -> CGFloat { CGFloat(Double(appearanceValues[key] ?? "") ?? Double(NamespaceAppearance.defaults[key] ?? "") ?? 0) }
  private var paneDividers: [PaneDivider] = []
  private var displayedNamespaces: [TerminalNamespace] = []
  private let splitView = WorkspaceSplitView()
  private let sidebar = NSVisualEffectView()
  private let content = NSView()
  private let undoBanner = CloseUndoBanner()
  private let toggleSidebar = NSButton()
  private var sidebarCompact = false
  lazy var headerControls = HeaderControls(toggle: self, toggleAction: #selector(toggleNamespaceSidebar), searchAction: #selector(searchFromHeader))
  private let headerHotZone = HeaderHotZone()
  var isSidebarCompact: Bool { sidebarCompact }
  /// Header settings for this window, or nil when it has no header.
  private var header: HeaderLayout? { controller?.activeHeader }
  private var headerSidebarInset: CGFloat { CGFloat(header?.sidebarInset(sidebarCompact: sidebarCompact) ?? 0) }
  /// Height of the content's own chrome above the terminal: the tab bar, which doubles as the header row.
  var chromeHeight: CGFloat { tabHeight }
  private var sidebarAnimation: Timer?
  private var animatedSidebarWidth: CGFloat?
  private var configuredWidth: CGFloat = 0
  private var lastSidebarWidth: CGFloat = -1
  private var expandedSidebarWidth: CGFloat?
  private var refreshingNamespaces = false
  var sidebarInset: CGFloat { muxEnabled ? sidebar.frame.width + splitView.dividerThickness : 0 }
  struct Agent: Equatable {
    let name: String
    let status: String
  }
  var agents: [String: Agent] = [:]
  private var paneTitles: [String: String] = [:]
  private var paneDirectories: [String: String] = [:]
  private var branches: [String: String] = [:]
  private var remoteBranches: [String: String] = [:]
  private var remoteBranchChecks: [String: TimeInterval] = [:]
  private var pollingBranches = false
  private var repollDirectories: [String: String]?
  private var branchPaths: Set<String> = []
  private var branchesCheckedAt = -Double.infinity
  private var gitWatchers: [String: DispatchSourceFileSystemObject] = [:]
  private var gitRefresh: Timer?
  private var accessibilityObserver: NSObjectProtocol?

  var showsTabBar: Bool {
    guard muxEnabled else { return false }
    // The sidebar header is the tab bar's row: it is always there while the header is.
    if header?.placement == .sidebar { return controller?.headerHidden != true }
    switch controller?.native.tabBarVisibility ?? "auto" {
    case "never": return false
    case "always": return true
    default: return (controller?.tabs.count ?? 0) > 1
    }
  }
  /// The header row, whether or not the tab bar fills it: window buttons, toggle and search live in it.
  private var showsHeaderRow: Bool { header?.placement == .sidebar && controller?.headerHidden != true }
  /// The tab bar's height; in the sidebar header it is the header strip, level with the window buttons.
  var tabHeight: CGFloat {
    if let header, header.placement == .sidebar { return CGFloat(header.contentInset(sidebarCompact: sidebarCompact)) }
    return showsTabBar ? 34 : 0
  }
  private var tabScrollHeight: CGFloat { header?.placement == .sidebar ? tabHeight : 30 }
  /// Where the sidebar header's tabs start in this view, right of the window buttons and controls.
  private var headerTabsLeading: CGFloat = 0
  let namespaceScroll = NSScrollView()
  let namespaceList = NSOutlineView()
  let tabMaterial = HeaderDragMaterial()
  let tabScroll = HeaderDragScrollView()
  let tabButtons = NSStackView()
  private weak var scrolledTab: TerminalTab?
  let addTab = NSButton(title: "+", target: nil, action: nil)
  let panes = NSView()

  init(controller: TerminalWindowController) {
    self.controller = controller
    super.init(frame: NSRect(x: 0, y: 0, width: 960, height: 640))
    accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
      guard let self, let controller = self.controller else { return }
      self.refreshNamespaces(controller)
    }
    autoresizingMask = [.width, .height]
    wantsLayer = true
    splitView.isVertical = true
    splitView.dividerStyle = .thin
    splitView.delegate = self
    splitView.frame = bounds
    splitView.autoresizingMask = [.width, .height]
    sidebar.material = .titlebar
    sidebar.blendingMode = .behindWindow
    sidebar.state = .followsWindowActiveState
    sidebar.frame = NSRect(x: 0, y: 0, width: 220, height: bounds.height)
    content.frame = NSRect(x: 221, y: 0, width: bounds.width - 221, height: bounds.height)
    splitView.addArrangedSubview(sidebar)
    splitView.addArrangedSubview(content)
    addSubview(splitView)
    content.addSubview(panes)
    tabScroll.documentView = tabButtons
    tabScroll.drawsBackground = false
    // Under a full-size titlebar the scroll view would otherwise inset its tabs below the window buttons.
    tabScroll.automaticallyAdjustsContentInsets = false
    tabScroll.hasHorizontalScroller = true
    tabScroll.autohidesScrollers = true
    tabButtons.orientation = .horizontal
    tabButtons.spacing = 0
    tabMaterial.material = .titlebar
    tabMaterial.blendingMode = .behindWindow
    tabMaterial.state = .followsWindowActiveState
    addTab.target = self
    addTab.action = #selector(createTab)
    addTab.toolTip = "New Tab"
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("namespace"))
    column.minWidth = 20
    namespaceList.addTableColumn(column)
    namespaceList.outlineTableColumn = column
    namespaceList.headerView = nil
    namespaceList.style = .sourceList
    namespaceList.backgroundColor = .clear
    namespaceList.intercellSpacing = NSSize(width: 0, height: 6)
    namespaceList.indentationPerLevel = 0
    namespaceList.allowsEmptySelection = false
    namespaceList.registerForDraggedTypes([.init("app.velocitty.space"), .init("app.velocitty.tab")])
    namespaceList.setDraggingSourceOperationMask(.move, forLocal: true)
    namespaceList.dataSource = self
    namespaceList.delegate = self
    namespaceList.setAccessibilityLabel("Namespaces")
    namespaceScroll.documentView = namespaceList
    namespaceScroll.hasVerticalScroller = true
    namespaceScroll.autohidesScrollers = true
    namespaceScroll.drawsBackground = false
    sidebar.addSubview(namespaceScroll)
    toggleSidebar.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Sidebar")
    toggleSidebar.target = self
    toggleSidebar.action = #selector(toggleNamespaceSidebar)
    toggleSidebar.refusesFirstResponder = true
    addTab.refusesFirstResponder = true
    toggleSidebar.toolTip = "Compact Sidebar"
    content.addSubview(toggleSidebar)
    for button in [addTab, toggleSidebar] {
      button.isBordered = false
      button.font = .systemFont(ofSize: 14)
    }
    content.addSubview(undoBanner)
    namespaceScroll.automaticallyAdjustsContentInsets = false
    addSubview(tabMaterial)
    addSubview(tabScroll)
    addSubview(addTab)
    addSubview(headerControls)
    addSubview(headerHotZone)
    headerHotZone.onEnter = { [weak self] in self?.controller?.headerPointerReachedTop() }
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  deinit {
    sidebarAnimation?.invalidate(); gitRefresh?.invalidate(); gitWatchers.values.forEach { $0.cancel() }
    if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { controller?.owner?.pollAgentSnapshots() }
  }

  // Snapshot polling is coordinated once per endpoint by AppDelegate.

  func updateAgents(_ snapshot: HerdrClient.Snapshot) {
    controller?.owner?.observeAgentStates(snapshot)
    let belongs = { (id: String) in HerdrClient.owns(id, endpoint: snapshot.endpointID) }
    var updated = agents.filter { !belongs($0.key) }
    for pane in snapshot.panes {
      guard let name = [pane.display_agent, pane.agent].compactMap({ $0 })
        .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { continue }
      updated[pane.pane_id] = Agent(name: name, status: pane.agent_status ?? "unknown")
    }
    var titles = paneTitles.filter { !belongs($0.key) }
    var directories = paneDirectories.filter { !belongs($0.key) }
    for pane in snapshot.panes {
      titles[pane.pane_id] = pane.terminal_title_stripped ?? pane.terminal_title
      directories[pane.pane_id] = pane.foreground_cwd ?? pane.cwd
    }
    pollBranches(directories: directories)
    for namespace in controller?.namespaces ?? [] {
      guard let terminal = namespace.selected.selected.herdrTerminal, terminal.client.machine != nil, terminal.client.isEnabled else { continue }
      let path = directories[terminal.pane.pane_id] ?? directory(for: namespace)
      let key = terminal.client.endpointID + "::" + path
      let now = ProcessInfo.processInfo.systemUptime
      guard now - (remoteBranchChecks[key] ?? -Double.infinity) >= 60 else { continue }
      remoteBranchChecks[key] = now
      terminal.client.performMetadata({ try $0.gitBranch(directory: path) }) { [weak self] result in
        guard let self else { return }
        if case .success(let branch) = result { self.remoteBranches[key] = branch }
        else { self.remoteBranches[key] = nil }
        if let controller = self.controller { self.refreshNamespaces(controller) }
      }
    }
    guard updated != agents || titles != paneTitles || directories != paneDirectories else { return }
    let previousTitles = controller?.tabs.map { title(for: $0) }
    paneTitles = titles
    paneDirectories = directories
    agents = updated
    if previousTitles != controller?.tabs.map({ title(for: $0) }) { refreshTabs() }
    else if let controller { refreshNamespaces(controller) }
  }

  private var spaceRow: SpaceRowDisplay { SpaceRowDisplay(interface: controller?.session?.settings.interface ?? [:]) }

  private func branch(for namespace: TerminalNamespace) -> String? {
    let path = directory(for: namespace)
    if let client = namespace.selected.selected.herdrTerminal?.client, client.machine != nil {
      return remoteBranches[client.endpointID + "::" + path]
    }
    return branches[path]
  }

  private func directory(for namespace: TerminalNamespace) -> String { directory(for: namespace.selected.selected) }

  /// The pane's reported directory, falling back to where it started.
  private func directory(for pane: TerminalSession) -> String {
    paneDirectories[pane.herdrTerminal?.pane.pane_id ?? ""] ?? pane.currentDirectory
      ?? pane.initialDirectory?.path ?? pane.settings.workingDirectory.path
  }

  /// A path with the pane's home directory shown as `~`.
  private static func abbreviated(_ path: String, home: String) -> String {
    path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
  }

  private func pollBranches(directories: [String: String]) {
    guard let controller else { return }
    // A request during a poll is repeated afterwards, so the newest directories are not lost.
    guard !pollingBranches else { repollDirectories = directories; return }
    let paths = Set(controller.namespaces.filter { $0.selected.selected.herdrTerminal?.client.machine == nil }.map { namespace in
      directories[namespace.selected.selected.herdrTerminal?.pane.pane_id ?? ""] ?? directory(for: namespace)
    })
    let now = ProcessInfo.processInfo.systemUptime
    guard paths != branchPaths || now - branchesCheckedAt >= 60 else { return }
    branchPaths = paths
    branchesCheckedAt = now
    pollingBranches = true
    DispatchQueue.global(qos: .utility).async { [weak self] in
      var results: [String: String] = [:]
      var metadataPaths: Set<String> = []
      for path in paths {
        metadataPaths.insert(GitBranchReader.gitDirectory(at: path) ?? path)
        if let branch = GitBranchReader.branch(at: path) { results[path] = branch }
      }
      let updated = results
      let watched = metadataPaths
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.pollingBranches = false
        self.watchGitMetadata(watched)
        if self.branches != updated {
          self.branches = updated
          if let controller = self.controller { self.refreshNamespaces(controller) }
        }
        if let pending = self.repollDirectories {
          self.repollDirectories = nil
          self.pollBranches(directories: pending)
        }
      }
    }
  }

  private func watchGitMetadata(_ paths: Set<String>) {
    for path in Array(gitWatchers.keys) where !paths.contains(path) { gitWatchers.removeValue(forKey: path)?.cancel() }
    for path in paths where gitWatchers[path] == nil {
      let fd = open(path, O_EVTONLY)
      guard fd >= 0 else { continue }
      let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
      source.setCancelHandler { Darwin.close(fd) }
      source.setEventHandler { [weak self] in
        guard let self else { return }
        if self.gitWatchers[path]?.data.contains(.rename) == true || self.gitWatchers[path]?.data.contains(.delete) == true {
          self.gitWatchers.removeValue(forKey: path)?.cancel()
        }
        self.gitRefresh?.invalidate()
        self.gitRefresh = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
          guard let self else { return }
          self.branchesCheckedAt = -Double.infinity
          self.pollBranches(directories: self.paneDirectories)
        }
      }
      gitWatchers[path] = source
      source.resume()
    }
  }

  func agent(for pane: TerminalSession) -> Agent? {
    guard let id = pane.herdrTerminal?.pane.pane_id else { return nil }
    guard let agent = agents[id] else { return nil }
    let failed: Bool
    if let endpoint = pane.herdrTerminal?.client.endpointID, case .failed = controller?.owner?.connectionStatus[endpoint] { failed = true } else { failed = false }
    return failed || pane.connectionSuspended || pane.recovering || pane.herdrTerminal?.client.isEnabled == false ? Agent(name: agent.name, status: "unknown") : agent
  }

  func showCloseUndo(count: Int, expires: Date, onUndo: @escaping () -> Void, onEnd: @escaping () -> Void) {
    undoBanner.show(count: count, expires: expires, onUndo: onUndo, onEnd: onEnd)
    needsLayout = true
  }

  func hideCloseUndo() { undoBanner.hide() }

  func present() {
    let visible = controller?.visiblePanes ?? []
    let wanted = visible.compactMap(\.chrome)
    for view in panes.subviews where view is TerminalChrome && !wanted.contains(where: { $0 === view }) { view.removeFromSuperview() }
    for view in wanted where view.superview !== panes { panes.addSubview(view) }
    refreshTabs()
    needsLayout = true
  }

  override func layout() {
    super.layout()
    layoutSidebar()
    layoutHeader()
    layoutChrome()
    guard let controller else { return }
    layoutPanes(controller)
    needsDisplay = true
  }

  /// Shows or hides the sidebar for the mux setting and positions its divider.
  private func layoutSidebar() {
    tabMaterial.isHidden = !showsTabBar && !showsHeaderRow
    for view in [tabScroll, addTab] { view.isHidden = !showsTabBar }
    // The sidebar header has its own toggle.
    toggleSidebar.isHidden = !showsTabBar || header?.placement == .sidebar
    let drags = header?.placement == .sidebar
    tabMaterial.dragsWindow = drags
    tabScroll.dragsWindow = drags
    // A scroller would eat into the header-height strip; overflowing tabs still scroll with the wheel.
    tabScroll.hasHorizontalScroller = !drags
    let hideSidebar = !muxEnabled
    if sidebar.isHidden != hideSidebar {
      sidebar.isHidden = hideSidebar
      if hideSidebar {
        splitView.removeArrangedSubview(sidebar)
        sidebar.removeFromSuperview()
      } else {
        splitView.insertArrangedSubview(sidebar, at: 0)
      }
      splitView.adjustSubviews()
    }
    let requestedWidth: CGFloat = sidebarCompact ? 56 : metric("sidebar_width")
    if let animatedSidebarWidth {
      splitView.setPosition(animatedSidebarWidth, ofDividerAt: 0)
    } else if muxEnabled && configuredWidth != requestedWidth {
      let restoredWidth = configuredWidth == 0 ? expandedSidebarWidth ?? requestedWidth : requestedWidth
      configuredWidth = requestedWidth
      splitView.setPosition(sidebarCompact ? 56 : min(restoredWidth, max(160, bounds.width - 320)), ofDividerAt: 0)
    }
    toggleSidebar.toolTip = sidebarCompact ? "Expand Sidebar" : "Compact Sidebar"
    toggleSidebar.setAccessibilityLabel(toggleSidebar.toolTip)
    headerControls.setToggleLabel(toggleSidebar.toolTip ?? "")
  }

  /// Positions the sidebar-header controls right of the window buttons, and the hot zone along the top edge.
  private func layoutHeader() {
    let showsControls = showsHeaderRow
    headerControls.isHidden = !showsControls
    headerHotZone.isHidden = header?.autoHide != true
    headerHotZone.frame = NSRect(x: 0, y: bounds.height - 6, width: bounds.width, height: 6)
    headerTabsLeading = content.frame.minX + 4
    guard showsControls else { return }
    var leading: CGFloat = 10
    var centerY = bounds.height - HeaderLayout.stripHeight / 2
    if let window, !window.styleMask.contains(.fullScreen), controller?.native.windowButtons != "hidden",
      let zoom = window.standardWindowButton(.zoomButton), let host = zoom.superview
    {
      let frame = convert(zoom.frame, from: host)
      leading = frame.maxX + 10
      centerY = frame.midY
    }
    let trailing = sidebarCompact ? leading + 60 : max(leading + 60, sidebar.frame.maxX - 8)
    headerControls.frame = NSRect(x: leading, y: (centerY - 12).rounded(), width: trailing - leading, height: 24)
    // Compact, the tabs share the controls' row; open, they head the terminal column.
    if header?.rowSpansWindow(sidebarCompact: sidebarCompact) == true { headerTabsLeading = trailing + 4 }
  }

  @objc private func searchFromHeader() { controller?.showWorkspaceSearch() }

  /// Frames the tab bar, the pane container and the undo banner. The tab bar lives in this view's coordinates
  /// so that, with the sidebar compact, it can share the window buttons' row.
  private func layoutChrome() {
    let width = content.bounds.width
    let height = content.bounds.height
    let contentX = content.frame.minX
    let sidebarHeader = header?.placement == .sidebar
    let barX = sidebarHeader && header?.rowSpansWindow(sidebarCompact: sidebarCompact) == true ? 0 : contentX
    let barTop = bounds.height
    tabMaterial.frame = NSRect(x: barX, y: barTop - tabHeight, width: bounds.width - barX, height: tabHeight)
    toggleSidebar.frame = NSRect(x: 4, y: height - 29, width: 26, height: 24)
    let scrollX = sidebarHeader ? headerTabsLeading : contentX + 34
    let addX = bounds.width - 34
    tabScroll.frame = NSRect(x: scrollX, y: barTop - (tabHeight + tabScrollHeight) / 2,
      width: max(0, addX - scrollX), height: tabScrollHeight)
    let tabWidth = max(160, min(260, tabScroll.bounds.width / CGFloat(max(1, tabButtons.arrangedSubviews.count))))
    for item in tabButtons.arrangedSubviews {
      item.constraints.first { $0.identifier == "tabWidth" }?.constant = tabWidth
    }
    tabButtons.setFrameSize(NSSize(width: tabWidth * CGFloat(tabButtons.arrangedSubviews.count), height: tabScrollHeight))
    addTab.frame = NSRect(x: addX, y: barTop - tabHeight / 2 - 13, width: 30, height: 26)
    namespaceScroll.frame = NSRect(x: 0, y: 0, width: sidebar.bounds.width, height: max(0, sidebar.bounds.height - headerSidebarInset))
    panes.frame = NSRect(x: 0, y: 0, width: width, height: max(0, height - tabHeight))
    let bannerWidth = min(460, max(280, width - 24))
    undoBanner.frame = NSRect(x: (width - bannerWidth) / 2, y: 12, width: bannerWidth, height: 38)
  }

  /// Places each presented tab's panes and dividers, and the divider between a companion pair.
  private func layoutPanes(_ controller: TerminalWindowController) {
    if !paneDividers.contains(where: \.dragging) {
      paneDividers.forEach { $0.removeFromSuperview() }; paneDividers = []
    }
    let presented = controller.presentedTabs
    for (position, tab) in presented.enumerated() {
      let region = Self.region(position: position, count: presented.count, in: panes.bounds, companionRatio: controller.companionRatio)
      tab.ensureLayout()
      let frames = tab.localLayout.map { Self.paneFrames(for: $0, in: region) } ?? [:]
      for pane in tab.panes {
        pane.chrome?.frame = tab.zoomed ? region : frames[pane.herdrTerminal?.pane.terminal_id ?? ""] ?? region
      }
      layoutDividers(tab, region: region)
    }
    if controller.presentedTabs.count == 2, !paneDividers.contains(where: \.dragging) {
      let divider = PaneDivider()
      divider.vertical = true; divider.container = panes.bounds; divider.ratio = controller.companionRatio
      divider.frame = NSRect(x: panes.bounds.width * controller.companionRatio - 3, y: 0, width: 6, height: panes.bounds.height)
      divider.onCommit = { [weak self] ratio in
        guard let self, let controller = self.controller else { return }
        controller.companionRatio = ratio
        self.needsLayout = true
        controller.owner?.scheduleWorkspaceSave(controller)
      }
      panes.addSubview(divider); paneDividers.append(divider)
    }
  }

  /// The area of the presented tab at `position`; a companion pair shares the width around its divider.
  private static func region(position: Int, count: Int, in bounds: NSRect, companionRatio: CGFloat) -> NSRect {
    guard count == 2 else { return bounds }
    let split = bounds.width * companionRatio
    return position == 0 ? NSRect(x: 0, y: 0, width: split - 3, height: bounds.height)
      : NSRect(x: split + 3, y: 0, width: bounds.width - split - 3, height: bounds.height)
  }

  /// Each terminal's frame within the layout tree, inset to leave room for the dividers.
  private static func paneFrames(for layout: PaneLayout, in frame: NSRect) -> [String: NSRect] {
    switch layout {
    case .terminal(let id): return [id: frame.insetBy(dx: 2, dy: 2)]
    case .split(let direction, let ratio, let first, let second):
      let (a, b) = splitFrames(frame, direction: direction, ratio: ratio)
      return paneFrames(for: first, in: a).merging(paneFrames(for: second, in: b)) { current, _ in current }
    }
  }

  private func layoutDividers(_ tab: TerminalTab, region: NSRect) {
    guard !paneDividers.contains(where: \.dragging) else { return }
    guard !tab.zoomed, let root = tab.localLayout, let tabID = tab.herdrID else { return }
    func visit(_ node: PaneLayout, frame: NSRect, path: [Bool]) {
      guard case .split(let direction, let value, let first, let second) = node else { return }
      let vertical = direction == "right"
      let (firstFrame, secondFrame) = Self.splitFrames(frame, direction: direction, ratio: value)
      let divider = PaneDivider()
      divider.color = controller?.native.dividerColor ?? .separatorColor
      divider.vertical = vertical
      divider.ratio = value
      divider.container = frame
      divider.frame = vertical
        ? NSRect(x: firstFrame.maxX - 3, y: frame.minY, width: 6, height: frame.height)
        : NSRect(x: frame.minX, y: firstFrame.minY - 3, width: frame.width, height: 6)
      divider.onCommit = { [weak self] ratio in
        self?.controller?.setSplitRatio(tabID: tabID, path: path, ratio: ratio)
        self?.needsLayout = true
      }
      panes.addSubview(divider)
      paneDividers.append(divider)
      visit(first, frame: firstFrame, path: path + [false])
      visit(second, frame: secondFrame, path: path + [true])
    }
    visit(root, frame: region, path: [])
  }

  /// The frames of a split's first and second child: side by side for "right", stacked otherwise.
  private static func splitFrames(_ frame: NSRect, direction: String, ratio: Double) -> (NSRect, NSRect) {
    var first = frame, second = frame
    if direction == "right" {
      first.size.width *= ratio
      second.origin.x = first.maxX
      second.size.width = frame.width - first.width
    } else {
      first.size.height *= ratio
      first.origin.y = frame.maxY - first.height
      second.size.height = frame.height - first.height
    }
    return (first, second)
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard let controller, controller.visiblePanes.count > 1, let chrome = controller.session?.chrome else { return }
    (window?.isKeyWindow == true ? NSColor.controlAccentColor : .secondaryLabelColor).withAlphaComponent(0.8).setStroke()
    let path = NSBezierPath(rect: convert(chrome.bounds, from: chrome).insetBy(dx: 0.75, dy: 0.75))
    path.lineWidth = 1.5
    path.stroke()
  }
  private func connectionState(for tab: TerminalTab) -> (label: String, error: String?) {
    let clients = tab.panes.compactMap { $0.herdrTerminal?.client }
    if clients.contains(where: { !$0.isEnabled }) { return ("Disabled", nil) }
    for client in clients {
      if case .failed(let message) = controller?.owner?.connectionStatus[client.endpointID] {
        return ("Connection failed", client.endpointLabel + ": " + message)
      }
    }
    if tab.panes.contains(where: { $0.connectionSuspended || $0.recovering }) { return ("Disconnected", nil) }
    if clients.contains(where: { controller?.owner?.connectionStatus[$0.endpointID] == .connecting }) { return ("Connecting…", nil) }
    if clients.contains(where: { controller?.owner?.connectionStatus[$0.endpointID] == .notConnected }) { return ("Disconnected", nil) }
    return ("Connected", nil)
  }

  func refreshTabs() {
    for view in tabButtons.arrangedSubviews { tabButtons.removeArrangedSubview(view); view.removeFromSuperview() }
    guard let controller else { return }
    refreshNamespaces(controller)
    var contentWidth: CGFloat = 0
    for (index, tab) in controller.tabs.enumerated() {
      let item = makeTabItem(for: tab, index: index, controller: controller)
      contentWidth += item.frame.width
      tabButtons.addArrangedSubview(item)
    }
    tabButtons.frame = NSRect(origin: .zero, size: NSSize(width: contentWidth, height: tabScrollHeight))
    if scrolledTab !== controller.activeTab, let index = controller.tabs.firstIndex(where: { $0 === controller.activeTab }), tabButtons.arrangedSubviews.indices.contains(index) {
      scrolledTab = controller.activeTab
      DispatchQueue.main.async { [weak self, weak controller] in
        guard let self, let controller, let index = controller.tabs.firstIndex(where: { $0 === self.scrolledTab }), self.tabButtons.arrangedSubviews.indices.contains(index) else { return }
        self.layoutSubtreeIfNeeded(); self.tabButtons.layoutSubtreeIfNeeded()
        self.tabButtons.arrangedSubviews[index].scrollToVisible(self.tabButtons.arrangedSubviews[index].bounds)
      }
    }
    controller.allPanes.forEach { $0.view?.announceAccessibilityLabelChange() }
    needsLayout = true
  }
  /// One tab bar item: connection icon, title button, close button and switch shortcut badge.
  private func makeTabItem(for tab: TerminalTab, index: Int, controller: TerminalWindowController) -> WorkspaceTabItem {
    let label = title(for: tab)
    let client = tab.selected.herdrTerminal?.client
    let endpointState = connectionState(for: tab)
    let state = endpointState.label
    let unavailable = state != "Connected"
    let location = client?.machine?.target ?? "Local"
    let connections = Set(tab.panes.compactMap { $0.herdrTerminal?.client.endpointLabel }).sorted()
    let connection = connections.count > 1 ? connections.joined(separator: " + ") + " · " + state : [client?.endpointLabel ?? "Standalone", location, client?.sessionName ?? "", state].joined(separator: " · ")
    let item = WorkspaceTabItem(frame: NSRect(x: 0, y: 0, width: 160, height: 28))
    item.selected = controller.activeTab === tab
    item.onDropTab = { [weak controller, weak tab] id in
      guard let controller, let tab else { return false }
      return controller.placeTab(id: id, before: tab)
    }
    let button = WorkspaceActionButton(title: (tab.hasBell ? "● " : "") + label,
      target: nil, action: nil)
    button.dragID = tab.herdrID
    button.isBordered = false
    button.alignment = .center
    button.font = .systemFont(ofSize: 12, weight: controller.activeTab === tab ? .medium : .regular)
    button.contentTintColor = controller.activeTab === tab ? .labelColor : .secondaryLabelColor
    button.lineBreakMode = .byTruncatingTail
    button.toolTip = label + "\n" + connection + (endpointState.error.map { "\n" + $0 } ?? "")
    button.setAccessibilityLabel(label + ", " + connection + (tab.hasBell ? ", bell pending" : ""))
    button.setAccessibilitySelected(controller.activeTab === tab)
    button.target = button
    button.action = #selector(WorkspaceActionButton.invoke)
    button.onPress = { [weak controller, weak tab] in
      if let tab { controller?.selectTab(tab) }
    }
    let width = min(220, max(150, button.intrinsicContentSize.width + 88))
    item.frame.size.width = width
    button.frame = NSRect(x: 44, y: 2, width: width - 88, height: 24)
    button.autoresizingMask = [.width]
    let close = WorkspaceActionButton(title: "", target: nil, action: nil)
    close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")
    close.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .medium)
    close.isBordered = false
    close.font = .systemFont(ofSize: 14)
    close.contentTintColor = .secondaryLabelColor
    close.toolTip = "Close \(label)"
    close.setAccessibilityLabel("Close tab \(index + 1): \(label)")
    close.frame = NSRect(x: 4, y: 2, width: 24, height: 24)
    close.target = close
    close.action = #selector(WorkspaceActionButton.invoke)
    close.onPress = { [weak controller, weak tab] in
      if let tab { controller?.closeTab(tab.selected) }
    }
    let shortcut = CommandPalette.formatShortcut(for: "goto_tab:\(index + 1)", config: controller.session?.config)
    let badge = WorkspaceActionButton(title: shortcut.isEmpty ? String(index + 1) : shortcut, target: nil, action: nil)
    badge.isBordered = false
    badge.font = .systemFont(ofSize: 10)
    badge.contentTintColor = .tertiaryLabelColor
    badge.alignment = .right
    badge.frame = NSRect(x: width - 44, y: 2, width: 38, height: 24)
    badge.autoresizingMask = [.minXMargin]
    badge.toolTip = "Switch to tab \(index + 1)" + (shortcut.isEmpty ? "" : " (\(shortcut))")
    badge.target = badge
    badge.action = #selector(WorkspaceActionButton.invoke)
    badge.onPress = button.onPress
    let connectionIcon = NSImageView(frame: NSRect(x: 28, y: 8, width: 12, height: 12))
    connectionIcon.image = NSImage(systemSymbolName: unavailable ? "network.slash" : connections.count > 1 ? "square.stack.3d.up" : client?.machine == nil ? "desktopcomputer" : "network", accessibilityDescription: connection)
    connectionIcon.contentTintColor = unavailable ? .systemOrange : .tertiaryLabelColor
    connectionIcon.toolTip = connection
    item.addSubview(connectionIcon)
    item.addSubview(button)
    item.addSubview(close)
    item.addSubview(badge)
    let widthConstraint = item.widthAnchor.constraint(equalToConstant: width)
    widthConstraint.identifier = "tabWidth"
    widthConstraint.isActive = true
    item.heightAnchor.constraint(equalToConstant: 28).isActive = true
    return item
  }
  private func title(for tab: TerminalTab) -> String {
    if let title = tab.title, !title.isEmpty { return title }
    let pane = tab.selected
    let id = pane.herdrTerminal?.pane.pane_id ?? ""
    let reported = paneTitles[id] ?? pane.terminalTitle
    if !reported.isEmpty && !["Velocitty", "zsh", "bash", "fish", "sh"].contains(reported) { return reported }
    if let agent = agent(for: pane) { return agent.name }
    return Self.abbreviated(directory(for: pane), home: pane.settings.home.path)
  }

  private func refreshNamespaces(_ controller: TerminalWindowController) {
    refreshingNamespaces = true
    defer { refreshingNamespaces = false }
    needsLayout = true
    displayedNamespaces = controller.namespaces
    namespaceList.reloadData()
    if let index = controller.namespaces.firstIndex(where: { $0 === controller.activeNamespace }) {
      namespaceList.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
    }
  }

  func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
    guard let space = namespace(for: item), let id = space.id else { return nil }
    let value = NSPasteboardItem(); value.setString(id, forType: .init("app.velocitty.space")); return value
  }
  func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
    if info.draggingPasteboard.string(forType: .init("app.velocitty.tab")) != nil, item is TerminalNamespace { return .move }
    if info.draggingSource as? NSOutlineView === namespaceList, item == nil,
      info.draggingPasteboard.string(forType: .init("app.velocitty.space")) != nil { return .move }
    return []
  }
  func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
    guard let controller else { return false }
    if let id = info.draggingPasteboard.string(forType: .init("app.velocitty.tab")), let destination = item as? TerminalNamespace,
      let spaceID = destination.id, let source = controller.owner?.windows.first(where: { $0.namespaces.flatMap(\.tabs).contains { $0.herdrID == id } }),
      let tab = source.namespaces.flatMap(\.tabs).first(where: { $0.herdrID == id }) {
      source.moveTab(tab, toNamespace: spaceID); return true
    }
    if let id = info.draggingPasteboard.string(forType: .init("app.velocitty.space")) { controller.reorderNamespace(id, to: index); return true }
    return false
  }

  func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
    item == nil ? displayedNamespaces.count : 0
  }
  func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
    // AppKit may request a cached row while a window or namespace is being removed.
    guard displayedNamespaces.indices.contains(index) else { return NSNull() }
    return displayedNamespaces[index]
  }
  func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { false }
  private func namespace(for item: Any) -> TerminalNamespace? {
    guard let namespace = item as? TerminalNamespace,
      controller?.namespaces.contains(where: { $0 === namespace }) == true else { return nil }
    return namespace
  }
  func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { false }
  func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { NamespaceHoverRow() }
  func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
    if sidebarCompact { return 34 }
    guard let namespace = namespace(for: item) else { return 34 }
    let display = spaceRow
    let hasBranch = display.showsBranch && branch(for: namespace) != nil
    let hasAgents = namespace.tabs.flatMap(\.panes).contains { agent(for: $0) != nil }
    return 30 + (display.showsLocation ? 16 : 0) + (hasBranch ? 16 : 0) + (hasAgents ? metric("agent_icon_size") + 8 : 0)
  }
  func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
    guard let namespace = namespace(for: item) else { return nil }
    let cell = NSTableCellView()
    let number = (controller?.namespaces.firstIndex { $0 === namespace } ?? 0) + 1
    let title = NSTextField(labelWithString: sidebarCompact ? String(number) : namespace.name)
    title.alignment = sidebarCompact ? .center : .left
    title.setAccessibilityLabel(sidebarCompact ? "Namespace \(number): \(namespace.name)" : namespace.name)
    title.font = .systemFont(ofSize: 13, weight: .medium)
    title.lineBreakMode = .byTruncatingTail
    title.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(title)
    cell.textField = title
    cell.toolTip = namespace.name + " — " + Set(namespace.tabs.compactMap { $0.selected.herdrTerminal?.client.endpointLabel }).sorted().joined(separator: ", ")
    let members = namespace.tabs.flatMap(\.panes).filter { agent(for: $0) != nil }
    NSLayoutConstraint.activate([
      title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
      title.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
      sidebarCompact
        ? title.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        : title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 7),
    ])
    if sidebarCompact { return cell }
    let cwd = directory(for: namespace)
    let home = namespace.selected.selected.settings.home.path
    let display = spaceRow
    let isLocal = namespace.selected.selected.herdrTerminal?.client.machine == nil
    let displayDirectory = display.location == .path
      ? Self.abbreviated(cwd, home: home)
      : ProjectName.name(for: cwd, home: home, isLocal: isLocal)
    func detail(_ text: String, top: CGFloat, tooltip: String? = nil) {
      let label = NSTextField(labelWithString: text)
      label.font = .systemFont(ofSize: 11)
      label.textColor = .secondaryLabelColor
      label.lineBreakMode = .byTruncatingMiddle
      label.toolTip = tooltip ?? text
      label.translatesAutoresizingMaskIntoConstraints = false
      cell.addSubview(label)
      NSLayoutConstraint.activate([
        label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
        label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
        label.topAnchor.constraint(equalTo: cell.topAnchor, constant: top),
      ])
    }
    var detailTop: CGFloat = 25
    if display.showsBranch, let branch = branch(for: namespace) {
      detail(branch, top: detailTop)
      detailTop += 16
    }
    let host = namespace.selected.selected.herdrTerminal?.client
    let hostLabel = host.flatMap { $0.endpointID == "local" ? nil : $0.endpointLabel }
    if display.showsLocation {
      detail(hostLabel.map { $0 + ": " + displayDirectory } ?? displayDirectory, top: detailTop, tooltip: cwd)
      detailTop += 16
    }
    guard !members.isEmpty else { return cell }
    let size = metric("agent_icon_size")
    let statusScroll = NSScrollView()
    statusScroll.drawsBackground = false
    statusScroll.hasHorizontalScroller = true
    statusScroll.autohidesScrollers = true
    statusScroll.scrollerStyle = .overlay
    let statusRow = NSView(frame: NSRect(x: 0, y: 0, width: CGFloat(members.count) * (size + 6) - 6, height: size + 4))
    statusScroll.documentView = statusRow
    statusScroll.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(statusScroll)
    NSLayoutConstraint.activate([
      statusScroll.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
      statusScroll.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
      statusScroll.topAnchor.constraint(equalTo: cell.topAnchor, constant: detailTop + 5),
      statusScroll.heightAnchor.constraint(equalToConstant: size + 4),
    ])
    for (offset, pane) in members.enumerated() {
      guard let agent = agent(for: pane) else { continue }
      let chip = AgentIconButton(agent: agent, values: appearanceValues)
      chip.onSelect = { [weak controller, weak pane] in
        if let pane { controller?.selectTab(pane) }
      }
      chip.toolTip = "\(agent.name) — \(chip.statusLabel) · \(pane.displayTitle)"
      chip.setAccessibilityLabel(chip.toolTip)
      chip.frame = NSRect(x: CGFloat(offset) * (size + 6), y: 2, width: size, height: size)
      statusRow.addSubview(chip)
    }
    return cell
  }
  func outlineViewSelectionDidChange(_ notification: Notification) {
    guard !refreshingNamespaces, namespaceList.selectedRow >= 0 else { return }
    let keyboardFocus = NSApp.currentEvent?.type == .keyDown && window?.firstResponder === namespaceList
    if let namespace = namespaceList.item(atRow: namespaceList.selectedRow) as? TerminalNamespace { controller?.selectTab(namespace.selected) }
    if keyboardFocus { window?.makeFirstResponder(namespaceList) }
  }
  func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool { view === content }
  func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat { animatedSidebarWidth != nil || sidebarCompact ? 56 : 160 }
  func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat { sidebarCompact && animatedSidebarWidth == nil ? 56 : max(160, min(400, bounds.width - 320)) }
  func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool { sidebar.isHidden }
  func splitViewDidResizeSubviews(_ notification: Notification) {
    needsLayout = true
    // Resizing the window also resizes the content; only a new sidebar width needs the rest.
    guard sidebar.frame.width != lastSidebarWidth else { return }
    lastSidebarWidth = sidebar.frame.width
    if animatedSidebarWidth == nil, let controller { controller.owner?.scheduleWorkspaceSave(controller) }
    if let controller { refreshNamespaces(controller) }
  }
  var savedSidebarState: WorkspaceState.Sidebar {
    let width = sidebarCompact || animatedSidebarWidth != nil ? expandedSidebarWidth ?? metric("sidebar_width") : sidebar.frame.width
    return WorkspaceState.Sidebar(width: Double(min(400, max(160, width))), compact: sidebarCompact)
  }
  func restoreSidebarState(_ state: WorkspaceState.Sidebar) {
    sidebarCompact = state.compact
    controller?.applyHeader()
    expandedSidebarWidth = CGFloat(state.width)
    configuredWidth = 0
    needsLayout = true
  }
  @objc func toggleNamespaceSidebar() {
    sidebarAnimation?.invalidate()
    sidebarAnimation = nil
    let startWidth = sidebar.frame.width
    if !sidebarCompact && animatedSidebarWidth == nil { expandedSidebarWidth = startWidth }
    sidebarCompact.toggle()
    controller?.applyHeader()
    let targetWidth: CGFloat = sidebarCompact ? 56 : min(expandedSidebarWidth ?? metric("sidebar_width"), max(160, bounds.width - 320))
    if let controller { refreshNamespaces(controller) }
    configuredWidth = 0
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      animatedSidebarWidth = nil
      needsLayout = true
      return
    }
    let started = ProcessInfo.processInfo.systemUptime
    animatedSidebarWidth = startWidth
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
      guard let self else { timer.invalidate(); return }
      let progress = min(1, (ProcessInfo.processInfo.systemUptime - started) / 0.2)
      let eased = progress * progress * (3 - 2 * progress)
      self.animatedSidebarWidth = startWidth + (targetWidth - startWidth) * eased
      self.needsLayout = true
      self.layoutSubtreeIfNeeded()
      if progress >= 1 {
        timer.invalidate()
        self.sidebarAnimation = nil
        self.animatedSidebarWidth = nil
        self.configuredWidth = self.sidebarCompact ? 56 : self.metric("sidebar_width")
        if let controller = self.controller { controller.owner?.scheduleWorkspaceSave(controller) }
      }
    }
    sidebarAnimation = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  @objc private func createTab() { controller?.newTab() }

}

/// Border animation uses Core Animation rather than a per-frame UI timer.
private final class AgentIconButton: NSButton {
  var onSelect: (() -> Void)?
  private let border = CAShapeLayer()
  private let agentImage = AgentImageView()
  private let statusImage = AgentImageView()
  private let values: [String: String]
  private let agent: TerminalWorkspaceView.Agent
  private var statusKey: String {
    switch agent.status {
    case "working": return "running"
    case "blocked": return "waiting"
    case "idle", "done": return agent.status
    default: return "unknown"
    }
  }
  var statusLabel: String {
    switch statusKey {
    case "running": return "Running"
    case "waiting": return "Waiting for input"
    case "done": return "Done"
    case "idle": return "Idle"
    default: return "Status unknown"
    }
  }

  init(agent: TerminalWorkspaceView.Agent, values: [String: String]) {
    self.agent = agent
    self.values = values
    super.init(frame: .zero)
    title = ""
    isBordered = false
    refusesFirstResponder = false
    focusRingType = .exterior
    wantsLayer = true
    layer?.addSublayer(border)
    agentImage.image = AgentIconCatalog.image(for: agent.name)
    agentImage.contentTintColor = .labelColor
    agentImage.imageScaling = .scaleProportionallyUpOrDown
    addSubview(agentImage)
    let symbol: String
    switch statusKey {
    case "waiting": symbol = "exclamationmark.circle.fill"
    case "done": symbol = "checkmark.circle.fill"
    case "idle": symbol = "pause.circle.fill"
    case "running": symbol = "play.circle.fill"
    default: symbol = "questionmark.circle.fill"
    }
    statusImage.image = NSImage(systemSymbolName: symbol, accessibilityDescription: statusLabel)
    statusImage.contentTintColor = .labelColor
    statusImage.wantsLayer = true; statusImage.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    statusImage.layer?.cornerRadius = 5
    addSubview(statusImage)
    target = self
    action = #selector(selectAgent)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  @objc private func selectAgent() { onSelect?() }

  override func layout() {
    super.layout()
    agentImage.frame = bounds.insetBy(dx: 4, dy: 4)
    statusImage.frame = NSRect(x: bounds.maxX - 10, y: 0, width: 10, height: 10)
    let width = CGFloat(Double(values["agent_border_width"] ?? "") ?? 1)
    let rect = bounds.insetBy(dx: width / 2 + 1, dy: width / 2 + 1)
    border.frame = bounds
    border.path = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
    border.fillColor = nil
    border.lineWidth = width
    border.strokeColor = (NSColor(hex: values[statusKey + "_color"]) ?? NSColor(rgb: 0x666666)).cgColor
    let style = values[statusKey + "_style"] ?? "solid"
    border.isHidden = style == "none"
    border.removeAnimation(forKey: "activity")
    border.lineDashPattern = nil
    border.lineCap = .round
    if style == "dotted" { border.lineDashPattern = [1, 3] }
    if style == "animated", !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let perimeter = max(1, 2 * (rect.width + rect.height) - 40 + 10 * CGFloat.pi)
      border.lineDashPattern = [NSNumber(value: Double(perimeter * 0.3)), NSNumber(value: Double(perimeter * 0.7))]
      let animation = CABasicAnimation(keyPath: "lineDashPhase")
      animation.fromValue = 0
      animation.toValue = -perimeter
      animation.duration = Double(values["agent_animation_duration"] ?? "") ?? 1.6
      animation.repeatCount = .infinity
      border.add(animation, forKey: "activity")
    }
  }
}

private final class WorkspaceActionButton: NSButton, NSDraggingSource {
  var dragID: String?
  var onPress: (() -> Void)?
  override init(frame: NSRect) {
    super.init(frame: frame)
    target = self
    action = #selector(invoke)
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func mouseDown(with event: NSEvent) {
    guard let dragID, let window else { super.mouseDown(with: event); return }
    while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      if next.type == .leftMouseUp { onPress?(); return }
      if hypot(next.locationInWindow.x - event.locationInWindow.x, next.locationInWindow.y - event.locationInWindow.y) < 4 { continue }
      let value = NSPasteboardItem(); value.setString(dragID, forType: .init("app.velocitty.tab"))
      let item = NSDraggingItem(pasteboardWriter: value)
      let image = NSImage(size: bounds.size)
      image.lockFocus(); NSColor.windowBackgroundColor.setFill(); bounds.fill()
      (title as NSString).draw(at: NSPoint(x: 6, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]); image.unlockFocus()
      item.setDraggingFrame(bounds, contents: image)
      beginDraggingSession(with: [item], event: next, source: self); return
    }
  }
  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? .move : [] }
  @objc func invoke() { onPress?() }
}

/// Removing a collapsed arranged subview avoids a leftover divider gutter.
private final class WorkspaceSplitView: NSSplitView {
  override var dividerThickness: CGFloat { arrangedSubviews.count < 2 ? 0 : 1 }
  override func drawDivider(in rect: NSRect) {} // Sidebar material provides the separation.
}

/// Content tabs follow the system window-tab layout without representing NSWindows.
private final class WorkspaceTabItem: NSView {
  var onDropTab: ((String) -> Bool)?
  override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.init("app.velocitty.tab")]) }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { sender.draggingPasteboard.string(forType: .init("app.velocitty.tab")) == nil ? [] : .move }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let id = sender.draggingPasteboard.string(forType: .init("app.velocitty.tab")) else { return false }
    return onDropTab?(id) ?? false
  }
  var selected = false
  private lazy var hover = HoverTracker(self)
  private var hovered: Bool { hover.isHovered }
  override func updateTrackingAreas() { super.updateTrackingAreas(); hover.update() }
  override func mouseEntered(with event: NSEvent) { hover.setHovered(true) }
  override func mouseExited(with event: NSEvent) { hover.setHovered(false) }
  override func draw(_ dirtyRect: NSRect) {
    if selected {
      NSColor.controlBackgroundColor.setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
    } else {
      if hovered {
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
      }
      NSColor.separatorColor.setFill()
      NSRect(x: bounds.maxX - 0.5, y: 7, width: 0.5, height: max(0, bounds.height - 14)).fill()
    }
  }
}

private final class NamespaceHoverRow: NSTableRowView {
  private lazy var hover = HoverTracker(self)
  private var hovered: Bool { hover.isHovered }
  override func updateTrackingAreas() { super.updateTrackingAreas(); hover.update() }
  override func mouseEntered(with event: NSEvent) { hover.setHovered(true) }
  override func mouseExited(with event: NSEvent) { hover.setHovered(false) }
  override func drawBackground(in dirtyRect: NSRect) {
    super.drawBackground(in: dirtyRect)
    if hovered && !isSelected {
      NSColor.labelColor.withAlphaComponent(0.07).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
  }
}

private final class CloseUndoBanner: NSVisualEffectView {
  private let label = NSTextField(labelWithString: "")
  private let undoButton = NSButton(title: "Undo", target: nil, action: nil)
  private let endButton = NSButton(title: "End Now", target: nil, action: nil)
  private var expires: Date?
  private var timer: Timer?
  private var count = 0
  private var onUndo: (() -> Void)?
  private var onEnd: (() -> Void)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .popover
    state = .active
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.separatorColor.cgColor
    isHidden = true
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    label.font = .systemFont(ofSize: 12)
    label.lineBreakMode = .byTruncatingTail
    addSubview(label)
    for (button, action) in [(undoButton, #selector(undo)), (endButton, #selector(endNow))] {
      button.target = self
      button.action = action
      button.font = .systemFont(ofSize: 12)
      button.bezelStyle = .inline
      addSubview(button)
    }
    undoButton.setAccessibilityHelp("Restore the closed terminals")
    endButton.setAccessibilityHelp("End the closed terminal sessions now")
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func layout() {
    super.layout()
    undoButton.frame = NSRect(x: bounds.width - 164, y: 5, width: 72, height: 28)
    endButton.frame = NSRect(x: bounds.width - 86, y: 5, width: 78, height: 28)
    label.frame = NSRect(x: 12, y: 7, width: max(40, bounds.width - 188), height: 24)
  }

  func show(count: Int, expires: Date, onUndo: @escaping () -> Void, onEnd: @escaping () -> Void) {
    timer?.invalidate()
    self.count = count
    self.expires = expires
    self.onUndo = onUndo
    self.onEnd = onEnd
    isHidden = false
    updateLabel()
    // The spoken label stays fixed; only the visible countdown ticks.
    let subject = count == 1 ? "Terminal closed" : "\(count) terminals closed"
    let spoken = "\(subject). Undo and End Now buttons are available."
    setAccessibilityLabel(spoken)
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      self?.updateLabel()
    }
    NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
      .announcement: spoken,
      .priority: NSAccessibilityPriorityLevel.high.rawValue,
    ])
  }

  private func updateLabel() {
    guard let expires else { return }
    let remaining = max(0, Int(ceil(expires.timeIntervalSinceNow)))
    let subject = count == 1 ? "Terminal closed" : "\(count) terminals closed"
    label.stringValue = "\(subject) · Undo for \(remaining)s"
  }

  func hide() {
    timer?.invalidate()
    timer = nil
    expires = nil
    onUndo = nil
    onEnd = nil
    isHidden = true
  }

  @objc private func undo() { onUndo?() }
  @objc private func endNow() { onEnd?() }
  deinit { timer?.invalidate() }
}

/// A single monochrome source, with aliases for herdr's agent names.
private enum AgentIconCatalog {
  static let names = ["codex", "claude", "grok", "gemini", "cursor", "copilot", "opencode",
    "kimi", "amp", "cline", "kilo", "qwen", "devin", "antigravity", "kiro", "qoder"]
  static func image(for agent: String) -> NSImage? {
    let key = agent.lowercased().filter { $0.isLetter || $0.isNumber }
    let aliases = ["claudecode": "claude", "githubcopilot": "copilot", "geminicli": "gemini",
      "cursoragent": "cursor", "grokbuild": "grok", "kilocode": "kilo", "qodercli": "qoder", "qwencode": "qwen"]
    let name = aliases[key] ?? key
    if names.contains(name), let image = NSImage(named: "Agent-" + name) { return image }
    return NSImage(systemSymbolName: "terminal", accessibilityDescription: agent)
  }
}

private final class AgentImageView: NSImageView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// A divider previews its position locally and commits one explicit ratio on release.
private final class PaneDivider: NSView {
  var color = NSColor.separatorColor
  var vertical = true
  var ratio = 0.5
  var container = NSRect.zero
  var onCommit: ((Double) -> Void)?
  private(set) var dragging = false
  override func resetCursorRects() { addCursorRect(bounds, cursor: vertical ? .resizeLeftRight : .resizeUpDown) }
  override func mouseDown(with event: NSEvent) { dragging = true }
  override func mouseDragged(with event: NSEvent) {
    guard let parent = superview else { return }
    let point = parent.convert(event.locationInWindow, from: nil)
    let proposed = vertical ? (point.x - container.minX) / max(1, container.width) : (container.maxY - point.y) / max(1, container.height)
    ratio = Double(max(0.1, min(0.9, proposed)))
    if vertical { frame.origin.x = container.minX + container.width * ratio - 3 }
    else { frame.origin.y = container.maxY - container.height * ratio - 3 }
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) { dragging = false; onCommit?(ratio) }
  override func draw(_ dirtyRect: NSRect) {
    (dragging ? NSColor.controlAccentColor : color).setFill()
    bounds.insetBy(dx: vertical ? 2 : 0, dy: vertical ? 0 : 2).fill()
  }
}

/// Tracks whether the pointer is over a view and redraws it when that changes. The view forwards
/// `updateTrackingAreas`, `mouseEntered` and `mouseExited`.
final class HoverTracker {
  private weak var view: NSView?
  private var area: NSTrackingArea?
  private(set) var isHovered = false
  private let syncsWithPointer: Bool

  /// `syncsWithPointer`: re-read the pointer position whenever tracking areas update, for views
  /// that are reused or moved under a stationary pointer.
  init(_ view: NSView, syncsWithPointer: Bool = true) { self.view = view; self.syncsWithPointer = syncsWithPointer }

  func update() {
    guard let view else { return }
    if let area { view.removeTrackingArea(area) }
    let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: view)
    view.addTrackingArea(next)
    area = next
    guard syncsWithPointer else { return }
    isHovered = view.window.map { view.bounds.contains(view.convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
    view.needsDisplay = true
  }

  func setHovered(_ value: Bool) { isHovered = value; view?.needsDisplay = true }
}
