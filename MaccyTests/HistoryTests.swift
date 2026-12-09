import XCTest
import Defaults
import SwiftData
import Observation
@testable import Maccy

@MainActor
class HistoryTests: XCTestCase { // swiftlint:disable:this type_body_length
  let savedSize = Defaults[.size]
  let savedSortBy = Defaults[.sortBy]
  let savedPinTo = Defaults[.pinTo]
  let savedFolders = Defaults[.favoriteFolders]
  let history = History.shared

  override func setUp() {
    super.setUp()
    history.clearAll()
    history.selectedFolderID = nil
    history.searchQuery = ""
    Defaults.reset(.favoriteFolders)
    Defaults[.size] = 10
    Defaults[.sortBy] = .firstCopiedAt
    Defaults[.pinTo] = .bottom
  }

  override func tearDown() {
    super.tearDown()
    Defaults[.size] = savedSize
    Defaults[.sortBy] = savedSortBy
    Defaults[.pinTo] = savedPinTo
    Defaults[.favoriteFolders] = savedFolders
    history.selectedFolderID = nil
    history.searchQuery = ""
  }

  func testDefaultIsEmpty() {
    XCTAssertEqual(history.items, [])
  }

  func testDeletedRowCanFinishRenderingAfterStorageSave() throws {
    let row = history.add(historyItem("retained row"))
    let original = row.item
    history.delete(row)
    try Storage.shared.context.save()
    // SwiftUI may retain a removed row during a diff/animation or accessibility update.
    XCTAssertFalse(row.item === original, "A removed view must not retain the deleted persistent model")
    XCTAssertFalse(row.hasImage)
    XCTAssertEqual(row.previewText, "retained row")
    XCTAssertFalse(row.accessibilityLabel.isEmpty)
  }

  func testRetiredImageCancelsWorkAndKeepsSafeDisplayMetadata() async throws {
    let model = historyItem("image row")
    let data = try XCTUnwrap(NSImage(named: "StatusBarMenuImage")?.tiffRepresentation)
    model.contents.append(HistoryItemContent(type: NSPasteboard.PasteboardType.tiff.rawValue, value: data))
    let row = history.add(model)
    let firstCopiedAt = model.firstCopiedAt
    row.ensureThumbnailImage()
    let pending = row.thumbnailImageGenerationTask
    AppState.shared.navigator.select(item: row)
    AppState.shared.openKeyboardFavoritePicker()
    history.delete(row)
    await pending?.value
    XCTAssertTrue(row.isRetired)
    XCTAssertTrue(row.hasImage)
    XCTAssertFalse(row.accessibilityLabel.isEmpty)
    XCTAssertEqual(row.item.firstCopiedAt, firstCopiedAt)
    XCTAssertEqual(row.previewText, "image row")
    row.ensureThumbnailImage()
    row.ensurePreviewImage()
    XCTAssertNil(row.thumbnailImageGenerationTask)
    XCTAssertNil(row.previewImageGenerationTask)
    XCTAssertNil(AppState.shared.navigator.leadHistoryItem)
    XCTAssertNil(AppState.shared.keyboardFavoritePicker)
  }

  func testRepeatedTrimmingKeepsRetainedRowsReadableWithoutGrowingStorage() throws {
    Defaults[.size] = 5
    var departed: [HistoryItemDecorator] = []
    for index in 0..<100 {
      departed.append(history.add(historyItem("retained \(index)")))
      try Storage.shared.context.save()
    }
    for (index, row) in departed.enumerated() {
      XCTAssertFalse(row.hasImage)
      XCTAssertEqual(row.previewText, "retained \(index)")
      XCTAssertFalse(row.accessibilityLabel.isEmpty)
      XCTAssertEqual(row.isRetired, index < 95)
    }
    try assertStorageCounts(items: 5, contents: 5)
  }

  func testDuplicateReplacementRetiresOldViewButPreservesNewContents() throws {
    let old = history.add(historyItem("duplicate row"))
    try history.setFavorite(old, folderID: "default")
    let replacement = history.add(historyItem("duplicate row"))
    try Storage.shared.context.save()
    XCTAssertTrue(old.isRetired)
    XCTAssertEqual(old.previewText, "duplicate row")
    XCTAssertEqual(replacement.previewText, "duplicate row")
    XCTAssertEqual(replacement.item.favoriteFolderID, "default")
    XCTAssertFalse(replacement.isRetired)
    try assertStorageCounts(items: 1, contents: 1)
    history.delete(old)
    history.togglePin(old)
    try history.setFavorite(old, folderID: nil)
    XCTAssertEqual(replacement.item.favoriteFolderID, "default")
    try assertStorageCounts(items: 1, contents: 1)
  }

  func testBulkClearRetiresRowsBeforeDeletingTheirBackingData() throws {
    let normal = history.add(historyItem("normal"))
    let saved = history.add(historyItem("favorite"))
    try history.setFavorite(saved, folderID: "default")
    history.clear()
    XCTAssertTrue(normal.isRetired)
    XCTAssertEqual(normal.previewText, "normal")
    XCTAssertFalse(saved.isRetired)
    history.clearAll()
    XCTAssertTrue(saved.isRetired)
    XCTAssertEqual(saved.previewText, "favorite")
    XCTAssertTrue(saved.isFavorite)
    try assertStorageCounts(items: 0, contents: 0)
  }

  func testReloadReusesDecoratorSoDeletionReachesRetainedViews() async throws {
    let old = history.add(historyItem("reload row"))
    try await history.load()
    let reloaded = try XCTUnwrap(history.items.first)
    XCTAssertTrue(old === reloaded)
    history.delete(reloaded)
    XCTAssertTrue(old.isRetired)
    XCTAssertEqual(old.previewText, "reload row")
  }

  func testRetiredRowRemainsReadableAfterOnDiskModelInvalidation() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "Maccy-retirement-\(UUID()).sqlite")
    let config = ModelConfiguration(url: url)
    let container = try ModelContainer(for: HistoryItem.self, configurations: config)
    let context = container.mainContext
    let model = HistoryItem(contents: [HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue,
                                                         value: Data("on disk".utf8))])
    model.title = "on disk"
    context.insert(model)
    try context.save()
    let row = HistoryItemDecorator(model)
    row.retire()
    context.delete(model)
    context.processPendingChanges()
    try context.save()
    XCTAssertNil(row.item.modelContext)
    XCTAssertFalse(row.hasImage)
    XCTAssertEqual(row.previewText, "on disk")
    XCTAssertEqual(row.accessibilityLabel, "on disk")
    XCTAssertEqual(try context.fetchCount(FetchDescriptor<HistoryItem>()), 0)
    XCTAssertEqual(try context.fetchCount(FetchDescriptor<HistoryItemContent>()), 0)
  }

  func testArrowFolderOrderAndBoundaries() {
    Defaults[.favoriteFolders] = ["default": "Default", "z": "Zebra", "a": "Alpha"]
    XCTAssertEqual(History.orderedFavoriteFolderIDs(Defaults[.favoriteFolders]), ["default", "a", "z"])
    history.selectAdjacentFolder(direction: -1)
    XCTAssertNil(history.selectedFolderID)
    for expected in ["default", "a", "z", "z"] {
      history.selectAdjacentFolder(direction: 1)
      XCTAssertEqual(history.selectedFolderID, expected)
    }
    for expected in ["a", "default"] {
      history.selectAdjacentFolder(direction: -1)
      XCTAssertEqual(history.selectedFolderID, expected)
    }
    history.selectAdjacentFolder(direction: -1)
    XCTAssertNil(history.selectedFolderID)
  }

  func testArrowFolderSwitchSelectsFirstAndHandlesEmptyFolder() throws {
    let saved = history.add(historyItem("saved"))
    try history.setFavorite(saved, folderID: "default")
    _ = history.createFavoriteFolder(named: "Empty")
    AppState.shared.navigator.isManualMultiSelect = true
    history.selectAdjacentFolder(direction: 1)
    XCTAssertEqual(history.items, [saved])
    XCTAssertEqual(AppState.shared.navigator.leadHistoryItem, saved)
    XCTAssertTrue(AppState.shared.navigator.isKeyboardNavigating)
    XCTAssertFalse(AppState.shared.navigator.isManualMultiSelect)
    history.selectAdjacentFolder(direction: 1)
    XCTAssertTrue(history.items.isEmpty)
    XCTAssertNil(AppState.shared.navigator.leadHistoryItem)
  }

  func testArrowFolderOrderUpdatesAfterRename() {
    Defaults[.favoriteFolders] = ["default": "Default", "a": "Alpha", "z": "Zebra"]
    XCTAssertTrue(history.renameFavoriteFolder("z", to: "Aardvark"))
    history.selectAdjacentFolder(direction: 1)
    history.selectAdjacentFolder(direction: 1)
    XCTAssertEqual(history.selectedFolderID, "z")
  }

  func testArrowFolderNavigationWithNoFolders() {
    Defaults[.favoriteFolders] = [:]
    history.selectAdjacentFolder(direction: 1)
    history.selectAdjacentFolder(direction: -1)
    XCTAssertNil(history.selectedFolderID)
  }

  func testFolderKeyboardUsesPlainArrowsAndOptionRightForFavorites() throws {
    func event(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
      try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
        timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: keyCode))
    }
    func direction(_ event: NSEvent, query: String = "", editing: Bool = false, marked: Bool = false) -> Int? {
      FavoriteFolderKeyboard.direction(for: event, searchQuery: query, isEditing: editing, hasMarkedText: marked)
    }
    XCTAssertEqual(direction(try event(123)), -1)
    XCTAssertEqual(direction(try event(124)), 1)
    XCTAssertNil(direction(try event(123, [.option])))
    XCTAssertEqual(direction(try event(124, [.function, .numericPad, .capsLock])), 1)
    XCTAssertNil(direction(try event(125)))
    for modifier: NSEvent.ModifierFlags in [.option, .command, .shift, .control, [.option, .shift]] {
      XCTAssertNil(direction(try event(124, modifier)))
    }
    XCTAssertNil(direction(try event(124), query: "搜索"))
    XCTAssertNil(direction(try event(124), editing: true))
    XCTAssertNil(direction(try event(124), marked: true))
    func opens(_ event: NSEvent, query: String = "", editing: Bool = false, marked: Bool = false) -> Bool {
      FavoriteFolderKeyboard.opensFavorite(for: event, searchQuery: query, isEditing: editing, hasMarkedText: marked)
    }
    XCTAssertTrue(opens(try event(124, [.option])))
    XCTAssertTrue(opens(try event(124, [.option, .function, .numericPad, .capsLock])))
    XCTAssertFalse(opens(try event(123, [.option])))
    for modifier: NSEvent.ModifierFlags in [[], .command, .shift, .control, [.option, .shift], [.option, .command]] {
      XCTAssertFalse(opens(try event(124, modifier)))
    }
    XCTAssertFalse(opens(try event(124, [.option]), query: "搜索"))
    XCTAssertFalse(opens(try event(124, [.option]), editing: true))
    XCTAssertFalse(opens(try event(124, [.option]), marked: true))
  }

  func testKeyboardFavoritePickerSaveAndReturnToSelection() throws {
    let app = AppState.shared
    let item = history.add(historyItem("keyboard favorite"))
    history.togglePin(item)
    let pin = item.item.pin
    let folder = try XCTUnwrap(history.createFavoriteFolder(named: "Work"))
    app.navigator.select(item: item)
    app.openKeyboardFavoritePicker()
    let picker = try XCTUnwrap(app.keyboardFavoritePicker)
    XCTAssertEqual(picker.selectedFolderID, "default")
    XCTAssertTrue(app.isEditingFavorites)
    picker.move(direction: 1)
    XCTAssertEqual(picker.selectedFolderID, folder)
    XCTAssertTrue(picker.save())
    app.closeKeyboardFavoritePicker()
    XCTAssertEqual(item.item.favoriteFolderID, folder)
    XCTAssertEqual(item.item.pin, pin)
    XCTAssertEqual(app.navigator.leadHistoryItem, item)
    XCTAssertNil(history.selectedFolderID)
    XCTAssertFalse(app.isEditingFavorites)
    XCTAssertNil(app.keyboardFavoritePicker)
  }

  func testKeyboardFavoritePickerCancellationDoesNotSave() throws {
    let app = AppState.shared
    let item = history.add(historyItem("cancel favorite"))
    app.navigator.select(item: item)
    app.openKeyboardFavoritePicker()
    XCTAssertNotNil(app.keyboardFavoritePicker)
    app.closeKeyboardFavoritePicker()
    XCTAssertNil(item.item.favoriteFolderID)
    XCTAssertEqual(app.navigator.leadHistoryItem, item)
    XCTAssertTrue(app.navigator.isKeyboardNavigating)
  }

  func testKeyboardFavoritePickerStartsAtExistingFolderAndClamps() throws {
    let item = history.add(historyItem("existing favorite"))
    let folder = try XCTUnwrap(history.createFavoriteFolder(named: "Work"))
    try history.setFavorite(item, folderID: folder)
    let picker = KeyboardFavoritePicker(item: item)
    XCTAssertEqual(picker.selectedFolderID, folder)
    picker.move(direction: 1)
    XCTAssertEqual(picker.selectedFolderID, folder)
    picker.move(direction: -1)
    picker.move(direction: -1)
    XCTAssertEqual(picker.selectedFolderID, "default")
  }

  func testKeyboardFavoritePickerIgnoresNoSelectionAndNestedEditors() {
    let app = AppState.shared
    app.navigator.selectWithoutScrolling()
    app.openKeyboardFavoritePicker()
    XCTAssertNil(app.keyboardFavoritePicker)
    let item = history.add(historyItem("editor guard"))
    app.navigator.select(item: item)
    app.isEditingFavorites = true
    app.openKeyboardFavoritePicker()
    XCTAssertNil(app.keyboardFavoritePicker)
    app.isEditingFavorites = false
  }

  func testKeyboardFavoritePickerDoesNotSaveToRemovedFolder() {
    let item = history.add(historyItem("removed folder"))
    let picker = KeyboardFavoritePicker(item: item)
    Defaults[.favoriteFolders] = [:]
    XCTAssertFalse(picker.save())
    XCTAssertNil(item.item.favoriteFolderID)
  }

  func testSavingFavoriteInHistoryDoesNotRebuildRows() throws {
    let item = history.add(historyItem("stable list"))
    let rebuilt = HistoryInvalidationFlag()
    withObservationTracking { _ = history.items } onChange: { rebuilt.mark() }
    try history.setFavorite(item, folderID: "default")
    XCTAssertEqual(history.favoriteCounts["default"], 1)
    // Check this synchronous mutation, without draining unrelated queued load/search tasks.
    XCTAssertFalse(rebuilt.isSet)
  }

  func testUnchangedSearchCommitDoesNotResetScrolledSelection() {
    let item = history.add(historyItem("selected below the top"))
    _ = history.add(historyItem("top"))
    let navigator = AppState.shared.navigator
    navigator.selectWithoutScrolling(item: item)
    navigator.scrollTarget = nil
    let rebuilt = HistoryInvalidationFlag()
    withObservationTracking { _ = history.items } onChange: { rebuilt.mark() }
    // SwiftUI commits the same search string when its field loses focus.
    history.searchQuery = ""
    XCTAssertEqual(navigator.leadHistoryItem, item)
    XCTAssertNil(navigator.scrollTarget)
    XCTAssertFalse(rebuilt.isSet)
  }

  func testFavoriteFocusRoundTripKeepsNonFirstSelectionAndScroll() throws {
    let app = AppState.shared
    let item = history.add(historyItem("scrolled row"))
    let top = history.add(historyItem("top row"))
    app.prepareForPopupOpen()
    XCTAssertTrue(app.activateHistoryList())
    XCTAssertEqual(app.navigator.leadHistoryItem, top)
    app.navigator.selectWithoutScrolling(item: item)
    app.navigator.scrollTarget = nil
    app.openKeyboardFavoritePicker()
    XCTAssertFalse(app.activateHistoryList())
    XCTAssertEqual(app.keyboardFavoritePicker?.item, item)
    app.closeKeyboardFavoritePicker()
    XCTAssertTrue(app.activateHistoryList())
    XCTAssertEqual(app.navigator.leadHistoryItem, item)
    XCTAssertNil(app.navigator.scrollTarget)
    // A real close/reopen still starts from the top as before.
    app.prepareForPopupOpen()
    XCTAssertTrue(app.activateHistoryList())
    XCTAssertEqual(app.navigator.leadHistoryItem, top)
    XCTAssertEqual(app.navigator.scrollTarget, top.id)
  }

  func testFavoritesSurviveClearAndUnpin() throws {
    let favorite = history.add(historyItem("saved snippet"))
    try history.setFavorite(favorite, folderID: "default")
    history.togglePin(favorite)
    history.togglePin(favorite)
    history.add(historyItem("temporary snippet"))
    history.clear()
    XCTAssertEqual(history.all, [favorite])
    XCTAssertFalse(favorite.isPinned)
    XCTAssertTrue(favorite.isFavorite)
    try assertStorageCounts(items: 1, contents: 1)
    history.clearAll()
    try assertStorageCounts(items: 0, contents: 0)
  }

  func testFavoritesSurviveHistoryLimitAndDuplicateCopy() throws {
    Defaults[.size] = 2
    let favorite = history.add(historyItem("saved snippet"))
    try history.setFavorite(favorite, folderID: "default")
    for index in 0..<5 { history.add(historyItem("temporary \(index)")) }
    XCTAssertEqual(history.all.count, 3)
    let duplicate = history.add(historyItem("saved snippet"))
    XCTAssertTrue(duplicate.isFavorite)
    XCTAssertEqual(duplicate.item.favoriteFolderID, "default")
    XCTAssertEqual(history.all.count, 3)
    XCTAssertEqual(history.favoriteCounts["default"], 1)
  }

  func testFolderRenameKeepsMembershipAndRejectsInvalidNames() throws {
    let folder = try XCTUnwrap(history.createFavoriteFolder(named: " Work "))
    let favorite = history.add(historyItem("saved snippet"))
    try history.setFavorite(favorite, folderID: folder)
    XCTAssertEqual(Defaults[.favoriteFolders][folder], "Work")
    XCTAssertNil(history.createFavoriteFolder(named: "work"))
    XCTAssertNil(history.createFavoriteFolder(named: "  "))
    XCTAssertTrue(history.renameFavoriteFolder(folder, to: "Code"))
    XCTAssertFalse(history.renameFavoriteFolder(folder, to: "  "))
    XCTAssertEqual(favorite.item.favoriteFolderID, folder)
    XCTAssertEqual(Defaults[.favoriteFolders][folder], "Code")
    XCTAssertFalse(history.renameFavoriteFolder("default", to: "code"))
  }

  func testFolderFilterIsPreservedDuringSearchAndNewCopies() throws {
    let folder = try XCTUnwrap(history.createFavoriteFolder(named: "Work"))
    let favorite = history.add(historyItem("work snippet"))
    try history.setFavorite(favorite, folderID: folder)
    history.add(historyItem("work elsewhere"))
    history.selectFolder(folder)
    history.searchQuery = "work"
    history.refreshItems()
    history.add(historyItem("work newest"))
    XCTAssertEqual(history.items, [favorite])
    history.togglePin(favorite)
    XCTAssertEqual(history.items, [favorite])
    XCTAssertEqual(history.searchQuery, "work")
    try history.setFavorite(favorite, folderID: "default")
    XCTAssertTrue(history.items.isEmpty)
    history.selectFolder("default")
    XCTAssertEqual(history.items, [favorite])
  }

  func testFavoriteMembershipPersistsAfterReload() async throws {
    let favorite = history.add(historyItem("persist me"))
    try history.setFavorite(favorite, folderID: "default")
    try await history.load()
    let reloaded = try XCTUnwrap(history.all.first)
    XCTAssertEqual(reloaded.item.favoriteFolderID, "default")
    try history.setFavorite(reloaded, folderID: nil)
    XCTAssertFalse(reloaded.isFavorite)
    history.clear()
    try assertStorageCounts(items: 0, contents: 0)
  }

  func testFavoriteColumnPersistsAcrossModelContainers() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let configuration = ModelConfiguration(url: directory.appendingPathComponent("Favorites.sqlite"))
    do {
      let container = try ModelContainer(for: HistoryItem.self, configurations: configuration)
      let item = HistoryItem()
      item.title = "Persistent favorite"
      item.favoriteFolderID = "default"
      container.mainContext.insert(item)
      try container.mainContext.save()
    }
    let reopened = try ModelContainer(for: HistoryItem.self, configurations: configuration)
    let items = try reopened.mainContext.fetch(FetchDescriptor<HistoryItem>())
    XCTAssertEqual(items.first?.favoriteFolderID, "default")
  }

  func testAdding() {
    let first = history.add(historyItem("foo"))
    let second = history.add(historyItem("bar"))
    XCTAssertEqual(history.items, [second, first])
  }

  func testAddingPersistedDuplicate() throws {
    let first = historyItem("foo")
    first.title = "xyz"
    first.application = "iTerm.app"
    history.add(first)
    first.pin = "f"

    let third = historyItem("foo")
    third.application = "Xcode.app"
    let transferredContents = first.contents
    let merged = history.add(third)

    XCTAssertEqual(history.all, [merged])
    XCTAssertEqual(Set(merged.item.contents), Set(transferredContents))
    XCTAssertTrue(merged.item.lastCopiedAt > merged.item.firstCopiedAt)
    XCTAssertEqual(merged.item.numberOfCopies, 2)
    XCTAssertEqual(merged.item.pin, "f")
    XCTAssertEqual(merged.item.title, "xyz")
    XCTAssertEqual(merged.item.application, "iTerm.app")
    try assertStorageCounts(items: 1, contents: 1)
  }

  func testAddingUnsavedDuplicate() throws {
    guard #available(macOS 15.0, *) else {
      throw XCTSkip("Incoming history items are inserted before add on macOS 14")
    }

    let first = historyItem("foo")
    first.title = "xyz"
    first.application = "iTerm.app"
    history.add(first)
    first.pin = "f"

    let second = historyItem("foo", persisted: false)
    second.application = "Xcode.app"
    let transferredContents = first.contents
    let merged = history.add(second)

    XCTAssertEqual(history.all, [merged])
    XCTAssertEqual(Set(merged.item.contents), Set(transferredContents))
    XCTAssertTrue(merged.item.lastCopiedAt > merged.item.firstCopiedAt)
    XCTAssertEqual(merged.item.numberOfCopies, 2)
    XCTAssertEqual(merged.item.pin, "f")
    XCTAssertEqual(merged.item.title, "xyz")
    XCTAssertEqual(merged.item.application, "iTerm.app")
    try assertStorageCounts(items: 1, contents: 1)
  }

  func testAddingItemThatIsSupersededByExisting() throws {
    let firstContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.rtf.rawValue,
        value: "two".data(using: .utf8)!
      )
    ]
    let firstItem = HistoryItem()
    Storage.shared.context.insert(firstItem)
    firstItem.application = "Maccy.app"
    firstItem.contents = firstContents
    firstItem.title = firstItem.generateTitle()
    history.add(firstItem)

    let secondContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      )
    ]
    let secondItem = HistoryItem()
    Storage.shared.context.insert(secondItem)
    secondItem.application = "Maccy.app"
    secondItem.contents = secondContents
    secondItem.title = secondItem.generateTitle()
    let second = history.add(secondItem)

    XCTAssertEqual(history.items, [second])
    XCTAssertEqual(Set(history.items[0].item.contents), Set(firstContents))
    try assertStorageCounts(items: 1, contents: firstContents.count)
  }

  func testAddingItemWithDifferentModifiedType() {
    let firstContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: "1".data(using: .utf8)!
      )
    ]
    let firstItem = HistoryItem()
    Storage.shared.context.insert(firstItem)
    firstItem.contents = firstContents
    history.add(firstItem)

    let secondContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)!
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.modified.rawValue,
        value: "2".data(using: .utf8)!
      )
    ]
    let secondItem = HistoryItem()
    Storage.shared.context.insert(secondItem)
    secondItem.contents = secondContents
    let second = history.add(secondItem)

    XCTAssertEqual(history.items, [second])
    XCTAssertEqual(Set(history.items[0].item.contents), Set(firstContents))
  }

  func testAddingItemFromMaccy() {
    let firstContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)
      )
    ]
    let first = HistoryItem()
    Storage.shared.context.insert(first)
    first.application = "Xcode.app"
    first.contents = firstContents
    history.add(first)

    let secondContents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: "one".data(using: .utf8)
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fromMaccy.rawValue,
        value: "".data(using: .utf8)
      )
    ]
    let second = HistoryItem()
    Storage.shared.context.insert(second)
    second.application = "Maccy.app"
    second.contents = secondContents
    let secondDecorator = history.add(second)

    XCTAssertEqual(history.items, [secondDecorator])
    XCTAssertEqual(history.items[0].item.application, "Xcode.app")
    XCTAssertEqual(Set(history.items[0].item.contents), Set(firstContents))
  }

  func testModifiedAfterCopying() {
    history.add(historyItem("foo"))

    let modifiedItem = historyItem("bar")
    modifiedItem.contents.append(HistoryItemContent(
      type: NSPasteboard.PasteboardType.modified.rawValue,
      value: String(Clipboard.shared.changeCount).data(using: .utf8)
    ))
    let modifiedItemDecorator = history.add(modifiedItem)

    XCTAssertEqual(history.items, [modifiedItemDecorator])
    XCTAssertEqual(history.items[0].text, "bar")
  }

  func testClearingUnpinned() throws {
    let pinned = history.add(historyItem("foo"))
    pinned.togglePin()
    history.add(historyItem("bar"))
    let orphan = HistoryItemContent(
      type: NSPasteboard.PasteboardType.string.rawValue,
      value: "orphan".data(using: .utf8)
    )
    Storage.shared.context.insert(orphan)
    try Storage.shared.context.save()

    history.clear()

    XCTAssertEqual(history.items, [pinned])
    try assertStorageCounts(items: 1, contents: 1)
  }

  func testClearingAll() throws {
    history.add(historyItem("foo"))
    let pinned = history.add(historyItem("bar"))
    pinned.togglePin()
    Storage.shared.context.insert(HistoryItemContent(
      type: NSPasteboard.PasteboardType.string.rawValue,
      value: "orphan".data(using: .utf8)
    ))
    try Storage.shared.context.save()

    history.clearAll()

    XCTAssertEqual(history.items, [])
    try assertStorageCounts(items: 0, contents: 0)
  }

  func testMaxSize() throws {
    var items: [HistoryItemDecorator] = []
    for index in 0...10 {
      items.append(history.add(historyItem(String(index))))
    }

    XCTAssertEqual(history.items.count, 10)
    XCTAssertTrue(history.items.contains(items[10]))
    XCTAssertFalse(history.items.contains(items[0]))
    try assertStorageCounts(items: 10, contents: 10)
  }

  func testMaxSizeIgnoresPinned() {
    var items: [HistoryItemDecorator] = []

    let item = history.add(historyItem("0"))
    items.append(item)
    item.togglePin()

    for index in 1...11 {
      items.append(history.add(historyItem(String(index))))
    }

    XCTAssertEqual(history.items.count, 11)
    XCTAssertTrue(history.items.contains(items[10]))
    XCTAssertTrue(history.items.contains(items[0]))
    XCTAssertFalse(history.items.contains(items[1]))
  }

  func testMaxSizeIsChanged() {
    var items: [HistoryItemDecorator] = []
    for index in 0...10 {
      items.append(history.add(historyItem(String(index))))
    }
    Defaults[.size] = 5
    history.add(historyItem("11"))

    XCTAssertEqual(history.items.count, 5)
    XCTAssertTrue(history.items.contains(items[10]))
    XCTAssertFalse(history.items.contains(items[5]))
  }

  func testReaddingBottomMostPinnedItemAtFullCapacity() {
    // Regression test for a crash when re-copying (invoking) the bottom-most
    // pinned item while history is at full capacity and pins are sorted to the
    // bottom. The stale insert index used to trap with an out-of-bounds insert.
    // Issue link: https://github.com/p0deje/Maccy/issues/1466
    // `pinTo` is restored to its default value(.top) in `tearDown`.
    Defaults[.pinTo] = .bottom

    // Pin an item; `history.togglePin` re-sorts `all`, so with `.bottom` the
    // pinned item ends up as the last element.
    let pinned = history.add(historyItem("pinned"))
    history.togglePin(pinned)

    // Fill unpinned history to full capacity.
    for index in 0..<Defaults[.size] {
      history.add(historyItem(String(index)))
    }

    XCTAssertEqual(history.all.last, pinned)

    // Re-copy the pinned item. It is detected as a duplicate, removed and
    // re-inserted while `limitHistorySize` trims an exceeding unpinned item.
    // Before the fix this inserted at a stale, out-of-bounds index and crashed.
    let readded = history.add(historyItem("pinned"))

    XCTAssertTrue(history.all.contains(readded))
    XCTAssertEqual(history.all.filter(\.isPinned).count, 1)
  }

  func testRemoving() throws {
    let foo = history.add(historyItem("foo"))
    let bar = history.add(historyItem("bar"))
    history.delete(foo)
    XCTAssertEqual(history.items, [bar])
    try assertStorageCounts(items: 1, contents: 1)
  }

  func testCleaningUpOrphanedContents() throws {
    let live = history.add(historyItem("live"))
    let liveContent = live.item.contents[0]
    for value in ["orphan-1", "orphan-2"] {
      Storage.shared.context.insert(HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      ))
    }
    try Storage.shared.context.save()

    XCTAssertEqual(try Storage.shared.cleanupOrphanedContents(), 2)
    XCTAssertEqual(try Storage.shared.cleanupOrphanedContents(), 0)
    XCTAssertEqual(live.item.contents, [liveContent])
    try assertStorageCounts(items: 1, contents: 1)
  }

  private func assertStorageCounts(
    items: Int,
    contents: Int,
    orphaned: Int = 0,
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws {
    let context = Storage.shared.context
    context.processPendingChanges()
    try context.save()
    XCTAssertEqual(
      try context.fetchCount(FetchDescriptor<HistoryItem>()),
      items,
      file: file,
      line: line
    )
    XCTAssertEqual(
      try context.fetchCount(FetchDescriptor<HistoryItemContent>()),
      contents,
      file: file,
      line: line
    )
    XCTAssertEqual(
      try context.fetchCount(FetchDescriptor<HistoryItemContent>(
        predicate: #Predicate { $0.item == nil }
      )),
      orphaned,
      file: file,
      line: line
    )
  }

  private func historyItem(_ value: String, persisted: Bool = true) -> HistoryItem {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    if persisted {
      Storage.shared.context.insert(item)
    }
    item.contents = contents
    item.numberOfCopies = 1
    item.title = item.generateTitle()

    return item
  }
}

private final class HistoryInvalidationFlag: @unchecked Sendable {
  private let lock = NSLock()
  private var value = false
  func mark() { lock.withLock { value = true } }
  var isSet: Bool { lock.withLock { value } }
}
