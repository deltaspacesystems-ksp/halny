#!/bin/bash
# closure.sh SYSROOT DEST — kopiuje qemu-aarch64-softmmu i sterowniki GPU oraz tylko te frameworki, od których zależą.
set -euo pipefail
SRC=$1/Frameworks; DEST=$2; mkdir -p "$DEST"
# ANGLE i sterowniki Vulkan są wczytywane przez dlopen, więc otool ich nie pokaże.
queue=(qemu-aarch64-softmmu EGL GLESv2 MoltenVK vulkan_kosmickrisp)
while [ ${#queue[@]} -gt 0 ]; do
    n=${queue[0]}; queue=("${queue[@]:1}")
    [ -d "$DEST/$n.framework" ] && continue
    cp -R "$SRC/$n.framework" "$DEST/"
    for d in $(otool -L "$SRC/$n.framework/$n" | sed -n 's#^[[:space:]]*@rpath/\(.*\)\.framework/.*#\1#p'); do
        [ "$d" = "$n" ] || queue+=("$d")
    done
done
# Zapis stanu z GPU szuka tego symbolu w tablicy symboli (HalnyCore.c).
nm "$DEST/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu" | grep -c ' _migration_blockers$' >/dev/null || {
    echo "brak symbolu _migration_blockers" >&2; exit 1; }
if otool -L "$DEST"/*.framework/* 2>/dev/null | grep -E '^\s' | grep -vE '@rpath/|/usr/lib/|/System/'; then
    echo "nierozwiązane zależności" >&2; exit 1
fi
