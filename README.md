# Perch for macOS

Perch 是一只驻留桌面的助手。它能显示 Codex 的任务状态，提醒审批和提问，查看额度，控制 Apple Music，以及暂存文件。公开版默认使用莹莹和她的应用图标。可以切换到原创小光团，也可以导入角色包。

## 安装莹莹版

Apple 芯片 Mac 需要 Xcode 命令行工具及 macOS 26 SDK 或更新版本。首次安装工具可以运行 `xcode-select --install`。

在终端运行下面一条命令。随后会校验安装助手，下载版本对应的源码和约 531 MB 的莹莹素材，在本机编译并打开 `~/Applications/Perch.app`。

```bash
perch_installer=$(mktemp -t perch-install) && curl -fsSL https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/download/v0.9.53/Perch-Install.sh -o "$perch_installer" && printf '%s  %s\n' 68dbc452c560bf9f5f9c28301bef357df27b60e5c79754d2ea78aed8c032dfbe "$perch_installer" | shasum -a 256 -c - && bash "$perch_installer"
```

安装助手可以在现有 macOS 安全设置下运行。打开后可以在「桌宠设置 → 数据 → 连接自检与授权」连接 Codex 的桌面审批。[安装助手源码](tools/install.sh) · [Perch 0.9.53 发布页](https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/tag/v0.9.53)

## 从源码构建

用 Apple 芯片 Mac 和带 macOS 26 SDK 或更新 SDK 的 Xcode 命令行工具构建。下载[莹莹素材包](https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/download/v0.9.53/Perch-Yingying-assets.zip)，将 ZIP 放在源码根目录。构建时会自动校验包的 SHA-256。

```bash
bash macos/build.sh --public ./build ./Perch-Yingying-assets.zip
python3 tools/verify-public.py ./build/Perch.app
bash tools/test.sh
```

构建成功后，在访达中打开 `build/Perch.app`。应用以 macOS 13 为最低部署目标，macOS 26 及更新版本使用系统液态玻璃。首次安装体验仍由所在 Mac 的系统安全策略决定。

用 `bash macos/build.sh --public-glow ./build` 可仅靠源码构建内置原创小光团的版本。

## 连接和授权

右键打开「桌宠设置 → 数据 → 连接自检与授权」。Codex 活动依赖这台 Mac 上已安装、已登录的 Codex。桌面审批辅助读取由用户在 macOS 中单独授权。Apple Music 联动可以在「行为」里开启，首次使用可能出现自动化授权。

桌宠只会在匹配到明确请求和按钮时提供审批操作。其余提示可以点回 Codex 处理。音乐、额度和外部助手的数据可用性取决于相应应用和服务。

## 角色与隐私

- 内置小光团的图像都在构建时由公开源码生成。请使用你有权使用的角色素材。[角色包教程](macos/Perch-角色包导入教程.md)
- 公开版使用独立的本机应用设置、角色目录和文件暂存目录。DeepSeek 密钥存于当前 Mac 的钥匙串。使用 DeepSeek 聊天或余额功能会向该服务发送相应请求。
- 更新检查访问本项目的 GitHub Releases，并在用户选择下载时校验长度和 SHA-256。其他助手的登录由各自应用管理。

## 许可

应用源码、原创小光团和随包提示音适用 MIT 许可。莹莹的图标和动画依各自的授权条款使用。第三方产品名称用于说明联动对象。[MIT 许可](LICENSE) · [莹莹素材说明](macos/PublicArtwork/Yingying-NOTICE.md)
