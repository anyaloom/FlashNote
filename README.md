# 闪记 FlashNote

面向 macOS 的纯白极简悬浮速记工具，常驻顶部菜单栏，支持今日任务、历史任务回看与 1.2.3 复制、自动标签随手记和 AES-GCM 加密私密区。

## 快捷键与手势

- **双击 `Option`** 或 **`Option + K`**：全局呼出 / 关闭窗口
- **鼠标双击顶栏空白处** / **`Esc`**：快速关闭窗口
- **`Cmd + 1 / 2 / 3`**：切换「任务 / 随手记 / 密码」
- **顶部输入 `/` 开头**：进入全局搜索

> 注：`Option + K` 开箱即用；若希望在任意应用中触发「双击 Option」，请在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 `FlashNote`。

## 本机存储位置

- `~/Library/Application Support/FlashNote/data.json`：任务与随手记
- `~/Library/Application Support/FlashNote/vault.enc`：AES-GCM 256 加密后的私密条目（密钥存入 macOS Keychain）

## 本地构建

```bash
./scripts/build-app.sh
open dist/FlashNote.app
```
