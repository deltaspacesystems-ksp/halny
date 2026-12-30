#!/bin/bash
# Buduje obraz Alpine aarch64 (uruchamiać jako root na hoście aarch64).
set -euxo pipefail
cd "$(dirname "$0")"
VER=3.25.1
SHA=ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964
SIZE=16G
OUT=$PWD/out; ROOT=$(mktemp -d); mkdir -p "$OUT"
curl -fsSLo /tmp/rootfs.tgz "https://dl-cdn.alpinelinux.org/alpine/v${VER%.*}/releases/aarch64/alpine-minirootfs-$VER-aarch64.tar.gz"
echo "$SHA  /tmp/rootfs.tgz" | sha256sum -c
tar -xzf /tmp/rootfs.tgz -C "$ROOT"
cp /etc/resolv.conf "$ROOT/etc/resolv.conf"
mkdir -p "$ROOT/etc/mkinitfs"
echo 'features="base ext4 virtio"' > "$ROOT/etc/mkinitfs/mkinitfs.conf"
mount -t proc proc "$ROOT/proc"; mount --bind /dev "$ROOT/dev"
trap 'umount "$ROOT/proc" "$ROOT/dev" 2>/dev/null || true' EXIT
in() { chroot "$ROOT" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"; }
in apk update
in apk add alpine-base openrc e2fsprogs coreutils bash curl jq nano git htop openssh-client-default python3 ca-certificates linux-virt
# Jądro leży obok dysku i podaje je QEMU, więc "apk upgrade" nie może podmienić modułów.
KPKG=$(in apk list --installed linux-virt | sed -n 's/^linux-virt-\([^ ]*\) .*/\1/p')
in apk add "linux-virt=$KPKG"
KREL=$(ls "$ROOT/lib/modules" | head -1)
in mkinitfs -o /boot/initramfs-virt "$KREL"
cp -a overlay/. "$ROOT/"
chown -R 0:0 "$ROOT/etc" "$ROOT/usr/local"
chmod 755 "$ROOT"/usr/local/bin/* "$ROOT"/usr/local/sbin/* "$ROOT/etc/init.d/halny-agent"
echo alpine > "$ROOT/etc/hostname"
printf '127.0.0.1 localhost alpine\n::1 localhost\n' > "$ROOT/etc/hosts"
echo '/dev/vda / ext4 rw,relatime,discard 0 1' > "$ROOT/etc/fstab"
sed -i 's#^root:\([^:]*\):0:0:\(.*\):[^:]*$#root:\1:0:0:\2:/bin/bash#' "$ROOT/etc/passwd"
sed -i '/^tty[0-9]/d;/^ttyS0/d;/^#ttyS0/d;/^ttyAMA0/d' "$ROOT/etc/inittab"
for n in 0 1 2 3; do
    echo "hvc$n::respawn:/sbin/getty -n -l /usr/local/bin/halny-login -L 0 hvc$n xterm-256color" >> "$ROOT/etc/inittab"
    echo "hvc$n" >> "$ROOT/etc/securetty"
done
for s in devfs dmesg mdev hwdrivers; do in rc-update add $s sysinit; done
for s in hostname bootmisc sysctl modules; do in rc-update add $s boot; done
for s in networking halny-agent; do in rc-update add $s default; done
for s in mount-ro killprocs savecache; do in rc-update add $s shutdown; done
rm -rf "$ROOT"/var/cache/apk/* "$ROOT/etc/resolv.conf"
install -m644 "$ROOT/boot/vmlinuz-virt" "$OUT/vmlinuz"
install -m644 "$ROOT/boot/initramfs-virt" "$OUT/initramfs"
umount "$ROOT/proc" "$ROOT/dev"
# QEMU nie rozpakowuje wszystkich wariantów EFI zboot, więc podajemy czysty Image.
python3 unzboot.py "$OUT/vmlinuz"
truncate -s $SIZE /tmp/root.img
mkfs.ext4 -q -F -L halny -i 32768 -m 1 -E lazy_itable_init=0,lazy_journal_init=0 -d "$ROOT" /tmp/root.img
qemu-img convert -f raw -O qcow2 -c /tmp/root.img "$OUT/disk.qcow2"
echo "alpine-$VER linux-$KPKG" > "$OUT/version.txt"
in true 2>/dev/null || true
chmod 644 "$OUT"/*; ls -lh "$OUT"
