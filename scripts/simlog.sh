#!/bin/bash
# simlog.sh UDID PLIK — co iOS robił z procesem aplikacji: zamrażanie, zadania w tle, zakończenie.
xcrun simctl spawn "$1" log show --last 2m --info --debug --style compact --predicate \
    '(process == "runningboardd" OR process == "SpringBoard" OR (process == "Halny" AND subsystem BEGINSWITH "com.apple.runningboard")) AND eventMessage CONTAINS "halny"' > "$2" 2>&1
{ uptime; ps -Ao %cpu,pri,stat,comm -r | head -15; memory_pressure | tail -1; sysctl vm.swapusage; } >> "$2"
