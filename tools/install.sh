#!/bin/bash
set -euo pipefail

version=0.9.53
repository=https://github.com/Mingtianyou/gptdragon-desktop-pet
source_commit=3165f1bac67a3a5736918a9ff509ea7717caffff
source_tree=a82339b98eba494838045558fa644013eedcc1aa
archives=
install_dir="$HOME/Applications"
open_after_install=1

fail() {
    printf 'Perch：%s\n' "$*" >&2
    exit 1
}

while (($#)); do
    case "$1" in
        --directory)
            (($# >= 2)) && [[ -n "$2" ]] || fail '请为 --directory 指定应用安装目录。'
            install_dir="$2"
            shift 2
            ;;
        --archives)
            (($# >= 2)) && [[ -d "$2" ]] || fail '请为 --archives 指定已下载的压缩包所在目录。'
            archives="$2"
            shift 2
            ;;
        --no-open)
            open_after_install=0
            shift
            ;;
        -h|--help)
            printf '%s\n' '用法：bash Perch-Install.sh [--directory 安装目录] [--archives 下载目录] [--no-open]'
            exit 0
            ;;
        *) fail "无法识别的参数 $1。用 --help 查看用法。" ;;
    esac
done

[[ "$(/usr/bin/uname -s)" == Darwin && "$(/usr/bin/uname -m)" == arm64 ]] || fail '请在 Apple 芯片 Mac 的原生终端中运行。'
sdk=$(/usr/bin/xcrun --sdk macosx --show-sdk-version 2>/dev/null) || fail '请先运行 xcode-select --install，装好 Xcode 命令行工具后重试。'
sdk_major=${sdk%%.*}
[[ "$sdk_major" =~ ^[0-9]+$ ]] && ((sdk_major >= 26)) || fail "需要 macOS 26 SDK 或更新版本，当前为 $sdk。"

mkdir -p -- "$install_dir"
install_dir=$(cd -- "$install_dir" && pwd -P)
app="$install_dir/Perch.app"
lock="$install_dir/.perch-install.lock"
mkdir -- "$lock" 2>/dev/null || fail "当前目录已有安装在进行：$install_dir"
work=
cleanup() {
    if [[ -n "$work" ]]; then /bin/rm -rf -- "$work"; fi
    /bin/rmdir -- "$lock"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ -e "$app" || -L "$app" ]]; then
    plist="$app/Contents/Info.plist"
    [[ ! -L "$app" ]] &&
        [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null)" == local.codex.perch ]] &&
        [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null)" == "$version" ]] &&
        [[ "$(/usr/libexec/PlistBuddy -c 'Print :PerchBundledYingying' "$plist" 2>/dev/null)" == true ]] &&
        /usr/bin/codesign --verify --strict "$app" || fail "该目录已有另一份 Perch.app。请用 --directory 选择其他目录。"
    printf 'Perch %s 已安装在 %s\n' "$version" "$app"
else
    work=$(/usr/bin/mktemp -d "$install_dir/.perch-install.XXXXXX")
    archive_dir=${archives:-$work}
    source_zip="$archive_dir/Perch-$version-source.zip"
    artwork_zip="$archive_dir/Perch-Yingying-assets.zip"
    if [[ -z "$archives" ]]; then
        printf '%s\n' '正在从 GitHub 下载 Perch 源码…'
        /usr/bin/curl --fail --location --silent --show-error --retry 2 --proto '=https' --proto-redir '=https' \
            "$repository/archive/$source_commit.zip" --output "$source_zip"
    else
        [[ -f "$source_zip" && -f "$artwork_zip" ]] || fail "需要 Perch-$version-source.zip 和 Perch-Yingying-assets.zip。"
    fi

    mkdir -- "$work/source"
    /usr/bin/ditto -x -k "$source_zip" "$work/source"
    source_entries=("$work/source/"*)
    ((${#source_entries[@]} == 1)) && [[ -d "${source_entries[0]}" && ! -L "${source_entries[0]}" ]] || fail '无法识别源码压缩包结构。'
    source_dir="${source_entries[0]}"
    [[ ! -e "$source_dir/.git" && ! -L "$source_dir/.git" ]] || fail '源码压缩包里有意外的 Git 目录。'
    actual_tree=$(
        export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
        /usr/bin/git -C "$source_dir" -c init.templateDir= init --quiet
        /usr/bin/git -C "$source_dir" -c core.autocrlf=false -c core.filemode=true add --force -- .
        /usr/bin/git -C "$source_dir" write-tree
    )
    [[ "$actual_tree" == "$source_tree" ]] || fail '源码校验失败，请重新下载。'

    if [[ -z "$archives" ]]; then
        printf '%s\n' '正在下载莹莹素材（约 531 MB）…'
        /usr/bin/curl --fail --location --show-error --retry 2 --proto '=https' --proto-redir '=https' \
            "$repository/releases/download/v$version/Perch-Yingying-assets.zip" --output "$artwork_zip"
    fi
    printf '%s\n' '正在校验素材并构建 Perch…'
    /bin/bash "$source_dir/macos/build.sh" --public "$work/build" "$artwork_zip"
    /usr/bin/python3 "$source_dir/tools/verify-public.py" "$work/build/Perch.app"
    [[ ! -e "$app" && ! -L "$app" ]] || fail '目标目录里出现了另一份 Perch.app。请改用其他安装目录。'
    /bin/mv -- "$work/build/Perch.app" "$install_dir/"
    printf 'Perch %s 已安装在 %s\n' "$version" "$app"
fi

if ((open_after_install)); then /usr/bin/open "$app"; fi
