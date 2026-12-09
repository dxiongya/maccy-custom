import Sauce
import Defaults
import SwiftUI

struct KeyHandlingView<Content: View>: View {
  @Binding var searchQuery: String
  @FocusState.Binding var searchFocused: Bool
  @ViewBuilder let content: () -> Content

  @Environment(AppState.self) private var appState
  @State private var folderKeyMonitor: Any?

  var body: some View {
    content()
      .onAppear {
        guard folderKeyMonitor == nil else { return }
        // The focused search field consumes horizontal arrows before a parent onKeyPress.
        // Intercept only this panel's shortcuts; all text editing remains native.
        folderKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .scrollWheel]) { event in
          guard let panel = appState.appDelegate?.panel,
                event.window === panel, NSApp.keyWindow === panel,
                NSApp.characterPickerWindow == nil else { return event }
          if [.keyDown, .leftMouseDown, .scrollWheel].contains(event.type),
             appState.history.selectedFolderID != nil || appState.navigator.leadHistoryItem?.item.vaultID != nil {
            guard FavoritesVault.shared.touch() else { return nil }
          }
          guard event.type == .keyDown || event.type == .keyUp else { return event }
          let isReturn = event.keyCode == Key.return.QWERTYKeyCode || event.keyCode == Key.keypadEnter.QWERTYKeyCode
          if event.type == .keyUp {
            if isReturn { appState.suppressFavoriteReturnRepeat = false }
            return event
          }
          if isReturn && appState.suppressFavoriteReturnRepeat {
            if event.isARepeat { return nil }
            appState.suppressFavoriteReturnRepeat = false
          }
          let input = panel.firstResponder as? NSTextInputClient
          let editor = panel.firstResponder as? NSTextView
          guard editor == nil || (searchFocused && editor?.string.isEmpty == true) else { return event }
          if FavoriteFolderKeyboard.opensFavorite(for: event, searchQuery: searchQuery,
            isEditing: appState.isEditingFavorites, hasMarkedText: input?.hasMarkedText() ?? false),
             appState.navigator.leadHistoryItem != nil {
            if !event.isARepeat { appState.openKeyboardFavoritePicker() }
            return nil
          }
          guard let direction = FavoriteFolderKeyboard.direction(for: event,
            searchQuery: searchQuery, isEditing: appState.isEditingFavorites,
            hasMarkedText: input?.hasMarkedText() ?? false) else { return event }
          appState.history.selectAdjacentFolder(direction: direction)
          return nil
        }
      }
      .onDisappear {
        if let folderKeyMonitor { NSEvent.removeMonitor(folderKeyMonitor) }
        folderKeyMonitor = nil
        appState.closeKeyboardFavoritePicker()
      }
      .onKeyPress { _ in
        guard !appState.isEditingFavorites else { return .ignored }
        // Unfortunately, key presses don't allow access to
        // key code and don't properly work with multiple inputs,
        // so pressing ⌘, on non-English layout doesn't open
        // preferences. Stick to NSEvent to fix this behavior.

        if searchFocused {
          // Ignore input when candidate window is open
          // https://stackoverflow.com/questions/73677444/how-to-detect-the-candidate-window-when-using-japanese-keyboard
          if let inputClient = NSApp.keyWindow?.firstResponder as? NSTextInputClient,
             inputClient.hasMarkedText() {
            return .ignored
          }
        }

        switch KeyChord(NSApp.currentEvent) {
        case .clearHistory:
          if let item = appState.footer.items.first(where: { $0.title == "clear" }),
             item.confirmation != nil,
             let suppressConfirmation = item.suppressConfirmation {
            if suppressConfirmation.wrappedValue {
              item.action()
            } else {
              item.showConfirmation = true
            }
            return .handled
          } else {
            return .ignored
          }
        case .clearHistoryAll:
          if let item = appState.footer.items.first(where: { $0.title == "clear_all" }),
             item.confirmation != nil,
             let suppressConfirmation = item.suppressConfirmation {
            if suppressConfirmation.wrappedValue {
              item.action()
            } else {
              item.showConfirmation = true
            }
            return .handled
          } else {
            return .ignored
          }
        case .clearSearch:
          searchQuery = ""
          return .handled
        case .deleteCurrentItem:
          if appState.navigator.pasteStackSelected {
            appState.removePasteStack()
          } else {
            appState.deleteSelection()
          }
          return .handled
        case .deleteOneCharFromSearch:
          searchFocused = true
          _ = searchQuery.popLast()
          return .handled
        case .deleteLastWordFromSearch:
          searchFocused = true
          let newQuery = searchQuery.split(separator: " ").dropLast().joined(separator: " ")
          if newQuery.isEmpty {
            searchQuery = ""
          } else {
            searchQuery = "\(newQuery) "
          }

          return .handled
        case .moveToNext:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }

          appState.navigator.highlightNext()
          return .handled
        case .moveToLast:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }

          appState.navigator.highlightLast()
          return .handled
        case .moveToPrevious:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }

          appState.navigator.highlightPrevious()
          return .handled
        case .moveToFirst:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }

          appState.navigator.highlightFirst()
          return .handled
        case .extendToNext:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToNext()
          return .handled
        case .extendToLast:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToLast()
          return .handled
        case .extendToPrevious:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToPrevious()
          return .handled
        case .extendToFirst:
          guard NSApp.characterPickerWindow == nil else {
            return .ignored
          }
          guard AppState.shared.multiSelectionEnabled else {
            return .ignored
          }
          appState.navigator.extendHighlightToFirst()
          return .handled
        case .openPreferences:
          appState.openPreferences()
          return .handled
        case .pinOrUnpin:
          appState.togglePin()
          return .handled
        case .selectCurrentItem:
          appState.select(flags: .currentModifierFlags)
          return .handled
        case .close:
          appState.popup.close()
          return .handled
        case .togglePreview:
          appState.preview.togglePreview()
          return .handled
        default:
          ()
        }

        if let item = appState.history.pressedShortcutItem {
          appState.navigator.select(item: item)
          Task {
            try? await Task.sleep(for: .milliseconds(50))
            appState.history.select(item, flags: .currentModifierFlags)
          }
          return .handled
        }

        return .ignored
      }
  }
}

enum FavoriteFolderKeyboard {
  static func opensFavorite(for event: NSEvent, searchQuery: String,
                           isEditing: Bool, hasMarkedText: Bool) -> Bool {
    event.type == .keyDown && searchQuery.isEmpty && !isEditing && !hasMarkedText
      && modifiers(event) == [.option] && event.keyCode == Key.rightArrow.QWERTYKeyCode
  }

  private static func modifiers(_ event: NSEvent) -> NSEvent.ModifierFlags {
    event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
  }

  static func direction(for event: NSEvent, searchQuery: String,
                        isEditing: Bool, hasMarkedText: Bool) -> Int? {
    guard event.type == .keyDown, searchQuery.isEmpty, !isEditing, !hasMarkedText else { return nil }
    guard modifiers(event).isEmpty else { return nil }
    switch event.keyCode {
    case Key.leftArrow.QWERTYKeyCode: return -1
    case Key.rightArrow.QWERTYKeyCode: return 1
    default: return nil
    }
  }
}
