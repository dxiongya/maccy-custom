import AppKit
import CryptoKit
import Defaults
import Observation
import SwiftData

@Observable
final class FavoritesVault {
  static var setupAvailable: Bool {
    #if MACCY_PERFORMANCE_RELEASE
    return false // Performance updates do not expose the pending encryption feature.
    #else
    return true
    #endif
  }
  static let shared = FavoritesVault()
  private(set) var isEnabled = false
  private(set) var isLocked = true
  private(set) var isBusy = false
  private(set) var method: VaultUnlockMethod = .mac
  private(set) var folders: [String: String] = [:]
  private(set) var unlockedItems: [HistoryItemDecorator] = []
  private(set) var expiresAt: Date?
  private(set) var cleanupPending = false
  var showUnlock = false
  var lastError: String?
  var sessionID = UUID()

  @ObservationIgnored private var configuration: VaultConfiguration?
  @ObservationIgnored private var key: SymmetricKey?
  @ObservationIgnored private var initialized = false
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var lease = VaultLease()
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var observers: [NSObjectProtocol] = []

  var folderNames: [String: String] { isEnabled ? folders : Defaults[.favoriteFolders] }
  var canAccess: Bool { !isEnabled || (!isLocked && !isBusy) }

  @MainActor
  func initialize() {
    guard !initialized else { return }
    initialized = true
    do {
      let configs = try Storage.shared.context.fetch(FetchDescriptor<VaultConfiguration>())
      let encrypted = try Storage.shared.context.fetchCount(FetchDescriptor<HistoryItem>(
        predicate: #Predicate { $0.vaultID != nil }))
      isEnabled = !configs.isEmpty || encrypted > 0
      guard configs.count <= 1, encrypted == 0 || configs.count == 1 else { throw VaultFailure.damaged }
      configuration = configs.first
      if let configuration {
        let envelope = try JSONDecoder().decode(VaultKeyEnvelope.self, from: configuration.envelope)
        method = envelope.method
        cleanupPending = configuration.cleanupPending
        // Never re-expose old plaintext folder preferences following an interrupted migration.
        Defaults[.favoriteFolders] = [:]
      }
    } catch { isEnabled = true; lastError = error.localizedDescription }
    let center = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.lock() }
      })
    }
    observers.append(DistributedNotificationCenter.default().addObserver(
      forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor in self?.lock() }
      })
    observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
      object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.lock() } })
  }

  @MainActor
  func requestUnlock() {
    initialize()
    showUnlock = true
    AppState.shared.isEditingFavorites = true
  }

  // Lease state is intentionally memory-only; remembered preferences are not authentication.
  @MainActor
  @discardableResult
  func touch() -> Bool {
    guard isEnabled else { return true }
    guard !isLocked, !isBusy else { return false }
    let now = ProcessInfo.processInfo.systemUptime
    guard lease.activity(now: now, minutes: Defaults[.vaultUnlockMinutes], renew: Defaults[.vaultAutoRenew]) else {
      lock(); return false
    }
    if let deadline = lease.deadline { expiresAt = Date().addingTimeInterval(deadline - now) }
    return true
  }

  @MainActor
  private func renewLease() {
    let seconds = TimeInterval(min(max(Defaults[.vaultUnlockMinutes], 1), 120) * 60)
    lease.unlock(now: ProcessInfo.processInfo.systemUptime, minutes: Defaults[.vaultUnlockMinutes])
    expiresAt = Date().addingTimeInterval(seconds)
  }

  @MainActor
  private func startLease() {
    renewLease()
    timer?.invalidate()
    timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        if !self.lease.isValid(now: ProcessInfo.processInfo.systemUptime) { self.lock() }
      }
    }
    if let timer { RunLoop.main.add(timer, forMode: .common) }
  }

  @MainActor
  func lock() {
    generation += 1 // Invalidates in-flight authentication, including sleep during Touch ID.
    timer?.invalidate(); timer = nil
    lease.lock(); expiresAt = nil
    key = nil; isLocked = true
    showUnlock = false
    sessionID = UUID()
    guard isEnabled else { return }
    AppState.shared.closeKeyboardFavoritePicker()
    AppState.shared.isEditingFavorites = false
    AppState.shared.history.interruptPasteStack()
    AppState.shared.navigator.selectWithoutScrolling()
    AppState.shared.preview.cancelAutoOpen()
    AppState.shared.popup.close()
    for item in unlockedItems { item.scrubVaultDisplay() }
    unlockedItems = []; folders = [:]
    History.shared.synchronizeVaultItems()
    Clipboard.shared.clearVaultCopyIfUnchanged()
  }

  private struct EncodedItem: Sendable {
    var id: String
    var metadata: Data
    var contents: Data
  }

  @MainActor
  func enable(method: VaultUnlockMethod, password: String) async throws {
    initialize()
    guard Self.setupAvailable, !isEnabled, !isBusy else { throw VaultFailure.busy }
    isBusy = true
    let ticket = generation
    defer { isBusy = false }
    let newKey = SymmetricKey(size: .bits256)
    let envelope = try await Task.detached(priority: .userInitiated) {
      try FavoritesVaultCrypto.wrap(newKey, method: method, password: password)
    }.value
    do {
      guard ticket == generation else { throw VaultFailure.locked }
      let context = Storage.shared.context
      let models = try context.fetch(FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.favoriteFolderID != nil }))
      let snapshots = models.map { $0.displaySnapshot() }
      let folderNames = Defaults[.favoriteFolders]
      let clear = try models.map { item in
        EncodedItem(id: UUID().uuidString,
          metadata: try JSONEncoder().encode(VaultItemMetadata(item)),
          contents: try JSONEncoder().encode(item.contents.map { VaultContent(type: $0.type, value: $0.value) }))
      }
      let encrypted = try await Task.detached(priority: .userInitiated) {
        try clear.map { item in
          EncodedItem(id: item.id,
            metadata: try FavoritesVaultCrypto.seal(item.metadata, key: newKey, purpose: "metadata/\(item.id)"),
            contents: try FavoritesVaultCrypto.seal(item.contents, key: newKey, purpose: "contents/\(item.id)"))
        }
      }.value
      guard ticket == generation else { throw VaultFailure.locked }
      let config = VaultConfiguration(envelope: try JSONEncoder().encode(envelope),
        folders: try FavoritesVaultCrypto.seal(JSONEncoder().encode(folderNames), key: newKey, purpose: "folders-v1"))
      do {
        for (index, record) in models.enumerated() {
          let cipher = encrypted[index]
          erasePlaintext(record, context: context)
          record.vaultID = cipher.id
          record.vaultMetadata = cipher.metadata
          record.vaultContents = cipher.contents
          snapshots[index].vaultID = cipher.id
        }
        context.insert(config)
        try context.save()
      } catch { context.rollback(); throw error }
      configuration = config; self.method = method; key = newKey
      isEnabled = true; isLocked = false; cleanupPending = true
      folders = folderNames
      Defaults[.favoriteFolders] = [:]
      unlockedItems = snapshots.map { HistoryItemDecorator($0) }
      History.shared.synchronizeVaultItems()
      startLease()
    } catch { FavoritesVaultCrypto.removeKey(envelope); throw error }
    // Encryption has committed. A compaction failure must not roll back to plaintext.
    do { try await performCompaction() }
    catch { lastError = String(localized: "Favorites are encrypted, but old database pages still need cleanup. Retry cleanup in settings.") }
  }

  @MainActor
  func compactStorage() async throws {
    guard !isBusy else { throw VaultFailure.busy }
    isBusy = true
    defer { isBusy = false }
    try await performCompaction()
  }

  @MainActor
  private func performCompaction() async throws {
    try await Storage.shared.compactAfterVaultMigration()
    configuration?.cleanupPending = false
    try Storage.shared.context.save()
    cleanupPending = false
  }

  @MainActor
  func unlock(password: String) async throws {
    guard isEnabled, isLocked, !isBusy, let configuration else { throw VaultFailure.locked }
    isBusy = true
    let ticket = generation
    defer { isBusy = false }
    let envelope = try JSONDecoder().decode(VaultKeyEnvelope.self, from: configuration.envelope)
    let encryptedFolders = configuration.folders
    let records = try Storage.shared.context.fetch(FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.vaultID != nil }))
    let encoded = try records.map { record -> EncodedItem in
      guard let id = record.vaultID, let metadata = record.vaultMetadata, let contents = record.vaultContents else {
        throw VaultFailure.damaged
      }
      return EncodedItem(id: id, metadata: metadata, contents: contents)
    }
    let result = try await Task.detached(priority: .userInitiated) {
      let key = try FavoritesVaultCrypto.unwrap(envelope, password: password)
      let folders = try JSONDecoder().decode([String: String].self,
        from: FavoritesVaultCrypto.open(encryptedFolders, key: key, purpose: "folders-v1"))
      let decoded = try encoded.map { item in
        (item.id,
         try JSONDecoder().decode(VaultItemMetadata.self,
           from: FavoritesVaultCrypto.open(item.metadata, key: key, purpose: "metadata/\(item.id)")),
         try JSONDecoder().decode([VaultContent].self,
           from: FavoritesVaultCrypto.open(item.contents, key: key, purpose: "contents/\(item.id)")))
      }
      return (key, folders, decoded)
    }.value
    guard ticket == generation else { throw VaultFailure.locked }
    key = result.0; folders = result.1
    unlockedItems = result.2.map { id, metadata, contents in
      let item = HistoryItem(contents: contents.map { HistoryItemContent(type: $0.type, value: $0.value) })
      metadata.apply(to: item); item.vaultID = id
      return HistoryItemDecorator(item)
    }
    isLocked = false; showUnlock = false
    AppState.shared.isEditingFavorites = false
    History.shared.synchronizeVaultItems()
    startLease()
  }

  @MainActor
  func changeMethod(to method: VaultUnlockMethod, currentPassword: String, newPassword: String) async throws {
    guard !isBusy, let configuration else { throw VaultFailure.busy }
    isBusy = true
    let ticket = generation
    defer { isBusy = false }
    let old = try JSONDecoder().decode(VaultKeyEnvelope.self, from: configuration.envelope)
    let encryptedFolders = configuration.folders
    let records = try Storage.shared.context.fetch(FetchDescriptor<HistoryItem>(predicate: #Predicate { $0.vaultID != nil }))
    let encoded = try records.map { record -> EncodedItem in
      guard let id = record.vaultID, let metadata = record.vaultMetadata, let contents = record.vaultContents else {
        throw VaultFailure.damaged
      }
      return EncodedItem(id: id, metadata: metadata, contents: contents)
    }
    let rotated = try await Task.detached(priority: .userInitiated) {
      let oldKey = try FavoritesVaultCrypto.unwrap(old, password: currentPassword)
      let newKey = SymmetricKey(size: .bits256)
      let newFolders = try FavoritesVaultCrypto.seal(
        FavoritesVaultCrypto.open(encryptedFolders, key: oldKey, purpose: "folders-v1"),
        key: newKey, purpose: "folders-v1")
      let items = try encoded.map { item in
        EncodedItem(id: item.id,
          metadata: try FavoritesVaultCrypto.seal(
            FavoritesVaultCrypto.open(item.metadata, key: oldKey, purpose: "metadata/\(item.id)"),
            key: newKey, purpose: "metadata/\(item.id)"),
          contents: try FavoritesVaultCrypto.seal(
            FavoritesVaultCrypto.open(item.contents, key: oldKey, purpose: "contents/\(item.id)"),
            key: newKey, purpose: "contents/\(item.id)"))
      }
      // Rotate the data key too, so an old password wrapper cannot decrypt future saves.
      let envelope = try FavoritesVaultCrypto.wrap(newKey, method: method, password: newPassword)
      return (envelope, newFolders, items)
    }.value
    do {
      guard ticket == generation else { throw VaultFailure.locked }
      configuration.envelope = try JSONEncoder().encode(rotated.0)
      configuration.folders = rotated.1
      for (index, record) in records.enumerated() {
        record.vaultMetadata = rotated.2[index].metadata
        record.vaultContents = rotated.2[index].contents
      }
      try Storage.shared.context.save()
    } catch {
      Storage.shared.context.rollback()
      FavoritesVaultCrypto.removeKey(rotated.0)
      throw error
    }
    self.method = method
    FavoritesVaultCrypto.removeKey(old)
    lock()
  }

  @MainActor
  func updateFolders(_ names: [String: String]) throws {
    guard touch(), let key, let configuration else { throw VaultFailure.locked }
    let old = configuration.folders
    configuration.folders = try FavoritesVaultCrypto.seal(JSONEncoder().encode(names), key: key, purpose: "folders-v1")
    do { try Storage.shared.context.save() }
    catch { configuration.folders = old; throw error }
    folders = names
  }

  @MainActor
  func save(_ row: HistoryItemDecorator, folder: String, note: String) throws {
    guard touch(), let key, folders[folder] != nil, !row.isRetired else { throw VaultFailure.locked }
    let context = Storage.shared.context
    let snapshot = row.item.displaySnapshot()
    defer {
      // Only the newly protected row adopts this graph; temporary edit copies
      // must break inverse relationships before leaving scope.
      if row.item !== snapshot { snapshot.contents = [] }
    }
    snapshot.favoriteFolderID = folder; snapshot.note = note
    let id = snapshot.vaultID ?? UUID().uuidString
    snapshot.vaultID = id
    let metadata = try FavoritesVaultCrypto.seal(JSONEncoder().encode(VaultItemMetadata(snapshot)), key: key, purpose: "metadata/\(id)")
    if row.item.vaultID != nil {
      let record = try storedRecord(id)
      let previous = record.vaultMetadata
      record.vaultMetadata = metadata
      do { try context.save() }
      catch { record.vaultMetadata = previous; throw error }
      // Notes and folder changes never re-encode the image payload.
      row.item.note = note; row.item.favoriteFolderID = folder
    } else {
      let contents = try FavoritesVaultCrypto.seal(JSONEncoder().encode(snapshot.contents.map {
        VaultContent(type: $0.type, value: $0.value)
      }), key: key, purpose: "contents/\(id)")
      let record = row.item
      do {
        erasePlaintext(record, context: context)
        record.vaultID = id; record.vaultMetadata = metadata; record.vaultContents = contents
        configuration?.cleanupPending = true
        try context.save()
      } catch { context.rollback(); throw error }
      row.useVaultSnapshot(snapshot)
      unlockedItems.append(row)
      cleanupPending = true
      // Only a new migration needs compaction, never a note/folder edit. Run it
      // off the UI thread and keep retries explicit if SQLite is busy.
      Task {
        do { try await compactStorage() }
        catch { lastError = String(localized: "Favorites are encrypted, but old database pages still need cleanup. Retry cleanup in settings.") }
      }
    }
    History.shared.refreshItems()
  }

  @MainActor
  func saveMetadata(_ row: HistoryItemDecorator) throws {
    guard let folder = row.item.favoriteFolderID else { throw VaultFailure.damaged }
    try save(row, folder: folder, note: row.item.note)
  }

  @MainActor
  func delete(_ row: HistoryItemDecorator) throws {
    guard touch(), let id = row.item.vaultID else { throw VaultFailure.locked }
    let context = Storage.shared.context
    let record = try storedRecord(id)
    context.delete(record)
    do { try context.save() } catch { context.rollback(); throw error }
    unlockedItems.removeAll { $0.id == row.id }
    row.scrubVaultDisplay()
    History.shared.synchronizeVaultItems()
  }

  // Only called after an explicit UI confirmation that this removes protection.
  @MainActor
  func moveToHistory(_ row: HistoryItemDecorator) throws {
    guard touch(), let id = row.item.vaultID else { throw VaultFailure.locked }
    let context = Storage.shared.context
    let record = try storedRecord(id)
    let metadata = VaultItemMetadata(row.item)
    do {
      metadata.apply(to: record)
      record.favoriteFolderID = nil
      record.contents = row.item.contents.map { HistoryItemContent(type: $0.type, value: $0.value) }
      record.vaultID = nil; record.vaultMetadata = nil; record.vaultContents = nil
      try context.save()
    } catch { context.rollback(); throw error }
    unlockedItems.removeAll { $0.id == row.id }
    row.useVaultSnapshot(record)
    History.shared.synchronizeVaultItems()
  }

  @MainActor
  private func storedRecord(_ id: String) throws -> HistoryItem {
    let records = try Storage.shared.context.fetch(FetchDescriptor<HistoryItem>(
      predicate: #Predicate { $0.vaultID == id }))
    guard records.count == 1, let record = records.first else { throw VaultFailure.damaged }
    return record
  }

  @MainActor
  private func erasePlaintext(_ item: HistoryItem, context: ModelContext) {
    item.retireFromStorage() // Also cancels a queued OCR write to the persistent title.
    let oldContents = item.contents
    item.contents = []
    oldContents.forEach(context.delete)
    item.title = ""; item.note = ""; item.pin = nil; item.favoriteFolderID = nil; item.application = nil
    item.firstCopiedAt = .distantPast; item.lastCopiedAt = .distantPast; item.numberOfCopies = 0
  }
}

struct VaultItemMetadata: Codable, Sendable {
  var title: String
  var note: String
  var folder: String?
  var pin: String?
  var application: String?
  var firstCopiedAt: Date
  var lastCopiedAt: Date
  var numberOfCopies: Int

  init(_ item: HistoryItem) {
    title = item.title; note = item.note; folder = item.favoriteFolderID; pin = item.pin
    application = item.application; firstCopiedAt = item.firstCopiedAt
    lastCopiedAt = item.lastCopiedAt; numberOfCopies = item.numberOfCopies
  }

  func apply(to item: HistoryItem) {
    item.title = title; item.note = note; item.favoriteFolderID = folder; item.pin = pin
    item.application = application; item.firstCopiedAt = firstCopiedAt
    item.lastCopiedAt = lastCopiedAt; item.numberOfCopies = numberOfCopies
  }
}

struct VaultContent: Codable, Sendable {
  var type: String
  var value: Data?
}
