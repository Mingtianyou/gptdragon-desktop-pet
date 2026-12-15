<p align="center">
  <img src="docs/assets/hero-banner.png" alt="Perch for macOS — 液态玻璃 AI 桌面小搭档" width="100%" />
</p>

<h1 align="center">Perch for macOS · v1.0.19</h1>

<p align="center">
  <strong>活在 macOS 液态玻璃里的 AI 桌面小搭档</strong><br />
  多 AI 任务进度浮窗 · 精简原生桌面审批 · Apple Music 实时歌词 · 离线文件百宝箱 · 可选本机 Ollama 离线微脑
</p>

<p align="center">
  <img alt="Release" src="https://img.shields.io/badge/Release-v1.0.19-007AFF?style=flat-square" />
  <img alt="Platform" src="https://img.shields.io/badge/macOS-13.0%20~%2026%2B-007AFF?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Architecture" src="https://img.shields.io/badge/Chip-Apple%20Silicon-111111?style=flat-square&logo=apple&logoColor=white" />
  <img alt="Language" src="https://img.shields.io/badge/Swift-AppKit%20%2F%20Liquid%20Glass-F05138?style=flat-square&logo=swift&logoColor=white" />
  <img alt="License" src="https://img.shields.io/badge/License-MIT-34C759?style=flat-square" />
</p>

> **角色原作致谢**：白龙娘角色设定原作者为 **[@ZipZipPipe（bilibili）](https://search.bilibili.com/all?keyword=ZipZipPipe)**，特此致谢！请尊重原作者权益并仅在合规范围内使用相关角色素材。

---

## ✨ 实机与核心能力演示

### 1. 3D 粒子任务进度浮窗 · 精简原生桌面审批与多源额度

把后台运行的 **Codex**、**Antigravity** 与 **Gemini** 收进一只安静驻留桌面的伙伴，工作阶段、步骤进度、审批请求、交付文件与剩余额度抬头即见。

<p align="center">
  <img src="docs/assets/demo-progress.gif" alt="Perch 1.0.19 3D 任务进度浮窗与精简桌面审批演示" width="720" />
</p>

<p align="center">
  <img src="docs/assets/demo-approval.gif" alt="多 AI 任务监控与桌面原生审批演示" width="720" />
</p>

- **3D 任务进度详情浮窗**：活动任务胶囊右侧配备极简液态玻璃 `chevron.up` 展开徽章，点开即见 **3D 粒子球 + 步骤清单百分比 + 工具调用历史与耗时**，不影响整卡拖拽与直达对话。
- **纯规则精简审批卡（零模型耗时）**：自动缩写深层路径、剥离冗余英文前缀、折叠多行内联脚本与超长命令链，默认 1–3 行清爽展示，并随时可点「**查看原文 / 收起原文**」核对完整命令。
- **原生一键审批与离开回顾**：支持 Codex 与 Antigravity 命令审批、范围权限与多选提问卡片一键处理；电脑离开 ≥ 3 分钟回来自动汇总期间完工数与待确认项；底部额度环聚合多源额度并在 20% / 5% 低额度与重置时弹出带旋转动画的提示。

---

### 2. 可选本地离线 AI（Ollama）· 随手纯闲聊与自动清理记录

Perch 不强绑任何本地模型——**不装 Ollama 也能完整使用全部基础功能**；若你在本机选装免费开源的 **Ollama**，即可零费用解锁桌面离线微脑，数据 **100% 留在本机**。

<p align="center">
  <img src="docs/assets/demo-local-ai.gif" alt="Perch 1.0.19 可选本地离线 AI 与闲聊记录演示" width="720" />
</p>

- **中转站顶栏 `✨` 一键直达本地 AI**：
  - **未选文件点击** → 秒开 **剪贴板 0.5 秒轻助手**（自动识别报错 / 英文 / 长文，一键解释报错、中英互译、润色精简、提取 `- [ ]` 待办）；
  - **选中文件点击**（或右键文件）→ 一步直达 **离线文档 AI**（PDF / Word / 文本 / 截图自动 OCR → 提炼要点、OCR 清洗与翻译、智能语义重命名预览确认、本地问文件）。
- **4 项按需触发的自动联动**（独立开关，待机绝不偷唤醒）：审批命令白话风险解读、任务完工角色短评、听歌小感想、透明可控的本地闲聊记忆本。
- **纯闲聊输入 & 自动滚清对话记录**：去掉冗余任务模式，底栏气泡与**音乐卡片顶栏气泡**随时可和白龙娘 / 莹莹聊天（自带时段、在听曲目与近期完工轻情境）；内置按角色保存的**闲聊记录面板**（满 40 条或 7 天自动清理，支持单条复制/删除与一键清空）。
- **多引擎自由切换**：支持 **本机 Ollama（离线免额度）**、**复用本机 Codex（免填 Key 无痕模式）**、**Gemini Flash（免费日额度）**、**DeepSeek** 与自定义 OpenAI 兼容接口。

> **关于可选加装 Ollama 的真实开销说明**
> - **下载要求**：自行安装 Ollama 并拉取轻量模型（推荐 `qwen2.5:3b`，约 **`2.1 GB`** 硬盘空间），装好后 Perch 自动识别无需填 Key；
> - **运存与功耗**：平时后台空载仅约 **`22 MB` / `0%` CPU**；推理时临时占用约 **`2 GB`** 统一内存（Apple Silicon GPU 加速），**用完 2 分钟后自动彻底卸载归零**，不会拖慢日常使用。

---

### 3. 双角色活体陪伴 · 视线跟随、软弹互动与后台节能

内置 **白龙娘** 与 **莹莹** 两位角色（也支持导入自定义 384×416 角色包），具备近距离头眼与发丝联动视线跟随、脚底固定软弹点击、双角色独立三档活跃度与极致低功耗待机优化。

<p align="center">
  <img src="docs/assets/demo-characters.gif" alt="白龙娘踮脚接星星与莹莹蓝焰现身演示" width="720" />
</p>

- **专属入场与鲜明性格**：白龙娘「踮脚接星星」（元气灵动小傲娇）、莹莹「蓝焰现身」（温婉沉静细心陪伴）；轻点触发脚底不漂移的软弹回弹，5 秒内连点 3 次触发角色专属小彩蛋。
- **后台深度节能**：平静呼吸待机自动切至 `12fps` + 半宽偶帧缓存常驻（实测活跃监控态 CPU 约 `3.7%`、`IDLEW` 仅 `3`），息屏 / 全屏避让时自动暂停渲染并释放动画缓存。
- **自然生活感**：电脑无操作 ≥ 3 分钟切看书犯困节奏、贴边探头、凌晨 00:00–06:00 静谧放缓、全屏应用自动避让与外接显示器布局记忆。

---

### 4. Apple Music 液态玻璃听歌 · 日夜自适应歌词

联动 Apple Music 播放状态自动切入唱歌 / 抱膝听歌动画，兼顾极简审美与全天候可读性。

<p align="center">
  <img src="docs/assets/demo-music.gif" alt="Apple Music 液态玻璃播放胶囊与波形演示" width="720" />
</p>

- **纯净收起与丝滑展开**：收起态是纤巧的 `188 × 23` 纯粹液态玻璃单行歌词条，悬停展开专辑封面、实时专辑随色双波形进度条、高对比悬停时间气泡、待播队列与**直达闲聊按钮**。
- **单击封面秒切三行歌词**：内置 **网易云音乐 + LRCLIB** 双源联网歌词引擎，自动清洗歌名后缀与繁简归一化（本地 256 首离线缓存，支持手动导入 LRC）。
- **白天石墨微光 & 夜晚纯白歌词**：彻底隔绝 `NSGlassEffectView` 反色洗灰，白天温润石墨灰配柔白微光晕、夜晚纯净亮白，并实时监听系统日夜自动切换。

---

### 5. 文件中转站 · 原生离线「文件百宝箱」

顺手把图片、文档或视频拖给桌宠即可跨窗口暂存，常规工具全部调用 macOS 原生框架（Vision / PDFKit / AVFoundation）**100% 本地离线完成**，无需安装任何外部模型。

<p align="center">
  <img src="docs/assets/demo-shelf.gif" alt="文件中转站与拖入收纳演示" width="720" />
</p>

- **顺手暂存与分发**：拖给桌宠即刻收纳，悬停预览、首次点击固定、再次点击或按 `Esc` 收起；支持整行多选、一键隔空投送、打包 ZIP、拖出发送与撤回取出。
- **离线文件百宝箱**（按住 `Shift` 拖给桌宠直达，或在中转站选中文件点击魔棒）：
  - **图像**：Vision 智能前景抠图（透明 PNG）、中英 OCR 提字、无损瘦身去 EXIF、竖向长图 / 横向对比拼图；
  - **文档与 PDF**：多份 PDF 合并、PDF 导出逐页 PNG、PDF 提取纯文本、**Pages / Keynote 后台无弹窗静默转 PDF**；
  - **视频**：提取首尾关键帧 PNG、抽取纯音频 M4A、快速压缩 MP4。

---

## 🧭 完整功能一览

| 模块 | 核心能力 | 运行方式 / 隐私边界 |
| :--- | :--- | :--- |
| **双角色陪伴** | 白龙娘 & 莹莹双角色、头眼+全身视线跟随、软弹点击、三档活跃度、无操作犯困、连点彩蛋、贴边探头、12fps 节能 | 100% 本地离线 |
| **多 AI 联动** | Codex / Antigravity / Gemini 统一任务卡、3D 进度浮窗与工具历史、纯规则精简审批卡、交付文件、离开 3 分钟回顾、多源额度环 | 读取本机应用状态，不上传内容 |
| **可选本地 AI** | 中转站 `✨` 文档总结/翻译/OCR 整理/智能改名/问文件、剪贴板 0.5 秒轻助手、审批白话解读、完工/听歌短评、本地记忆本 | 100% 本机 Ollama，闲置 2 分钟自动卸模归零 |
| **音乐与歌词** | Apple Music 唱歌联动、专辑随色波形、单行/三行歌词、网易云 + LRCLIB、日夜双配色、音乐卡片顶栏闲聊入口 | 联网歌词可随时开关与切源 |
| **文件百宝箱** | 跨窗口文件中转、Vision 抠图 & OCR、拼图压缩、PDF 拆合、Pages/Keynote 静默转 PDF、视频抽帧/音频 | 100% 本地离线，零上传 |
| **纯闲聊系统** | 本机 Ollama / 复用本机 Codex / Gemini Flash / DeepSeek / 自定义接口、按角色自动清理对话记录（40 条 / 7 天）、轻情境感知 | 仅发往所选模型，密钥存本机钥匙串 |
| **引导与拍片** | 首次启动 7 页 Apple 风格初始化、权限与本地 AI 透明说明向导、🟢/🟡/⚪ 权限管理中心、隐藏 85s 实机拍片演示模式 | 随时可在菜单或设置中重开 |

---

## ⌨️ 高频操作速查

| 操作 | 效果 |
| :--- | :--- |
| **右键桌宠** | 打开快捷菜单：调整大小、切换角色、剪贴板助手、桌宠设置、额度来源、功能介绍与技巧 |
| **点底栏气泡 / 音乐顶栏气泡** | 随时打开纯闲聊输入；点输入框左侧时钟图标查看 / 删除 / 清空闲聊记录 |
| **单击音乐专辑封面** | 在播放波形控制与三行滚动歌词之间一键切换 |
| **拖文件给桌宠** | 收入文件中转站；**按住 `Shift` 拖入**直达百宝箱；点中转站顶栏 **`✨`** 直达本地 AI / 剪贴板助手 |
| **点任务卡右上角 `⌃` 徽章** | 展开 / 收起 3D 粒子进度详情浮窗与工具调用历史 |
| **按住 `Option (⌥)` + 右键桌宠** | 呼出隐藏的「**演示模式（拍片专用）**」，支持单步触发真实 UI 或 85 秒 15 幕全自动连播 |

---

## 🚀 安装与快速上手

### 系统要求
- **芯片**：Apple Silicon（M1 / M2 / M3 / M4 系列 Mac）
- **系统**：**macOS 13.0 及以上**（macOS 26 及以上呈现原生液态玻璃效果，macOS 13–15 自动适配原生毛玻璃）

### 方式一：直接下载预编译安装包（推荐 · v1.0.19）

1. 前往 [**Releases · v1.0.19**](https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/tag/v1.0.19) 下载 **`Perch-macos-arm64-1.0.19.zip`**；
2. 解压后将 **`Perch.app`** 拖入「应用程序」文件夹；
3. 因未购买 Apple Developer ID 公证，首次打开若提示「已损坏」或「无法验证开发者」，在终端执行一行解锁命令即可正常启动：
   ```bash
   xattr -cr /Applications/Perch.app
   ```

> **内置在线更新**：后续在桌宠设置点击「检查更新」会自动查询本仓库 `macos-stable` Release，下载并校验文件大小与 SHA-256。

### 方式二：从源码构建

需要 Apple Silicon Mac 与 Xcode 命令行工具（`xcode-select --install`）：

```bash
# 运行公开版静态类型检查
bash macos/build.sh --check --public

# 运行内置单元测试（更新校验、布局与审批用例）
bash tools/test.sh
```

若已持有公开版 `Perch.app` 并希望自行重编替换代码，可通过 `GPTDRAGON_ASSET_APP` 复用其角色资源：

```bash
GPTDRAGON_ASSET_APP=/Applications/Perch.app bash macos/build.sh --public ./build
```

### 可选：配置本机离线 AI（Ollama）

1. 安装免费开源的 [Ollama](https://ollama.com/) 并启动；
2. 拉取轻量中文模型（约 `2.1 GB`，16 GB Mac 零压力）：
   ```bash
   ollama pull qwen2.5:3b
   ```
3. 打开桌宠「桌宠设置 → 闲聊设置 → 本机 Ollama」，自动识别后即可在中转站 `✨`、剪贴板助手与「本地 AI 与记忆」中使用。

---

## 🔒 角色、隐私与数据安全

- **独立配置域**：公开版使用独立的应用标识（`local.codex.perch`）、角色目录与暂存目录；支持按[角色包导入教程](macos/Perch-角色包导入教程.md)导入自定义角色。
- **凭据安全**：所有云端闲聊 API Key 均加密保存在当前 Mac 的系统钥匙串中；本地 Ollama 仅连接 `127.0.0.1` 回环地址，自动绕过代理且禁止重定向。
- **最小化联网**：仅在你主动开启「联网匹配歌词」、使用外部模型闲聊或点击「检查更新」时发起对应请求；文件百宝箱、本地 Ollama 助手与动画渲染全程 100% 本地离线完成。

---

## 💖 致谢与许可

- **白龙娘角色设定原作致谢**：**@ZipZipPipe（bilibili）**
- **应用源码与随包提示音**：适用 [MIT 许可](LICENSE)
- **莹莹素材与图标**：详见 [莹莹素材说明](macos/PublicArtwork/Yingying-NOTICE.md)
- 第三方产品名称（Apple Music、Codex、Antigravity、Gemini、DeepSeek、Ollama 等）仅用于说明联动对象。
