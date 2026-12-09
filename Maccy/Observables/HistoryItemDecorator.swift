import AppKit.NSWorkspace
import Defaults
import Foundation
import Observation
import Sauce

@Observable
class HistoryItemDecorator: Identifiable, Hashable, HasVisibility {
  static func == (lhs: HistoryItemDecorator, rhs: HistoryItemDecorator) -> Bool {
    return lhs.id == rhs.id
  }

  static var previewImageSize: NSSize { NSScreen.forPopup?.visibleFrame.size ?? NSSize(width: 2048, height: 1536) }
  static var thumbnailImageSize: NSSize { NSSize(width: 340, height: Defaults[.imageMaxHeight]) }

  let id = UUID()

  // Let SwiftUI observe the model directly. Recursive withObservationTracking
  // bridges kept registering reads and retained old model graphs over long sessions.
  var title: String {
    get { item.title }
    set { item.title = newValue }
  }
  var attributedTitle: AttributedString?

  var isVisible: Bool = true
  var selectionIndex: Int = -1
  var isSelected: Bool {
    return selectionIndex != -1
  }
  private var assignedShortcuts: [KeyShortcut] = []
  var shortcuts: [KeyShortcut] {
    get {
      if let pin = item.pin { return KeyShortcut.create(character: pin) }
      return assignedShortcuts
    }
    set { assignedShortcuts = newValue }
  }

  var application: String? { cachedApplication }

  @ObservationIgnored private lazy var cachedApplication: String? = {
    if item.universalClipboard {
      return "iCloud"
    }

    guard let bundle = item.application,
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
    else {
      return nil
    }

    return url.deletingPathExtension().lastPathComponent
  }()

  var hasImage: Bool { retiredHasImage ?? item.hasImage }
  private var retiredHasImage: Bool?
  private var retiredPreviewText: String?

  @ObservationIgnored var previewImageGenerationTask: Task<Void, Never>?
  @ObservationIgnored var thumbnailImageGenerationTask: Task<Void, Never>?
  @ObservationIgnored var thumbnailIsVisible = false
  var imageDimensions: NSSize?
  var previewImage: NSImage?
  var previewText: String {
    retiredPreviewText ?? item.previewableText
  }
  var thumbnailImage: NSImage?
  var applicationImage: ApplicationImage

  // 10k characters seems to be more than enough on large displays
  var text: String { previewText.shortened(to: 10_000) }

  var isPinned: Bool { item.pin != nil }
  var isUnpinned: Bool { item.pin == nil }
  var isFavorite: Bool { item.favoriteFolderID != nil }
  var isDisposable: Bool { !isPinned && !isFavorite }

  func hash(into hasher: inout Hasher) {
    // We need to hash title and attributedTitle, so SwiftUI knows it needs to update the view if they chage
    hasher.combine(id)
    hasher.combine(title)
    hasher.combine(attributedTitle)
  }

  private(set) var item: HistoryItem
  private(set) var isRetired = false

  @MainActor
  func useVaultSnapshot(_ snapshot: HistoryItem) {
    cleanupImages()
    item = snapshot
    title = snapshot.title
    attributedTitle = nil
  }

  @MainActor
  func scrubVaultDisplay() {
    cleanupImages()
    item.retireFromStorage()
    item.contents = []
    item.title = ""; item.note = ""; item.application = nil; item.pin = nil; item.favoriteFolderID = nil
    title = ""; attributedTitle = nil; cachedApplication = nil
    imageDimensions = nil; shortcuts = []; selectionIndex = -1
    isRetired = true
    retiredHasImage = false; retiredPreviewText = ""
  }

  @MainActor
  func retire() {
    guard !isRetired else { return }
    retiredHasImage = item.hasImage
    retiredPreviewText = item.previewableText.shortened(to: 10_000)
    // A departing row needs display metadata only, not TIFF/HTML blobs or an
    // uninserted SwiftData parent/child graph with inverse relationships.
    let snapshot = item.displaySnapshot(includeContents: false)
    cleanupImages()
    item.retireFromStorage()
    isRetired = true
    item = snapshot
  }
  
  var multiSelectionIndex: Int? {
    guard selectionIndex >= 0, AppState.shared.navigator.isMultiSelectInProgress else {
      return nil
    }
    return selectionIndex
  }
  
  // Describe the complete item independently of its potentially truncated visual content.
  var accessibilityLabel: String {
    var parts: [String] = []
    if hasImage {
      if let size = imageDimensions {
        parts.append(String(format: NSLocalizedString("history_item_image_accessibility_label_no_app", comment: ""), Int(size.width), Int(size.height)))
      } else {
        parts.append(NSLocalizedString("history_item_image_accessibility_generic", comment: ""))
      }
    } else {
      parts.append(title)
    }
    if let application = application {
      parts.append(application)
    }
    if isPinned {
      parts.append(NSLocalizedString("history_item_pinned_accessibility_value", comment: ""))
    }
    if let index = multiSelectionIndex {
      parts.append(String(format: NSLocalizedString("history_item_selected_accessibility_value", comment: ""), index + 1, AppState.shared.navigator.selection.count))
    }
    return parts.joined(separator: ", ")
  }

  init(_ item: HistoryItem, shortcuts: [KeyShortcut] = []) {
    self.item = item
    self.applicationImage = ApplicationImageCache.shared.getImage(item: item)
    self.assignedShortcuts = shortcuts

  }

  @MainActor
  func ensureThumbnailImage() {
    guard !isRetired, thumbnailImage == nil, thumbnailImageGenerationTask == nil,
          let source = item.displayImageSource else { return }
    let size = Self.thumbnailImageSize
    let scale = NSScreen.forPopup?.backingScaleFactor ?? 2
    thumbnailImageGenerationTask = Task { [weak self] in
      let result = await HistoryImageRenderer.shared.render(source, fitting: size, scale: scale)
      guard !Task.isCancelled, let self else { return }
      if let result {
        self.thumbnailImage = NSImage(cgImage: result.image, size: result.pointSize)
        self.imageDimensions = result.pixelSize
      }
      self.thumbnailImageGenerationTask = nil
    }
  }

  @MainActor
  func ensurePreviewImage() {
    guard !isRetired, previewImage == nil, previewImageGenerationTask == nil,
          let source = item.displayImageSource else { return }
    let scale = NSScreen.forPopup?.backingScaleFactor ?? 2
    // Match the preview pane, capped at 2560 physical pixels per axis even on
    // large external displays. Original clipboard bytes remain untouched.
    let screen = Self.previewImageSize
    let size = NSSize(width: min(screen.width, max(200, Defaults[.previewWidth]), 2560 / scale),
                      height: min(screen.height, 2560 / scale))
    previewImageGenerationTask = Task { [weak self] in
      let result = await HistoryImageRenderer.shared.render(source, fitting: size, scale: scale)
      guard !Task.isCancelled, let self else { return }
      if let result {
        self.previewImage = NSImage(cgImage: result.image, size: result.pointSize)
        self.imageDimensions = result.pixelSize
      }
      self.previewImageGenerationTask = nil
    }
  }

  @MainActor
  func asyncGetPreviewImage() async -> NSImage? {
    if let image = previewImage {
      return image
    }
    // Rapid pointer movement should update selection immediately, but need not decode every preview passed over.
    try? await Task.sleep(for: .milliseconds(80))
    guard !Task.isCancelled else { return nil }
    ensurePreviewImage()
    _ = await previewImageGenerationTask?.result
    return previewImage
  }

  @MainActor
  func releasePreviewImage() {
    previewImageGenerationTask?.cancel()
    previewImageGenerationTask = nil
    previewImage = nil
  }

  @MainActor
  func releaseThumbnailImage() {
    thumbnailImageGenerationTask?.cancel()
    thumbnailImageGenerationTask = nil
    thumbnailImage = nil
  }

  @MainActor
  func cleanupImages() {
    thumbnailImageGenerationTask?.cancel()
    previewImageGenerationTask?.cancel()
    thumbnailImageGenerationTask = nil
    previewImageGenerationTask = nil
    thumbnailImage = nil
    previewImage = nil
    item.clearDecodedImageCache()
  }

  @MainActor
  func sizeImages() async {
    ensureThumbnailImage()
    ensurePreviewImage()
    await thumbnailImageGenerationTask?.value
    await previewImageGenerationTask?.value
  }

  func highlight(_ query: String, _ ranges: [Range<String.Index>]) {
    guard !query.isEmpty, !title.isEmpty else {
      attributedTitle = nil
      return
    }

    var attributedString = AttributedString(title.shortened(to: 500))
    for range in ranges {
      if let lowerBound = AttributedString.Index(range.lowerBound, within: attributedString),
         let upperBound = AttributedString.Index(range.upperBound, within: attributedString) {
        switch Defaults[.highlightMatch] {
        case .bold:
          attributedString[lowerBound..<upperBound].font = .bold(.body)()
        case .italic:
          attributedString[lowerBound..<upperBound].font = .italic(.body)()
        case .underline:
          attributedString[lowerBound..<upperBound].underlineStyle = .single
        default:
          attributedString[lowerBound..<upperBound].backgroundColor = .findHighlightColor
          attributedString[lowerBound..<upperBound].foregroundColor = .black
        }
      }
    }

    attributedTitle = attributedString
  }

  @MainActor
  func togglePin() {
    guard !isRetired else { return }
    if item.pin != nil {
      item.pin = nil
    } else {
      let pin = HistoryItem.randomAvailablePin
      item.pin = pin
    }
  }

}
