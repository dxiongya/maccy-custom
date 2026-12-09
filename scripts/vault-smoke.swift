// Headless, disposable verification. No NSApplication, UI, pasteboard, database,
// preferences, or Keychain calls. Compile with FavoritesVaultCrypto.swift.
import Foundation
import CryptoKit

@main
enum VaultSmoke {
  static func require(_ value: Bool, _ label: String) {
    precondition(value, label)
  }

  static func rejects(_ label: String, _ action: () throws -> Void) {
    do { try action(); fatalError("Accepted invalid input: \(label)") } catch {}
  }

  static func main() throws {
    let key = SymmetricKey(size: .bits256)
    let data = Data("DISPOSABLE vault content and note 备注".utf8)
    let first = try FavoritesVaultCrypto.seal(data, key: key, purpose: "item/a")
    let second = try FavoritesVaultCrypto.seal(data, key: key, purpose: "item/a")
    require(first != second, "Fresh nonce for every save")
    require(try FavoritesVaultCrypto.open(first, key: key, purpose: "item/a") == data, "Round trip")
    rejects("wrong purpose") { _ = try FavoritesVaultCrypto.open(first, key: key, purpose: "item/b") }
    rejects("wrong key") { _ = try FavoritesVaultCrypto.open(first, key: SymmetricKey(size: .bits256), purpose: "item/a") }
    var corrupt = first; corrupt[corrupt.count - 1] ^= 1
    rejects("tampering") { _ = try FavoritesVaultCrypto.open(corrupt, key: key, purpose: "item/a") }
    let envelope = try FavoritesVaultCrypto.wrap(key, method: .password, password: "disposable-test-password-备注")
    let restored = try JSONDecoder().decode(VaultKeyEnvelope.self, from: JSONEncoder().encode(envelope))
    let unwrapped = try FavoritesVaultCrypto.unwrap(restored, password: "disposable-test-password-备注")
    require(try FavoritesVaultCrypto.open(first, key: unwrapped, purpose: "item/a") == data, "Password key recovery")
    rejects("wrong password") { _ = try FavoritesVaultCrypto.unwrap(restored, password: "wrong-password") }
    rejects("weak password") { _ = try FavoritesVaultCrypto.wrap(key, method: .password, password: "short") }
    var invalid = restored; invalid.rounds = UInt32.max
    rejects("unbounded KDF") { _ = try FavoritesVaultCrypto.unwrap(invalid, password: "anything") }
    invalid = restored; invalid.version = 2
    rejects("unknown version") { _ = try FavoritesVaultCrypto.unwrap(invalid, password: "anything") }
    var lease = VaultLease()
    require(!lease.activity(now: 0, minutes: 15, renew: true), "Locked lease cannot renew")
    lease.unlock(now: 0, minutes: 1)
    require(lease.activity(now: 59, minutes: 1, renew: true) && lease.deadline == 119, "Active renewal")
    require(!lease.activity(now: 119, minutes: 1, renew: true), "Expired lease cannot revive")
    lease.unlock(now: 0, minutes: 1)
    require(lease.activity(now: 20, minutes: 1, renew: false) && lease.deadline == 60, "Fixed duration")
    lease.lock()
    require(!lease.isValid(now: 21), "Explicit lock")
    lease.unlock(now: 0, minutes: Int.max)
    require(lease.deadline == 7_200, "Bound duration")
    print("16 headless vault crypto/lease checks passed; no UI or real user data touched.")
  }
}
