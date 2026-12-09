// Standalone regression checks against production models/decorators. The stubs
// replace app services only: no NSApplication, UI, clipboard or production store.
import AppKit
import Defaults
import Observation
import Sauce
import SwiftData

enum KeyChord {
  static let deleteKey: Key? = nil
  static let pinKey: Key? = nil
  static let previewKey: Key? = nil
}
struct StorageType {
  static let images = StorageType(types: [.png, .tiff, .jpeg, .heic])
  let types: [NSPasteboard.PasteboardType]
}
extension Defaults.Keys {
  static let imageMaxHeight = Key<Int>("imageMaxHeight", default: 40)
  static let previewWidth = Key<CGFloat>("previewWidth", default: 400)
  static let showSpecialSymbols = Key<Bool>("showSpecialSymbols", default: false)
  static let highlightMatch = Key<HighlightMatch>("highlightMatch", default: .bold)
}
extension NSScreen { static var forPopup: NSScreen? { nil } }
protocol HasVisibility { var isVisible: Bool { get set } }
struct KeyShortcut: Equatable {
  var key: String
  static func create(character: String) -> [Self] { [.init(key: character)] }
}
final class History {
  static let shared = History()
  var all: [HistoryItemDecorator] = []
}
final class AppState {
  static let shared = AppState()
  let navigator = Navigator()
  struct Navigator {
    let isMultiSelectInProgress = false
    let selection: [Int] = []
  }
}

@main
enum MemorySmoke {
  @MainActor
  static func main() async throws {
    if CommandLine.arguments.count == 2 {
      // Caller supplies only a disposable SQLite .backup, never the live store.
      let url = URL(fileURLWithPath: CommandLine.arguments[1])
      precondition(url.lastPathComponent == "Storage-migration-check.sqlite")
      let container = try ModelContainer(for: HistoryItem.self, VaultConfiguration.self,
        configurations: ModelConfiguration(url: url))
      let items = try container.mainContext.fetchCount(FetchDescriptor<HistoryItem>())
      let contents = try container.mainContext.fetchCount(FetchDescriptor<HistoryItemContent>())
      try container.mainContext.save()
      print("PASS: copied store opened with current schema; \(items) items, \(contents) contents")
      return
    }
    // The same source must pass after removing manual Observation bridges:
    // direct model edits invalidate the decorator read, including external edits.
    let model = HistoryItem()
    model.title = "before"
    let row = HistoryItemDecorator(model)
    let titleChanged = DispatchSemaphore(value: 0)
    withObservationTracking { _ = row.title } onChange: { titleChanged.signal() }
    model.title = "after"
    precondition(titleChanged.wait(timeout: .now()) == .success && row.title == "after")
    let pinChanged = DispatchSemaphore(value: 0)
    withObservationTracking { _ = row.shortcuts } onChange: { pinChanged.signal() }
    model.pin = "b"
    precondition(pinChanged.wait(timeout: .now()) == .success && row.shortcuts.first?.key == "b")

    let container = try ModelContainer(for: HistoryItem.self,
      configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = container.mainContext
    weak var departedModel: HistoryItem?
    weak var departedRow: HistoryItemDecorator?
    for index in 0..<300 {
      autoreleasepool {
        let item = HistoryItem(contents: [HistoryItemContent(type: "public.tiff",
          value: Data(repeating: UInt8(index % 255), count: 256 * 1024))])
        item.title = "fixture \(index)"
        context.insert(item)
        let decorator = HistoryItemDecorator(item)
        decorator.retire()
        precondition(decorator.hasImage)
        precondition(decorator.item.contents.isEmpty, "Departing rows must not retain payload graphs")
        precondition(decorator.previewText == "fixture \(index)")
        precondition(!decorator.accessibilityLabel.isEmpty)
        departedModel = decorator.item
        departedRow = decorator
        context.delete(item)
      }
    }
    try context.save()
    precondition(departedRow == nil, "Departing decorator must deallocate")
    precondition(departedModel == nil, "Lightweight departing model must deallocate")
    let remaining = try context.fetchCount(FetchDescriptor<HistoryItem>())
    precondition(remaining == 0)

    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400, pixelsHigh: 1600,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let data = bitmap.representation(using: .png, properties: [:])!
    let imageRow = HistoryItemDecorator(HistoryItem(contents: [HistoryItemContent(type: "public.png", value: data)]))
    imageRow.ensureThumbnailImage()
    await imageRow.thumbnailImageGenerationTask?.value
    precondition(imageRow.thumbnailImage != nil)
    imageRow.cleanupImages()
    precondition(imageRow.thumbnailImage == nil && imageRow.previewImage == nil)
    imageRow.ensureThumbnailImage()
    await imageRow.thumbnailImageGenerationTask?.value
    precondition(imageRow.thumbnailImage != nil, "Thumbnails must reload after panel cache release")
    imageRow.cleanupImages()
    imageRow.item.contents = []
    print("PASS: direct observation, 300 retired payload releases, image cleanup/reload; no UI or user data touched")
  }
}
