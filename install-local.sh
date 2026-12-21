#!/bin/bash
# Run once with --setup. Updates must reuse the existing identity and never silently fall back.
set -euo pipefail
cd "$(dirname "$0")"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
root="$HOME/Library/Application Support/Glide/LocalSigning"
kc="$HOME/Library/Keychains/login.keychain-db"
tool="$root/FlashDiveLocalSign"
cert="$root/identity.der"
base="$HOME/Applications"
fail(){ echo "$1" >&2; exit 1; }
case "$#" in 0) mode=update;; 1) mode="$1";; *) fail 'Usage: ./install-local.sh [--setup|--migrate|--check]' ;; esac
case "$mode" in --setup|--migrate|--check|update) ;; *) fail 'Usage: ./install-local.sh [--setup|--migrate|--check]' ;; esac
# Remember the selected channel. Never silently install a second copy if
# the fixed-path app is missing or a DMG was dragged over it.
if [[ -f "$root/system-install" || "$mode" == --migrate ]]; then
    base=/Applications
fi
dest="$base/FlashDive.app"
# A filename change must not leave a second copy with the same bundle ID.
for old in "$HOME/Applications/Glide.app" /Applications/Glide.app; do
    if [[ -e "$old" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$old/Contents/Info.plist" 2>/dev/null)" == dev.glide.macos* ]]; then
        fail "请先退出旧版，并将 $old 在原目录重命名为 FlashDive.app 后再更新。已有同名应用时请先检查版本。"
    fi
done
[[ -f "$kc" ]] || fail '未找到登录钥匙串。'
[[ ! -L "$root" && ! -L "$dest" ]] || fail '签名目录或安装路径为符号链接，已停止。'
legacy(){
    [[ -d "$dest" && ! -L "$dest" && -O "$dest" ]] || fail '需要当前用户拥有的 /Applications/FlashDive.app。'
    codesign --verify --deep --strict -R='identifier "dev.glide.macos"' "$dest" || fail '原安装无法验证。'
    codesign -dv --verbose=2 "$dest" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null || fail '只能迁移旧的临时签名版。'
}
if [[ "$mode" == --migrate ]]; then
    [[ ! -e "$HOME/Applications/FlashDive.app" ]] || fail '已有用户目录安装，请先检查现有版本。'
    legacy
elif [[ ! -e "$root/system-install" && -e /Applications/FlashDive.app && ! -e "$dest" ]]; then
    fail '系统目录已有 FlashDive。迁移临时签名版请用 --migrate。'
fi
# The legacy helper only signs the old bundle name. Reuse its certificate.
if [[ -s "$cert" && ! -e "$tool" ]]; then
    /usr/bin/clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security Tools/LocalSign.m -o "$tool"
fi
if [[ ( "$mode" == --setup || "$mode" == --migrate ) && ! -e "$cert" ]]; then
    [[ "$mode" == --migrate || ! -e "$dest" ]] || fail '已有安装。请恢复原签名，不能直接换证。'
    if security find-certificate -c 'FlashDive Local Code Signing' "$kc" >/dev/null 2>&1 ||
        security find-certificate -c 'Glide Local Code Signing' "$kc" >/dev/null 2>&1; then
        fail '钥匙串中已有签名，请恢复原公钥及签名工具。'
    fi
    (
        umask 077
        mkdir -p "$root"
        /usr/bin/clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security Tools/LocalSign.m -o "$tool"
        # OpenSSL writes a private key followed by the certificate to the same anonymous pipe.
        openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 3650 \
            -subj "/CN=FlashDive Local Code Signing $(uuidgen)" \
            -addext "extendedKeyUsage=critical,codeSigning" \
            -addext "basicConstraints=critical,CA:FALSE" \
            -addext "keyUsage=critical,digitalSignature" \
            -keyout /dev/stdout -out /dev/stdout 2>/dev/null | "$tool" "$kc" "$cert" init
    )
fi
[[ -x "$tool" && -s "$cert" ]] || fail '本机未初始化签名。首次安装请运行 ./install-local.sh --setup'
"$tool" "$kc" "$cert" check
openssl x509 -inform DER -in "$cert" -checkend 0 -noout >/dev/null || fail '签名已过期，未更改安装。'
sha=$(openssl x509 -inform DER -in "$cert" -fingerprint -sha1 -noout | cut -d= -f2 | tr -d :)
[[ "$sha" =~ ^[A-F0-9a-f]{40}$ ]] || fail '证书指纹无效。'
req="identifier \"dev.glide.macos.local\" and certificate leaf = H\"$sha\""
verify(){
    codesign --verify --deep --strict -R="$req" "$1" || return 1
    # A matching certificate alone is insufficient if the app's own
    # designated requirement references a build-specific hash.
    local dr
    dr=$(codesign -dr- "$1" 2>&1 | sed -n 's/^designated => //p')
    [[ "$(printf '%s' "$dr" | tr 'A-F' 'a-f')" == "$(printf '%s' "$req" | tr 'A-F' 'a-f')" ]]
}
if [[ -e "$dest" && "$mode" != --migrate ]]; then
    verify "$dest" || fail '现有安装的签名不匹配，保留原文件。'
fi
if [[ "$mode" == --check ]]; then
    [[ -e "$dest" ]] || fail '未安装。'
    echo "$dest"
    codesign -dr- "$dest"
    exit
fi
mkdir -p "$base"
staging=$(mktemp -d "$base/.FlashDive-install-XXXXXXXX")
app="$staging/FlashDive.app"
cleanup(){
    if [[ -d "$staging/previous.app" ]]; then
        if [[ -e "$dest" ]]; then mv "$dest" "$staging/rejected.app" || return 1; fi
        mv "$staging/previous.app" "$dest" || return 1
    fi
    rm -rf "$staging"
}
trap cleanup EXIT
./build.sh "$app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.glide.macos.local' \
    -c 'Set :CFBundleDisplayName FlashDive' "$app/Contents/Info.plist"
"$tool" "$kc" "$cert" "$app"
verify "$app"
if ps -axo comm= | grep -Fx -e "$dest/Contents/MacOS/FlashDive" -e "$dest/Contents/MacOS/Glide" >/dev/null; then
    fail 'FlashDive 正在运行，请退出后更新。'
fi
if [[ "$mode" == --migrate ]]; then
    legacy
    backup="$root/FlashDive-$(date +%Y%m%d-%H%M%S).backup"
    [[ ! -e "$backup" ]] || fail '备份路径已存在。'
    ditto "$dest" "$backup"
    diff -qr "$dest" "$backup" >/dev/null || fail '原安装备份不完整。'
    echo "旧版本备份 $backup"
elif [[ -e "$dest" ]]; then
    verify "$dest"
    old=$(codesign -dr- "$dest" 2>&1 | sed -n 's/^designated => //p')
    new=$(codesign -dr- "$app" 2>&1 | sed -n 's/^designated => //p')
    [[ -n "$old" && "$new" == "$old" ]] || fail '签名要求发生变化，已保留原版。'
    codesign --verify --strict -R="$old" "$app" || fail '更新包与旧版身份不匹配。'
fi
if [[ -e "$dest" ]]; then mv "$dest" "$staging/previous.app"; fi
mv "$app" "$dest"
verify "$dest"
if [[ "$mode" == --migrate ]]; then touch "$root/system-install"; fi
if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" "$staging/retired.app"; fi
echo "已安装 $dest"
