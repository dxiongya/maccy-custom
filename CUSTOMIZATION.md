# Maccy Custom

## Attribution / 致谢

Maccy was created by **Alex Rodionov (p0deje)** and developed by its upstream
contributors. This is an unofficial personal fork maintained by **dxiongya**.
The original name, icon and source identify its origin, not endorsement or
ownership of upstream work. 感谢原作者及所有贡献者，请优先关注和支持原项目。

- Source: <https://github.com/p0deje/Maccy>
- Official website: <https://maccy.app>
- Support the original author: <https://www.buymeacoffee.com/p0deje>
- License: [MIT](LICENSE), original copyright notice unchanged.

Customizations start from upstream commit
[`c376789c5d377b7c520b6f6e91f3f3a1aa28640b`](https://github.com/p0deje/Maccy/commit/c376789c5d377b7c520b6f6e91f3f3a1aa28640b).
This pinned baseline is not a claim to include current upstream releases.
Full upstream history is preserved; custom changes use separate commits.

## Custom behavior / 定制内容

- Compact favorites folders, creation, rename and stable folder IDs.
- Independent pin/favorite actions with consistent SF Symbols and active states.
- Notes in the favorite picker; searchable, excluded from content copying.
- With search empty: `← / →` switches folders; `Option + →` opens favorites;
  `↑ / ↓` chooses a destination; Return saves; Esc cancels.
- Native anchored popover, local feedback, reduced-motion support and immediate
  keyboard navigation; no whole-list implicit animation.
- Background thumbnail/preview decoding, bounded OCR, hidden-image release,
  cancellation, lightweight departing rows and direct model observation.
- Isolated DEBUG fixtures and headless checks. No personal clipboard records,
  database, backups, credentials or generated app bundles are included.

OCR functionality originated upstream. This fork changes its scheduling and
memory handling; it does not claim to have introduced OCR into Maccy.
Motion choices were informed by [emilkowalski/skills](https://github.com/emilkowalski/skills),
implemented with native SwiftUI/AppKit without adding that project as a dependency.

## Experimental encryption / 实验性加密

The source includes a prototype for whole-favorites locking, independent-password
or Mac-authenticated key access, encrypted notes and activity-based session renewal.
**It is not a security-reviewed or production-validated vault.** Release builds
define `MACCY_PERFORMANCE_RELEASE`, disabling setup. DEBUG exposes it for
development. Authentication, interruption recovery and long-running migration
still require isolated validation. Do not rely on this prototype for critical
secrets. See the [README security boundaries](README.md#encrypted-favorites-opt-in-local-feature).

## Build

Requires macOS 14+, Xcode with a compatible macOS SDK and Swift Package Manager
dependencies. Open `Maccy.xcodeproj`, select `Maccy`, and use your own signing team.
Upstream signing values are not credentials or permission to sign as its author.

Local ad-hoc Release build, without installing or launching:

```sh
xcodebuild -project Maccy.xcodeproj -scheme Maccy -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/maccy-custom-build \
  MACCY_BUNDLE_SUFFIX=.Custom CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= build
```

Use an architecture appropriate to your Mac. Ad-hoc builds are not notarized and
cannot provide stable developer identity for Mac-authenticated vault keys.
The `.Custom` suffix separates storage identity, but clipboard and global shortcuts
are still machine-wide. Do not run two watchers against sensitive data as a test.

The upstream Sparkle updater is disabled in this fork to prevent official updates
from replacing customizations. Update by reviewing and building this repository.
No signed binaries, notarized releases or automatic update feed are provided.

## Validation scope / 验证范围

Previous local checks covered favorites models, keyboard behavior, a disposable
database copy, bounded image rendering, 300 retired-model releases and 16 crypto
and lease checks. These are not a complete test suite result for every later
commit or a guarantee of long-running memory usage. A restarted process versus
a 17-day process alone does not prove all memory growth has been eliminated.

Headless crypto checks (no application launch):

```sh
xcrun swiftc Maccy/FavoritesVaultCrypto.swift scripts/vault-smoke.swift \
  -o /tmp/maccy-custom-vault-smoke
/tmp/maccy-custom-vault-smoke
```

`scripts/history-memory-smoke.swift` compiles with production model sources and
service stubs, not alone. It uses disposable data, not the installed database.

## Support and contributions

Report custom issues to [this fork](https://github.com/dxiongya/maccy-custom/issues).
Upstream maintainers are not responsible for this fork. Report upstream only
after reproducing a bug in an unmodified version. Future contributions should be
focused patches following upstream guidelines, not a bundle of personal changes.
