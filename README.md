# Maccy Custom · 非官方个人定制版

这是 [dxiongya](https://github.com/dxiongya) 基于 [Alex Rodionov（p0deje）及贡献者的 Maccy](https://github.com/p0deje/Maccy) 制作的个人定制 fork，**不是官方版本，也未获上游背书**。感谢原作者及贡献者持续维护这款原生 macOS 工具。

This is an **unofficial personal fork**, maintained by [dxiongya](https://github.com/dxiongya), of [Maccy by Alex Rodionov and contributors](https://github.com/p0deje/Maccy). It is not an official release or endorsed by upstream. Original copyright notices, the MIT license, upstream commit history and sponsorship link are preserved.

- 官方项目 / Upstream: [p0deje/Maccy](https://github.com/p0deje/Maccy) · [maccy.app](https://maccy.app)
- 支持原作者 / Support the original author: [Buy Me a Coffee](https://www.buymeacoffee.com/p0deje)
- 定制内容、构建与验证范围 / Changes, build and validation: [CUSTOMIZATION.md](CUSTOMIZATION.md)
- 定制版问题请提交到 [本仓库 Issues](https://github.com/dxiongya/maccy-custom/issues)，请勿让上游维护者承担本 fork 的支持工作。

定制内容：收藏文件夹与备注、独立置顶/收藏操作、键盘收藏与文件夹切换、图片/OCR 内存回收、统一原生图标及局部动效。加密收藏属于实验性实现，Release 默认禁用启用入口。没有发布经过公证的安装包。

下面保留上游介绍；官方徽章、安装方式和原作者的动机均指向**上游 Maccy**，不代表本 fork 的发布状态。

---

> [!WARNING]
> **Beware of fake websites impersonating Maccy.** Malicious sites (such as `maccyapp.net` and `maccyapp.com`) distribute malware disguised as Maccy. [**maccy.app**](https://maccy.app) is the **only** official website.

<img width="128px" src="https://maccy.app/img/maccy/Logo.png" alt="Logo" />

# [Maccy](https://maccy.app)

[![Downloads](https://img.shields.io/github/downloads/p0deje/Maccy/total.svg)](https://github.com/p0deje/Maccy/releases/latest)
[![Build Status](https://img.shields.io/bitrise/716921b669780314/master?token=3pMiCb5dpFzlO-7jTYtO3Q)](https://app.bitrise.io/app/716921b669780314)

Maccy is a lightweight clipboard manager for macOS. It keeps the history of what you copy
and lets you quickly navigate, search, and use previous clipboard contents.

Maccy works on macOS Sonoma 14 or higher.

<!-- vim-markdown-toc GFM -->

* [Features](#features)
* [Install](#install)
* [Usage](#usage)
* [Advanced](#advanced)
  * [Ignore Copied Items](#ignore-copied-items)
  * [Ignore Custom Copy Types](#ignore-custom-copy-types)
  * [Speed up Clipboard Check Interval](#speed-up-clipboard-check-interval)
* [FAQ](#faq)
  * [Why doesn't it paste when I select an item in history?](#why-doesnt-it-paste-when-i-select-an-item-in-history)
  * [When assigning a hotkey to open Maccy, it says that this hotkey is already used in some system setting.](#when-assigning-a-hotkey-to-open-maccy-it-says-that-this-hotkey-is-already-used-in-some-system-setting)
  * [How to restore hidden footer?](#how-to-restore-hidden-footer)
  * [How to ignore copies from Universal Clipboard?](#how-to-ignore-copies-from-universal-clipboard)
  * [My keyboard shortcut stopped working in password fields. How do I fix this?](#my-keyboard-shortcut-stopped-working-in-password-fields-how-do-i-fix-this)
* [Translations](#translations)
* [Motivation](#motivation)
* [License](#license)

<!-- vim-markdown-toc -->

## Features

* Lightweight and fast
* Keyboard-first
* Secure and private
* Native UI
* Open source and free

## Install

The following installs **upstream Maccy**, not this custom fork. For this fork, see [build instructions](CUSTOMIZATION.md#build).

Download the latest version from the [releases](https://github.com/p0deje/Maccy/releases/latest) page, or use [Homebrew](https://brew.sh/):

```sh
brew install maccy
```

## Usage

1. <kbd>SHIFT (⇧)</kbd> + <kbd>COMMAND (⌘)</kbd> + <kbd>C</kbd> to popup Maccy or click on its icon in the menu bar.
2. Type what you want to find.
3. To select the history item you wish to copy, press <kbd>ENTER</kbd>, or click the item, or use <kbd>COMMAND (⌘)</kbd> + `n` shortcut.
4. To choose the history item and paste, press <kbd>OPTION (⌥)</kbd> + <kbd>ENTER</kbd>, or <kbd>OPTION (⌥)</kbd> + <kbd>CLICK</kbd> the item, or use <kbd>OPTION (⌥)</kbd> + `n` shortcut.
5. To choose the history item and paste without formatting, press <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> + <kbd>ENTER</kbd>, or <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> + <kbd>CLICK</kbd> the item, or use <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> + `n` shortcut.
6. To delete the history item, press <kbd>OPTION (⌥)</kbd> + <kbd>DELETE (⌫)</kbd>.
7. To see the full text of the history item, wait a couple of seconds for tooltip.
8. To pin the history item so that it remains on top of the list, press <kbd>OPTION (⌥)</kbd> + <kbd>P</kbd>. The item will be moved to the top with a random but permanent keyboard shortcut. To unpin it, press <kbd>OPTION (⌥)</kbd> + <kbd>P</kbd> again.
9. To clear all unpinned items, select _Clear_ in the menu, or press <kbd>OPTION (⌥)</kbd> + <kbd>COMMAND (⌘)</kbd> + <kbd>DELETE (⌫)</kbd>. To clear all items including pinned, select _Clear_ in the menu with  <kbd>OPTION (⌥)</kbd> pressed, or press <kbd>SHIFT (⇧)</kbd> + <kbd>OPTION (⌥)</kbd> + <kbd>COMMAND (⌘)</kbd> + <kbd>DELETE (⌫)</kbd>.
10. To disable Maccy and ignore new copies, click on the menu icon with <kbd>OPTION (⌥)</kbd> pressed.
11. To ignore only the next copy, click on the menu icon with <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> pressed.
12. To customize the behavior, check "Preferences…" window, or press <kbd>COMMAND (⌘)</kbd> + <kbd>,</kbd>.

## Advanced

### Favorites and folders (local build)

Click the pin beside a history item to pin or unpin it. Click its star to save it
to the default favorites folder, choose another folder, or create a folder.
Pinning and favoriting are independent.

Use the compact folder bar below search to browse a folder, or choose **History**
to return to the full list. Search applies to the selected folder. Click **+** to
create a folder; select a folder and click the pencil, or right-click its tab, to
rename it. Click a filled star to move an item or remove it from favorites.

With search empty, press **⌥→** on a selected item to open the keyboard favorites
picker. Use **↑ / ↓** to choose a folder, **Return** to save and return to the list,
or **Esc** to cancel. **← / →** switches folder tabs without wrapping at the ends.
These shortcuts leave search text editing and input-method composition untouched.

Favorites survive the history size limit, normal Clear, and Clear on Quit.
**Clear all** deletes unencrypted favorites, but never encrypted favorites. An encrypted
favorite can be deleted individually after unlocking.
Folder names and membership are stored locally and survive restarts.

### Encrypted favorites (opt-in local feature)

The installed memory-fix build uses `MACCY_PERFORMANCE_RELEASE` and keeps encryption
setup unavailable while that feature awaits its separate validation.

Preferences → Storage → Encrypted favorites offers independent passwords or
Touch ID / the Mac login password. System authentication requires a stable
developer-signed app; temporary/ad-hoc builds explicitly disable that choice.
Enabling it requires an in-app acknowledgement; existing installations are not
silently migrated. Notes are edited in the star popover, shown in preview and
searched as secondary case-insensitive matches; copying uses original content only.

All folders, titles, notes, source metadata and clipboard payloads in favorites
are protected under one random AES-256-GCM vault key. Individual payloads use
fresh nonces and purpose/record-bound authenticated data, so editing notes does
not rewrite image payloads. Persistent `HistoryItem` rows become ciphertext-only
placeholders; decrypted display models are never inserted into SwiftData.
Independent passwords wrap the key using PBKDF2-HMAC-SHA256 (600,000 rounds,
32-byte random salt) and AES-GCM. Passwords are not saved. Mac mode stores the
key in the data-protection Keychain, device-only, requiring
[user presence](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/userpresence).
There is no fallback to an unprotected key if signing or authentication fails.
Changing the unlock method always verifies the current credential first and rotates
the data key; pre-change credentials cannot decrypt subsequent saves. Older backups
retain their original credentials.

The remembered duration is 1–120 minutes (default 15). Actual keyboard, click,
scroll, save and copy actions in favorites can renew it; hovering/background
updates do not. The monotonic lease exists only in memory. Expiry, screen lock,
session deactivation, sleep and exit discard the key and visible plaintext;
reopening/restarting does not restore an unlocked session. Shortcuts cannot
export vault items to plaintext files. Vault copies, including OCR text, are
marked concealed and are not recorded in ordinary history; on lock, only an
unchanged vault-owned clipboard is cleared.

Security boundaries: migration removes live plaintext records and compacts the
database off the UI thread. Failed cleanup is explicitly shown for retry. Old
backups, logs, APFS/Time Machine snapshots, original files referred to by URLs,
other clipboard managers and copies already sent to other applications cannot
be retroactively protected. This is not a defense against malware reading an
unlocked process, screenshots, or guaranteed physical RAM/SSD erasure. A forgotten
independent password has no recovery backdoor. Mac-mode database backups require
the original Mac's protected Keychain key; a database-only backup is insufficient.

Headless crypto/lease checks (no application launch or real user data):

```sh
xcrun swiftc Maccy/FavoritesVaultCrypto.swift scripts/vault-smoke.swift -o /tmp/maccy-vault-smoke
/tmp/maccy-vault-smoke
```

Native Touch ID/password prompts and UI migration are not covered by these checks;
they need a signed, isolated interactive validation before a security release.

### Ignore Copied Items

You can tell Maccy to ignore all copied items:

```sh
defaults write org.p0deje.Maccy ignoreEvents true # default is false
```

This is useful if you have some workflow for copying sensitive data. You can set `ignoreEvents` to true, copy the data and set `ignoreEvents` back to false.

You can also click the menu icon with <kbd>OPTION (⌥)</kbd> pressed. To ignore only the next copy, click with <kbd>OPTION (⌥)</kbd> + <kbd>SHIFT (⇧)</kbd> pressed.

### Ignore Custom Copy Types

By default Maccy will ignore certain copy types that are considered to be confidential
or temporary. The default list always include the following types:

* `org.nspasteboard.TransientType`
* `org.nspasteboard.ConcealedType`
* `org.nspasteboard.AutoGeneratedType`

Also, default configuration includes the following types but they can be removed
or overwritten:

* `com.agilebits.onepassword`
* `com.typeit4me.clipping`
* `de.petermaurer.TransientPasteboardType`
* `Pasteboard generator type`
* `net.antelle.keeweb`

You can add additional custom types using settings.
To find what custom types are used by an application, you can use
free application [Pasteboard-Viewer](https://github.com/sindresorhus/Pasteboard-Viewer).
Simply download the application, open it, copy something from the application you
want to ignore and look for any custom types in the left sidebar. [Here is an example
of using this approach to ignore Adobe InDesign](https://github.com/p0deje/Maccy/issues/125).

### Speed up Clipboard Check Interval

By default, Maccy checks clipboard every 500 ms, which should be enough for most users. If you want
to speed it up, you can change it with `defaults`:

```sh
defaults write org.p0deje.Maccy clipboardCheckInterval 0.1 # 100 ms
```

## FAQ

### Why doesn't it paste when I select an item in history?

1. Make sure you have "Paste automatically" enabled in Preferences.
2. Make sure "Maccy" is added to System Settings -> Privacy & Security -> Accessibility.

### When assigning a hotkey to open Maccy, it says that this hotkey is already used in some system setting.

1. Open System settings -> Keyboard -> Keyboard Shortcuts.
2. Find where that hotkey is used. For example, "Convert text to simplified Chinese" is under Services -> Text.
3. Disable that hotkey or remove assigned combination ([screenshot](https://github.com/p0deje/Maccy/assets/576152/446719e6-c3e5-4eb0-95fb-5a811066487f)).
4. Restart Maccy.
5. Assign hotkey in Maccy settings.

### How to restore hidden footer?

1. Open Maccy window.
2. Press <kbd>COMMAND (⌘)</kbd> + <kbd>,</kbd> to open preferences.
3. Enable footer in Appearance section.

If for some reason it doesn't work, run the following command in Terminal.app:

```sh
defaults write org.p0deje.Maccy showFooter 1
```

### How to ignore copies from [Universal Clipboard](https://support.apple.com/en-us/102430)?

1. Open Preferences -> Ignore -> Pasteboard Types.
2. Add `com.apple.is-remote-clipboard`.

### My keyboard shortcut stopped working in password fields. How do I fix this?

If your shortcut produces a character (like `Option+C` → "ç"), macOS security may block it in password fields. Use [Karabiner-Elements](https://karabiner-elements.pqrs.org/) to remap your shortcut to a different combination like `Cmd+Shift+C`. [See detailed solution](docs/keyboard-shortcut-password-fields.md).

## Translations

The translations are hosted in [Weblate](https://hosted.weblate.org/engage/maccy/).
You can use it to suggest changes in translations and localize the application to a new language.

[![Translation status](https://hosted.weblate.org/widget/maccy/multi-auto.svg)](https://hosted.weblate.org/engage/maccy/)

## Motivation

There are dozens of similar applications out there, so why build another?
Over the past years since I moved from Linux to macOS, I struggled to find
a clipboard manager that is as free and simple as [Parcellite](http://parcellite.sourceforge.net),
but I couldn't. So I've decided to build one.

Also, I wanted to learn Swift and get acquainted with macOS application development.


## License

[MIT](./LICENSE)
