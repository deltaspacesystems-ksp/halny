#!/bin/bash
# settle.sh [SEKUNDY] — czeka, aż maszyna CI się uspokoi.
# Apka w tle ma najniższy priorytet, więc przy przeciążonej maszynie zapis stanu nie dostaje procesora.
load() { sysctl -n vm.loadavg | awk '{print int($2)}'; }
echo "obciążenie: $(load), najwięcej CPU:"; ps -Ao %cpu,comm -r | sed -n 2,9p
for _ in $(seq $((${1:-300} / 5))); do [ "$(load)" -lt 15 ] && break; sleep 5; done
echo "obciążenie po czekaniu: $(load)"
