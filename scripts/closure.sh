#!/bin/bash
# closure.sh SYSROOT DEST — kopiuje qemu-aarch64-softmmu i tylko te frameworki, od których zależy.
set -euo pipefail
SRC=$1/Frameworks; DEST=$2; mkdir -p "$DEST"
queue=(qemu-aarch64-softmmu)
while [ ${#queue[@]} -gt 0 ]; do
    n=${queue[0]}; queue=("${queue[@]:1}")
    [ -d "$DEST/$n.framework" ] && continue
    cp -R "$SRC/$n.framework" "$DEST/"
    for d in $(otool -L "$SRC/$n.framework/$n" | sed -n 's#^[[:space:]]*@rpath/\(.*\)\.framework/.*#\1#p'); do
        [ "$d" = "$n" ] || queue+=("$d")
    done
done
if otool -L "$DEST"/*.framework/* 2>/dev/null | grep -E '^\s' | grep -vE '@rpath/|/usr/lib/|/System/'; then
    echo "nierozwiązane zależności" >&2; exit 1
fi
