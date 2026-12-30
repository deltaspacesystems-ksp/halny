#!/bin/bash
# simtest.sh APP MODEL — uruchamia prawdziwą maszynę w symulatorze i sprawdza całą ścieżkę.
set -euo pipefail
APP=$1; MODEL=$2; ID=dev.halny.app; mkdir -p shots
UDID=$(xcrun simctl list devices available -j | jq -r '[.devices|to_entries[]|select(.key|test("iOS-2[6-9]"))|.value[]|select(.name|test("^iPhone.*Pro$"))][-1].udid')
echo "symulator $UDID"
xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" "$APP"
DATA=$(xcrun simctl get_app_container "$UDID" $ID data)
mkdir -p "$DATA/Library/Application Support/models"
cp "$MODEL" "$DATA/Library/Application Support/models/qwen3.5-0.8b.gguf"
LOG=$DATA/Documents/autotest.log
SAVED="$DATA/Library/Application Support/vm/saved.json"
finish() {
    rc=$?
    bash scripts/simlog.sh "$UDID" shots/system.log || true
    cp "$LOG" shots/ 2>/dev/null || true; cp "$DATA/Library/Caches/qemu.log" shots/ 2>/dev/null || true
    [ $rc = 0 ] || { xcrun simctl io "$UDID" screenshot shots/fail.png || true; tail -c 3000 "$LOG" || true; cat shots/qemu.log || true
        find ~/Library/Logs/DiagnosticReports -name 'Halny*' | head -1 | xargs head -c 6000 || true; }
}
trap finish EXIT
run() { SIMCTL_CHILD_HALNY_TAB=$1 SIMCTL_CHILD_HALNY_AUTOTEST=$2 xcrun simctl launch --terminate-running-process "$UDID" $ID; }
await() { for _ in $(seq "$2"); do grep -qaE "$1" "$LOG" 2>/dev/null && { echo "OK: $1"; return; }; sleep 1; done; echo "TIMEOUT: $1"; return 1; }
# Zapis trwa kilka sekund. Po 20 s zakładamy zawieszenie i zapisujemy stosy wątków.
diagnose() {
    sample Halny 2 -file shots/sample.txt >/dev/null || echo "proces Halny nie żyje"
    sed -n 1,260p shots/sample.txt || true
}
shot() { xcrun simctl io "$UDID" screenshot "shots/$1.png"; }

# Spotlight indeksuje model i dysk maszyny. Na maszynie CI jest zbędny.
sudo mdutil -a -i off >/dev/null 2>&1 || true
bash scripts/settle.sh 420
run terminal 'uname -a; X=pamiec42; ai "Napisz jedno krótkie zdanie o Tatrach."; echo AI=$? KONIEC$((40+2))'
sleep 6; shot boot
await '@@ [0-9]+ agent' 240
await 'aarch64 (Linux|GNU)' 60
await 'AI=0 KONIEC42' 300
sleep 2; shot terminal
bash scripts/settle.sh 180

# Wyjście z aplikacji zapisuje stan, a nowy proces go wznawia.
xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null
for _ in $(seq 20); do [ -f "$SAVED" ] && break; sleep 1; done
if [ -f "$SAVED" ]; then echo "OK: stan zapisany"; else
    echo "BŁĄD: stan nie został zapisany"
    diagnose
    exit 1
fi
sleep 1; shot background
xcrun simctl terminate "$UDID" $ID
run system 'echo stan:$X'
await 'stan:pamiec42' 120
sleep 12; shot system
# Jeden udany zapis mógł być przypadkiem, więc wychodzimy i wracamy kilka razy.
bash scripts/settle.sh 180
for i in 1 2 3 4 5; do
    xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null
    for _ in $(seq 20); do [ -f "$SAVED" ] && break; sleep 1; done
    [ -f "$SAVED" ] || { echo "BŁĄD: cykl $i, stan nie został zapisany"; diagnose; exit 1; }
    xcrun simctl launch "$UDID" $ID >/dev/null
    for _ in $(seq 20); do [ -f "$SAVED" ] || break; sleep 1; done
    [ ! -f "$SAVED" ] || { echo "BŁĄD: cykl $i, maszyna nie wróciła"; exit 1; }
    echo "OK: cykl $i"; sleep 2
done
for t in ai settings; do run $t ''; sleep 6; shot $t; done
