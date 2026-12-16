#!/bin/bash
set -eu
tool="$(xcrun --find swiftc)"
inc="$(dirname "$tool")/../include/swift"
inc="$(cd "$inc" && pwd -P)"
extra=()
if grep -q SwiftBridging "$inc/module.modulemap" 2>/dev/null && grep -q SwiftBridging "$inc/bridging.modulemap" 2>/dev/null; then
    D=$(mktemp -d)
    trap 'rm -rf "$D"' EXIT
    touch "$D/empty"
    echo "{'version':0,'roots':[{'type':'file','name':'$inc/bridging.modulemap','external-contents':'$D/empty'}]}" > "$D/overlay.yaml"
    extra=(-vfsoverlay "$D/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$D/overlay.yaml")
fi
swiftc -sdk "$(xcrun --show-sdk-path)" "${extra[@]}" "$@"
