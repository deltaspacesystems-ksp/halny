"""Rozpakowuje jądro w formacie EFI zboot do zwykłego arm64 Image (w miejscu)."""
import gzip, struct, subprocess, sys

path = sys.argv[1]
data = open(path, "rb").read()
if data[4:8] == b"zimg":
    off, size = struct.unpack_from("<II", data, 8)
    kind = data[24:56].split(b"\0")[0].decode()
    payload = data[off:off + size]
    if kind == "gzip":
        data = gzip.decompress(payload)
    elif kind.startswith("zstd"):
        data = subprocess.run(["zstd", "-dc"], input=payload, stdout=subprocess.PIPE, check=True).stdout
    else:
        sys.exit(f"nieobsługiwana kompresja zboot: {kind}")
elif data[:2] == b"\x1f\x8b":
    data = gzip.decompress(data)
if data[56:60] != b"ARMd":
    sys.exit("to nie jest arm64 Image")
open(path, "wb").write(data)
print("Image:", len(data), "B")
