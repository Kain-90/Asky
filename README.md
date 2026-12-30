<a id="top"></a>

<div align="center">

<img src="docs/assets/icon.png" alt="Asky" width="128" height="128" />

# Asky

搜索、剪贴板与常用小工具，一个快捷键呼出。<br />
Search, clipboard, and everyday tools in one native macOS launcher.

<a href="project.yml"><img src="docs/assets/badges/macos.svg" alt="macOS 14+ · Apple Silicon" height="20" /></a> <a href="Packages/KulaCore/Package.swift"><img src="docs/assets/badges/swift.svg" alt="Swift 6.2+" height="20" /></a> <a href="MCPBridge/"><img src="docs/assets/badges/mcp.svg" alt="MCP Bridge" height="20" /></a> <a href="LICENSE"><img src="docs/assets/badges/license.svg" alt="MIT License" height="20" /></a> <a href="https://github.com/Niall-Young/Asky/releases"><img src="docs/assets/badges/release.svg" alt="Downloads on GitHub Releases" height="20" /></a>

[🌐 官网 / Website](https://asky.work/) · [📦 下载 / Download](https://github.com/Niall-Young/Asky/releases) · [🧩 插件文档 / Plugins](docs/plugins.md) · [📖 开发文档 / Docs](docs/development.md) · [💬 Issues](https://github.com/Niall-Young/Asky/issues)

**[中文](#中文) · [English](#english)**

<img src="docs/assets/launcher.png" alt="Asky 快速搜索" width="800" />

</div>

---

<a id="中文"></a>
## 中文

[核心功能](#核心功能) · [插件与 MCP](#插件与-mcp) · [安装](#安装与快速上手) · [快捷键](#常用快捷键与指令) · [开发](#开发与项目结构)

### 核心功能

#### 快速搜索与日常计算

- **全局检索**：按 `⌥Space` 用名称或拼音查找应用、文件、联系人、打开的窗口及前台菜单命令；本地索引遵循 `.gitignore` 并结合修改时间与使用频率排序，支持逐层浏览文件夹。
- **快速链接与网页搜索**：用 `{query}`、`{clipboard}` 创建 Quicklinks；内置多引擎网页搜索（如 `gh SwiftUI`），可自定义别名、快捷键与打开浏览器。
- **计算、换算与取色**：在搜索框内直接计算算式、换算单位/汇率/时区（如 `2 km to m`、`1 USD in JPY`、`UTC 8 in Tokyo`）及双向转换 Unix 时间戳；屏幕取色器支持 HEX / RGB / HSL 并保留最近 200 色。
- **快速预览**：在启动器、剪贴板或记事本中按 `⌘Y` 预览选中项。

#### 内置效率工具

- **[快捷脚本](docs/script-commands.md)**：创建、试运行与导入 Shell、Python、AppleScript、Node.js 脚本（兼容 Raycast 元数据），支持参数提示、桌面进度提示与本地 200 次运行历史。
- **[记事本](docs/notepad.md)**：按 `⌥N` 呼出实时 Markdown 浮窗，支持代码高亮、任务列表、插图与全文检索。
- **[文本片段](docs/snippets.md)**：富文本模板编辑器，支持标签筛选、动态占位符与全局别名自动展开。
- **剪贴板历史**：本机保存文本、图片与文件，离线 OCR 让你凭截图文字找回原图，并按 PNG 或 TIFF 粘贴。
- **截图**：冻结多屏、窗口吸附与像素取色；支持长截图（`capl`）、贴图置顶（`capp`）、离线取字（`capo`）与标注美化。
- **日历、窗口、系统与浏览器**：查看日程与会议倒计时；分屏与一键恢复窗口场景（Window Room）；原生液态玻璃菜单栏系统控制；免扩展本机只读搜索 Chrome、Safari、Dia 与 ego(lite) 的标签页、书签和近 90 天历史。

#### 同步、迁移与隐私

- **iCloud 同步**：支持通过 CloudKit 或 iCloud 云盘增量双向同步笔记与配图、文本片段及通用设置，冲突笔记自动保留副本。
- **备份与 Raycast 导入**：JSON 备份支持按类别选择；支持在本机解密导入 Raycast 2.x `.rayconfig` 及独立的片段 / 快速链接 JSON，可选合并或覆盖。
- **原生与隐私**：基于 SwiftUI 与 AppKit 构建，支持 8 种界面语言与 macOS 26+ 液态玻璃。搜索与剪贴板历史离线可用，不向作者服务器上传数据，详见[隐私政策](PRIVACY.md)。

全新安装后首次打开 Asky 会显示五步欢迎引导，老用户升级时会自动跳过。点击首屏左下角的「从备份导入」，可从 Asky 备份或上述 Raycast 文件中选择要恢复的项目。完成、关闭或成功导入后，引导不再自动弹出。仅 Debug 版可从菜单栏选择「预览欢迎引导」重新打开。

### 插件与 MCP

- **插件系统**：支持从本地或 GitHub Release 安装与更新（SHA-256 校验）。[API v4](docs/plugin-ui.md) 将 TSX 渲染为原生界面，[API v2](docs/plugins.md) 支持原生可执行插件。查看[全部示例](examples/plugins/)（含[静态列表](examples/plugins/symbols/symbols.json)、[交互表单](examples/plugins/studio/src/index.tsx)与 [Swift 插件](examples/plugins/native-echo/asky-plugin.json)）。
- **供外部客户端调用（`asky-mcp`）**：默认关闭，在「设置 › MCP」打开后，可一键连接 Claude Code、Claude Desktop、Cursor、Codex 或 OpenCode，按客户端划分五组权限，所有外部写操作均需原生弹窗确认。

### 安装与快速上手

需要搭载 **Apple Silicon** 且运行 **macOS 14 Sonoma 或更高版本** 的 Mac。

```sh
brew tap niall-young/asky https://github.com/Niall-Young/Asky.git
brew install --cask niall-young/asky/asky
```

也可从 [GitHub Releases](https://github.com/Niall-Young/Asky/releases) 下载 DMG 拖入「应用程序」。发行版经开发者签名与 Apple 公证。在「设置 › 关于」中点「检查更新」，发现新版本后会直接下载，即使已关闭自动更新。Asky 校验 SHA-256 与签名后，点「重启并更新」即可安装。

1. **唤起**：从菜单栏或按 `⌥Space` 打开启动器，输入应用名并回车。
2. **授权**：在「设置 › 系统权限」按需授予辅助功能（自动粘贴、窗口管理）与屏幕录制（截图）权限。
3. **快捷键**：在「设置 › 快捷键」按名称、别名或按键搜索并自定义全局 / 应用内快捷键与指令别名。点击已绑定的快捷键，再点「⌫ 清除」或按退格键即可解绑。

### 常用快捷键与指令

| 功能 | 默认快捷键与指令 |
| --- | --- |
| 快速搜索 | `⌥Space` 唤起，`app` 应用，`file` 文件，`menu` 菜单 |
| 快速预览与操作 | `⌘Y` 预览选中项，`⌘K` 更多操作 |
| 剪贴板历史 | `⌃⇧C` 或 `cb` |
| 记事本 | `⌥N` 或 `note` 打开，`nc` 新建，`ns` 搜索 |
| 快捷脚本 | `scr` 搜索，`scrc` 新建，`scrh` 运行历史 |
| 文本片段 | `sn` 搜索，`snc` 新建，`snm` 管理 |
| 快速链接 | `ql` 搜索，`qlc` 新建 |
| 截图工具 | `cap` 区域/窗口（放大镜按 `C` 取色），`capl` 长图，`capf` 全屏，`capo` 取字，`capp` 贴图（滚轮缩放、`⌥`+滚轮调透明） |
| 日历与联系人 | `cal` 日程，`cals` 搜索，`caln` 新建；`contact` 搜索，`newcontact` 新建 |
| 窗口管理 | `⌃⇧W` 或 `sw` 搜索窗口，`wm` 分屏与场景 |
| 系统与浏览器 | `sa` 系统动作，`ss` 系统设置；`bm` 书签，`st` 标签页，`hy` 历史 |
| 计算、取色与网页 | `calc` 计算历史，`co` 取色，`coh` 取色历史，`> pwd` 终端命令，`go Swift` 网页搜索 |

<details><summary><b>URL Scheme（<code>asky://</code>）</b></summary>

在启动器按 `⇧⌘C` 或从「更多」复制深层链接，供 Apple 快捷指令或终端 `open` 调用。可选参数 `q` 最长 512 字符；外部链接不可直接提交终端命令或退出应用，脚本、带参指令与系统动作首次调用需确认。

| 链接 | 用途 |
| --- | --- |
| `asky://search?q=swift` | 快速搜索 |
| `asky://clipboard?q=hello` | 搜索剪贴板 |
| `asky://windows?q=Xcode` | 搜索打开的窗口 |
| `asky://note/<UUID>` | 打开笔记 |
| `asky://settings/<tab>` | 打开[设置页](Packages/KulaCore/Sources/Router/AskyURLRoute.swift)（如 `iCloudSync`、`mcp`、`scriptCommands`） |
| `asky://color-picker` | 启动屏幕取色 |
| `asky://command/files?q=PDF` / `asky://command/go?q=Swift` | 搜索文件或网页 |
| `asky://command/script-search` / `script-create` / `script-history` | 快捷脚本搜索、新建与运行历史 |
| `asky://script/<UUID>?q=Asky` | 向已保存的快捷脚本传入一个参数 |
| `asky://quicklink/<UUID>?q=Asky` | 带参数打开快速链接 |
| `asky://snippet/<id>` | 展开文本片段 |
| `asky://contact/<id>` | 定位联系人 |
| `asky://window-command/left-half` / `asky://window-room/<UUID>` | 分屏或恢复窗口场景 |
| `asky://system-action/lock-screen` / `asky://system-setting/trackpad` | 执行系统动作或打开系统设置 |
| `asky://shortcut/<name>` | 按名称运行 Apple 快捷指令 |
| `asky://plugin/<plugin-id>/<command>?q=swift` | 运行已启用的插件指令 |

</details>

### 开发与项目结构

构建需要 **Xcode（Swift 6.2+）** 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（默认 Debug 构建需要项目配置的 Developer ID 证书）：

```sh
brew install xcodegen && xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project Asky.xcodeproj -scheme Asky -configuration Debug \
  -derivedDataPath build/DerivedData build
./scripts/open-debug.sh
```

常用检查命令（完整离屏回归、压测、首帧诊断与发布打包流程见 [`docs/development.md`](docs/development.md)）：

```sh
./scripts/check.sh        # 仓库规则、代码健康、变更审查、MCPBridge 构建与 KulaCore 测试
./scripts/check.sh --app  # 追加签名 Debug 构建、本地化及核心离屏回归
```

| 目录 | 职责 |
| --- | --- |
| [`App/`](App/) | SwiftUI 与 AppKit 界面及交互 |
| [`Packages/KulaCore/`](Packages/KulaCore/) | 搜索、存储与系统集成 |
| [`MCPBridge/`](MCPBridge/) | 本地 `asky-mcp` 桥接服务 |
| [`PluginSupport/`](PluginSupport/) | API v1 JavaScript 插件兼容脚本 |
| [`examples/plugins/`](examples/plugins/) | API v4 界面与 API v2 原生插件示例 |
| [`docs/films/pulse/`](docs/films/pulse/) | 宣传片动画、原创配乐与渲染说明 |

使用统计、分享图和更新进度中的数字采用 [DINish Bold 4.007](https://github.com/playbeing/dinish/releases/tag/v4.007)（[SIL OFL 1.1](App/Resources/ThirdParty/DINish/OFL.txt)）。

[使用指南](https://asky.work/docs) · [开发与发布](docs/development.md) · [参与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE) · [English](#english) · [返回顶部 ↑](#top)

---

<a id="english"></a>
## English

[Features](#core-features) · [Plugins](#plugins--mcp) · [Install](#installation--setup) · [Shortcuts](#shortcuts--commands) · [Development](#development--project-structure)

### Core Features

#### Quick Search & Daily Utilities

- **Global search**: Press `⌥Space` to find apps, files, contacts, open windows, and menu commands in the active app by name or Pinyin. Local indexing respects `.gitignore`, ranks newer revisions ahead of stale favorites, and supports folder browsing.
- **Quicklinks & web search**: Build Quicklinks with `{query}` and `{clipboard}`, or use built-in web searches (such as `gh SwiftUI`) with custom aliases, shortcuts, and target browsers.
- **Calculator, conversions & color picker**: Evaluate math, convert units, currencies, and time zones (`2 km to m`, `1 USD in JPY`, `UTC 8 in Tokyo`), and convert Unix timestamps in both directions. Pick screen colors in HEX, RGB, or HSL with a 200-color history.
- **Quick Preview**: Press `⌘Y` in the launcher, clipboard history, or Notepad to preview the selected item.

#### Built-in Tools

- **[Script Commands](docs/script-commands.md#english)**: Create, test-run, and import Shell, Python, AppleScript, and Node.js scripts (with Raycast metadata support), complete with argument prompts, non-blocking progress feedback, and 200-run local history.
- **[Notepad](docs/notepad.md)**: Press `⌥N` for a floating live Markdown editor with syntax highlighting, task lists, embedded images, and full-text search.
- **[Snippets](docs/snippets.md)**: Rich-text template editor with tag filtering, dynamic placeholders, and global alias expansion.
- **Clipboard history**: Stores text, images, and files locally; find screenshots by text inside them via offline OCR and paste as PNG or TIFF.
- **Screenshots**: Freeze all displays, snap to windows, and pick pixel colors; supports scrolling capture (`capl`), pinned overlays (`capp`), offline OCR (`capo`), and annotations/backgrounds.
- **Calendar, windows, system & browsers**: View upcoming events and meeting countdowns; tile windows and restore Window Rooms; control system actions from a native Liquid Glass menu bar panel; search Chrome, Safari, Dia, and ego(lite) tabs, bookmarks, and 90-day history locally with no extensions.

#### Sync, Migration & Privacy

- **iCloud sync**: Incremental two-way sync via CloudKit or iCloud Drive for notes and images, snippets, and shared settings, keeping separate copies on note conflicts.
- **Backups & Raycast import**: JSON backups let you choose categories; locally decrypt and selectively import Raycast 2.x `.rayconfig` archives as well as standalone snippet and quicklink JSON exports.
- **Native & private**: Built with SwiftUI and AppKit in 8 interface languages with Liquid Glass on macOS 26+. Local search and clipboard work offline, and no user data is sent to the developer's servers—see [PRIVACY.md](PRIVACY.md).

Asky opens a five-step welcome tour on first launch after a fresh install. Upgrades skip the tour. Choose **Import from Backup** at the bottom left of the first screen to select what to restore from an Asky backup or a Raycast file. Once you finish or close the tour or successfully import a backup, it won't open automatically again. Only Debug builds offer **Preview Welcome Tour** in the menu bar.

### Plugins & MCP

- **Plugins**: Install and update locally or from GitHub Releases with SHA-256 verification. [API v4](docs/plugin-ui.md) renders TSX components as native views and [API v2](docs/plugins.md) runs native executables. Browse [all examples](examples/plugins/), including a [static list](examples/plugins/symbols/symbols.json), [interactive forms](examples/plugins/studio/src/index.tsx), and a [Swift plugin](examples/plugins/native-echo/asky-plugin.json).
- **Expose Asky (`asky-mcp`)**: Off by default. Once enabled in **Settings › MCP**, connect Claude Code, Claude Desktop, Cursor, Codex, or OpenCode in one click with per-client permissions across five groups; every external write requires confirmation in a native Asky dialog.

### Installation & Setup

Requires **macOS 14 Sonoma or later** on **Apple Silicon**.

```sh
brew tap niall-young/asky https://github.com/Niall-Young/Asky.git
brew install --cask niall-young/asky/asky
```

Or download the notarized DMG from [GitHub Releases](https://github.com/Niall-Young/Asky/releases) and drag Asky into Applications. In **Settings › About**, **Check for Updates** downloads any newer release even when automatic updates are off. Once Asky verifies the SHA-256 checksum and developer signature, choose **Restart and Update**.

1. **Launch**: Open Asky from the menu bar or press `⌥Space`, type an app name, and press `Return`.
2. **Permissions**: Grant Accessibility (auto-paste, window management) and Screen Recording (capture) as needed in **Settings › System Permissions**.
3. **Shortcuts**: Search and customize global/in-app hotkeys and command aliases in **Settings › Shortcuts**. To remove a shortcut, click its keycaps, then click **⌫ Clear** or press Delete.

### Shortcuts & Commands

| Feature | Default shortcuts and aliases |
| --- | --- |
| Quick Search | `⌥Space` open, `app` apps, `file` files, `menu` menu commands |
| Quick Preview & actions | `⌘Y` preview selected item, `⌘K` more actions |
| Clipboard history | `⌃⇧C` or `cb` |
| Notepad | `⌥N` or `note` open, `nc` create, `ns` search |
| Script Commands | `scr` search, `scrc` create, `scrh` run history |
| Snippets | `sn` search, `snc` create, `snm` manage |
| Quicklinks | `ql` search, `qlc` create |
| Screenshots | `cap` region/window (`C` with loupe to pick color), `capl` scrolling, `capf` full screen, `capo` OCR, `capp` pin (scroll/pinch zoom, `⌥`+scroll opacity) |
| Calendar & Contacts | `cal` agenda, `cals` search, `caln` create; `contact` search, `newcontact` create |
| Windows | `⌃⇧W` or `sw` search windows, `wm` tiling and Window Rooms |
| System & Browsers | `sa` actions, `ss` settings; `bm` bookmarks, `st` tabs, `hy` history |
| Math, colors & web | `calc` calculation history, `co` pick color, `coh` color history, `> pwd` terminal command, `go Swift` web search |

<details><summary><b>URL Scheme (<code>asky://</code>)</b></summary>

Press `⇧⌘C` in the launcher or choose **Copy Deep Link** from **More** for Apple Shortcuts or `open` in Terminal. The optional `q` parameter accepts up to 512 characters. External links cannot submit arbitrary terminal commands or quit Asky, and saved scripts, parameterized commands, and system actions require consent on first use.

| Link | Action |
| --- | --- |
| `asky://search?q=swift` | Search the launcher |
| `asky://clipboard?q=hello` | Search clipboard history |
| `asky://windows?q=Xcode` | Find open windows |
| `asky://note/<UUID>` | Open a note |
| `asky://settings/<tab>` | Open a [settings tab](Packages/KulaCore/Sources/Router/AskyURLRoute.swift) (e.g. `iCloudSync`, `mcp`, `scriptCommands`) |
| `asky://color-picker` | Pick a screen color |
| `asky://command/files?q=PDF` / `asky://command/go?q=Swift` | Search files or the web |
| `asky://command/script-search` / `script-create` / `script-history` | Search, create, or view history for Script Commands |
| `asky://script/<UUID>?q=Asky` | Pass an argument to a saved Script Command |
| `asky://quicklink/<UUID>?q=Asky` | Open a Quicklink with a query |
| `asky://snippet/<id>` | Expand a snippet |
| `asky://contact/<id>` | Find a contact |
| `asky://window-command/left-half` / `asky://window-room/<UUID>` | Tile a window or restore a Window Room |
| `asky://system-action/lock-screen` / `asky://system-setting/trackpad` | Run a system action or open a system setting |
| `asky://shortcut/<name>` | Run an Apple shortcut by name |
| `asky://plugin/<plugin-id>/<command>?q=swift` | Run an enabled plugin command |

</details>

### Development & Project Structure

Build with **Xcode (Swift 6.2+)** and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (the default Debug build requires the project's Developer ID certificate):

```sh
brew install xcodegen && xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
xcodebuild -project Asky.xcodeproj -scheme Asky -configuration Debug \
  -derivedDataPath build/DerivedData build
./scripts/open-debug.sh
```

Core verification commands (see [`docs/development.md`](docs/development.md#english) for offscreen regression suites, stress tests, first-presentation diagnostics, and release packaging):

```sh
./scripts/check.sh        # repo rules, code health, diff review, MCPBridge build, KulaCore tests
./scripts/check.sh --app  # also builds signed Debug app and runs localization + core offscreen regressions
```

| Directory | Responsibility |
| --- | --- |
| [`App/`](App/) | SwiftUI and AppKit interface and interactions |
| [`Packages/KulaCore/`](Packages/KulaCore/) | Search, storage, and system integrations |
| [`MCPBridge/`](MCPBridge/) | Local `asky-mcp` bridge |
| [`PluginSupport/`](PluginSupport/) | Compatibility scripts for API v1 JavaScript plugins |
| [`examples/plugins/`](examples/plugins/) | API v4 UI and API v2 native plugin examples |
| [`docs/films/pulse/`](docs/films/pulse/) | Product film animation, original score, and rendering guide |

Usage counts, shared images, and update percentages use [DINish Bold 4.007](https://github.com/playbeing/dinish/releases/tag/v4.007) ([SIL OFL 1.1](App/Resources/ThirdParty/DINish/OFL.txt)).

[User guide](https://asky.work/docs) · [Development and releases](docs/development.md#english) · [Contributing](CONTRIBUTING.md#english) · [MIT License](LICENSE) · [中文](#中文) · [Back to top ↑](#top)
