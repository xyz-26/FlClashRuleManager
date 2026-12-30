# FlClashRuleManager

> 原生 macOS 可视化应用分流规则管理器，基于 **Swift + SwiftUI**（零第三方依赖），通过 FlClash **External Controller** 与本地 `classical` `RULE-SET` 实现 **零重启热更新**。

A lightweight, zero-dependency native macOS SwiftUI companion for **FlClash** that visually manages per-app and general routing rules with zero-restart hot reload.

## ✨ 核心特性

- **概览首页**：启动默认展示连接状态、可点击统计卡片、最近一次出口健康度摘要与快捷入口。
- **零重启热更新与单节点槽位池**：通过 `PUT /providers/rules/frm-*` 即时刷新规则，并内置隐藏单节点槽位（`FRM-Slot-1..16`），切换单节点规则目标无需重启 FlClash。
- **主动节点检测与本地缓存**：支持 `快速`（分流与地区一致性）与 `详细`（可选用户自行下载的 `oneclickvirt/UnlockTests`，Apache-2.0）双模式，支持策略组后台无感并发批量检测（颜色点图例 + 点击展开详情），并提供按节点本地缓存、最后检测时间与过期提示（纯被动缓存，启动不自动发请求）。
- **可视化应用选择器**：自动扫描 `/Applications`、`~/Applications`、`/System/Applications`（自动解析软链真实路径，显示高清原生图标），支持多选批量添加与命令行二进制选择。
- **按需挂载订阅节点**：可搜索选择内置策略（`DIRECT` / `REJECT` / `REJECT-DROP`）、策略组，以及订阅里的任意具体节点（仅挂载规则实际引用到的节点，避免膨胀）。
- **单应用复合规则**：支持全部 6 种 `PROCESS-*` 模式，可叠加 `AND` / `NOT` 子条件（含 `DOMAIN*`、`IP-CIDR`、`IP-CIDR6`、`DST-PORT`、`NETWORK`）。
- **通用规则与预设**：域名 / IP / 端口与复合规则分组管理，内置幂等预设（Tailscale 直连、EasyTier 直连、局域网直连、全局禁 QUIC）。
- **实时连接与精准断流**：查看 `GET /connections` 一键转为规则；热更新时**仅断开规则发生变更的受影响旧连接**（可在设置中关闭）。
- **安全与容错**：
  - 「一键自动接入」执行前弹二次确认，探测 FlClash 数据库 Schema，确保 FlClash 完全退出后先备份再事务写入，失败自动回滚；
  - 提供对称的 **「解除 FlClash 绑定」** 按钮；
  - 导出备份默认剥离 `controllerSecret`，本地 `rules.json` 自动设为 `0600` 权限；
  - 内置规则语法校验、重复冲突提示、单步删除撤销（`⌥⌘Z`）与未保存退出确认。

## 🛠 工作原理

```
FlClashRuleManager (SwiftUI)
  ├── rules.json                      # 源数据（0600 权限）
  ├── rulesets/frm-*.yaml             # 按目标分桶的 classical 规则集
  ├── flclash-bridge.js               # 一次性绑定到 FlClash 的纯 JS 覆写脚本
  │       │
  │       ▼ (镜像到 FlClash 解析后的哈希路径)
  └── PUT 127.0.0.1:9090/providers/rules/frm-*   # 零重启热更新
```

- 策略组与节点 ID 使用纯 ASCII 的 `FNV-1a 32-bit` 哈希（`frm-g-<8hex>`），Swift 与 `flclash-bridge.js` 完全一致，兼容中文与 Emoji 名称。
- **兼容性**：已在 **FlClash v0.9.4**（macOS 13+）实测通过。

## 🚀 快速开始

1. 打开 `FlClashRuleManager.app`（首次打开未公证构建如遇 Gatekeeper 提示，可执行 `xattr -dr com.apple.quarantine FlClashRuleManager.app`）。
2. 在首页或「接入与设置」点击 **「一键自动接入 FlClash」**：
   - 自动备份 FlClash 的 `database.sqlite` 与 `com.follow.clash.plist`；
   - 若未开启外部控制器，自动启用 `127.0.0.1:9090` 并生成随机 32 位 Secret（已有配置原样保留）；
   - 自动绑定 `flclash-bridge.js`，完成后自动将 FlClash 重新打开到前台（不会改动你的 `autoRun` 设置），启动代理后按 `⌘R` 即可同步状态。
3. 之后每次增删改规则，按 **`⌘S`** 即可零重启生效。

> **卸载 / 还原**：点击「接入与设置 → 解除 FlClash 绑定」，会自动备份并移除桥接脚本、还原订阅设置（本工具内的 `rules.json` 会保留）。

## 🔨 从源码构建

需要 macOS 13+ 与 Swift 5.9+：

```bash
# 运行单元测试（支持 Command Line Tools Swift 6+，无需安装完整 Xcode）
bash scripts/test_local.sh

# 构建当前架构 Release .app
bash scripts/build_app.sh

# 构建 Apple Silicon + Intel 通用包（可选同时打包 .dmg / .zip 与 SHA256SUMS.txt）
bash scripts/build_app.sh --universal --zip --dmg

# 本地一键构建并上传 GitHub Release（无需排队线上 Actions）
bash scripts/release_local.sh v0.1.0 --upload
```

打包产物位于 `dist/FlClashRuleManager.app`。图标由 `scripts/generate_icon.swift` 自动生成。

## License

[MIT](./LICENSE)
