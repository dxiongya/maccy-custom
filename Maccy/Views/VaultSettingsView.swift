import Defaults
import SwiftUI

struct VaultUnlockView: View {
  var dismiss: () -> Void = { FavoritesVault.shared.showUnlock = false }
  @State private var vault = FavoritesVault.shared
  @State private var password = ""
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Unlock favorites", systemImage: "lock")
        .font(.headline)
      Text(vault.method.title).foregroundStyle(.secondary)
      if vault.method == .password {
        SecureField("Independent password", text: $password)
          .textFieldStyle(.roundedBorder)
          .onSubmit(unlock)
      }
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
      HStack {
        Button("Cancel", action: dismiss)
        Spacer()
        if vault.isBusy { ProgressView().controlSize(.small) }
        Button("Unlock favorites", action: unlock)
          .disabled(vault.isBusy || (vault.method == .password && password.isEmpty))
      }
    }
    .padding(14)
    .frame(width: 290)
    .onDisappear { password = ""; AppState.shared.isEditingFavorites = false }
    .onExitCommand(perform: dismiss)
  }

  private func unlock() {
    guard !vault.isBusy else { return }
    let suppliedPassword = password
    password = ""; error = nil
    Task {
      do { try await vault.unlock(password: suppliedPassword); dismiss() }
      catch { self.error = error.localizedDescription }
    }
  }
}

struct VaultSettingsView: View {
  @State private var vault = FavoritesVault.shared
  @Default(.vaultUnlockMinutes) private var duration
  @Default(.vaultAutoRenew) private var autoRenew
  @State private var method: VaultUnlockMethod = .mac
  @State private var password = ""
  @State private var confirmation = ""
  @State private var currentPassword = ""
  @State private var acknowledged = false
  @State private var showChange = false
  @State private var showSettingsUnlock = false
  @State private var error: String?

  private var passwordValid: Bool { method == .mac || (password.count >= 12 && password == confirmation) }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if vault.isEnabled {
        Label(vault.isLocked ? "Favorites locked" : "Favorites unlocked", systemImage: vault.isLocked ? "lock" : "lock.open")
        Text(vault.method.title).font(.caption).foregroundStyle(.secondary)
        HStack {
          if vault.isLocked {
            Button("Unlock favorites") {
              AppState.shared.isEditingFavorites = true
              showSettingsUnlock = true
            }
              .popover(isPresented: $showSettingsUnlock) {
                VaultUnlockView(dismiss: { showSettingsUnlock = false })
              }
          } else {
            Button("Lock now") { vault.lock() }
          }
          Button("Change unlock method") { showChange.toggle(); method = vault.method; clearPasswords() }
        }
        .disabled(vault.isBusy)
        if showChange { credentials(isChanging: true) }
        if vault.cleanupPending {
          Text("Old database pages need cleanup. Existing external backups and snapshots are not erased.")
            .font(.caption).foregroundStyle(.secondary)
          Button("Clean old database pages") {
            Task {
              do { try await vault.compactStorage(); error = nil }
              catch { self.error = error.localizedDescription }
            }
          }.disabled(vault.isBusy)
        }
      } else {
        credentials(isChanging: false)
      }
      Divider()
      HStack {
        Text("Remember unlock duration")
        Picker("Remember unlock duration", selection: $duration) {
          ForEach([1, 5, 15, 30, 60, 120], id: \.self) { minutes in Text("\(minutes) min").tag(minutes) }
        }.labelsHidden().frame(width: 95)
      }
      Toggle("Renew while using favorites", isOn: $autoRenew)
      Text("Actual use renews the timer. Hovering does not. Locking the screen, sleeping, or quitting always locks favorites. Duration changes apply on the next unlock or renewal.")
        .font(.caption).foregroundStyle(.secondary)
      if vault.isBusy { ProgressView().controlSize(.small) }
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
      if let message = vault.lastError { Text(message).font(.caption).foregroundStyle(.red) }
    }
    .onAppear {
      vault.initialize()
      method = vault.isEnabled || FavoritesVaultCrypto.macAuthenticationAvailable ? vault.method : .password
    }
    .onDisappear { clearPasswords() }
    .onChange(of: vault.sessionID) { clearPasswords(); showChange = false; showSettingsUnlock = false }
  }

  @ViewBuilder
  private func credentials(isChanging: Bool) -> some View {
    Picker("Unlock method", selection: $method) {
      ForEach(VaultUnlockMethod.allCases) { option in
        Text(option.title).tag(option)
          .disabled(option == .mac && !FavoritesVaultCrypto.macAuthenticationAvailable)
      }
    }
    if !FavoritesVaultCrypto.macAuthenticationAvailable {
      Text("Mac authentication requires a stable developer-signed build. This temporary-signed build supports independent passwords only.")
        .font(.caption).foregroundStyle(.secondary)
    }
    if isChanging && vault.method == .password {
      SecureField("Current password", text: $currentPassword).textFieldStyle(.roundedBorder)
    }
    if method == .password {
      SecureField("New password (at least 12 characters)", text: $password).textFieldStyle(.roundedBorder)
      SecureField("Confirm password", text: $confirmation).textFieldStyle(.roundedBorder)
      Text("Forgotten independent passwords cannot be recovered. Mac authentication cannot bypass this mode.")
        .font(.caption).foregroundStyle(.secondary)
    } else {
      Text("The encryption key is protected by this Mac's Keychain. A different Mac cannot unlock a database-only backup.")
        .font(.caption).foregroundStyle(.secondary)
    }
    if !isChanging {
      Text("Enabling encryption protects all favorites, folder names, and notes, and removes their normal history records. Old backups, filesystem snapshots, original files, and copies in other apps are not protected. Copies made from the vault are cleared on lock only if the clipboard is unchanged.")
        .font(.caption).foregroundStyle(.secondary)
      Toggle("I understand the migration and recovery limits", isOn: $acknowledged)
    }
    Button(isChanging ? "Verify and change" : "Enable encrypted favorites") {
      let supplied = password
      let current = currentPassword
      clearPasswords(); error = nil
      Task {
        do {
          if isChanging { try await vault.changeMethod(to: method, currentPassword: current, newPassword: supplied) }
          else { try await vault.enable(method: method, password: supplied) }
          showChange = false
        } catch { self.error = error.localizedDescription }
      }
    }
    .disabled(vault.isBusy || !passwordValid || (!isChanging && !acknowledged)
      || (isChanging && vault.method == .password && currentPassword.isEmpty))
  }

  private func clearPasswords() { password = ""; confirmation = ""; currentPassword = "" }
}
