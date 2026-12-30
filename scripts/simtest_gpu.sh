#!/bin/bash
# simtest_gpu.sh APP — sprawdza, czy Alpine widzi kartę Vulkan (Venus) i liczy na niej mały model.
set -euo pipefail
APP=$1; ID=dev.halny.app; mkdir -p shots
UDID=$(xcrun simctl list devices available -j | jq -r '[.devices|to_entries[]|select(.key|test("iOS-2[6-9]"))|.value[]|select(.name|test("^iPhone.*Pro$"))][-1].udid')
xcrun simctl boot "$UDID" 2>/dev/null || true; xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl terminate "$UDID" $ID 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
DATA=$(xcrun simctl get_app_container "$UDID" $ID data)
LOG=$DATA/Documents/autotest.log; VM="$DATA/Library/Application Support/vm"
rm -f "$LOG" "$VM/saved.json" "$VM/state.bin"
START=$(date '+%Y-%m-%d %H:%M:%S')
finish() {
    rc=$?
    cp "$LOG" shots/gpu.log 2>/dev/null || true; cp "$DATA/Library/Caches/qemu.log" shots/gpu-qemu.log 2>/dev/null || true
    xcrun simctl io "$UDID" screenshot shots/gpu.png || true
    [ $rc = 0 ] || { echo "== autotest"; tail -c 6000 "$LOG" || true; echo "== qemu"; tail -c 5000 shots/gpu-qemu.log || true
        pgrep -x Halny || { echo "proces Halny nie żyje"; sleep 5
            find ~/Library/Logs/DiagnosticReports -name 'Halny*' -newermt "$START" | head -1 | while read -r f; do cp "$f" shots/; head -c 9000 "$f"; done; }; }
}
trap finish EXIT
await() { for _ in $(seq "$2"); do grep -qaE "$1" "$LOG" 2>/dev/null && { echo "OK: $1"; return; }; sleep 1; done; echo "TIMEOUT: $1"; return 1; }
CMD='dmesg | grep -i -e virtio_gpu -e drm; ls /dev/dri; vulkaninfo --summary; echo VK=$? A$((40+2));'
CMD+=' M=https://huggingface.co/ggml-org/models/resolve/main/tinyllamas/stories15M-q4_0.gguf;'
CMD+=' apk add -q llama.cpp llama-bench ggml-vulkan && curl -fsSLo /tmp/m.gguf $M && llama-bench -m /tmp/m.gguf -ngl 99 -p 32 -n 16 -r 1; echo BENCH=$? B$((40+2))'
SIMCTL_CHILD_HALNY_TAB=terminal SIMCTL_CHILD_HALNY_GPU=moltenVK SIMCTL_CHILD_HALNY_AUTOTEST=$CMD \
    xcrun simctl launch --terminate-running-process "$UDID" $ID
await '@@ [0-9]+ agent' 240
await 'VK=[0-9]+ A42' 120
await 'deviceName.*Venus' 1
await 'BENCH=0 B42' 400
await 'Vulkan' 1
grep -aE 'deviceName|driverName|stories|t/s' "$LOG" || true
