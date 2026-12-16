#!/bin/bash
# Run once with --setup. Updates must reuse the existing identity and never silently fall back.
set -euo pipefail
cd "$(dirname "$0")"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
root="$HOME/Library/Application Support/Glide/LocalSigning"
kc="$HOME/Library/Keychains/login.keychain-db"
tool="$root/LocalSign"
cert="$root/identity.der"
base="$HOME/Applications"
dest="$base/Glide.app"
fail(){ echo "$1" >&2; exit 1; }
case "$#" in 0) mode=update;; 1) mode="$1";; *) fail 'Usage: ./install-local.sh [--setup|--check]' ;; esac
case "$mode" in --setup|--check|update) ;; *) fail 'Usage: ./install-local.sh [--setup|--check]' ;; esac
[[ -f "$kc" ]] || fail '未找到登录钥匙串。'
[[ ! -L "$root" && ! -L "$dest" ]] || fail '签名目录或安装路径为符号链接，已停止。'
if [[ "$mode" == --setup && ! -e "$cert" ]]; then
    [[ ! -e "$dest" ]] || fail '已有安装。请恢复原签名，不能直接换证。'
    if security find-certificate -c 'Glide Local Code Signing' "$kc" >/dev/null 2>&1; then
        fail '钥匙串中已有签名，请恢复原公钥及签名工具。'
    fi
    (
        umask 077
        mkdir -p "$root"
        /usr/bin/clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security Tools/LocalSign.m -o "$tool"
        # OpenSSL writes a private key followed by the certificate to the same anonymous pipe.
        openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 3650 \
            -subj "/CN=Glide Local Code Signing $(uuidgen)" \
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
verify(){ codesign --verify --deep --strict -R="$req" "$1"; }
if [[ -e "$dest" ]]; then
    verify "$dest" || fail '现有安装的签名不匹配，保留原文件。'
fi
if [[ "$mode" == --check ]]; then
    [[ -e "$dest" ]] || fail '未安装。'
    codesign -dr- "$dest"
    exit
fi
mkdir -p "$base"
staging=$(mktemp -d "$base/.Glide-install-XXXXXXXX")
app="$staging/Glide.app"
cleanup(){
    if [[ -d "$staging/previous.app" && ! -e "$dest" ]]; then
        mv "$staging/previous.app" "$dest" || return 1
    fi
    rm -rf "$staging"
}
trap cleanup EXIT
./build.sh "$app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.glide.macos.local' \
    -c 'Set :CFBundleDisplayName Glide' "$app/Contents/Info.plist"
"$tool" "$kc" "$cert" "$app"
verify "$app"
if [[ -e "$dest" ]]; then
    old=$(codesign -dr- "$dest" 2>&1 | sed -n 's/^designated => //p')
    [[ -n "$old" ]] || fail '无法读取原签名要求。'
    codesign --verify --strict -R="$old" "$app" || fail '更新包与旧版身份不匹配。'
    mv "$dest" "$staging/previous.app"
fi
mv "$app" "$dest"
verify "$dest"
echo "已安装 $dest"
