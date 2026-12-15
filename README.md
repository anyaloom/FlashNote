# 闪记 FlashNote

![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-2EA043)
![License](https://img.shields.io/badge/License-MIT-blue)

面向 macOS 的纯白极简悬浮速记工具。常驻顶部菜单栏，不占 Dock 空间，随时通过快捷键呼出，把**今日任务、随手记、加密密码区**收进一个随叫随到的轻窗口里；同时提供官方 `flashnote` 本机 CLI，方便 AI 助手与自动化脚本安全读写任务和随手记。

## 界面预览

<table>
  <tr>
    <td align="center" width="33%">
      <img src="docs/screenshots/tasks.jpg" alt="今日任务" /><br />
      <sub><b>今日任务</b> · 极速录入与 1.2.3 复制</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/screenshots/notes.png" alt="随手记" /><br />
      <sub><b>随手记</b> · 自动打标与标签筛选</sub>
    </td>
    <td align="center" width="33%">
      <img src="docs/screenshots/vault.jpg" alt="加密私密区" /><br />
      <sub><b>私密区</b> · 本机 AES-GCM 加密与逐行复制</sub>
    </td>
  </tr>
</table>

## 为什么做闪记

写代码、查问题或写日报时，经常需要一个「零延迟、不打断思路」的临时工作台：

- 临时冒出来的待办，不想切去重型任务软件；下班写日报时，只想一键把今天做完的事复制成 `1. 2. 3.` 清单。
- 常用命令、测试地址、临时片段，随手一贴就能自动归类，用时一搜即得。
- 测试环境账号密码、API Token，希望像便签一样顺手粘贴和单行复制，但又必须本地加密、支持 Touch ID 解锁。
- 让本机 AI 助手或脚本在完成工作后，直接通过官方 CLI 把今日事项和笔记记入闪记，App 运行中实时同步、未运行时安全落盘。

**闪记**完全基于原生 SwiftUI + AppKit 构建，无任何第三方依赖，纯本机离线运行。

## 核心功能

### 1. 今日任务 & 历史回看
- **极速录入**：顶部输入框敲完直接回车，自动记入今日任务；菜单栏图标旁实时显示今日未完成数量。
- **日报一键复制**：点击 `1.2.3` 按钮，将今日已完成或历史某天/全部已完成任务格式化为编号清单写入剪贴板。
- **历史顺延 & 原地编辑**：历史未完成任务支持一键「顺延今天」；所有已保存任务支持悬停原地编辑。

### 2. 自动标签随手记
- **智能打标**：自动识别 `http(s)://` / `localhost:` 归类为 `#地址`，识别 `git` / `docker` / `ssh` / `curl` 等常用命令归类为 `#命令`，其余归入 `#备忘`；也支持手动输入 `#标签 内容` 自定义分类。
- **置顶、筛选与编辑**：支持按标签过滤、重要条目置顶、一键复制、点击 `#标签` 改标签及悬停编辑正文。

### 3. 本机加密私密区
- **自由多行粘贴**：直接整段粘贴账号、密码、地址或密钥，自动按 `标签：值` 逐行解析并高亮敏感字段，支持单行一键复制或整段复制。
- **隐私保护**：数据使用 **AES-GCM 256** 加密存于本地，密钥优先保存在 macOS Keychain；支持 **Touch ID / 系统密码**解锁与手动一键锁定；复制私密内容后 **30 秒自动清空剪贴板**（仅当剪贴板内容未被覆盖时清空）。
- **数据保护**：已存在 `vault.enc` 但密钥暂不可用或解密失败时，自动进入只读保护态，严禁生成新密钥或覆盖原密文。

### 4. 官方 CLI（给 AI / 脚本使用的安全读写入口）

安装应用后，`~/.local/bin/flashnote` 自动软链至 `/Applications/FlashNote.app/Contents/Helpers/FlashNoteCLI`。

- **App 运行中（实时同步）**：CLI 通过本机 Unix Domain Socket（`~/Library/Application Support/FlashNote/ipc.sock`，权限 `0600`，双向 `getpeereid` 当前用户校验）将请求发给运行中的 App，在 `@MainActor` 更新状态、原子落盘并实时刷新界面与菜单栏待办数，不抢焦点、不弹窗、不切换当前视图。
- **App 未运行（安全降级）**：自动通过 `.instance.lock` + `.data.lock` 文件锁安全读写 `data.json`，下次启动 App 自动加载；若 `data.json` 损坏则明确报错拒绝覆盖。
- **安全边界**：官方 CLI 与 IPC 协议**仅开放任务与随手记**，不监听任何 TCP/HTTP 端口，绝不暴露私密区（`vault.enc`）任何读写能力。

#### 开放命令一览

```bash
# 1. 新增任务（支持单条、多条、--done、--day 历史日期、--stdin、--json）
flashnote task add "整理发版清单"
flashnote task add "完成接口联调" "补齐回归测试" --done --json
printf "排查支付回调\n更新部署文档\n" | flashnote task add --stdin --done

# 2. 查看任务（默认今天；支持 --today | --day YYYY-MM-DD | --all，以及 --done-only）
flashnote task list
flashnote task list --today --done-only --json
flashnote task list --day 2026-12-14
flashnote task list --all

# 3. 标记任务完成（支持完整 UUID 或至少 4 位十六进制唯一前缀，已完成时幂等）
flashnote task done a1b2c3d4 --json

# 4. 新增随手记（未传 --tag 时复用 AutoTagger；显式 --tag 归一化前导 # 且保留正文原貌）
flashnote note add "https://example.com/docs"
flashnote note add "#部署 ./scripts/build-app.sh --install"
flashnote note add "重要备忘内容" --tag 工作 --pin --json

# 5. 查看随手记（可按标签筛选）
flashnote note list
flashnote note list --tag 命令 --json
```

> **提示**：
> - 若任务或随手记正文以 `-` 开头，请在前面加 `--` 分隔（如 `flashnote task add -- "- 修复边界问题"`）。
> - 传入 `--json` 时，成功与失败均在 `stdout` 输出统一 JSON（成功 `{"ok":true,"data":{...}}`，失败 `{"ok":false,"error":{"code":...,"message":...}}` 并返回退出码 `1`）。
> - 如需隔离测试或脚本演练，可通过环境变量 `FLASHNOTE_DATA_DIR=/tmp/my-flashnote-sandbox` 指定独立数据目录，避免影响正式数据。

### 5. 极简悬浮交互 & 全局搜索
- **默认失焦隐藏**：呼出后切回其他应用自动收起，不遮挡工作区；需要对照查看时可点击右上角图钉图标固定置顶。
- **全局搜索**：顶部输入 `/` 开头（或点击搜索图标）实时检索任务、随手记与密码标题。
- **全功能原生编辑**：完整支持 `⌘C` / `⌘V` / `⌘X` / `⌘A` / `⌘Z` 系统编辑快捷键。

## 快捷键与手势

| 操作 | 作用 |
|---|---|
| 双击 `Option` 或 `Option + K` | 全局呼出 / 收起窗口 |
| `Esc` | 退出搜索，或收起窗口 |
| 双击空白区域 / 顶栏右侧 `×` | 快速收起窗口 |
| `⌘1` / `⌘2` / `⌘3` | 切换「任务 / 随手记 / 密码」 |
| 输入 `/` 开头 | 进入全局搜索 |
| 左键 / 右键点击菜单栏闪电图标 | 切换显示 / 打开快捷菜单 |

> **关于全局快捷键权限**：`Option + K` 开箱即用，无需额外权限；若希望在任意应用中触发「双击 `Option`」，请在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 `FlashNote`。

## 本机数据存储

所有数据仅保存在你的 Mac 本地，不联网、不上传任何内容：

- `~/Library/Application Support/FlashNote/data.json`：任务与随手记（JSON 格式，权限 `0600`）
- `~/Library/Application Support/FlashNote/ipc.sock`：App 运行中本机 IPC Socket（权限 `0600`，退出自动清理）
- `~/Library/Application Support/FlashNote/.instance.lock` / `.data.lock`：生命周期与数据读写协作锁（权限 `0600`）
- `~/Library/Application Support/FlashNote/vault.enc`：私密区数据（AES-GCM 256 加密，文件权限 `0600`，仅 GUI 可访问）
- 加密主密钥优先存入 macOS Keychain（不可用时降级为同目录 `0600` 权限密钥文件）

## 本地构建与运行

### 环境要求
- macOS 14.0 (Sonoma) 及以上
- Xcode Command Line Tools（Swift 6.0+）

### 构建步骤

```bash
git clone https://github.com/anyaloom/FlashNote.git
cd FlashNote
./scripts/build-app.sh --install
open /Applications/FlashNote.app
flashnote --version
```

如果只需要在项目目录打包而不直接安装，可运行 `./scripts/build-app.sh` 生成 `dist/FlashNote.app`（内含 `Contents/Helpers/FlashNoteCLI`）；如需开机自启，可在「系统设置 → 通用 → 登录项」中添加 `FlashNote`。

## 项目结构

```text
Sources/
├── FlashNoteCore/                     # 共享核心模块（零第三方依赖，不含任何私密区代码）
│   ├── FlashNoteVersion.swift         # 版本号常量
│   ├── FlashNoteError.swift           # 统一结构化错误码
│   ├── FlashNotePaths.swift           # 数据目录解析（含 FLASHNOTE_DATA_DIR）与 sun_path 校验
│   ├── Models.swift                   # TaskItem / NoteItem / DateKeyHelper / AutoTagger
│   ├── FileLock.swift                 # POSIX flock 文件锁封装
│   ├── InstanceLock.swift             # App 生命周期与 CLI 离线降级协作锁
│   ├── PlainStorageService.swift      # data.json 加锁事务与原子写入（含坏文件保护）
│   ├── PlainDataEngine.swift          # GUI 与 CLI 共享的纯任务/随手记业务引擎
│   ├── IPCProtocol.swift              # 版本化 NDJSON 协议定义（仅任务/随手记）
│   ├── SocketTransport.swift          # Unix Domain Socket 公共收发与双向 getpeereid 校验
│   └── IPCClient.swift                # CLI 端 IPC 客户端（含 OUTCOME_UNKNOWN 保护）
├── FlashNote/                         # macOS 菜单栏悬浮窗 App
│   ├── main.swift                     # 应用入口
│   ├── AppDelegate.swift              # 生命周期锁、IPCServer 启停、优雅退出与菜单栏
│   ├── Models/
│   │   └── VaultModels.swift          # 私密区模型与敏感行解析（仅 GUI）
│   ├── Services/
│   │   ├── AppStore.swift             # 全局 UI 状态与任务/随手记调度
│   │   ├── AppStore+VaultAndSearch.swift # 私密区交互与全局搜索（仅 GUI）
│   │   ├── PlainStoreCoordinator.swift# 后台串行存储事务与有序 UI 发布
│   │   ├── IPCRequestHandler.swift    # 官方 IPC 请求执行器（解耦 AppStore）
│   │   ├── IPCServer.swift            # 本机 0600 Unix Socket 监听与连接调度
│   │   ├── VaultStorageService.swift  # AES-GCM 加密与 Keychain 防覆写保护
│   │   └── ClipboardService.swift     # 剪贴板复制与敏感内容定时清空
│   ├── Window/
│   │   ├── FloatingPanelController.swift
│   │   └── HotkeyManager.swift
│   └── Views/
│       ├── ContentView.swift
│       ├── TasksView.swift
│       ├── NotesView.swift
│       ├── VaultView.swift
│       └── Theme.swift
└── FlashNoteCLI/                      # 官方 CLI 可执行文件（安装后软链为 flashnote）
    ├── main.swift                     # CLI 入口与 stdin 读取
    ├── ArgumentParser.swift           # 零依赖参数解析与 --json 错误前置探测
    ├── CommandRunner.swift            # 在线 IPC / 离线文件锁协调执行器
    └── OutputFormatter.swift          # 人类可读与结构化 JSON 输出
```

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
