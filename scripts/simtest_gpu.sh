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
    bash scripts/simlog.sh "$UDID" shots/gpu-system.log || true
    cp "$LOG" shots/gpu.log 2>/dev/null || true; cp "$DATA/Library/Caches/qemu.log" shots/gpu-qemu.log 2>/dev/null || true
    xcrun simctl io "$UDID" screenshot shots/gpu.png || true
    [ $rc = 0 ] || { echo "== autotest"; tail -c 6000 "$LOG" || true; echo "== qemu"; tail -c 5000 shots/gpu-qemu.log || true
        find ~/Library/Logs/DiagnosticReports -name 'SimMetalHost*' -newermt "$START" -exec cp {} shots/ \;
        pgrep -x Halny || { echo "proces Halny nie żyje"; sleep 5
            find ~/Library/Logs/DiagnosticReports -name 'Halny*' -newermt "$START" | head -1 | while read -r f; do cp "$f" shots/; head -c 9000 "$f"; done; }; }
}
trap finish EXIT
FAIL=0
await() { for _ in $(seq "$2"); do grep -qaE "$1" "$LOG" 2>/dev/null && { echo "OK: $1"; return; }; sleep 1; done; echo "TIMEOUT: $1"; return 1; }
CMD='dmesg | grep -i -e virtio_gpu -e drm; ls /dev/dri; vulkaninfo --summary; echo VK=$? A$((40+2)); X=pamiec42;'
CMD+=' M=https://huggingface.co/ggml-org/models/resolve/main/tinyllamas/stories15M-q4_0.gguf;'
CMD+=' apk add -q llama.cpp llama-bench libggml-vulkan && curl -fsSLo /tmp/m.gguf $M && llama-bench -m /tmp/m.gguf -ngl 99 -p 32 -n 16 -r 1; echo BENCH=$? B$((40+2))'
bash scripts/settle.sh 180
SIMCTL_CHILD_HALNY_TAB=terminal SIMCTL_CHILD_HALNY_GPU=moltenVK SIMCTL_CHILD_HALNY_AUTOTEST=$CMD \
    xcrun simctl launch --terminate-running-process "$UDID" $ID
await '@@ [0-9]+ agent' 240
await 'VK=[0-9]+ A42' 120
await 'deviceName.*Venus' 1
await 'BENCH=0 B42' 400 || FAIL=1
await 'stories.*Vulkan|llama.*Vulkan' 1 || FAIL=1
grep -aE 'deviceName|driverName|stories|t/s' "$LOG" || true

launch() { SIMCTL_CHILD_HALNY_TAB=terminal SIMCTL_CHILD_HALNY_GPU=moltenVK SIMCTL_CHILD_HALNY_AUTOTEST=$1 \
    xcrun simctl launch --terminate-running-process "$UDID" $ID; }
bash scripts/settle.sh 180
# Zapis przy wolnej karcie i wznowienie w nowym procesie: pamięć zostaje, a karta wraca i liczy.
xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null
for _ in $(seq 25); do [ -f "$VM/saved.json" ] && break; sleep 1; done
[ -f "$VM/saved.json" ] || { echo "BŁĄD: stan z GPU nie został zapisany"; exit 1; }
echo "OK: stan z GPU zapisany"
xcrun simctl terminate "$UDID" $ID
launch 'echo stan:$X; sleep 3; vulkaninfo --summary | grep deviceName; llama-bench -m /tmp/m.gguf -ngl 99 -p 32 -n 16 -r 1; echo PO=$? C$((40+2)); sleep 600 3</dev/dri/renderD128'
await 'stan:pamiec42' 120
await 'PO=0 C42' 300 || FAIL=1
# Zajęta karta: maszyna ma się tylko wstrzymać.
sleep 2; xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null
await 'gpu: busy' 20 || FAIL=1
sleep 3
if [ -f "$VM/saved.json" ]; then echo "BŁĄD: zapis mimo zajętej karty"; FAIL=1; else echo "OK: przy zajętej karcie bez zapisu"; fi
exit $FAIL
