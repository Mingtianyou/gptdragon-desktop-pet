#!/bin/bash
set -euo pipefail
src="$(cd -- "$(dirname -- "$0")" && pwd)"
check_only=0
if [[ "${1:-}" == --check ]]; then
    check_only=1
    shift
fi
public=0
character_preview=0
compile_flags=()
if [[ "${1:-}" == --public || "${1:-}" == --jiyingying-preview ]]; then
    public=1
    if [[ "$1" == --jiyingying-preview ]]; then character_preview=1; fi
    compile_flags=(-D PERCH_PUBLIC_BUILD)
    shift
    if [[ "${GPTDRAGON_LOCAL_SIGNING:-}" == 1 || "${GPTDRAGON_PERMISSION_HOOK:-}" == 1 ]]; then
        printf '%s\n' '公开构建请使用独立应用标识和公开构建资源。' >&2
        exit 1
    fi
fi
sdk="${PERCH_SPARKLE_DIR:-}"
if [[ -n "$sdk" ]]; then
    [[ "$public" == 1 && "$character_preview" == 0 && "$sdk" == /* && -d "$sdk/Sparkle.framework" ]] || { echo '签名升级仅用于正式公开版，需提供框架的绝对目录'; exit 1; }
    compile_flags+=(-D PERCH_SPARKLE -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    if [[ "$check_only" != 1 ]]; then
        [[ "${PERCH_DEVELOPER_ID:-}" == "Developer ID Application: "* && "${PERCH_ED_PUBLIC_KEY:-}" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo '缺少 Developer ID 或 Sparkle 公钥，已停止'; exit 1; }
        codesign --verify --deep --strict "$sdk/Sparkle.framework"
    fi
fi
sources=(
    "$src/AppEdition.swift" "$src/Activity.swift" "$src/AnimationPolicy.swift" "$src/ReviewBridge.swift"
    "$src/NativeApprovalBridge.swift" "$src/AntigravityApprovalBridge.swift" "$src/PermissionHookBridge.swift" "$src/PlanningRules.swift" "$src/TaskProgress.swift" "$src/ActivityPanel.swift" "$src/Glass.swift"
    "$src/SpriteColor.swift" "$src/Sprites.swift" "$src/DeepSeek.swift" "$src/Quota.swift" "$src/ChatCore.swift" "$src/Chat.swift" "$src/LocalAI.swift" "$src/LocalPanel.swift"
    "$src/Music.swift" "$src/MusicLyrics.swift" "$src/MusicRail.swift" "$src/MusicQueue.swift" "$src/Placement.swift" "$src/PetGaze.swift" "$src/PetGreetings.swift" "$src/OnboardingGuide.swift" "$src/DemoMode.swift" "$src/PetView.swift" "$src/main.swift"
    "$src/GitHubRelease.swift" "$src/GitHubUpdater.swift" "$src/TaskCompletion.swift" "$src/QuotaNotices.swift"
    "$src/NoticeSounds.swift" "$src/FileShelf.swift" "$src/ShelfConversion.swift" "$src/TaskFileResults.swift"
    "$src/WordPDF.swift" "$src/TaskHandoff.swift" "$src/ClipboardShelf.swift" "$src/CharacterPack.swift"
    "$src/AssistantReadings.swift" "$src/GeminiNativeQuota.swift" "$src/DSHNativeReadings.swift"
)
target=arm64-apple-macos13.0
if [[ "$check_only" == 1 ]]; then
    if (( $# != 0 )); then
        printf '%s\n' '用法：build.sh --check [--public | --jiyingying-preview]' >&2
        exit 2
    fi
fi
module_cache="${TMPDIR:-/tmp}/perch-swift-build-$(id -u)"
mkdir -p -m 700 "$module_cache"
check_animation_assets() {
    local actions="$1"
    if [[ -d "$actions" && -f "$src/AnimationAssets.sha256" ]]; then
        /usr/bin/python3 "$src/verify-animation-assets.py" "$actions" "$src/AnimationAssets.sha256"
    fi
}
if [[ "$check_only" == 1 ]]; then
    if [[ "$public" == 0 ]]; then check_animation_assets "$src/Actions"; fi
    swiftc -typecheck -target "$target" -module-cache-path "$module_cache" \
        ${compile_flags[@]+"${compile_flags[@]}"} "${sources[@]}"
    printf '%s\n' 'Perch Swift 类型检查通过。'
    exit 0
fi
out="${1:-"$src/build"}"
mkdir -p "$out"
out="$(cd -- "$out" && pwd)"
app_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$src/Info.plist")"
if [[ "$character_preview" == 1 ]]; then app_name="Perch莹莹本地预览"; fi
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
mkdir -p "$bundle/MacOS" "$bundle/Resources"
if [[ "$public" == 1 ]]; then
    cp "$src/PublicArtwork/LICENSE" "$bundle/Resources/LICENSE.txt"
    assets="$src"
    if [[ ! -d "$assets/Actions" ]]; then
        : "${GPTDRAGON_ASSET_APP:?请指定已有桌宠 App 的完整路径以提供角色素材}"
        assets="$GPTDRAGON_ASSET_APP/Contents/Resources"
    fi
    if [[ "$character_preview" == 1 ]]; then
        mkdir "$bundle/Resources/Actions"
        [[ -d "$assets/Actions/jiyingying-idle" ]]
        for action in "$assets/Actions/"jiyingying-*; do
            [[ -d "$action" && ! -L "$action" ]] || exit 1
            destination="$bundle/Resources/Actions/${action##*/}"
            mkdir "$destination"
            shopt -s nullglob
            frames=("$action/"*.heic "$action/"*.png)
            shopt -u nullglob
            (( ${#frames[@]} > 0 )) || exit 1
            for frame in "${frames[@]}"; do
                [[ -f "$frame" && ! -L "$frame" ]] || exit 1
                cp "$frame" "$destination/"
            done
        done
    else
        mkdir "$bundle/Resources/Rows"
        if [[ -f "$assets/spritesheet.webp" ]]; then
            swiftc -O -module-cache-path "$module_cache" "$src/split.swift" -o "$staging/split"
            "$staging/split" "$assets/spritesheet.webp" "$bundle/Resources/Rows"
        else
            cp -R "$assets/Rows/." "$bundle/Resources/Rows/"
        fi
        cp -R "$assets/Actions" "$bundle/Resources/Actions"
        if [[ "$assets" == "$src" ]]; then check_animation_assets "$bundle/Resources/Actions"; fi
    fi
    if [[ "${PERCH_COMPRESS_HEIC:-0}" == "1" || "${PERCH_COMPRESS_HEIC:-0}" == "auto" ]]; then
        swiftc -O -module-cache-path "$module_cache" "$src/compress-actions-heic.swift" -o "$staging/compress-actions-heic"
        if [[ "${PERCH_COMPRESS_HEIC}" == "auto" ]]; then
            "$staging/compress-actions-heic" "$bundle/Resources/Actions" "${PERCH_HEIC_QUALITY:-88}" --allow-fallback
        else
            "$staging/compress-actions-heic" "$bundle/Resources/Actions" "${PERCH_HEIC_QUALITY:-88}"
        fi
    fi
    cp "$src/GPT娘_闲聊人设.md" "$bundle/Resources/Persona.md"
    cp "$src/AppIcon.icns" "$bundle/Resources/AppIcon.icns"
    cp "$src/图集许可证.txt" "$bundle/Resources/GPTPet-LICENSE.txt"
else
    mkdir "$bundle/Resources/Rows"
    assets="$src"
    if [[ ! -d "$assets/Actions" ]]; then
        : "${GPTDRAGON_ASSET_APP:?请指定已有自用桌宠 App 的完整路径，或用 --public 构建公开版}"
        assets="$GPTDRAGON_ASSET_APP/Contents/Resources"
    fi
    if [[ -f "$assets/spritesheet.webp" ]]; then
        swiftc -O -module-cache-path "$module_cache" "$src/split.swift" -o "$staging/split"
        "$staging/split" "$assets/spritesheet.webp" "$bundle/Resources/Rows"
    else
        cp -R "$assets/Rows/." "$bundle/Resources/Rows/"
    fi
    cp -R "$assets/Actions" "$bundle/Resources/Actions"
    if [[ "$assets" == "$src" ]]; then check_animation_assets "$bundle/Resources/Actions"; fi
    cp "$src/GPT娘_闲聊人设.md" "$bundle/Resources/Persona.md"
    cp "$src/AppIcon.icns" "$bundle/Resources/AppIcon.icns"
    cp "$src/GeminiBrand.svg" "$bundle/Resources/GeminiBrand.svg"
    cp "$src/图集许可证.txt" "$bundle/Resources/GPTPet-LICENSE.txt"
fi
swiftc -O -target "$target" -module-cache-path "$module_cache" \
    ${compile_flags[@]+"${compile_flags[@]}"} "${sources[@]}" -o "$bundle/MacOS/GPTDragon" -lsqlite3
cp -R "$src/NoticeSounds" "$bundle/Resources/NoticeSounds"
cp "$src/Perch-角色包导入教程.md" "$bundle/Resources/Perch-角色包导入教程.md"
cp "$src/Info.plist" "$bundle/Info.plist"
if [[ "$public" == 1 ]]; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.perch' "$bundle/Info.plist"
    /usr/libexec/PlistBuddy -c 'Add :PerchPublicBuild bool true' "$bundle/Info.plist"
    /usr/libexec/PlistBuddy -c 'Set :GPTDragonNativeApprovalTrial true' "$bundle/Info.plist" 2>/dev/null || \
        /usr/libexec/PlistBuddy -c 'Add :GPTDragonNativeApprovalTrial bool true' "$bundle/Info.plist"
    if [[ "$character_preview" == 1 ]]; then
        /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.perch.jiyingying-preview' "$bundle/Info.plist"
        /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $app_name" "$bundle/Info.plist"
        /usr/libexec/PlistBuddy -c 'Add :PerchCharacterPreview bool true' "$bundle/Info.plist"
    fi
elif [[ "${GPTDRAGON_NATIVE_APPROVAL_TRIAL:-}" == 1 ]]; then
    /usr/libexec/PlistBuddy -c 'Set :GPTDragonNativeApprovalTrial true' "$bundle/Info.plist" 2>/dev/null || \
        /usr/libexec/PlistBuddy -c 'Add :GPTDragonNativeApprovalTrial bool true' "$bundle/Info.plist"
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.gptdragon.nativeapprovaltrial' "$bundle/Info.plist"
fi
if [[ "${GPTDRAGON_PERMISSION_HOOK:-}" == 1 ]]; then
    cp "$src/permission_hook.py" "$bundle/Resources/permission_hook.py"
    /usr/libexec/PlistBuddy -c "Add :GPTDragonPermissionHookEnabled bool true" "$bundle/Info.plist"
fi
if [[ -n "$sdk" ]]; then
    mkdir -p "$bundle/Frameworks"
    ditto "$sdk/Sparkle.framework" "$bundle/Frameworks/Sparkle.framework"
    plutil -insert SUFeedURL -string "https://github.com/Mingtianyou/gptdragon-desktop-pet/releases/download/macos-stable/appcast.xml" "$bundle/Info.plist"
    plutil -insert SUPublicEDKey -string "$PERCH_ED_PUBLIC_KEY" "$bundle/Info.plist"
    plutil -insert SUEnableAutomaticChecks -bool NO "$bundle/Info.plist"
    plutil -insert SUAutomaticallyUpdate -bool NO "$bundle/Info.plist"
    codesign --force --timestamp --options runtime --sign "$PERCH_DEVELOPER_ID" "$staged_app"
    codesign --verify --strict --deep "$staged_app"
elif [[ "$identity" != "-" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$bundle/Info.plist"
    codesign --force --timestamp=none --keychain "$keychain" --sign "$identity" "${requirement[@]}" "$staged_app"
else
    codesign --force --sign - "$staged_app"
fi
codesign --verify --strict "$staged_app"
mv "$staged_app" "$app"
printf '%s\n' "$app"
