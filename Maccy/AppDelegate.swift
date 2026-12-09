import Defaults
import KeyboardShortcuts
import Sparkle
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
  static let isTesting = CommandLine.arguments.contains("enable-testing")
  static var usesPerformanceFixture: Bool {
    #if DEBUG
    return isTesting && CommandLine.arguments.contains("performance-fixture")
    #else
    return false
    #endif
  }
  var panel: FloatingPanel<ContentView>!

  @objc
  private lazy var statusItem: NSStatusItem = {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.behavior = .removalAllowed
    statusItem.button?.action = #selector(performStatusItemClick)
    statusItem.button?.image = Defaults[.menuIcon].image
    statusItem.button?.imagePosition = .imageLeft
    statusItem.button?.target = self
    return statusItem
  }()

  // Base accessibility label for the status item; kept separate from the optional
  // dynamic `title` (recent copy text) so VoiceOver always announces something
  // meaningful even when that preference is off or the app is disabled.
  private func updateStatusItemAccessibilityLabel() {
    let base = NSLocalizedString("status_item_accessibility_label", comment: "")
    statusItem.button?.setAccessibilityLabel(
      isStatusItemDisabled ? "\(base) — \(NSLocalizedString("status_item_disabled_accessibility_suffix", comment: ""))" : base
    )
  }

  private var isStatusItemDisabled: Bool {
    Defaults[.ignoreEvents] || Defaults[.enabledPasteboardTypes].isEmpty
  }

  private var statusItemVisibilityObserver: NSKeyValueObservation?

  func applicationWillFinishLaunching(_ notification: Notification) { // swiftlint:disable:this function_body_length
    #if DEBUG
    if Self.isTesting {
      SPUUpdater(hostBundle: Bundle.main,
                 applicationBundle: Bundle.main,
                 userDriver: SPUStandardUserDriver(hostBundle: Bundle.main, delegate: nil),
                 delegate: nil)
      .automaticallyChecksForUpdates = false
      // Start from a clean slate for the isolated testing preferences.
      UserDefaults.standard.removePersistentDomain(forName: Defaults.Keys.testingSuiteName)
    }
    #endif

    // Bridge FloatingPanel via AppDelegate.
    AppState.shared.appDelegate = self
    FavoritesVault.shared.initialize()

    if !Self.usesPerformanceFixture {
      Clipboard.shared.onNewCopy { History.shared.add($0) }
      Clipboard.shared.start()

      Task {
        for await _ in Defaults.updates(.clipboardCheckInterval, initial: false) {
          Clipboard.shared.restart()
        }
      }
    }

    statusItemVisibilityObserver = observe(\.statusItem.isVisible, options: .new) { _, change in
      if let newValue = change.newValue, Defaults[.showInStatusBar] != newValue {
        Defaults[.showInStatusBar] = newValue
      }
    }

    Task {
      for await value in Defaults.updates(.showInStatusBar) {
        statusItem.isVisible = value
      }
    }

    Task {
      for await value in Defaults.updates(.menuIcon, initial: false) {
        statusItem.button?.image = value.image
      }
    }

    synchronizeMenuIconText()
    Task {
      for await value in Defaults.updates(.showRecentCopyInMenuBar) {
        if value {
          statusItem.button?.title = AppState.shared.menuIconText
        } else {
          statusItem.button?.title = ""
        }
      }
    }

    updateStatusItemAccessibilityLabel()

    Task {
      for await _ in Defaults.updates(.ignoreEvents) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
        updateStatusItemAccessibilityLabel()
      }
    }

    Task {
      for await _ in Defaults.updates(.enabledPasteboardTypes) {
        statusItem.button?.appearsDisabled = isStatusItemDisabled
        updateStatusItemAccessibilityLabel()
      }
    }
  }

  func applicationDidFinishLaunching(_ aNotification: Notification) {
    migrateUserDefaults()
    disableUnusedGlobalHotkeys()

    #if DEBUG
    if Self.usesPerformanceFixture { seedPerformanceFixture() }
    #endif

    panel = FloatingPanel(
      contentRect: NSRect(origin: .zero, size: Defaults[.windowSize]),
      identifier: Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy",
      statusBarButton: statusItem.button,
      onClose: { AppState.shared.popup.reset() }
    ) {
      ContentView()
    }
    #if DEBUG
    // UI tests can open the panel without depending on the machine's menu-bar
    // layout or permission to synthesize a global shortcut.
    if Self.isTesting && CommandLine.arguments.contains("show-on-launch") {
      DispatchQueue.main.async {
        self.panel.open(height: AppState.shared.popup.height, at: .center)
      }
    }
    #endif
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if Self.usesPerformanceFixture {
      if AppState.shared.isEditingFavorites { return true }
      if !panel.isPresented { panel.open(height: AppState.shared.popup.height, at: .center) }
      panel.makeKeyAndOrderFront(nil)
      return true
    }
    panel.toggle(height: AppState.shared.popup.height)
    return true
  }

  #if DEBUG
  private var didRunRetirementStress = false

  @MainActor
  func runRetirementStressIfRequested() async {
    guard Self.usesPerformanceFixture, CommandLine.arguments.contains("retirement-stress"),
          !didRunRetirementStress else { return }
    didRunRetirementStress = true
    let history = History.shared
    let imageData = history.all.first(where: \.hasImage)?.item.imageData
    let savedSize = Defaults[.size]
    defer { Defaults[.size] = savedSize }
    Defaults[.size] = 20
    var departed: [HistoryItemDecorator] = []
    for index in 0..<200 {
      guard !Task.isCancelled else { return }
      let model = HistoryItem()
      Storage.shared.context.insert(model)
      model.title = "Retirement fixture \(index / 2)"
      model.contents = [HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue,
                                          value: Data(model.title.utf8))]
      if (index / 2).isMultiple(of: 3), let imageData {
        model.contents.append(HistoryItemContent(type: NSPasteboard.PasteboardType.png.rawValue, value: imageData))
      }
      let row = history.add(model)
      departed.append(row)
      AppState.shared.navigator.select(item: row)
      row.ensureThumbnailImage()
      if index.isMultiple(of: 7) { history.delete(row) }
      try? Storage.shared.context.save()
      // Retain departing views across a run-loop boundary, just like a SwiftUI diff.
      try? await Task.sleep(for: .milliseconds(100))
      for old in departed.suffix(30) { _ = old.accessibilityLabel; _ = old.previewText }
    }
    NSLog("Maccy retirement stress complete: 200 updates; %d live rows", history.all.count)
    AppState.shared.navigator.select(item: history.items.first)
  }

  @MainActor
  private func seedPerformanceFixture() {
    // Model-only fixtures: never write to the machine-wide pasteboard or production storage.
    Defaults[.size] = 500
    Defaults[.favoriteFolders]["keyboard-fixture"] = "Keyboard QA"
    Defaults[.openPreviewAutomatically] = false
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.systemTeal.setFill()
    NSRect(x: 0, y: 0, width: 2400, height: 1600).fill()
    NSColor.systemOrange.setFill()
    NSRect(x: 200, y: 200, width: 900, height: 800).fill()
    NSGraphicsContext.restoreGraphicsState()
    let data = bitmap.representation(using: .png, properties: [:])!
    for index in 0..<200 {
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.title = String(format: "Performance fixture %03d — 测试条目", index)
      item.contents = [HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue,
                                          value: item.title.data(using: .utf8))]
      if index.isMultiple(of: 3) {
        item.contents.append(HistoryItemContent(type: NSPasteboard.PasteboardType.png.rawValue, value: data))
      }
    }
    try? Storage.shared.context.save()
  }
  #endif

  func applicationWillTerminate(_ notification: Notification) {
    if Defaults[.clearOnQuit] {
      AppState.shared.history.clear()
    }
  }

  private func ensureMigration(key: String, _ action: () -> Void) {
    if Defaults[.migrations][key] != true {
      action()
      Defaults[.migrations][key] = true
    }
  }

  @MainActor
  private func migrateUserDefaults() {
    ensureMigration(key: "2024-07-01-version-2") {
      // Start 2.x from scratch.
      Defaults.reset(.migrations)

      // Inverse hide* configuration keys.
      Defaults[.showFooter] = !UserDefaults.standard.bool(forKey: "hideFooter")
      Defaults[.showSearch] = !UserDefaults.standard.bool(forKey: "hideSearch")
      Defaults[.showTitle] = !UserDefaults.standard.bool(forKey: "hideTitle")
      UserDefaults.standard.removeObject(forKey: "hideFooter")
      UserDefaults.standard.removeObject(forKey: "hideSearch")
      UserDefaults.standard.removeObject(forKey: "hideTitle")
    }

    ensureMigration(key: "2025-07-04-add-jpeg-heic") {
      var types = Defaults[.enabledPasteboardTypes]
      if !types.isDisjoint(with: StorageType.images.types) {
        types.formUnion(StorageType.images.types)
      }
      Defaults[.enabledPasteboardTypes] = types
    }

    ensureMigration(key: "2026-08-12-cleanup-orphaned-history-item-contents") {
      _ = try? Storage.shared.cleanupOrphanedContents()
    }

    ensureMigration(key: "2026-08-31-sanitize-history-item-titles") {
      _ = try? Storage.shared.sanitizeTitles()
    }

    // The following defaults are not used in Maccy 2.x
    // and should be removed in 3.x.
    // - LaunchAtLogin__hasMigrated
    // - avoidTakingFocus
    // - saratovSeparator
    // - maxMenuItemLength
    // - maxMenuItems
  }

  @objc
  private func performStatusItemClick() {
    if let event = NSApp.currentEvent {
      let modifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

      if modifierFlags.contains(.option) {
        Defaults[.ignoreEvents].toggle()

        if modifierFlags.contains(.shift) {
          Defaults[.ignoreOnlyNextEvent] = Defaults[.ignoreEvents]
        }

        return
      }
    }

    panel.toggle(height: AppState.shared.popup.height, at: .statusItem)
  }

  private func synchronizeMenuIconText() {
    _ = withObservationTracking {
      AppState.shared.menuIconText
    } onChange: {
      DispatchQueue.main.async {
        if Defaults[.showRecentCopyInMenuBar] {
          self.statusItem.button?.title = AppState.shared.menuIconText
        }
        self.synchronizeMenuIconText()
      }
    }
  }

  private func disableUnusedGlobalHotkeys() {
    let names: [KeyboardShortcuts.Name] = [.delete, .pin, .togglePreview]
    KeyboardShortcuts.disable(names)

    NotificationCenter.default.addObserver(
      forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
      object: nil,
      queue: nil
    ) { notification in
      if let name = notification.userInfo?["name"] as? KeyboardShortcuts.Name, names.contains(name) {
        KeyboardShortcuts.disable(name)
      }
    }
  }
}
