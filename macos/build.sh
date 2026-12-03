#!/bin/bash
set -euo pipefail
src="$(cd -- "$(dirname -- "$0")" && pwd)"
public=0
edition="${1:-}"
compile_flags=()
if [[ "$edition" == --public || "$edition" == --public-glow ]]; then
    public=1
    compile_flags=(-D PERCH_PUBLIC_BUILD)
    shift
    if [[ "${GPTDRAGON_LOCAL_SIGNING:-}" == 1 || "${GPTDRAGON_PERMISSION_HOOK:-}" == 1 ]]; then
        printf '%s\n' '公开构建请使用独立应用标识和公开构建资源。' >&2
        exit 1
    fi
fi
if [[ "$edition" == --public ]]; then
    yingying_archive="${2:-"$src/../Perch-Yingying-assets.zip"}"
    if [[ ! -f "$yingying_archive" ]]; then
        printf '%s\n' '请下载 Perch-Yingying-assets.zip 并把路径作为输出目录后的参数传入。' >&2
        exit 1
    fi
    expected_hash="$(< "$src/PublicArtwork/yingying.sha256")"
    actual_hash="$(/usr/bin/shasum -a 256 < "$yingying_archive" | /usr/bin/awk '{print $1}')"
    if [[ "$actual_hash" != "$expected_hash" ]]; then
        printf '%s\n' '莹莹素材包校验失败，请重新下载这一版本的素材包。' >&2
        exit 1
    fi
fi
out="${1:-"$src/build"}"
mkdir -p "$out"
out="$(cd -- "$out" && pwd)"
app_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$src/Info.plist")"
identity="-"
requirement=()
if [[ "${GPTDRAGON_LOCAL_SIGNING:-}" == 1 ]]; then
    app_name="${app_name}_自用签名"
    bundle_id="local.codex.gptdragon.personal"
    keychain="$(/usr/bin/security default-keychain -d user)"
    keychain="${keychain#*\"}"
    keychain="${keychain%%\"*}"
    identity="$(/usr/bin/security find-identity -p codesigning "$keychain" | awk '
        $3 == "\"GPTDragon" && $4 == "Local" && $5 == "Signing\"" && length($2) == 40 { print $2 }
    ' | sort -u)"
    if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
        printf '%s\n' '登录钥匙串须有且仅有一个 GPTDragon Local Signing 签名身份。' >&2
        exit 1
    fi
    requirement=(-r "=designated => identifier \"$bundle_id\" and certificate leaf = H\"$identity\"")
fi
app="$out/$app_name.app"
if [[ -e "$app" ]]; then
  printf '%s\n' '请选一个新的输出目录。'
  exit 1
fi
staging="$(mktemp -d "$out/.gptdragon-build.XXXXXX")"
trap 'rm -rf -- "$staging"' EXIT
staged_app="$staging/$app_name.app"
bundle="$staged_app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources" "$staging/module-cache"
if [[ "$public" == 1 ]]; then
    artwork="$staging/public-artwork"
    swiftc -O -module-cache-path "$staging/module-cache" "$src/PublicArtwork/render.swift" -o "$staging/render-artwork"
    "$staging/render-artwork" "$artwork"
    mv "$artwork/AppIcon.icns" "$bundle/Resources/AppIcon.icns"
    mv "$artwork/PerchGlow" "$bundle/Resources/PerchGlow"
    cp "$src/PublicArtwork/LICENSE" "$bundle/Resources/LICENSE.txt"
    if [[ "$edition" == --public ]]; then
        /usr/bin/ditto -x -k "$yingying_archive" "$artwork"
        mv -f "$artwork/YingyingArtwork/AppIcon.icns" "$bundle/Resources/AppIcon.icns"
        mv "$artwork/YingyingArtwork/Actions" "$bundle/Resources/Actions"
        cp "$src/PublicArtwork/Yingying-NOTICE.md" "$bundle/Resources/Yingying-NOTICE.md"
    fi
else
    mkdir "$bundle/Resources/Rows"
    assets="$src"
    if [[ ! -d "$assets/Actions" ]]; then
        : "${GPTDRAGON_ASSET_APP:?请指定已有自用桌宠 App 的完整路径，或用 --public 构建公开版}"
        assets="$GPTDRAGON_ASSET_APP/Contents/Resources"
    fi
    if [[ -f "$assets/spritesheet.webp" ]]; then
        swiftc -O -module-cache-path "$staging/module-cache" "$src/split.swift" -o "$staging/split"
        "$staging/split" "$assets/spritesheet.webp" "$bundle/Resources/Rows"
    else
        cp -R "$assets/Rows/." "$bundle/Resources/Rows/"
    fi
    cp -R "$assets/Actions" "$bundle/Resources/Actions"
    cp "$src/GPT娘_闲聊人设.md" "$bundle/Resources/Persona.md"
    cp "$src/AppIcon.icns" "$bundle/Resources/AppIcon.icns"
    cp "$src/GeminiBrand.svg" "$bundle/Resources/GeminiBrand.svg"
    cp "$src/图集许可证.txt" "$bundle/Resources/GPTPet-LICENSE.txt"
fi
swiftc -O -target arm64-apple-macos13.0 -module-cache-path "$staging/module-cache" ${compile_flags[@]+"${compile_flags[@]}"} \
    "$src/AppEdition.swift" \
    "$src/Activity.swift" "$src/AnimationPolicy.swift" "$src/ReviewBridge.swift" "$src/NativeApprovalBridge.swift" "$src/PermissionHookBridge.swift" "$src/ActivityPanel.swift" "$src/Glass.swift" "$src/SpriteColor.swift" "$src/Sprites.swift" "$src/DeepSeek.swift" "$src/Quota.swift" "$src/Chat.swift" "$src/Music.swift" "$src/MusicRail.swift" "$src/MusicQueue.swift" "$src/Placement.swift" "$src/main.swift" \
    "$src/GitHubRelease.swift" "$src/GitHubUpdater.swift" "$src/TaskCompletion.swift" "$src/QuotaNotices.swift" "$src/NoticeSounds.swift" "$src/FileShelf.swift" \
    "$src/ShelfConversion.swift" "$src/TaskFileResults.swift" "$src/WordPDF.swift" "$src/TaskHandoff.swift" "$src/ClipboardShelf.swift" "$src/CharacterPack.swift" "$src/AssistantReadings.swift" "$src/DSHNativeReadings.swift" \
    -o "$bundle/MacOS/GPTDragon" -lsqlite3
cp -R "$src/NoticeSounds" "$bundle/Resources/NoticeSounds"
cp "$src/Perch-角色包导入教程.md" "$bundle/Resources/Perch-角色包导入教程.md"
cp "$src/Info.plist" "$bundle/Info.plist"
if [[ "$public" == 1 ]]; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.perch' "$bundle/Info.plist"
    /usr/libexec/PlistBuddy -c 'Add :PerchPublicBuild bool true' "$bundle/Info.plist"
    /usr/libexec/PlistBuddy -c 'Add :GPTDragonNativeApprovalTrial bool true' "$bundle/Info.plist"
    if [[ "$edition" == --public ]]; then
        /usr/libexec/PlistBuddy -c 'Add :PerchBundledYingying bool true' "$bundle/Info.plist"
    fi
elif [[ "${GPTDRAGON_NATIVE_APPROVAL_TRIAL:-}" == 1 ]]; then
    /usr/libexec/PlistBuddy -c 'Add :GPTDragonNativeApprovalTrial bool true' "$bundle/Info.plist"
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.gptdragon.nativeapprovaltrial' "$bundle/Info.plist"
fi
if [[ "${GPTDRAGON_PERMISSION_HOOK:-}" == 1 ]]; then
    cp "$src/permission_hook.py" "$bundle/Resources/permission_hook.py"
    /usr/libexec/PlistBuddy -c "Add :GPTDragonPermissionHookEnabled bool true" "$bundle/Info.plist"
fi
if [[ "$identity" != "-" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$bundle/Info.plist"
    codesign --force --timestamp=none --keychain "$keychain" --sign "$identity" "${requirement[@]}" "$staged_app"
else
    codesign --force --sign - "$staged_app"
fi
codesign --verify --strict "$staged_app"
mv "$staged_app" "$app"
printf '%s\n' "$app"
