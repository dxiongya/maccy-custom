import Defaults
import SwiftUI

@Observable
class KeyboardFavoritePicker {
  let item: HistoryItemDecorator
  var selectedFolderID: String?
  var error: String?

  var folderIDs: [String] { History.orderedFavoriteFolderIDs(FavoritesVault.shared.folderNames) }

  init(item: HistoryItemDecorator) {
    self.item = item
    let ids = History.orderedFavoriteFolderIDs(FavoritesVault.shared.folderNames)
    selectedFolderID = item.item.favoriteFolderID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
  }

  func move(direction: Int) {
    let ids = folderIDs
    guard !ids.isEmpty else { selectedFolderID = nil; return }
    let index = ids.firstIndex(of: selectedFolderID ?? "") ?? 0
    selectedFolderID = ids[min(max(index + direction, 0), ids.count - 1)]
  }

  @MainActor
  func save() -> Bool {
    guard let selectedFolderID, folderIDs.contains(selectedFolderID),
          AppState.shared.history.all.contains(item) else { return false }
    do {
      try AppState.shared.history.setFavorite(item, folderID: selectedFolderID)
      return true
    } catch {
      self.error = String(localized: "Could not save. Please try again.")
      return false
    }
  }
}

// Adapted from emilkowalski/skills: immediate functional navigation, small local
// feedback, fast ease-out, no layout-wide animation or motion-library dependency.
enum InterfaceMotion {
  static let pressDuration = 0.12
  static let feedbackDuration = 0.16
  static let previewDuration = 0.20

  static var isKeyboardInput: Bool {
    NSApp.currentEvent.map { [.keyDown, .keyUp, .flagsChanged].contains($0.type) } ?? false
  }

  static func duration(_ duration: Double, reduceMotion: Bool, keyboard: Bool) -> Double {
    reduceMotion || keyboard ? 0 : duration
  }

  static func easeOut(_ duration: Double) -> Animation {
    .timingCurve(0.23, 1, 0.32, 1, duration: duration)
  }

  static var feedback: Animation? {
    isKeyboardInput ? nil : easeOut(feedbackDuration)
  }
}

struct CompactControlButtonStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    let spatial = !reduceMotion && !InterfaceMotion.isKeyboardInput
    configuration.label
      .scaleEffect(configuration.isPressed && spatial ? 0.97 : 1)
      .opacity(configuration.isPressed ? 0.8 : 1)
      // Press feedback starts on mouse-down; only the release eases back.
      .animation(configuration.isPressed || InterfaceMotion.isKeyboardInput
        ? nil : InterfaceMotion.easeOut(InterfaceMotion.pressDuration), value: configuration.isPressed)
  }
}

// Keep row and preview actions at the same optical size and hit-target size.
struct ClipboardActionIcon: View {
  let systemName: String

  var body: some View {
    Image(systemName: systemName)
      .font(.system(size: 12, weight: .regular))
      .imageScale(.medium)
      .contentTransition(.opacity)
      .animation(InterfaceMotion.feedback, value: systemName)
      .frame(width: 24, height: 24)
      .contentShape(Rectangle())
  }
}

struct FavoriteButton: View {
  let item: HistoryItemDecorator
  var location = "row"
  @State private var isPresented = false
  @State private var restoreFocus = false

  private var presentation: Binding<Bool> {
    Binding(get: {
      isPresented || (location == "row" && AppState.shared.keyboardFavoritePicker?.item.id == item.id)
    }, set: { value in
      isPresented = value
      if !value, location == "row", AppState.shared.keyboardFavoritePicker?.item.id == item.id {
        AppState.shared.closeKeyboardFavoritePicker()
      }
    })
  }

  var body: some View {
    Button {
      guard FavoritesVault.shared.canAccess else { FavoritesVault.shared.requestUnlock(); return }
      restoreFocus = false
      AppState.shared.isEditingFavorites = true
      isPresented = true
    } label: {
      ClipboardActionIcon(systemName: item.isFavorite ? "star.fill" : "star")
        .foregroundStyle(item.isFavorite ? Color.yellow :
          (location == "row" && item.isSelected ? Color.white : Color.secondary))
    }
    .buttonStyle(CompactControlButtonStyle())
    .help(item.isFavorite ? "Move or remove favorite" : "Add to favorites")
    .accessibilityLabel(item.isFavorite ? "Move or remove favorite" : "Add to favorites")
    .accessibilityIdentifier("favorite-\(location)-\(item.id)")
    .popover(isPresented: presentation, arrowEdge: .trailing) {
      FavoritePickerView(item: item, isPresented: presentation, restoreFocus: $restoreFocus)
        .modifier(FavoriteEditingModifier(restoreFocus: $restoreFocus))
    }
  }
}

private struct FavoriteEditingModifier: ViewModifier {
  @Binding var restoreFocus: Bool

  init(restoreFocus: Binding<Bool> = .constant(false)) {
    _restoreFocus = restoreFocus
  }

  func body(content: Content) -> some View {
    content
      .onAppear {
        AppState.shared.isEditingFavorites = true
        AppState.shared.preview.cancelAutoOpen()
      }
      .onDisappear {
        AppState.shared.closeKeyboardFavoritePicker()
        AppState.shared.isEditingFavorites = false
        // Wait for focus to return from the transient popover to the panel.
        DispatchQueue.main.async {
          if let panel = AppState.shared.appDelegate?.panel {
            if restoreFocus {
              panel.makeKeyAndOrderFront(nil)
            } else if !panel.isKeyWindow {
              panel.close()
            }
          }
        }
      }
  }
}

private struct FavoritePickerView: View {
  let item: HistoryItemDecorator
  @Binding var isPresented: Bool
  @Binding var restoreFocus: Bool
  @Default(.favoriteFolders) private var plainFolders
  private var folders: [String: String] { FavoritesVault.shared.isEnabled ? FavoritesVault.shared.folders : plainFolders }
  @State private var isCreating = false
  @State private var name = ""
  @State private var error: String?
  @FocusState private var nameFocused: Bool
  @FocusState private var pickerFocused: Bool
  @State private var selectedFolderID: String?
  @State private var note = ""
  @State private var confirmPlaintext = false
  @FocusState private var noteFocused: Bool

  private func dismiss() {
    restoreFocus = true
    let app = AppState.shared
    app.suppressFavoriteReturnRepeat = true
    isPresented = false
  }

  private func move(_ direction: Int) {
    guard FavoritesVault.shared.touch() else { return }
    let ids = History.orderedFavoriteFolderIDs(folders)
    guard !ids.isEmpty else { return }
    let index = ids.firstIndex(of: selectedFolderID ?? "") ?? 0
    selectedFolderID = ids[min(max(index + direction, 0), ids.count - 1)]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Save to favorites").font(.headline)
      ScrollViewReader { proxy in
      ScrollView {
        VStack(spacing: 2) {
          ForEach(History.orderedFavoriteFolderIDs(folders), id: \.self) { id in
            Button {
              save(to: id)
            } label: {
              HStack(spacing: 8) {
                Image(systemName: "folder")
                  .font(.system(size: 11, weight: .regular))
                  .frame(width: 16)
                  .foregroundStyle(.secondary)
                Text(verbatim: folders[id] ?? "").lineLimit(1)
                Spacer()
                if item.item.favoriteFolderID == id {
                  Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                }
              }
              .padding(7)
              .contentShape(Rectangle())
              .background {
                RoundedRectangle(cornerRadius: 5)
                  .fill(Color.accentColor.opacity(selectedFolderID == id ? 0.1 : 0))
                  .animation(InterfaceMotion.feedback, value: selectedFolderID == id)
              }
            }
            .buttonStyle(CompactControlButtonStyle())
            .id(id)
            .accessibilityIdentifier("favorite-picker-folder-\(id)")
            .accessibilityAddTraits(selectedFolderID == id ? .isSelected : [])
          }
        }
      }
      .frame(height: min(CGFloat(folders.count) * 32, 192))
      .onChange(of: selectedFolderID) { if let id = selectedFolderID { proxy.scrollTo(id) } }
      }
      Divider()
      TextField("Note (not copied)", text: $note, axis: .vertical)
        .lineLimit(2...4)
        .textFieldStyle(.roundedBorder)
        .focused($noteFocused)
        .onChange(of: note) { _ = FavoritesVault.shared.touch() }
      if note != item.item.note {
        Button("Save note") { if let id = selectedFolderID { save(to: id) } }
          .disabled(selectedFolderID == nil)
      }
      if isCreating {
        HStack {
          TextField("Folder name", text: $name)
            .textFieldStyle(.roundedBorder)
            .focused($nameFocused)
            .onAppear { nameFocused = true }
            .onSubmit(createAndSave)
            .accessibilityIdentifier("favorite-folder-name")
          Button("Create", action: createAndSave)
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      } else {
        Button {
          beginCreating()
        } label: {
          HStack(spacing: 8) {
            Image(systemName: "folder.badge.plus")
              .font(.system(size: 11, weight: .regular))
              .frame(width: 16)
            Text("New folder")
          }
        }
        .buttonStyle(CompactControlButtonStyle())
        .accessibilityIdentifier("favorite-new-folder")
      }
      if item.isFavorite {
        Button(item.item.vaultID == nil ? "Remove from favorites" : "Move to unencrypted history", role: .destructive) {
          if item.item.vaultID == nil { save(to: nil) } else { confirmPlaintext = true }
        }
          .buttonStyle(CompactControlButtonStyle())
      }
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
    }
    .padding(14)
    .frame(width: 260)
    .focusable()
    .focusEffectDisabled()
    .focused($pickerFocused)
    .onAppear {
      restoreFocus = false
      selectedFolderID = item.item.favoriteFolderID ?? History.orderedFavoriteFolderIDs(folders).first
      note = item.item.note
      _ = FavoritesVault.shared.touch()
      pickerFocused = true
    }
    .onKeyPress { press in
      guard !isCreating, !noteFocused else { return .ignored }
      switch press.key {
      case .upArrow: move(-1)
      case .downArrow: move(1)
      case .return:
        guard NSApp.currentEvent?.isARepeat != true else { return .handled }
        if let id = selectedFolderID { save(to: id) }
      case .escape: dismiss()
      case "n" where press.modifiers == .command: beginCreating()
      default: return .ignored
      }
      return .handled
    }
    .onExitCommand { dismiss() }
    .onDisappear { note = "" }
    .onChange(of: FavoritesVault.shared.sessionID) { note = ""; isPresented = false }
    .confirmationDialog("Move to unencrypted history?", isPresented: $confirmPlaintext) {
      Button("Move to unencrypted history", role: .destructive) {
        do { try FavoritesVault.shared.moveToHistory(item); dismiss() }
        catch { self.error = error.localizedDescription }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This item and its note will be saved without encryption in ordinary clipboard history.")
    }
    .accessibilityIdentifier("favorite-picker")
  }

  private func beginCreating() {
    isCreating = true
    pickerFocused = false
  }

  private func createAndSave() {
    guard !item.isRetired else { dismiss(); return }
    guard let id = AppState.shared.history.createFavoriteFolder(named: name) else {
      error = String(localized: "Use a unique, non-empty folder name.")
      return
    }
    save(to: id)
  }

  private func save(to id: String?) {
    do {
      try AppState.shared.history.setFavorite(item, folderID: id, note: note)
      dismiss()
    } catch {
      self.error = String(localized: "Could not save. Please try again.")
    }
  }
}

struct FavoriteFoldersView: View {
  @Environment(AppState.self) private var appState
  @Default(.favoriteFolders) private var plainFolders
  @State private var vault = FavoritesVault.shared
  private var folders: [String: String] { vault.isEnabled ? vault.folders : plainFolders }
  @State private var showEditor = false
  @State private var editingID: String?
  @State private var name = ""
  @State private var error: String?
  @FocusState private var nameFocused: Bool

  var body: some View {
    HStack(spacing: 5) {
      folderTab(id: nil, title: String(localized: "History"), symbol: "clock")
      Divider().frame(height: 15)
      if vault.isBusy { ProgressView().controlSize(.mini).frame(width: 18) }
      if vault.isEnabled {
        Button {
          if vault.isLocked { vault.requestUnlock() } else { vault.lock() }
        } label: {
          ClipboardActionIcon(systemName: vault.isLocked ? "lock" : "lock.open")
        }
        .buttonStyle(CompactControlButtonStyle())
        .help(vault.isLocked ? "Unlock favorites" : "Lock now")
        .accessibilityLabel(vault.isLocked ? "Unlock favorites" : "Lock now")
        .popover(isPresented: $vault.showUnlock) { VaultUnlockView() }
      }
      ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(History.orderedFavoriteFolderIDs(folders), id: \.self) { id in
              folderTab(id: id, title: folders[id] ?? "", symbol: "folder")
                .id(id)
                .contextMenu { Button("Rename folder") { edit(id) } }
            }
          }
        }
        .onChange(of: appState.history.selectedFolderID) {
          if let id = appState.history.selectedFolderID { proxy.scrollTo(id) }
        }
      }
      .frame(height: 26)
      if let id = appState.history.selectedFolderID {
        Button { edit(id) } label: {
          ClipboardActionIcon(systemName: "pencil")
        }
        .buttonStyle(CompactControlButtonStyle())
        .help("Rename folder")
        .accessibilityLabel("Rename folder")
      }
      Button { edit(nil) } label: {
        ClipboardActionIcon(systemName: "folder.badge.plus")
      }
      .buttonStyle(CompactControlButtonStyle())
      .help("New folder")
      .accessibilityLabel("New folder")
      .disabled(!vault.canAccess)
      .popover(isPresented: $showEditor, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: 12) {
          Text(editingID == nil ? "New folder" : "Rename folder").font(.headline)
          TextField("Folder name", text: $name)
            .textFieldStyle(.roundedBorder)
            .focused($nameFocused)
            .onSubmit(saveFolder)
            .accessibilityIdentifier("favorite-folder-name")
          if let error { Text(error).font(.caption).foregroundStyle(.red) }
          HStack {
            Spacer()
            Button("Cancel") { showEditor = false }
            Button("Save", action: saveFolder)
              .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
        .padding(14)
        .frame(width: 240)
        .onAppear { nameFocused = true }
        .onExitCommand { showEditor = false }
        .modifier(FavoriteEditingModifier())
      }
    }
    .font(.system(size: 11))
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6))
    .padding(.horizontal, 5)
    .padding(.top, 6)
    .padding(.bottom, 4)
    .onChange(of: vault.sessionID) { showEditor = false; name = "" }
  }

  private func folderTab(id: String?, title: String, symbol: String) -> some View {
    let selected = appState.history.selectedFolderID == id
    return Button {
      appState.history.selectFolder(id)
    } label: {
      HStack(spacing: 4) {
        Image(systemName: selected && id != nil ? "folder.fill" : symbol)
          .font(.system(size: 11, weight: .regular))
          .imageScale(.medium)
        Text(verbatim: title).lineLimit(1)
        if let id {
          Text("\(appState.history.favoriteCounts[id, default: 0])")
            .foregroundStyle(.secondary).monospacedDigit()
        }
      }
      .padding(.horizontal, 7)
      .frame(height: 25)
      .frame(maxWidth: 140)
      .fixedSize(horizontal: true, vertical: false)
      .background {
        RoundedRectangle(cornerRadius: 5)
          .fill(Color.accentColor.opacity(selected ? 0.16 : 0))
          .animation(InterfaceMotion.feedback, value: selected)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(CompactControlButtonStyle())
    .help(title)
    .accessibilityLabel(title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("folder-\(id ?? "history")")
  }

  private func edit(_ id: String?) {
    editingID = id
    name = id.flatMap { folders[$0] } ?? ""
    error = nil
    appState.isEditingFavorites = true
    showEditor = true
  }

  private func saveFolder() {
    if let editingID {
      guard appState.history.renameFavoriteFolder(editingID, to: name) else {
        error = String(localized: "Use a unique, non-empty folder name.")
        return
      }
    } else {
      guard let id = appState.history.createFavoriteFolder(named: name) else {
        error = String(localized: "Use a unique, non-empty folder name.")
        return
      }
      appState.history.selectFolder(id)
    }
    showEditor = false
  }
}
