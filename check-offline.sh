#!/bin/bash
# Build the common app just once. Each replay still runs in a separate process
# with no agent arguments, so it cannot enter provider, microphone or GUI modes.
set -eu
export LC_ALL=C
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
suites=(FeedReplay FeedbackChecks DualChecks TaskMemoryChecks WindowTransferChecks WatchReplay VoiceReplay InkReferenceChecks ZoomChecks)
cat > "$out/OfflineRunner.swift" <<'SWIFT'
import Foundation
@MainActor struct Runner {
    static func main() {
        switch ProcessInfo.processInfo.environment["FD_REPLAY"] {
SWIFT
for name in "${suites[@]}"; do
    sed "s/Runner/${name}Runner/g" "Tests/$name.swift" > "$out/$name.swift"
    echo "        case \"$name\": ${name}Runner.main()" >> "$out/OfflineRunner.swift"
done
sed 's/extension Runner/extension VoiceReplayRunner/' Tests/VoiceNavigationChecks.swift > "$out/VoiceNavigationChecks.swift"
cat >> "$out/OfflineRunner.swift" <<'SWIFT'
        default: exit(2)
        }
    }
}
SWIFT
./compiler.sh -D FLASHDIVE_LIVE_TEST -D FLASHDIVE_HEADLESS_VOICE -swift-version 5 -whole-module-optimization \
    -target arm64-apple-macosx15.0 Sources/*.swift Tests/{LedgerChecks,SettingsChecks,DoubaoReplay,OutcomeChecks}.swift "$out"/*.swift -o "$out/offline"
for name in "${suites[@]}"; do
    echo "Suite $name"
    FD_REPLAY="$name" "$out/offline" < /dev/null
done
python3 -B Bench/evaluate.py check
