# Changelog

All notable changes to this project will be documented in this file.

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
