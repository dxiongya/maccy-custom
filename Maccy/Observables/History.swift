// swiftlint:disable file_length
import AppKit.NSRunningApplication
import Defaults
import Foundation
import Logging
import Observation
import Sauce
import Settings
import SwiftData

@Observable
class History: ItemsContainer { // swiftlint:disable:this type_body_length
  static let shared = History()
  let logger = Logger(label: "org.p0deje.Maccy")

  var items: [HistoryItemDecorator] = []
  var pasteStack: PasteStack?
  var selectedFolderID: String?
  var favoriteCounts: [String: Int] = [:]
  var imageCacheGeneration = 0

  var scopedItems: [HistoryItemDecorator] {
    guard let selectedFolderID else { return all }
    return all.filter { $0.item.favoriteFolderID == selectedFolderID }
  }

  func refreshItems() {
    refreshFavoriteCounts()
    updateItems(search.search(string: searchQuery, within: scopedItems))
    AppState.shared.popup.needsResize = true
  }

  private func refreshFavoriteCounts() {
    let counts = all.reduce(into: [String: Int]()) { counts, item in
      if let id = item.item.favoriteFolderID { counts[id, default: 0] += 1 }
    }
    if counts != favoriteCounts { favoriteCounts = counts }
  }

  @MainActor
  func selectFolder(_ id: String?) {
    if id != nil, FavoritesVault.shared.isEnabled {
      guard FavoritesVault.shared.touch() else { FavoritesVault.shared.requestUnlock(); return }
    }
    selectedFolderID = id
    refreshItems()
    AppState.shared.navigator.select(item: items.first)
  }

  static func orderedFavoriteFolderIDs(_ folders: [String: String]) -> [String] {
    folders.keys.sorted {
      if $0 == "default" { return $1 != "default" }
      if $1 == "default" { return false }
      let comparison = (folders[$0] ?? "").localizedStandardCompare(folders[$1] ?? "")
      return comparison == .orderedSame ? $0 < $1 : comparison == .orderedAscending
    }
  }

  @MainActor
  func selectAdjacentFolder(direction: Int) {
    guard direction == -1 || direction == 1 else { return }
    if FavoritesVault.shared.isEnabled && FavoritesVault.shared.isLocked {
      if direction == 1 { FavoritesVault.shared.requestUnlock() }
      return
    }
    let tabs: [String?] = [nil] + Self.orderedFavoriteFolderIDs(FavoritesVault.shared.folderNames).map { Optional($0) }
    let current = tabs.firstIndex(of: selectedFolderID) ?? 0
    let next = min(max(current + direction, 0), tabs.count - 1)
    guard tabs[next] != selectedFolderID else { return }
    let navigator = AppState.shared.navigator
    navigator.hoverSelectionWhileKeyboardNavigating = nil
    navigator.isKeyboardNavigating = true
    navigator.isManualMultiSelect = false
    selectFolder(tabs[next])
  }

  @MainActor
  func setFavorite(_ item: HistoryItemDecorator, folderID: String?, note: String? = nil) throws {
    guard !item.isRetired, all.contains(item) else { return }
    guard !FavoritesVault.shared.isBusy else { throw VaultFailure.busy }
    if FavoritesVault.shared.isEnabled {
      guard let folderID else { throw VaultFailure.plaintextExport }
      try FavoritesVault.shared.save(item, folder: folderID, note: note ?? item.item.note)
      sessionLog.removeValues { $0.vaultID != nil }
      return
    }
    if let folderID, FavoritesVault.shared.folderNames[folderID] == nil { return }
    let previous = item.item.favoriteFolderID
    let previousNote = item.item.note
    item.item.favoriteFolderID = folderID
    if let note { item.item.note = note }
    do {
      try Storage.shared.context.save()
    } catch {
      item.item.favoriteFolderID = previous
      item.item.note = previousNote
      throw error
    }
    if selectedFolderID == nil {
      // Saving from History does not alter its rows or order. Avoid re-searching,
      // reassigning every shortcut and animating the entire list on each save.
      refreshFavoriteCounts()
    } else {
      refreshItems()
    }
    if !items.contains(item) {
      AppState.shared.navigator.select(item: items.first)
    }
  }

  @MainActor
  @discardableResult
  func createFavoriteFolder(named name: String) -> String? {
    guard !FavoritesVault.shared.isBusy, FavoritesVault.shared.canAccess else { return nil }
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    var folders = FavoritesVault.shared.folderNames
    guard !name.isEmpty, !folders.values.contains(where: {
      $0.localizedCaseInsensitiveCompare(name) == .orderedSame
    }) else { return nil }
    let id = UUID().uuidString
    folders[id] = name
    do {
      if FavoritesVault.shared.isEnabled { try FavoritesVault.shared.updateFolders(folders) }
      else { Defaults[.favoriteFolders] = folders }
    } catch { FavoritesVault.shared.lastError = error.localizedDescription; return nil }
    return id
  }

  @MainActor
  func renameFavoriteFolder(_ id: String, to name: String) -> Bool {
    guard !FavoritesVault.shared.isBusy, FavoritesVault.shared.canAccess else { return false }
    var folders = FavoritesVault.shared.folderNames
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard folders[id] != nil, !name.isEmpty,
          !folders.contains(where: {
            $0.key != id && $0.value.localizedCaseInsensitiveCompare(name) == .orderedSame
          }) else { return false }
    folders[id] = name
    do {
      if FavoritesVault.shared.isEnabled { try FavoritesVault.shared.updateFolders(folders) }
      else { Defaults[.favoriteFolders] = folders }
    } catch { FavoritesVault.shared.lastError = error.localizedDescription; return false }
    return true
  }

  var pinnedItems: [HistoryItemDecorator] { items.filter(\.isPinned) }
  var unpinnedItems: [HistoryItemDecorator] { items.filter(\.isUnpinned) }

  var searchQuery: String = "" {
    didSet {
      // The search field can commit its unchanged text when a popover takes focus.
      // That is not a new search and must not reset selection or scroll the list.
      guard searchQuery != oldValue else { return }
      throttler.throttle { [self] in
        refreshItems()

        if searchQuery.isEmpty {
          AppState.shared.navigator.select(item: unpinnedItems.first ?? pinnedItems.first)
        } else {
          AppState.shared.navigator.highlightFirst()
        }

        AppState.shared.popup.needsResize = true
      }
    }
  }

  var pressedShortcutItem: HistoryItemDecorator? {
    guard let event = NSApp.currentEvent else {
      return nil
    }

    let modifierFlags = event.modifierFlags
      .intersection(.deviceIndependentFlagsMask)
      .subtracting(.capsLock)

    guard HistoryItemAction(modifierFlags) != .unknown else {
      return nil
    }

    let key = Sauce.shared.key(for: Int(event.keyCode))
    return items.first { $0.shortcuts.contains(where: { $0.key == key }) }
  }

  private let search = Search()
  private let sorter = Sorter()
  private let throttler = Throttler(minimumDelay: 0.2)

  @ObservationIgnored
  private var sessionLog: [Int: HistoryItem] = [:]

  @MainActor
  func releaseImagesWhenHidden() {
    all.forEach { $0.cleanupImages() }
    sessionLog.removeValues { model in !all.contains { $0.item === model } }
  }

  // The distinction between `all` and `items` is the following:
  // - `all` stores all history items, even the ones that are currently hidden by a search
  // - `items` stores only visible history items, updated during a search
  @ObservationIgnored
  var all: [HistoryItemDecorator] = []

  init() {
    Task {
      for await _ in Defaults.updates(.pasteByDefault, initial: false) {
        updateShortcuts()
      }
    }

    Task {
      for await _ in Defaults.updates(.sortBy, initial: false) {
        try? await load()
      }
    }

    Task {
      for await _ in Defaults.updates(.pinTo, initial: false) {
        try? await load()
      }
    }

    Task {
      for await _ in Defaults.updates(.showSpecialSymbols, initial: false) {
        for item in items {
          await updateTitle(item: item, title: item.item.generateTitle())
        }
      }
    }

    Task {
      for await _ in Defaults.updates(.imageMaxHeight, initial: false) {
        for item in items {
          await item.cleanupImages()
        }
      }
    }
  }

  @MainActor
  func load() async throws {
    FavoritesVault.shared.initialize()
    let descriptor = FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.vaultID == nil })
    let results = try Storage.shared.context.fetch(descriptor)
    // Keep one live decorator per model, including rows retained by SwiftUI/preview.
    let existing = Dictionary(uniqueKeysWithValues: all.map { ($0.item.persistentModelID, $0) })
    all = sorter.sort(results).map { existing[$0.persistentModelID] ?? HistoryItemDecorator($0) }
    synchronizeVaultItems()
    refreshItems()

    limitHistorySize(to: Defaults[.size])

    updateShortcuts()
    // Ensure that panel size is proper *after* loading all items.
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  private func limitHistorySize(to maxSize: Int) {
    let unpinned = all.filter(\.isDisposable)
    if unpinned.count >= maxSize {
      unpinned[maxSize...].forEach(delete)
    }
  }

  @MainActor
  func insertIntoStorage(_ item: HistoryItem) throws {
    guard item.vaultID == nil else { throw VaultFailure.locked }
    logger.info("Inserting clipboard item")
    Storage.shared.context.insert(item)
    Storage.shared.context.processPendingChanges()
    try? Storage.shared.context.save()
  }

  @discardableResult
  @MainActor
  func add(_ item: HistoryItem) -> HistoryItemDecorator {
    if #available(macOS 15.0, *) {
      try? History.shared.insertIntoStorage(item)
    } else {
      // On macOS 14 the history item needs to be inserted into storage directly after creating it.
      // It was already inserted after creation in Clipboard.swift
    }

    var removedItemIndex: Int?
    if let existingHistoryItem = findSimilarItem(item) {
      removedItemIndex = all.firstIndex(where: { $0.item == existingHistoryItem })
      if let removedItemIndex { cleanup(all[removedItemIndex]) }
      if isModified(item) == nil {
        transferContents(from: existingHistoryItem, to: item)
      }
      item.firstCopiedAt = existingHistoryItem.firstCopiedAt
      item.numberOfCopies += existingHistoryItem.numberOfCopies
      item.pin = existingHistoryItem.pin
      item.favoriteFolderID = existingHistoryItem.favoriteFolderID
      item.note = existingHistoryItem.note
      item.title = existingHistoryItem.title
      if !item.fromMaccy {
        item.application = existingHistoryItem.application
      }
      logger.info("Removing duplicate item '\(item.title)'")
      sessionLog = sessionLog.mapValues { $0 === existingHistoryItem ? item : $0 }
      deleteFromStorage(existingHistoryItem)
      if let removedItemIndex {
        all.remove(at: removedItemIndex)
      }
    } else {
      Task {
        Notifier.notify(body: item.title, sound: .write)
      }
    }

    // Remove exceeding items. Do this after the item is added to avoid removing something
    // if a duplicate was found as then the size already stayed the same.
    let isDisposable = item.pin == nil && item.favoriteFolderID == nil
    limitHistorySize(to: Defaults[.size] - (isDisposable ? 1 : 0))

    sessionLog[Clipboard.shared.changeCount] = item
    // Change-count aliases exist only for recent clipboard modifications.
    if sessionLog.count > 512 {
      let oldest = sessionLog.keys.sorted().prefix(sessionLog.count - 512)
      for change in oldest { sessionLog.removeValue(forKey: change) }
    }

    var itemDecorator: HistoryItemDecorator
    if let pin = item.pin {
      itemDecorator = HistoryItemDecorator(item, shortcuts: KeyShortcut.create(character: pin))
      if let removedItemIndex {
        // If pin to bottom -> last element should be inserted to the removedItemIndex - 1
        // Or to the last all array place.
        all.insert(itemDecorator, at: min(removedItemIndex, all.count))
      }
    } else {
      itemDecorator = HistoryItemDecorator(item)

      let sortedItems = sorter.sort(all.map(\.item) + [item])
      if let index = sortedItems.firstIndex(of: item) {
        all.insert(itemDecorator, at: index)
      }

      items = all
      updateUnpinnedShortcuts()
      AppState.shared.popup.needsResize = true
    }

    refreshItems()
    return itemDecorator
  }

  @MainActor
  private func withLogging(_ msg: String, _ block: () throws -> Void) rethrows {
    func dataCounts() -> String {
      let historyItemCount = try? Storage.shared.context.fetchCount(FetchDescriptor<HistoryItem>())
      let historyContentCount = try? Storage.shared.context.fetchCount(FetchDescriptor<HistoryItemContent>())
      return "HistoryItem=\(historyItemCount ?? 0) HistoryItemContent=\(historyContentCount ?? 0)"
    }

    logger.info("\(msg) Before: \(dataCounts())")
    try? block()
    logger.info("\(msg) After: \(dataCounts())")
  }

  @MainActor
  func clear() {
    guard !FavoritesVault.shared.isBusy else { return }
    withLogging("Clearing history") {
      all.forEach { item in
        if item.isDisposable {
          cleanup(item)
        }
      }
      all.removeAll(where: \.isDisposable)
      sessionLog.removeValues { $0.pin == nil && $0.favoriteFolderID == nil && $0.vaultID == nil }
      refreshItems()

      try? Storage.shared.context.transaction {
        let candidates = try Storage.shared.context.fetch(FetchDescriptor<HistoryItem>(
          predicate: #Predicate { $0.pin == nil && $0.favoriteFolderID == nil }))
        for model in candidates where model.vaultID == nil { deleteFromStorage(model) }
        try? Storage.shared.context.delete(
          model: HistoryItemContent.self,
          where: #Predicate { $0.item?.pin == nil && $0.item?.favoriteFolderID == nil }
        )
      }
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
    }

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func clearAll() {
    guard !FavoritesVault.shared.isBusy else { return }
    // "Clear all" must not silently erase an inaccessible encrypted collection.
    // Encrypted favorites are deleted individually, after authentication.
    withLogging("Clearing all history") {
      all.filter { $0.item.vaultID == nil }.forEach { item in
        cleanup(item)
      }
      all.removeAll { $0.item.vaultID == nil }
      sessionLog.removeAll()
      items = all
      favoriteCounts = [:]

      do {
        let context = Storage.shared.context
        try context.transaction {
          // Bulk deletion cannot remove children with live inverse relationships.
          try context.delete(
            model: HistoryItemContent.self,
            where: #Predicate { $0.item == nil }
          )
          try context.delete(model: HistoryItem.self, where: #Predicate { $0.vaultID == nil })
          try context.delete(model: HistoryItemContent.self, where: #Predicate { $0.item?.vaultID == nil })
        }
      } catch {
        logger.error("Failed to clear storage: \(String(reflecting: error))")
      }
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
      refreshItems()
    }

    Clipboard.shared.clear()
    AppState.shared.popup.close()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  func delete(_ item: HistoryItemDecorator?) {
    guard let item, !item.isRetired, !FavoritesVault.shared.isBusy else { return }
    if item.item.vaultID != nil {
      do { try FavoritesVault.shared.delete(item) }
      catch { FavoritesVault.shared.lastError = error.localizedDescription }
      return
    }

    let model = item.item
    cleanup(item)
    all.removeAll { $0 == item }
    items.removeAll { $0 == item }
    sessionLog.removeValues { $0 === model }
    withLogging("Removing history item") {
      deleteFromStorage(model)
      Storage.shared.context.processPendingChanges()
      try? Storage.shared.context.save()
    }

    refreshItems()
    Task {
      AppState.shared.popup.needsResize = true
    }
  }

  @MainActor
  private func transferContents(from existingItem: HistoryItem, to newItem: HistoryItem) {
    deleteContents(of: newItem)
    newItem.contents = existingItem.contents
    existingItem.contents = []
  }

  @MainActor
  private func deleteFromStorage(_ item: HistoryItem) {
    item.retireFromStorage()
    deleteContents(of: item)
    Storage.shared.context.delete(item)
  }

  @MainActor
  private func deleteContents(of item: HistoryItem) {
    let contents = item.contents
    item.contents = []
    contents.forEach(Storage.shared.context.delete)
  }

  @MainActor
  private func cleanup(_ item: HistoryItemDecorator) {
    item.retire()
    let app = AppState.shared
    if app.navigator.selection.items.contains(item) {
      app.navigator.selectWithoutScrolling()
    }
    if app.keyboardFavoritePicker?.item.id == item.id {
      app.closeKeyboardFavoritePicker()
    }
    pasteStack?.items.removeAll { $0.id == item.id }
  }

  @MainActor
  func select(_ item: HistoryItemDecorator?, flags modifierFlags: NSEvent.ModifierFlags) {
    guard let item, !item.isRetired else {
      return
    }
    guard !FavoritesVault.shared.isBusy else { return }
    if item.item.vaultID != nil && !FavoritesVault.shared.touch() { return }

    if modifierFlags.isEmpty {
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
      if Defaults[.pasteByDefault] {
        Clipboard.shared.paste()
      }
    } else {
      switch HistoryItemAction(modifierFlags) {
      case .copy:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item)
      case .paste:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item)
        Clipboard.shared.paste()
      case .pasteWithoutFormatting:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item, removeFormatting: true)
        Clipboard.shared.paste()
      case .unknown:
        return
      }
    }

    Task {
      searchQuery = ""
    }
  }

  @MainActor
  func startPasteStack(selection: inout Selection<HistoryItemDecorator>, flags modifierFlags: NSEvent.ModifierFlags) {
    guard AppState.shared.multiSelectionEnabled else { return }
    guard let item = selection.first else { return }
    PasteStack.initializeIfNeeded()

    let stack = PasteStack(items: selection.items, modifierFlags: modifierFlags)
    pasteStack = stack

    logger.info("Initialising PasteStack with \(stack.items.count) items")
    logger.info("Copying \(item.item.title) from PasteStack")

    if modifierFlags.isEmpty {
      AppState.shared.popup.close()
      Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
    } else {
      switch HistoryItemAction(modifierFlags) {
      case .copy:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item)
      case .paste:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item)
      case .pasteWithoutFormatting:
        AppState.shared.popup.close()
        Clipboard.shared.copy(item.item, removeFormatting: true)
        Clipboard.shared.paste()
      case .unknown:
        return
      }
    }

    Task {
      searchQuery = ""
    }
  }

  func handlePasteStack() {
    guard let stack = pasteStack else {
      return
    }

    guard let pasted = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.info("PasteStack pasted \(pasted.item.title)")

    stack.items.removeFirst()

    guard let item = stack.items.first else {
      pasteStack = nil
      logger.info("PasteStack is empty")
      return
    }

    logger.info("Copying \(item.item.title) from PasteStack. \(stack.items.count) items remaining in stack.")

    Task {
      if stack.modifierFlags.isEmpty {
        await Clipboard.shared.copy(item.item, removeFormatting: Defaults[.removeFormattingByDefault])
      } else {
        switch HistoryItemAction(stack.modifierFlags) {
        case .copy:
          await Clipboard.shared.copy(item.item)
        case .paste:
          await Clipboard.shared.copy(item.item)
        case .pasteWithoutFormatting:
          await Clipboard.shared.copy(item.item, removeFormatting: true)
        case .unknown:
          return
        }
      }
    }
  }

  func interruptPasteStack() {
    guard pasteStack != nil else {
      return
    }
    logger.info("Interrupting PasteStack")
    pasteStack = nil
  }

  @MainActor
  func togglePin(_ item: HistoryItemDecorator?) {
    guard let item, !item.isRetired, !FavoritesVault.shared.isBusy else { return }
    if item.item.vaultID != nil && !FavoritesVault.shared.touch() { return }

    let previousPin = item.item.pin
    item.togglePin()
    if item.item.vaultID != nil {
      do { try FavoritesVault.shared.saveMetadata(item) }
      catch { item.item.pin = previousPin; FavoritesVault.shared.lastError = error.localizedDescription; return }
    }

    let sortedItems = sorter.sort(all.map(\.item))
    if let currentIndex = all.firstIndex(of: item),
       let newIndex = sortedItems.firstIndex(of: item.item) {
      all.remove(at: currentIndex)
      all.insert(item, at: newIndex)
    }

    try? Storage.shared.context.save()
    refreshItems()
    updateUnpinnedShortcuts()
    if item.isUnpinned {
      AppState.shared.navigator.scrollTarget = item.id
    }
  }

  @MainActor
  private func findSimilarItem(_ item: HistoryItem) -> HistoryItem? {
    if let duplicate = all.first(where: { $0.item.vaultID == nil && $0.item != item && $0.item.supersedes(item) }) {
      return duplicate.item
    }

    return isModified(item)
  }

  private func isModified(_ item: HistoryItem) -> HistoryItem? {
    if let modified = item.modified, sessionLog.keys.contains(modified) {
      return sessionLog[modified]
    }

    return nil
  }

  private func updateItems(_ newItems: [Search.SearchResult]) {
    items = newItems.map { result in
      let item = result.object
      item.highlight(searchQuery, result.ranges)

      return item
    }

    updateUnpinnedShortcuts()
  }

  private func updateShortcuts() {
    for item in pinnedItems {
      if let pin = item.item.pin {
        item.shortcuts = KeyShortcut.create(character: pin)
      }
    }

    updateUnpinnedShortcuts()
  }

  @MainActor
  private func updateTitle(item: HistoryItemDecorator, title: String) {
    guard item.item.vaultID == nil else { return }
    item.title = title
    item.item.title = title
  }

  @MainActor
  func synchronizeVaultItems() {
    let vault = FavoritesVault.shared
    let retainedIDs = Set(vault.unlockedItems.map(\.id))
    for row in all where row.item.vaultID != nil && !retainedIDs.contains(row.id) {
      row.scrubVaultDisplay()
    }
    all.removeAll { $0.item.vaultID != nil || $0.isRetired }
    all.append(contentsOf: vault.unlockedItems)
    let order = sorter.sort(all.map(\.item))
    let decorators = Dictionary(uniqueKeysWithValues: all.map { ($0.item.persistentModelID, $0) })
    all = order.compactMap { decorators[$0.persistentModelID] }
    sessionLog.removeValues { $0.vaultID != nil }
    if let selectedFolderID, vault.folderNames[selectedFolderID] == nil { self.selectedFolderID = nil }
    if let selected = AppState.shared.navigator.leadHistoryItem, selected.isRetired {
      AppState.shared.navigator.selectWithoutScrolling()
    }
    refreshItems()
  }

  private func updateUnpinnedShortcuts() {
    let visibleUnpinnedItems = unpinnedItems.filter(\.isVisible)
    for item in visibleUnpinnedItems {
      item.shortcuts = []
    }

    var index = 1
    for item in visibleUnpinnedItems.prefix(9) {
      item.shortcuts = KeyShortcut.create(character: String(index))
      index += 1
    }
  }
}
