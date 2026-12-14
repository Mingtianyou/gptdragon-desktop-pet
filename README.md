<p align="center">
  <img src="docs/assets/hero-banner.png" alt="Perch for macOS — 液态玻璃 AI 桌面小搭档" width="100%" />
</p>

<h1 align="center">Perch for macOS</h1>

<p align="center">
  <strong>活在 macOS 液态玻璃里的 AI 桌面小搭档</strong><br />
  统一监控 Codex · Antigravity · Gemini · 原生桌面审批 · Apple Music 实时歌词 · 离线文件百宝箱
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/macOS-13.0%20~%2026%2B-007AFF?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Architecture" src="https://img.shields.io/badge/Chip-Apple%20Silicon-111111?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Language" src="https://img.shields.io/badge/Swift-AppKit%20%2F%20Liquid%20Glass-F05138?style=flat-square&logo=swift&logoColor=white" />
  <img alt="License" src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" />
</p>

> **角色原作致谢**：白龙娘角色设定原作者为 **[@ZipZipPipe（bilibili）](https://search.bilibili.com/all?keyword=ZipZipPipe)**，特此致谢！请尊重原作者权益并仅在合规范围内使用相关角色素材。

---

## ✨ 实机与角色演示

### 1. 双角色活体陪伴 · 视线跟随与软弹互动

内置 **白龙娘** 与 **季莹莹** 两位角色（也支持导入自定义 384×416 角色包），具备近距离头眼与发丝联动视线跟随、脚底固定软弹点击、双角色独立三档活跃度（安静 / 自然 / 活泼）以及丰富的自然生活感细节。

<p align="center">
  <img src="docs/assets/demo-characters.gif" alt="白龙娘踮脚接星星与季莹莹蓝焰现身演示" width="720" />
</p>

- **专属入场与互动**：白龙娘「踮脚接星星」、季莹莹「蓝焰现身」；轻点触发脚底不漂移的软弹回弹与随机动作，5 秒内连点 3 次还会触发角色专属小彩蛋气泡。
- **自然生活感行为**：电脑无操作 ≥ 3 分钟自动切换看书犯困 / 安静理发节奏；靠近屏幕左右边缘偶尔探头张望；全屏看视频或演示时自动避让隐身，外接屏插拔自动记忆各自坐标。
- **日常温馨问候 & 多模型极速闲聊**：按 11 种日常场景随机弹出角色专属液态玻璃问候气泡并联动小动作；胶囊快捷输入框支持 **DeepSeek 极速直出**、**Gemini Flash**、**本机离线 Ollama（零额度免 Key）** 与 **自定义 OpenAI 兼容接口**，发送 0ms 呼吸三点即刻流式回复。

---

### 2. 多 AI 任务监控 · 桌面原生审批与多源额度

把后台运行的 **Codex**、**Antigravity** 与 **Gemini** 收进一只安静驻留桌面的伙伴，工作状态、审批请求、交付文件与剩余额度抬头即见。

<p align="center">
  <img src="docs/assets/demo-approval.gif" alt="多 AI 任务监控与桌面原生审批演示" width="720" />
</p>

- **统一任务状态卡**：头顶清透液态玻璃任务卡实时展示当前工作进度，支持多任务叠放与拖拽排序，点击卡片直达对应应用会话。
- **原生桌面审批与提问**：遇到命令执行、权限确认或问答交互时，桌宠立即弹出原生液态玻璃审批卡并配合系统通知，无需切窗口即可直接处理。
- **交付文件与多源额度**：任务完成后气泡自动亮出产出文件夹图标，支持 QuickLook 预览或一键收入中转站；底部额度环统一聚合 Codex / Antigravity / Gemini 剩余额度，支持 20% / 5% 低额度提醒与带旋转刷新动画的额度重置气泡。

---

### 3. Apple Music 液态玻璃听歌 · 多源实时歌词与日夜主题

联动 Apple Music 播放状态自动切入唱歌 / 抱膝听歌动画，兼顾极简审美与全天候可读性。

<p align="center">
  <img src="docs/assets/demo-music.gif" alt="Apple Music 液态玻璃播放胶囊与波形演示" width="720" />
</p>

- **纯净收起与丝滑展开**：收起态是纤巧的 `188 × 23` 纯粹液态玻璃单行歌词条，悬停丝滑变形展开专辑封面、实时专辑随色双波形进度条、高对比悬停时间气泡与待播队列。
- **单击封面秒切三行歌词**：内置 **网易云音乐 + LRCLIB** 双源联网歌词引擎，自动清洗 `(Live)` / `Remastered` / `feat.` 等后缀、自动繁简归一化并综合打分防错词，支持中 / 日 / 英热歌快速出词与手动导入 LRC 覆盖（本地 256 首离线缓存）。
- **清透玻璃 & 日夜双主题**：开启「清透玻璃」全界面通透轻盈；关闭后按「**跟随系统 / 浅色（白天）/ 深色（夜晚）**」呈现高对比度磨砂玻璃，白天压在纯白文档上依然清晰，夜间模式歌词保持纯净亮白。

---

### 4. 文件中转站 · 原生离线「文件百宝箱」

顺手把图片、文档或视频拖给桌宠即可跨窗口暂存，全程调用 macOS 原生框架（Vision / PDFKit / AVFoundation）**完全本地离线处理**，不上传任何隐私文件。

<p align="center">
  <img src="docs/assets/demo-shelf.gif" alt="文件中转站与拖入收纳演示" width="720" />
</p>

- **顺手暂存与分发**：拖给桌宠即刻收纳，支持整行多选、一键隔空投送、拖出发送至任意聊天/编辑窗口，以及全局快捷键暂存剪贴板内容。
- **离线文件百宝箱**（按住 `Shift` 拖给桌宠直达，或在中转站选中文件点击魔棒）：
  - **图像**：Vision 智能前景抠图（透明 PNG）、中英 OCR 提字（自动写入剪贴板 + 保存 `.txt`）、无损瘦身去 EXIF、竖向长图 / 横向对比拼图；
  - **文档与 PDF**：多份 PDF 合并、PDF 导出逐页 PNG、PDF 提取纯文本、**Pages / Keynote 后台无弹窗静默转 PDF**；
  - **视频**：提取首尾关键帧 PNG、抽取纯音频 M4A、快速压缩 MP4。

---

## 🧭 完整功能一览

| 模块 | 核心能力 | 运行方式 / 隐私边界 |
| :--- | :--- | :--- |
| **双角色陪伴** | 白龙娘 & 季莹莹双角色、头眼+全身视线跟随、软弹点击、三档活跃度、无操作犯困、连点彩蛋、贴边探头 | 100% 本地离线 |
| **多 AI 联动** | Codex / Antigravity / Gemini 统一任务卡、桌面审批与提问、交付文件预览、多源额度环与重置动画 | 读取本机应用状态，不上传内容 |
| **音乐与歌词** | Apple Music 唱歌联动、专辑随色波形、单行/三行歌词、网易云 + LRCLIB 多源匹配、LRC 本地导入 | 联网歌词默认关闭，可随时开关与切源 |
| **文件百宝箱** | 跨窗口文件中转、Vision 抠图 & OCR、拼图压缩、PDF 拆合、Pages/Keynote 静默转 PDF、视频抽帧/音频 | 100% 本地离线，零上传 |
| **多模型闲聊** | DeepSeek 极速直出、Gemini Flash、本机 Ollama（免 Key）、自定义 OpenAI 兼容接口 | 仅发往你选择的模型，密钥存本机钥匙串 |
| **外观与系统** | 全界面清透玻璃开关、白天/夜晚/跟随系统主题、全屏自动避让、多屏位置记忆、原生开机自启 | 100% 本地偏好设置 |
| **引导与拍片** | 首次启动 6 页 Apple 风格初始化与权限选择卡、🟢/🟡/⚪ 权限管理中心、隐藏 62s 实机拍片演示模式 | 随时可在菜单或设置中重开 |

---

## ⌨️ 高频操作速查

| 操作 | 效果 |
| :--- | :--- |
| **右键桌宠** | 打开快捷菜单：调整大小、切换角色、动作展示、桌宠设置、额度来源、功能介绍与技巧 |
| **单击音乐专辑封面** | 在播放波形控制与三行滚动歌词之间一键切换 |
| **拖文件给桌宠** | 收入跨窗口文件中转站；**按住 `Shift` 拖入**直达离线「文件百宝箱」 |
| **连续轻点桌宠 3 次** | 触发角色专属趣味彩蛋气泡 |
| **按住 `Option (⌥)` + 右键桌宠** | 呼出隐藏的「**演示模式（拍片专用）**」，支持单步触发真实 UI 或 62 秒全自动连播 |
| **桌面设置 → 数据 → 功能与权限** | 查看 🟢 / 🟡 / ⚪ 一览式权限管理中心，快速定位并前往系统授权 |

---

## 🚀 安装与快速上手

### 系统要求
- **芯片**：Apple Silicon（M1 / M2 / M3 / M4 系列 Mac）
- **系统**：**macOS 13.0 及以上**（macOS 26 及以上呈现原生液态玻璃效果，macOS 13–15 自动适配原生毛玻璃）

### 方式一：安装已发布的版本（v0.9.53）

Apple 芯片 Mac 需要 Xcode 命令行工具及 macOS 26 SDK 或更新版本（首次安装工具可运行 `xcode-select --install`）。

在终端运行下面一条命令，会自动校验安装助手，下载对应源码和莹莹素材，在本机编译并打开 `~/Applications/Perch.app`：

```bash
perch_installer=$(mktemp -t perch-install) && curl -fsSL https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/download/v0.9.53/Perch-Install.sh -o "$perch_installer" && printf '%s  %s\n' 68dbc452c560bf9f5f9c28301bef357df27b60e5c79754d2ea78aed8c032dfbe "$perch_installer" | shasum -a 256 -c - && bash "$perch_installer"
```

> 链接：[安装助手源码](tools/install.sh) · [Perch 0.9.53 发布页](https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/tag/v0.9.53)

### 方式二：从源码构建

使用 Apple Silicon Mac 和带 macOS 26+ SDK 的 Xcode 命令行工具，下载[莹莹素材包](https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/download/v0.9.53/Perch-Yingying-assets.zip)放在源码根目录（构建时自动校验 SHA-256）：

```bash
bash macos/build.sh --public ./build ./Perch-Yingying-assets.zip
python3 tools/verify-public.py ./build/Perch.app
bash tools/test.sh
```

构建完成后在访达中打开 `build/Perch.app` 即可。

### 首次打开与常见问题（Gatekeeper 拦截处理）

1. **提示「已损坏」或「无法验证开发者」**：若下载的是未经过 Apple Developer ID 公证的预编译包，将 `Perch.app` 拖入「应用程序」后，在终端执行下面一行命令即可正常打开：
   ```bash
   xattr -cr /Applications/Perch.app
   ```
2. **首次启动权限选择**：打开后角色会先登场打招呼，随后弹出 6 页 Apple 风格居中向导，可在第 2 页一次性按需勾选外部 AI 联动、辅助功能、Apple Music、联网歌词、通知与开机自启；未勾选的项目不会弹窗打扰，后续也可随时在 **「桌宠设置 → 数据 → 功能与权限」** 管理。
3. **在线更新说明**：应用内置「检查更新」会访问本仓库的 `macos-stable` Release，并在你手动确认下载时自动校验文件大小与 SHA-256。

---

## 🔒 角色、隐私与数据安全

- **独立沙箱偏好**：公开版使用独立的应用配置域、角色目录与文件暂存目录，不与其他版本冲突；支持按[角色包导入教程](macos/Perch-角色包导入教程.md)导入自定义角色。
- **凭据安全**：所有闲聊 API Key 均加密保存在当前 Mac 的系统钥匙串中；使用本地 Ollama 闲聊时无需任何 Key 且自动绕过代理。
- **最小化联网**：仅在你主动开启「联网匹配歌词」、使用外部模型闲聊或点击「检查更新」时发起对应网络请求；文件百宝箱、OCR、抠图、PDF 静默转换与动画渲染全程 100% 本地离线完成。

---

## 💖 致谢与许可

- **白龙娘角色设定原作致谢**：**@ZipZipPipe（bilibili）**
- **应用源码与随包提示音**：适用 [MIT 许可](LICENSE)
- **季莹莹素材与图标**：详见 [莹莹素材说明](macos/PublicArtwork/Yingying-NOTICE.md)
- 第三方产品名称（Apple Music、Codex、Antigravity、Gemini、DeepSeek、Ollama 等）仅用于说明联动对象。
