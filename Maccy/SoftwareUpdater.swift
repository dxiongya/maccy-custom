import AppKit
import Sparkle

@Observable
class SoftwareUpdater {
  var automaticallyChecksForUpdates = false {
    didSet {
      updater.automaticallyChecksForUpdates = Self.isCustomFork ? false : automaticallyChecksForUpdates
    }
  }

  private var updater: SPUUpdater
  private var automaticallyChecksForUpdatesObservation: NSKeyValueObservation?
  private static var isCustomFork: Bool { Bundle.main.object(forInfoDictionaryKey: "MaccyUnofficialFork") as? Bool == true }

  private let updaterController = SPUStandardUpdaterController(
    startingUpdater: !SoftwareUpdater.isCustomFork,
    updaterDelegate: nil,
    userDriverDelegate: nil
  )

  init() {
    updater = updaterController.updater
    automaticallyChecksForUpdatesObservation = updater.observe(
      \.automaticallyChecksForUpdates,
      options: [.initial, .new, .old]
    ) { [unowned self] updater, change in
      guard change.newValue != change.oldValue else {
        return
      }

      self.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
    }
  }

  func checkForUpdates() {
    if Self.isCustomFork {
      NSWorkspace.shared.open(URL(string: "https://github.com/dxiongya/maccy-custom")!)
      return
    }
    updater.checkForUpdates()
  }
}
