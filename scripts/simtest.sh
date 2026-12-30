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
    cp "$LOG" shots/ 2>/dev/null || true; cp "$DATA/Library/Caches/qemu.log" shots/ 2>/dev/null || true
    [ $rc = 0 ] || { xcrun simctl io "$UDID" screenshot shots/fail.png || true; tail -c 3000 "$LOG" || true; cat shots/qemu.log || true
        find ~/Library/Logs/DiagnosticReports -name 'Halny*' | head -1 | xargs head -c 6000 || true; }
}
trap finish EXIT
run() { SIMCTL_CHILD_HALNY_TAB=$1 SIMCTL_CHILD_HALNY_AUTOTEST=$2 xcrun simctl launch --terminate-running-process "$UDID" $ID; }
await() { for _ in $(seq "$2"); do grep -qaE "$1" "$LOG" 2>/dev/null && { echo "OK: $1"; return; }; sleep 1; done; echo "TIMEOUT: $1"; return 1; }
# Powód zniknięcia procesu, a potem ten sam zapis bez modelu AI, pod debuggerem.
diagnose() {
    pgrep -x Halny || echo "proces Halny nie żyje"
    echo "== log systemu"
    xcrun simctl spawn "$UDID" log show --last 3m --style compact --predicate \
        '(process == "SpringBoard" OR process == "runningboardd" OR process == "launchd_sim") AND eventMessage CONTAINS "halny" AND (eventMessage CONTAINS[c] "exit" OR eventMessage CONTAINS[c] "terminat" OR eventMessage CONTAINS[c] "signal" OR eventMessage CONTAINS[c] "crash")' \
        2>/dev/null | cut -c1-500 | tail -25 || true
    echo "== raporty"
    find ~/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports -mmin -10 2>/dev/null | while read -r f; do
        echo "$f"; case $f in *Halny*) cp "$f" shots/;; esac; done || true
    echo "== powtórka pod lldb"
    run terminal 'echo DRUGI$((40+2))'
    await 'DRUGI42' 240 || return 0
    lldb --batch -p "$(pgrep -x Halny | head -1)" \
        -o 'process handle -s false -n false -p true SIGUSR1 SIGUSR2 SIGPIPE' -o 'breakpoint set -n exit -n abort' \
        -o continue -o 'thread info' -o bt -o 'thread backtrace all' -o kill > shots/lldb.txt 2>&1 &
    sleep 20
    xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null
    sleep 45
    pkill -INT lldb || true; sleep 5; pkill lldb || true
    head -c 9000 shots/lldb.txt
}
shot() { xcrun simctl io "$UDID" screenshot "shots/$1.png"; }

run terminal 'uname -a; X=pamiec42; ai "Napisz jedno krótkie zdanie o Tatrach."; echo AI=$? KONIEC$((40+2))'
sleep 6; shot boot
await '@@ agent' 240
await 'aarch64 (Linux|GNU)' 60
await 'AI=0 KONIEC42' 300
sleep 2; shot terminal

# Wyjście z aplikacji zapisuje stan, a nowy proces go wznawia.
xcrun simctl launch "$UDID" com.apple.Preferences >/dev/null
for _ in $(seq 60); do [ -f "$SAVED" ] && break; sleep 1; done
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
for t in ai settings; do run $t ''; sleep 6; shot $t; done
