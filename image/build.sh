#!/bin/bash
# Buduje dysk Alpine aarch64: GPT, ESP z Limine (/boot) i btrfs z subwolumenami.
# Uruchamiać jako root na hoście aarch64.
set -euxo pipefail
cd "$(dirname "$0")"
VER=3.25.1
SHA=ec3045bc27d4fdb0a6f4405f7f8a71058477832225c03f853f062e949d442964
FW_SHA=c023444108b7a132fdebf70c4765cd2dd9af2a9ff7d001a743aaabe87c20a458
SIZE=16G
OUT=$PWD/out; mkdir -p "$OUT"
TMP=$(mktemp -d); ROOT=$TMP/root; mkdir "$ROOT"
LOOP=
cleanup() { umount -R "$ROOT" 2>/dev/null || true; [ -z "$LOOP" ] || losetup -d "$LOOP" 2>/dev/null || true; }
trap cleanup EXIT

curl -fsSLo "$TMP/rootfs.tgz" "https://dl-cdn.alpinelinux.org/alpine/v${VER%.*}/releases/aarch64/alpine-minirootfs-$VER-aarch64.tar.gz"
echo "$SHA  $TMP/rootfs.tgz" | sha256sum -c
curl -fsSLo "$TMP/fw.bz2" https://raw.githubusercontent.com/qemu/qemu/v10.0.0/pc-bios/edk2-aarch64-code.fd.bz2
echo "$FW_SHA  $TMP/fw.bz2" | sha256sum -c
bunzip2 -c "$TMP/fw.bz2" > "$OUT/efi.fd"

truncate -s $SIZE "$TMP/disk.img"
sgdisk -n1:1M:+512M -t1:ef00 -c1:EFI -n2:0:0 -t2:8305 -c2:halny "$TMP/disk.img"
LOOP=$(losetup -fP --show "$TMP/disk.img"); udevadm settle || true
mkfs.vfat -F32 -n HALNYEFI "${LOOP}p1"
modprobe btrfs || true
mkfs.btrfs -q -L halny "${LOOP}p2"
mount "${LOOP}p2" "$ROOT"
for s in @ @home @snapshots @var_log; do btrfs subvolume create "$ROOT/$s"; done
umount "$ROOT"
O=noatime,compress=zstd:3
mount -o "$O,subvol=@" "${LOOP}p2" "$ROOT"
mkdir -p "$ROOT"/{boot,home,.snapshots,var/log}
mount -o "$O,subvol=@home" "${LOOP}p2" "$ROOT/home"
mount -o "$O,subvol=@snapshots" "${LOOP}p2" "$ROOT/.snapshots"
mount -o "$O,subvol=@var_log" "${LOOP}p2" "$ROOT/var/log"
mount "${LOOP}p1" "$ROOT/boot"

tar -xzf "$TMP/rootfs.tgz" -C "$ROOT"
cp /etc/resolv.conf "$ROOT/etc/resolv.conf"
mkdir -p "$ROOT/etc/mkinitfs"
echo 'features="base btrfs virtio"' > "$ROOT/etc/mkinitfs/mkinitfs.conf"
mount -t proc proc "$ROOT/proc"; mount --bind /dev "$ROOT/dev"
guest() { chroot "$ROOT" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root "$@"; }
guest apk update
guest apk add alpine-base openrc btrfs-progs dosfstools coreutils bash curl jq nano git htop \
    openssh-client-default python3 ca-certificates limine linux-virt \
    mesa-vulkan-virtio vulkan-loader vulkan-tools
KREL=$(ls "$ROOT/lib/modules" | head -1)
guest mkinitfs -o /boot/initramfs-virt "$KREL"
cp -r overlay/. "$ROOT/"
chmod 755 "$ROOT"/usr/local/bin/* "$ROOT"/usr/local/sbin/* "$ROOT/etc/init.d/halny-agent"

# Limine
mkdir -p "$ROOT/boot/EFI/BOOT"
cp "$ROOT/usr/share/limine/BOOTAA64.EFI" "$ROOT/boot/EFI/BOOT/"

echo alpine > "$ROOT/etc/hostname"
printf '127.0.0.1 localhost alpine\n::1 localhost\n' > "$ROOT/etc/hosts"
cat > "$ROOT/etc/fstab" <<F
LABEL=halny    /           btrfs $O,discard=async,subvol=@          0 0
LABEL=halny    /home       btrfs $O,discard=async,subvol=@home      0 0
LABEL=halny    /.snapshots btrfs $O,discard=async,subvol=@snapshots 0 0
LABEL=halny    /var/log    btrfs $O,discard=async,subvol=@var_log   0 0
LABEL=HALNYEFI /boot       vfat  rw,noatime,umask=0077              0 2
F
echo btrfs >> "$ROOT/etc/modules"
sed -i 's#^\(root:.*:\)[^:]*$#\1/bin/bash#' "$ROOT/etc/passwd"
sed -i '/^#*tty/d' "$ROOT/etc/inittab"
# UEFI pisze też na hvc0 i zostawia ustawione kolory 37;40.
sed -i "1i ::sysinit:printf '\\\\033[0m'" "$ROOT/etc/inittab"
grep -qF "printf '\\033[0m'" "$ROOT/etc/inittab"
for n in 0 1 2 3; do
    echo "hvc$n::respawn:/sbin/getty -n -l /usr/local/bin/halny-login -L 0 hvc$n xterm-256color" >> "$ROOT/etc/inittab"
    echo "hvc$n" >> "$ROOT/etc/securetty"
done
for s in devfs dmesg mdev hwdrivers; do guest rc-update add $s sysinit; done
for s in hostname bootmisc sysctl modules localmount; do guest rc-update add $s boot; done
for s in networking halny-agent; do guest rc-update add $s default; done
for s in mount-ro killprocs savecache; do guest rc-update add $s shutdown; done
rm -rf "$ROOT"/var/cache/apk/* "$ROOT/etc/resolv.conf"
find "$ROOT/boot" -type f | xargs ls -l
{ echo "alpine $VER"; guest apk list --installed linux-virt limine; } > "$OUT/version.txt"
fstrim -v "$ROOT" || true
umount -R "$ROOT"; losetup -d "$LOOP"; LOOP=
qemu-img convert -f raw -O qcow2 -c "$TMP/disk.img" "$OUT/disk.qcow2"
rm -rf "$TMP"
chmod 644 "$OUT"/*; ls -lh "$OUT"
