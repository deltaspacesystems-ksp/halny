#!/bin/bash
# fetch_deps.sh iphoneos|iphonesimulator — pobiera QEMU i llama.cpp do Vendor/.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=${GITHUB_REPOSITORY:-deltaspacesystems-ksp/halny}
mkdir -p Vendor
gh release download deps-1 -R "$REPO" -p "qemu-gpu-$1.tar.gz" -O Vendor/qemu.tgz --clobber
rm -rf Vendor/qemu; mkdir Vendor/qemu; tar -xzf Vendor/qemu.tgz -C Vendor/qemu
if [ "$1" = iphonesimulator ]; then
    gh release download deps-1 -R "$REPO" -p llama-iphonesimulator.zip -O Vendor/llama.zip --clobber
else
    curl -fsSLo Vendor/llama.zip https://github.com/ggml-org/llama.cpp/releases/download/b13810/llama-b13810-xcframework.zip
    echo "5992300c92f78d69cf1c05494ae493a94dbf2fe27c8d2be98c5ba4be109385be  Vendor/llama.zip" | shasum -a 256 -c
fi
rm -rf Vendor/llama; unzip -q Vendor/llama.zip -d Vendor/llama
fw=$(find Vendor/llama -name '*.xcframework' -type d | head -1)
rm -rf Vendor/llama.xcframework; mv "$fw" Vendor/llama.xcframework
ls Vendor Vendor/qemu Vendor/llama.xcframework
