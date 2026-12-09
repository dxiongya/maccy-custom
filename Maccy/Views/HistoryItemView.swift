import Defaults
import SwiftUI

struct HistoryItemView: View {
  @Bindable var item: HistoryItemDecorator
  var previous: HistoryItemDecorator?
  var next: HistoryItemDecorator?
  var index: Int

  private var selectionAppearance: SelectionAppearance {
    let previousSelected = previous?.isSelected ?? false
    let nextSelected = next?.isSelected ?? false
    switch (previousSelected, nextSelected) {
    case (true, false):
      return .topConnection
    case (false, true):
      return .bottomConnection
    case (true, true):
      return .topBottomConnection
    default:
      return .none
    }
  }

  @Default(.showHexColorSwatch) private var showHexColorSwatch
  @Default(.imageMaxHeight) private var imageMaxHeight
  @Environment(AppState.self) private var appState

  private var colorSwatchImage: NSImage? {
    guard showHexColorSwatch else { return nil }
    return ColorImage.from(item.title)
  }

  private func performSelect() {
    if NSEvent.modifierFlags.contains(.command) && appState.multiSelectionEnabled {
      appState.navigator.addToSelection(item: item)
    } else {
      let flags = NSEvent.ModifierFlags.currentModifierFlags
      Task {
        appState.history.select(item, flags: flags)
      }
    }
  }

  var body: some View {
    HStack(spacing: 0) {
      ListItemView(
        id: item.id,
        selectionId: item.id,
        appIcon: item.applicationImage,
        image: item.thumbnailImage,
        accessoryImage: item.thumbnailImage != nil ? nil : colorSwatchImage,
        attributedTitle: item.attributedTitle,
        shortcuts: item.shortcuts,
        isSelected: item.isSelected,
        selectionIndex: item.multiSelectionIndex,
        selectionAppearance: selectionAppearance,
        accessibilityLabel: item.accessibilityLabel,
        drawsSelectionBackground: false,
        tracksHover: false
      ) {
        Text(verbatim: item.title)
      }
      .accessibilityIdentifier("copy-history-item")
      .buttonAction(performSelect)
      .onAppear {
        item.thumbnailIsVisible = true
        item.ensureThumbnailImage()
      }
      .task(id: [imageMaxHeight, appState.history.imageCacheGeneration]) {
        if item.thumbnailIsVisible { item.ensureThumbnailImage() }
      }
      .onDisappear {
        item.thumbnailIsVisible = false
        item.releaseThumbnailImage()
      }
      .accessibilityAction(named: Text(item.isPinned ? "history_item_unpin_action" : "history_item_pin_action")) {
        appState.history.togglePin(item)
      }
      .accessibilityAction(named: Text("history_item_delete_action")) {
        appState.history.delete(item)
      }
      Button {
        appState.history.togglePin(item)
      } label: {
        ClipboardActionIcon(systemName: item.isPinned ? "pin.fill" : "pin")
          .foregroundStyle(item.isSelected ? Color.white : Color.secondary)
      }
      .buttonStyle(CompactControlButtonStyle())
      .help(item.isPinned ? "Unpin" : "Pin")
      .accessibilityLabel(item.isPinned ? "Unpin" : "Pin")
      FavoriteButton(item: item)
        .padding(.trailing, 4)
    }
    .frame(minHeight: item.hasImage ? CGFloat(imageMaxHeight) + 10 : Popup.itemHeight)
    .background(item.isSelected ? Color.accentColor.opacity(0.8) : .white.opacity(0.001))
    .clipShape(selectionAppearance.rect(cornerRadius: Popup.cornerRadius))
    .id(item.id)
    .hoverSelectionId(item.id)
  }
}
