# FlClashRuleManager

> 跨平台（**macOS 原生 SwiftUI** + **Windows 单文件便携版 Go / 内嵌 React Web UI**）可视化 **FlClash** 应用分流规则管理器，通过 External Controller 与本地 `classical` `RULE-SET` 实现 **零重启热更新**。

A lightweight visual companion for **FlClash** on **macOS** (zero-dependency native Swift + SwiftUI) and **Windows** (single portable `CGO_ENABLED=0` Go executable with embedded React Web UI and Win32 system tray) that manages per-app and general routing rules with zero-restart hot reload.

## ✨ 核心特性

### 双端通用
- **概览首页**：启动默认展示连接状态、可点击统计卡片、最近一次出口健康度摘要与快捷入口。
- **零重启热更新与单节点槽位池**：通过 `PUT /providers/rules/frm-*` 即时刷新规则，内置隐藏单节点槽位（`FRM-Slot-1..16`），切换单节点规则目标无需重启 FlClash。
- **100% 配置与协议兼容**：macOS 与 Windows 共用相同的 `rules.json` Schema、`flclash-bridge.js` 桥接脚本、`FNV-1a 32-bit` 策略组/节点 ID 算法与隐藏槽位池。
- **主动节点检测与本地缓存**：支持 `快速`（分流与地区一致性）与 `详细`（可选用户自行下载的 `oneclickvirt/UnlockTests`，Apache-2.0）双模式，支持策略组后台无感并发批量检测（颜色点图例 + 点击展开详情），并提供按节点本地缓存、最后检测时间与过期提示（纯被动缓存，启动不自动发请求）。
- **手动选择与粘贴路径**：支持选择具体可执行文件/目录，或直接粘贴带引号路径（如资源管理器“复制文件地址”）、通配符及快捷方式（Windows `.lnk`）。
- **按需挂载订阅节点**：可搜索选择内置策略（`DIRECT` / `REJECT` / `REJECT-DROP`）、策略组，以及订阅里的任意具体节点（仅挂载规则实际引用到的节点，避免膨胀）。
- **单应用复合规则**：支持全部 6 种 `PROCESS-*` 模式，可叠加 `AND` / `NOT` 子条件（含 `DOMAIN*`、`IP-CIDR`、`IP-CIDR6`、`DST-PORT`、`NETWORK`）。
- **通用规则与预设**：域名 / IP / 端口与复合规则分组管理，内置幂等预设（Tailscale 直连、EasyTier 直连、局域网直连、全局禁 QUIC）。
- **实时连接与三态进程查找**：查看 `GET /connections` 一键转为规则；热更新时**仅断开规则发生变更的受影响旧连接**（可在设置中关闭）；工具栏内置 Mihomo `find-process-mode` 三态分段开关（`关闭 / 按需 / 始终`），纯内存热切换，**不重启或修改宿主机 FlClash 配置**。
- **清晰的保存与热更新交互**：增删改先暂存，点击「应用并热更新」时统一落盘并热推送；按钮在无改动时呈浅灰态（仍可手动重推），有未应用改动时高亮蓝色。
- **安全与容错**：
  - 「一键自动接入」执行前弹二次确认，探测 FlClash 数据库 Schema，确保 FlClash 完全退出后先备份再事务写入，失败自动回滚；
  - 提供对称的 **「解除 FlClash 绑定」** 按钮；
  - 导出备份默认剥离 `controllerSecret`，本地 `rules.json` 自动设为 `0600` 权限；
  - `rules.json` 损坏无法解析时自动备份为 `rules.json.corrupt.<时间戳>`，跳过启动覆盖写入并提示错误；
  - 内置规则语法校验、重复冲突提示、单步删除撤销与未保存提醒。

### macOS 原生版专属
- 自动扫描 `/Applications`、`~/Applications`、`/System/Applications`（自动解析软链真实路径，显示高清原生图标），支持多选批量添加与命令行二进制选择。
- 基于 `NSRunningApplication` 检测退出状态（零 Automation TCC 授权弹窗），支持未保存退出确认。

### Windows 便携版专属
- **单文件便携 `.exe`**（`CGO_ENABLED=0` 纯 Go，内置应用图标与 Win32 系统托盘），UI 与交互 1:1 对齐 macOS 版。
- **智能应用根目录归并**：自动向上剥离版本/包装子目录（如 `app-1.29.3`、`[3.9.10.27]`、`v2.4.1`、`Application`、`bin` 等），避免同一应用拆成多条杂项。
- **桌面与开始菜单快捷方式解析**：自动解析 `.lnk` 并过滤卸载器、帮助/readme、系统工具等噪声快捷方式。
- **任务管理器风格「运行中进程」视图**：区分「桌面应用（有窗口）」与「后台进程」，读取 PE `FileDescription`，按父子/同根关系分组，支持目录通配与单进程双粒度添加，并默认隐藏系统/驱动后台进程。
- **受保护公共目录防护**：拒绝为盘符根、`Windows`、`Program Files`、`Users`、`Desktop`、`Downloads`、`go\bin` 等公共根目录创建整目录通配规则；单文件选中公共目录时自动退回 `PROCESS-PATH`。
- **WAL 安全 SQLite 绑定**：兼容 FlClash Windows 版 `journal_mode=wal` 数据库（备份前 checkpoint、同步 `-wal`/`-shm`），并兼容 TUN 模式下以 `NT AUTHORITY\SYSTEM` 运行的 `FlClashCore.exe`。

## 🛠 工作原理

```
FlClashRuleManager (macOS SwiftUI / Windows Go + Web UI)
  ├── rules.json                      # 源数据（0600 权限，应用时统一落盘）
  ├── rulesets/frm-*.yaml             # 按目标分桶的 classical 规则集
  ├── flclash-bridge.js               # 一次性绑定到 FlClash 的纯 JS 覆写脚本
  │       │
  │       ▼ (镜像到 FlClash 解析后的哈希路径)
  └── PUT 127.0.0.1:9090/providers/rules/frm-*   # 零重启热更新
```

- 策略组与节点 ID 使用纯 ASCII 的 `FNV-1a 32-bit` 哈希（`frm-g-<8hex>`），Swift、Go 与 `flclash-bridge.js` 完全一致，兼容中文与 Emoji 名称。
- **兼容性**：已在 **FlClash v0.9.4**（macOS 13+ 与 Windows 10/11）实测通过。

## 🚀 快速开始

### macOS
1. 打开 `FlClashRuleManager.app`（首次打开未公证构建如遇 Gatekeeper 提示，可执行 `xattr -dr com.apple.quarantine FlClashRuleManager.app`）。
2. 在首页或「接入与设置」点击 **「一键自动接入 FlClash」**：
   - 自动备份 FlClash 的 `database.sqlite` 与 `com.follow.clash.plist`；
   - 若未开启外部控制器，自动启用 `127.0.0.1:9090` 并生成随机 32 位 Secret（已有配置原样保留）；
   - 自动绑定 `flclash-bridge.js`，完成后将 FlClash 重新打开到前台（不会改动 `autoRun` 设置），启动代理后按 `⌘R` 即可同步状态。
3. 之后每次增删改规则，按 **`⌘S`** 即可零重启生效。

### Windows
1. 下载并双击运行便携版 `FlClashRuleManager.exe`（无需安装；首次运行会在系统托盘常驻并自动打开本地管理页面 `http://127.0.0.1:17899`，右键托盘图标可重新打开页面、打开数据目录或退出）。
2. 在首页或「接入与设置」点击 **「一键自动接入 FlClash」**：
   - 自动备份 FlClash 的 `database.sqlite`（含 WAL）与 `shared_preferences.json`；
   - 若未开启外部控制器，自动启用 `127.0.0.1:9090` 并生成随机 32 位 Secret（已有配置原样保留）；
   - 自动绑定 `flclash-bridge.js` 并重新打开 FlClash。
3. 之后每次增删改规则，按 **`Ctrl+S`**（或点击工具栏蓝色「应用并热更新」）即可零重启生效。

> **卸载 / 还原**：双端均可点击「接入与设置 → 解除 FlClash 绑定」，会自动备份并移除桥接脚本、还原订阅设置（本工具内的 `rules.json` 会保留）。

## 🔨 从源码构建

### macOS（macOS 13+，Swift 5.9+）

```bash
# 运行单元测试（纯 Command Line Tools 环境下若默认 SDK 缺 SwiftUIMacros，会自动回退兼容 SDK）
bash scripts/test_local.sh

# 构建当前架构 Release .app
bash scripts/build_app.sh

# 构建 Apple Silicon + Intel 通用包（可选同时打包 .dmg / .zip 与 SHA256SUMS.txt）
bash scripts/build_app.sh --universal --zip --dmg

# 本地一键构建并上传双端 GitHub Release（默认 all；可用 --platform macos|windows 单独构建）
bash scripts/release_local.sh v0.2.0 --upload
bash scripts/release_local.sh v0.2.0 --platform windows --upload
```

打包产物位于 `dist/FlClashRuleManager.app`。图标由 `scripts/generate_icon.swift` 自动生成。

### Windows（Go 1.23+，Node.js 18+/20+，pnpm 10）

```bash
# 构建内嵌 Web UI、运行 Go 测试并交叉编译单文件 portable exe（支持 macOS/Linux/Windows）
bash scripts/build_windows.sh v0.2.0
```

打包产物位于 `dist/FlClashRuleManager.exe`、`dist/FlClashRuleManager-v0.2.0-windows-amd64.zip` 与 `dist/SHA256SUMS-windows.txt`。

## License

[MIT](./LICENSE)
