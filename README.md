# 闪记 FlashNote

![macOS](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-Zero-2EA043)
![License](https://img.shields.io/badge/License-MIT-blue)

面向 macOS 的纯白极简悬浮速记工具。常驻顶部菜单栏，不占 Dock 空间，随时通过快捷键呼出，把**今日任务、随手记、加密密码区**收进一个随叫随到的轻窗口里。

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

### 4. 极简悬浮交互 & 全局搜索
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

- `~/Library/Application Support/FlashNote/data.json`：任务与随手记（JSON 格式）
- `~/Library/Application Support/FlashNote/vault.enc`：私密区数据（AES-GCM 256 加密，文件权限 `0600`）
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
```

如果只需要在项目目录打包而不直接安装，可运行 `./scripts/build-app.sh` 生成 `dist/FlashNote.app`；如需开机自启，可在「系统设置 → 通用 → 登录项」中添加 `FlashNote`。

## 项目结构

```text
Sources/FlashNote/
├── main.swift                         # 应用入口
├── AppDelegate.swift                  # 菜单栏图标、标准编辑菜单与生命周期
├── Models/
│   └── Models.swift                   # 数据模型、日期工具、自动打标与私密行解析
├── Services/
│   ├── AppStore.swift                 # 全局状态与业务逻辑
│   ├── StorageService.swift           # 本地 JSON 与 AES-GCM 加密存储
│   └── ClipboardService.swift         # 剪贴板复制与敏感内容定时清空
├── Window/
│   ├── FloatingPanelController.swift  # 无标题栏圆角悬浮窗与位置记忆
│   └── HotkeyManager.swift            # 双击 Option 与 Option+K 全局热键
└── Views/
    ├── ContentView.swift              # 主框架、顶部输入栏、导航栏与全局搜索
    ├── TasksView.swift                # 今日任务与历史任务视图
    ├── NotesView.swift                # 随手记卡片视图
    ├── VaultView.swift                # 加密私密区视图
    └── Theme.swift                    # 配色与通用图标按钮组件
```

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
