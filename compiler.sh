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
sdk="$(cd "$(xcrun --show-sdk-path)" && pwd -P)"
plugins="$(dirname "$tool")/../lib/swift/host/plugins"
if [[ "$sdk" == *MacOSX27*.sdk && ! -f "$plugins/libSwiftUIMacros.dylib" && -d "$(dirname "$sdk")/MacOSX26.sdk" ]]; then
    sdk="$(cd "$(dirname "$sdk")/MacOSX26.sdk" && pwd -P)"
fi
swiftc -sdk "$sdk" ${extra[@]+"${extra[@]}"} "$@"
