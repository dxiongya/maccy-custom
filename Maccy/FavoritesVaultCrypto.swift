import CryptoKit
import CommonCrypto
import Foundation
import LocalAuthentication
import Security

enum VaultFailure: LocalizedError {
  case locked, invalidPassword, damaged, authentication(OSStatus), busy, plaintextExport
  var errorDescription: String? {
    switch self {
    case .locked: return String(localized: "Unlock favorites first.")
    case .invalidPassword: return String(localized: "Use a password with at least 12 characters.")
    case .damaged: return String(localized: "Could not unlock favorites. Check your password or restore a valid encrypted backup.")
    case .authentication(let status): return String(localized: "Mac authentication failed or was cancelled.") + " (\(status))"
    case .busy: return String(localized: "Favorites are busy. Please try again.")
    case .plaintextExport: return String(localized: "Moving this item to history removes its encryption. Confirm this separately.")
    }
  }
}

enum VaultUnlockMethod: String, Codable, CaseIterable, Identifiable {
  case mac, password
  var id: Self { self }
  var title: String {
    self == .mac ? String(localized: "Touch ID / Mac password") : String(localized: "Independent password")
  }
}

struct VaultKeyEnvelope: Codable, Sendable {
  var version = 1
  var id: String
  var method: VaultUnlockMethod
  var salt: Data?
  var rounds: UInt32?
  var wrappedKey: Data?
}

enum FavoritesVaultCrypto {
  static let passwordRounds: UInt32 = 600_000
  // Data-protection Keychain access requires a stable signed app identity.
  // Do not fall back to an unprotected key or a cosmetic LAContext-only gate.
  static let macAuthenticationAvailable: Bool = {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
    var information: CFDictionary?
    guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
          let dictionary = information as? [String: Any],
          let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String else { return false }
    return !team.isEmpty
  }()

  static func seal(_ data: Data, key: SymmetricKey, purpose: String) throws -> Data {
    guard let result = try AES.GCM.seal(data, using: key,
      authenticating: Data(purpose.utf8)).combined else { throw VaultFailure.damaged }
    return result
  }

  static func open(_ data: Data, key: SymmetricKey, purpose: String) throws -> Data {
    do {
      return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key,
                             authenticating: Data(purpose.utf8))
    } catch { throw VaultFailure.damaged }
  }

  static func derive(password: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
    // Bound untrusted header parameters before expensive work/allocation.
    guard salt.count == 32, rounds == passwordRounds else { throw VaultFailure.damaged }
    let bytes = Array(password.utf8)
    var output = [UInt8](repeating: 0, count: 32)
    let result = bytes.withUnsafeBytes { passwordBytes in
      salt.withUnsafeBytes { saltBytes in
        CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
          passwordBytes.baseAddress?.assumingMemoryBound(to: Int8.self), bytes.count,
          saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &output, output.count)
      }
    }
    guard result == kCCSuccess else { throw VaultFailure.damaged }
    defer { _ = output.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
    return SymmetricKey(data: output)
  }

  static func wrap(_ key: SymmetricKey, method: VaultUnlockMethod, password: String) throws -> VaultKeyEnvelope {
    let id = UUID().uuidString
    var envelope = VaultKeyEnvelope(id: id, method: method)
    if method == .password {
      guard password.count >= 12 else { throw VaultFailure.invalidPassword }
      let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
      let wrappingKey = try derive(password: password, salt: salt, rounds: passwordRounds)
      envelope.salt = salt
      envelope.rounds = passwordRounds
      envelope.wrappedKey = try seal(key.withUnsafeBytes { Data($0) }, key: wrappingKey, purpose: "maccy-vault-key-v1/\(id)")
    } else {
      guard macAuthenticationAvailable else { throw VaultFailure.authentication(errSecMissingEntitlement) }
      var error: Unmanaged<CFError>?
      guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        .userPresence, &error) else { throw VaultFailure.authentication(errSecParam) }
      var query = keychainQuery(id)
      query[kSecAttrAccessControl as String] = access
      query[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
      let status = SecItemAdd(query as CFDictionary, nil)
      guard status == errSecSuccess else { throw VaultFailure.authentication(status) }
      // Verify actual protected access before committing any user-data migration.
      do { _ = try unwrap(envelope, password: "") }
      catch { removeKey(envelope); throw error }
    }
    return envelope
  }

  static func unwrap(_ envelope: VaultKeyEnvelope, password: String) throws -> SymmetricKey {
    guard envelope.version == 1, UUID(uuidString: envelope.id) != nil else { throw VaultFailure.damaged }
    let bytes: Data
    switch envelope.method {
    case .password:
      guard let salt = envelope.salt, let rounds = envelope.rounds, let wrapped = envelope.wrappedKey else {
        throw VaultFailure.damaged
      }
      let key = try derive(password: password, salt: salt, rounds: rounds)
      bytes = try open(wrapped, key: key, purpose: "maccy-vault-key-v1/\(envelope.id)")
    case .mac:
      let context = LAContext()
      context.localizedReason = String(localized: "Unlock your encrypted Maccy favorites")
      defer { context.invalidate() }
      var query = keychainQuery(envelope.id)
      query[kSecUseAuthenticationContext as String] = context
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      guard status == errSecSuccess, let data = result as? Data else { throw VaultFailure.authentication(status) }
      bytes = data
    }
    guard bytes.count == 32 else { throw VaultFailure.damaged }
    return SymmetricKey(data: bytes)
  }

  static func removeKey(_ envelope: VaultKeyEnvelope) {
    if envelope.method == .mac { SecItemDelete(keychainQuery(envelope.id) as CFDictionary) }
  }

  private static func keychainQuery(_ id: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "org.p0deje.Maccy").favorites-vault",
     kSecAttrAccount as String: id,
     kSecUseDataProtectionKeychain as String: true,
     kSecAttrSynchronizable as String: false]
  }
}

struct VaultLease {
  private(set) var deadline: TimeInterval?

  mutating func unlock(now: TimeInterval, minutes: Int) {
    deadline = now + TimeInterval(min(max(minutes, 1), 120) * 60)
  }

  func isValid(now: TimeInterval) -> Bool { deadline.map { now < $0 } ?? false }

  mutating func activity(now: TimeInterval, minutes: Int, renew: Bool) -> Bool {
    guard isValid(now: now) else { deadline = nil; return false }
    if renew { unlock(now: now, minutes: minutes) }
    return true
  }

  mutating func lock() { deadline = nil }
}
