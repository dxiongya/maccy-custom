import Foundation
import SwiftData

@Model
final class VaultConfiguration {
  var envelope: Data
  var folders: Data
  var cleanupPending = true

  init(envelope: Data, folders: Data) {
    self.envelope = envelope
    self.folders = folders
  }
}
