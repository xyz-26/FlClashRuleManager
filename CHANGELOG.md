# Changelog

All notable changes to this project will be documented in this file.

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
