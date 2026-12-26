<!-- texura-release-readme -->
# Texura

本仓库提供 Texura 桌面应用和 Texura CLI 的正式安装包。桌面应用可通过「设置 → 更新」检查新版。CLI 使用独立的[更新清单](updates/texura-cli-update.json)。

## 一键安装 Texura CLI

使用当前用户安装，无需管理员权限。安装器从正式清单选择对应的预装包，校验压缩包大小、压缩包和主程序的 SHA-256，再检查版本、平台及变体。可先查看 [PowerShell 脚本](install.ps1) 或 [Shell 脚本](install.sh)。

### Windows PowerShell

在 PowerShell 5.1 或 7 中运行，按提示选择是否包含电脑控制。直接回车安装标准版。电脑控制插件随包提供，首次默认关闭。

```powershell
irm https://raw.githubusercontent.com/imxcstar/Texura/main/install.ps1 | iex
```

指定版本可跳过询问。以下两条命令任选其一。

```powershell
# 标准版
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/imxcstar/Texura/main/install.ps1))) -Variant standard

# 电脑控制版
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/imxcstar/Texura/main/install.ps1))) -ComputerUse
```

支持 Windows x64，需要 `curl.exe` 和 `tar.exe`。默认安装到 `%LOCALAPPDATA%\Programs\TexuraCLI`，并添加到当前会话和用户 PATH。使用 `-InstallDir 'D:\Tools\TexuraCLI'` 可更改位置，`-NoModifyPath` 可跳过 PATH 设置。切换版本前请退出正在使用该安装目录的 CLI 和服务。

### macOS 和 Linux

```sh
curl -fsSL https://raw.githubusercontent.com/imxcstar/Texura/main/install.sh | sh
```

脚本自动选择 Intel Mac、Apple Silicon、Linux x64 或 Linux ARM64 的标准版，使用 `curl`、`tar` 和 `sha256sum` 或 `shasum`。macOS 使用系统自带的 `plutil`，Linux 需要 glibc 和 `jq` 或 Python 3。

默认安装到 `~/.local/lib/texura-cli/`，命令入口为 `~/.local/bin/texura-cli`。如果该目录不在 PATH 中，脚本会在当前用户的 Shell 配置文件中追加路径。重新打开终端即可使用，也可以直接运行 `~/.local/bin/texura-cli`。

自定义安装前缀时，请将该前缀下的 `bin` 目录加入 PATH。以下命令不会修改 Shell 配置。

```sh
curl -fsSL https://raw.githubusercontent.com/imxcstar/Texura/main/install.sh | sh -s -- --prefix "$HOME/tools" --no-modify-path
```

## 开始使用

```sh
texura-cli --version
texura-cli init
texura-cli
```

安装后可运行 `texura-cli update --check` 检查更新，运行 `texura-cli update` 确认安装。会话中可输入 `/update`。服务有活动回合、后台任务或终端时，请先完成工作再更新。

## 其他下载

- [桌面更新清单](updates/texura-update.json)
- [插件商店](https://github.com/imxcstar/TexuraPlugins)
- [技能库](https://github.com/imxcstar/TexuraSkills)
