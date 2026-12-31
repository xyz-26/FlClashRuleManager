# Changelog

All notable changes to this project will be documented in this file.

## [0.2.0]

### Added
- **Windows portable edition** (`windows/`): zero-CGO Go 1.23 backend (`modernc.org/sqlite`), embedded React 18 / TypeScript / Tailwind 3 / Vite 5 web UI aligned with the native macOS SwiftUI views, embedded multi-size app icon (`.ico` / PE `.syso` / favicon), Win32 system tray, and cross-platform packaging script (`scripts/build_windows.sh`).
- **Smart Windows app discovery**: Desktop & Start Menu `.lnk` shortcut resolution (with noise filtering for uninstallers/help links/system tools), smart app root normalization (stripping version/wrapper leaf folders such as `app-x.y.z`, `[version]`, `Application`, `bin`), Task Manager-style `运行中进程` view (visible windows vs. background, PE `FileDescription`, parent-child grouping, noise toggle), dual folder-level / single-process selection, and protected system/shared directory guards.
- **Manual file, folder & pasted-path rule creation** on both macOS and Windows (supports quoted paths, wildcards, `.app` bundles, and Windows `.lnk` shortcuts).
- **3-state `find-process-mode` segmented control** (`关闭 / 按需 / 始终` for `off / strict / always`) in the `实时连接` toolbar on both macOS and Windows (in-memory hot switch via `PATCH /configs`, never restarts or modifies host FlClash config).
- **Corrupt `rules.json` protection** on both macOS and Windows: backs up unparseable files to `rules.json.corrupt.<timestamp>` (`0600` permissions), surfaces an error banner, and skips overwriting on startup.
- **Loading feedback** across Windows Web UI rule-add/save/pick/scan/preset actions and macOS `AppPickerSheet` app rescanning.
- **Path-filtered CI & parallel multi-platform Release workflows** (`.github/workflows/ci.yml`, `.github/workflows/release.yml`) adding `windows-latest` Go vet/test/build alongside `macos-15`.

### Changed
- `应用并热更新` toolbar button on both macOS and Windows is now muted gray when clean (still clickable to re-push) and prominent blue when there are unsaved changes, without the `*` asterisk.
- Windows `FlClash` auto-binder now handles WAL-mode SQLite (`checkpoint` + `-wal`/`-shm` backup/restore) and ignores access-denied errors for SYSTEM-owned `FlClashCore.exe` in TUN mode; Windows `AutoBind` / `Unbind` / slot-expansion endpoints set `isBinding` synchronously to avoid UI polling races.
- Fixed Windows `UnlockTests` (`ut`) download URL (release assets omit `.exe` suffix) and temp/backup executable naming (`ut.tmp.exe` / `ut.bak.exe`).
- Fixed Windows Web UI `TargetPicker` clipping/mispositioning via viewport-clamped `createPortal` popover, hardened modal flex/grid layouts, and fixed a stale-closure overwrite bug in the `实时连接` 2-second auto-refresh interval.
- Added automatic Command Line Tools SDK fallback (`MacOSX26*.sdk` when `MacOSX27*.sdk` lacks `SwiftUIMacros`) in `scripts/build_app.sh` and `scripts/test_local.sh`.

## [0.1.0]

### Added
- Default `概览` (Overview) home tab with connection status, clickable metric cards, latest exit health summary, and aligned quick navigation.
- Active node drift & AI unlock detection (`快速` / `详细` modes) with optional user-downloaded `oneclickvirt/UnlockTests` engine (Apache-2.0) and manual download links.
- Silent concurrent proxy-group batch detection via hidden `FRM-Probe-*` groups and loopback listeners (`127.0.0.1:17901..17904`), featuring color-dot health legend (`🟢` / `🟠` / `🔴` / `⚪`) and click-to-expand detail drawers.
- Per-node passive local cache (`probe-cache.json`) with last-checked timestamps, 30-minute staleness indicators on both `概览` and `节点检测`, active-node switching isolation, and cache clear control.
- Hidden single-node slot pool (`FRM-Slot-1..16`) enabling zero-restart switching for single-node rule targets.
- Local Swift Testing runner (`scripts/test_local.sh`) that runs all 26 unit tests with Command Line Tools without requiring full Xcode.

### Changed
- Reliable foreground FlClash relaunch after binding/upgrading and automatic UI refresh on activation/controller updates.

## [0.0.1]

### Added
- Native macOS SwiftUI app with zero third-party dependencies (`macOS 13+`).
- Visual macOS app picker scanning `/Applications`, `~/Applications`, and `/System/Applications` with symlink resolution, native app icons, multi-select batch adding, and CLI binary selection.
- Full support for `PROCESS-*` modes and per-app `AND`/`NOT` sub-conditions (including `IP-CIDR` and `IP-CIDR6` with `no-resolve`).
- General rules editor with one-click idempotent presets (Tailscale direct, EasyTier direct, LAN direct, block QUIC UDP 443).
- Demand-mounted subscription node selection via searchable popover (`built-ins` / `proxy groups` / `individual nodes`).
- Live connections monitor (`GET /connections`) with one-click rule creation and single/bulk connection closing.
- Zero-restart hot reload via FlClash External Controller (`PUT /providers/rules/frm-*`) with automatic mirroring to FlClash's resolved hashed `rule-providers` paths.
- One-click auto-bind & symmetrical unbind with automatic `database.sqlite` / plist backup, `profiles` + `scripts` schema probing, native `NSRunningApplication` quit check (zero Automation TCC prompt), rollback on failure, and foreground FlClash relaunch (never mutates `autoRun`).
- Rule input validation (strict `inet_pton` IPv4/IPv6 CIDR, multi-port `/` lists, domain whitespace, balanced parentheses), duplicate conflict detection, single-step undo for deletions (`⌥⌘Z`), unsaved-changes quit confirmation (aborts quit on save error), secret-stripped JSON export (and local secret preservation on import), and `0600` local config permissions.
- Native vector macOS `.icns` app icon generator and GitHub Actions CI workflow.
