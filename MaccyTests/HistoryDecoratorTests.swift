import XCTest
import Defaults
import Observation
@testable import Maccy

@MainActor
class HistoryItemDecoratorTests: XCTestCase {
  let boldFont = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)
  let savedHighlightMatch = Defaults[.highlightMatch]
  let savedImageMaxHeight = Defaults[.imageMaxHeight]

  var firstCopiedAt: Date! {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
    return formatter.date(from: "2020/07/10 12:31:34")
  }

  var lastCopiedAt: Date! {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
    return formatter.date(from: "2020/07/10 12:41:34")
  }

  override func setUp() {
    super.setUp()
    Defaults[.highlightMatch] = .bold
    Defaults[.imageMaxHeight] = 40
  }

  override func tearDown() {
    super.tearDown()
    Defaults[.imageMaxHeight] = savedImageMaxHeight
    Defaults[.highlightMatch] = savedHighlightMatch
  }

  func testString() {
    let title = "foo"
    let itemDecorator = historyItemDecorator(title)
    XCTAssertEqual(itemDecorator.title, title)
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testMotionPolicyKeepsKeyboardAndReducedMotionImmediate() {
    XCTAssertEqual(InterfaceMotion.duration(0.2, reduceMotion: false, keyboard: false), 0.2)
    XCTAssertEqual(InterfaceMotion.duration(0.2, reduceMotion: true, keyboard: false), 0)
    XCTAssertEqual(InterfaceMotion.duration(0.2, reduceMotion: false, keyboard: true), 0)
    XCTAssertEqual(InterfaceMotion.duration(0.2, reduceMotion: true, keyboard: true), 0)
    XCTAssertLessThanOrEqual(InterfaceMotion.pressDuration, 0.16)
    XCTAssertLessThanOrEqual(InterfaceMotion.feedbackDuration, 0.2)
    XCTAssertLessThanOrEqual(InterfaceMotion.previewDuration, 0.3)
  }

  func testRTF() {
    let rtf = NSAttributedString(string: "foo").rtf(
      from: NSRange(0...2),
      documentAttributes: [:]
    )
    let itemDecorator = historyItemDecorator(rtf, .rtf)
    XCTAssertEqual(itemDecorator.title, "foo")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testHTML() {
    let html = "<a href='#'>foo</a>".data(using: .utf8)
    let itemDecorator = historyItemDecorator(html, .html)
    XCTAssertEqual(itemDecorator.title, "foo")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testImage() async {
    let image = NSImage(named: "StatusBarMenuImage")!
    let itemDecorator = historyItemDecorator(image)
    await itemDecorator.sizeImages()
    XCTAssertEqual(itemDecorator.title, "")
    XCTAssertEqual(itemDecorator.previewImage!.size, image.size)
    XCTAssertEqual(itemDecorator.thumbnailImage!.size, image.size)
  }

  // We also need to add test for image with width bigger than max width.
  func testImageWithHeightBiggerThanMaxHeight() async {
    let image = NSImage(named: "NSApplicationIcon")!
    let itemDecorator = historyItemDecorator(image)
    await itemDecorator.sizeImages()
    XCTAssertEqual(itemDecorator.thumbnailImage!.size, NSSize(width: 40, height: 40))
  }

  func testThumbnailUsesBoundedEagerBitmapAndCanReloadAfterCleanup() async throws {
    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2400,
      pixelsHigh: 1600, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    let model = HistoryItem()
    Storage.shared.context.insert(model)
    model.contents = [HistoryItemContent(type: NSPasteboard.PasteboardType.png.rawValue, value: data)]
    let decorator = HistoryItemDecorator(model)
    XCTAssertTrue(decorator.hasImage)
    decorator.ensureThumbnailImage()
    await decorator.thumbnailImageGenerationTask?.value
    let image = try XCTUnwrap(decorator.thumbnailImage)
    let raster = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    XCTAssertLessThanOrEqual(raster.height, 120)
    XCTAssertEqual(image.size.height, 40)
    XCTAssertEqual(decorator.imageDimensions, NSSize(width: 2400, height: 1600))
    XCTAssertNil(decorator.previewImage)
    decorator.cleanupImages()
    XCTAssertNil(decorator.thumbnailImageGenerationTask)
    XCTAssertNil(decorator.previewImageGenerationTask)
    decorator.ensureThumbnailImage()
    await decorator.thumbnailImageGenerationTask?.value
    XCTAssertNotNil(decorator.thumbnailImage)
  }

  func testCancelledImageTaskCanBeReplaced() async {
    let decorator = historyItemDecorator(NSImage(named: "StatusBarMenuImage")!)
    decorator.ensureThumbnailImage()
    let cancelled = decorator.thumbnailImageGenerationTask
    decorator.cleanupImages()
    decorator.ensureThumbnailImage()
    await cancelled?.value
    await decorator.thumbnailImageGenerationTask?.value
    XCTAssertNotNil(decorator.thumbnailImage)
  }

  func testUnselectedRowDoesNotObserveOtherRowsSelection() {
    let navigator = AppState.shared.navigator
    let untouched = historyItemDecorator("untouched")
    let first = historyItemDecorator("first")
    let second = historyItemDecorator("second")
    navigator.selectWithoutScrolling(item: first)
    let invalidated = expectation(description: "Unselected row must not invalidate")
    invalidated.isInverted = true
    withObservationTracking {
      XCTAssertNil(untouched.multiSelectionIndex)
    } onChange: {
      invalidated.fulfill()
    }
    navigator.selectWithoutScrolling(item: second)
    wait(for: [invalidated], timeout: 0.05)
    navigator.selectWithoutScrolling()
  }

  func testRepeatedHoverDoesNotRewriteSelectionOrScroll() {
    let navigator = AppState.shared.navigator
    let item = historyItemDecorator("same row")
    navigator.selectWithoutScrolling(item: item)
    navigator.scrollTarget = nil
    let changed = expectation(description: "Same-row hover must be a no-op")
    changed.isInverted = true
    withObservationTracking {
      _ = navigator.selection
      _ = item.selectionIndex
    } onChange: {
      changed.fulfill()
    }
    for _ in 0..<100 { navigator.selectWithoutScrolling(item: item) }
    XCTAssertEqual(navigator.selectionCount, 1)
    XCTAssertNil(navigator.scrollTarget)
    wait(for: [changed], timeout: 0.05)
    navigator.selectWithoutScrolling()
  }

  func testSelectionCountAndIndicesSurviveMultiSelection() {
    let navigator = AppState.shared.navigator
    let first = historyItemDecorator("first")
    let second = historyItemDecorator("second")
    navigator.selectWithoutScrolling(item: first)
    navigator.addToSelection(item: second)
    XCTAssertEqual(navigator.selectionCount, 2)
    XCTAssertEqual(first.multiSelectionIndex, 0)
    XCTAssertEqual(second.multiSelectionIndex, 1)
    navigator.selectWithoutScrolling(item: second)
    XCTAssertEqual(navigator.selectionCount, 1)
    XCTAssertFalse(first.isSelected)
    XCTAssertEqual(second.selectionIndex, 0)
    navigator.selectWithoutScrolling()
  }

  func testThrottlerDoesNotDelayFirstCall() async {
    let throttler = Throttler(minimumDelay: 1)
    let fired = expectation(description: "First invocation executes immediately")
    throttler.throttle { fired.fulfill() }
    await fulfillment(of: [fired], timeout: 0.5)
    throttler.cancel()
  }

  func testThrottlerCoalescesRapidUpdates() async {
    let throttler = Throttler(minimumDelay: 0.1)
    let first = expectation(description: "First invocation")
    throttler.throttle { first.fulfill() }
    await fulfillment(of: [first], timeout: 0.5)
    let obsolete = expectation(description: "Superseded invocation")
    obsolete.isInverted = true
    let latest = expectation(description: "Latest invocation")
    throttler.throttle { obsolete.fulfill() }
    throttler.throttle { latest.fulfill() }
    await fulfillment(of: [latest, obsolete], timeout: 0.3)
    throttler.cancel()
  }

  func testFile() {
    let url = URL(fileURLWithPath: "/tmp/foo.bar")
    let itemDecorator = historyItemDecorator(url)
    XCTAssertEqual(itemDecorator.title, "file:///tmp/foo.bar")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testFileWithEscapedChars() {
    let url = URL(fileURLWithPath: "/tmp/产品培训/产品培训.txt")
    let itemDecorator = historyItemDecorator(url)
    XCTAssertEqual(itemDecorator.title, "file:///tmp/产品培训/产品培训.txt")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testItemWithoutData() {
    let itemDecorator = historyItemDecorator(nil)
    XCTAssertEqual(itemDecorator.title, "")
    XCTAssertNil(itemDecorator.previewImage)
    XCTAssertNil(itemDecorator.thumbnailImage)
  }

  func testUnpinnedByDefault() {
    let itemDecorator = historyItemDecorator("foo")
    XCTAssertNil(itemDecorator.item.pin)
    XCTAssertFalse(itemDecorator.isPinned)
  }

  func testPin() {
    let itemDecorator = historyItemDecorator("foo")
    itemDecorator.togglePin()
    XCTAssertNotNil(itemDecorator.item.pin)
    XCTAssertTrue(itemDecorator.isPinned)
  }

  func testUnpin() {
    let itemDecorator = historyItemDecorator("foo")
    itemDecorator.togglePin()
    itemDecorator.togglePin()
    XCTAssertNil(itemDecorator.item.pin)
    XCTAssertFalse(itemDecorator.isPinned)
  }

  func testHighlight() {
    let itemDecorator = historyItemDecorator("foo bar baz")
    itemDecorator.highlight("random", [
      range(from: 1, to: 2, in: itemDecorator),
      range(from: 8, to: 10, in: itemDecorator)
    ])
    var expectedTitle = AttributedString("foo bar baz")
    expectedTitle[expectedTitle.range(of: "oo")!].font = .bold(.body)()
    expectedTitle[expectedTitle.range(of: "baz")!].font = .bold(.body)()
    XCTAssertEqual(itemDecorator.attributedTitle, expectedTitle)
    itemDecorator.highlight("", [])
    XCTAssertEqual(itemDecorator.attributedTitle, nil)
  }

  private func historyItemDecorator(
    _ value: String?,
    application: String? = "com.apple.finder"
  ) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value?.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = application
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt

    return HistoryItemDecorator(item)
  }

  private func historyItemDecorator(
    _ value: Data?,
    _ type: NSPasteboard.PasteboardType
  ) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: type.rawValue,
        value: value
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = "com.apple.finder"
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = 2

    return HistoryItemDecorator(item)
  }

  private func historyItemDecorator(_ value: NSImage) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.tiff.rawValue,
        value: value.tiffRepresentation!
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = "com.apple.finder"
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = 2

    return HistoryItemDecorator(item)
  }

  private func historyItemDecorator(_ value: URL) -> HistoryItemDecorator {
    let contents = [
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.fileURL.rawValue,
        value: value.dataRepresentation
      ),
      HistoryItemContent(
        type: NSPasteboard.PasteboardType.string.rawValue,
        value: value.lastPathComponent.data(using: .utf8)
      )
    ]
    let item = HistoryItem()
    Storage.shared.context.insert(item)
    item.contents = contents
    item.title = item.generateTitle()
    item.application = "com.apple.finder"
    item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt
    item.numberOfCopies = 2

    return HistoryItemDecorator(item)
  }

  // swiftlint:disable:next identifier_name
  private func range(from: Int, to: Int, in item: HistoryItemDecorator) -> Range<String.Index> {
    let startIndex = item.title.startIndex
    let lowerBound = item.title.index(startIndex, offsetBy: from)
    let upperBound = item.title.index(startIndex, offsetBy: to + 1)

    return lowerBound..<upperBound
  }
}
