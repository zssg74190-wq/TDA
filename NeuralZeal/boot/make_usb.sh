#!/bin/sh
# ============================================================================
# make_usb.sh - build a bootable NZUSB image (legacy BIOS, USB flash).
# No Python, no C++: sh + nasm + dd only.
#
# Usage: ./make_usb.sh <payload.iso> <out.img>
#   payload.iso : ZealOS ISO (AUTO.ISO / ZealOS-PublicDomain-BIOS-*.iso /
#                 ZealOS-limine.iso) - embedded verbatim at LBA 2048.
#   out.img     : raw image to write to the USB stick (Rufus DD / dd).
#
# Layout: LBA0 = our MBR (stage1), LBA1..63 = stage2, LBA2048.. = ISO.
# stage2 loads the ISO into RAM, hooks INT 13h (RAM disk), chainloads the
# native ZealOS boot sector. Kernel side: src/Kernel/RamDisk.HC.
# ============================================================================
set -e

DIR="$(cd "$(dirname "$0")" && pwd -P)"
ISO="$1"
OUT="$2"

if [ -z "$ISO" ] || [ -z "$OUT" ]; then
    echo "usage: $0 <payload.iso> <out.img>" >&2
    exit 1
fi
[ -f "$ISO" ] || { echo "payload not found: $ISO" >&2; exit 1; }
command -v nasm >/dev/null || { echo "nasm required" >&2; exit 1; }

nasm -f bin "$DIR/stage1.asm" -o "$DIR/stage1.bin"
nasm -f bin "$DIR/stage2.asm" -o "$DIR/stage2.bin"

S1=$(wc -c < "$DIR/stage1.bin")
S2=$(wc -c < "$DIR/stage2.bin")
[ "$S1" -eq 512 ]   || { echo "stage1 must be 512 bytes (got $S1)" >&2; exit 1; }
[ "$S2" -eq 32256 ] || { echo "stage2 must be 63 sectors (got $S2)" >&2; exit 1; }

ISOSZ=$(wc -c < "$ISO")
SECT=$(( (ISOSZ + 511) / 512 ))
TOTAL=$(( 2048 + SECT + 64 ))

dd if=/dev/zero of="$OUT" bs=512 count="$TOTAL" status=none
dd if="$DIR/stage1.bin" of="$OUT" bs=512 conv=notrunc status=none
dd if="$DIR/stage2.bin" of="$OUT" bs=512 seek=1 conv=notrunc status=none
dd if="$ISO" of="$OUT" bs=512 seek=2048 conv=notrunc status=none

# little-endian 32-bit writer
le32() {
    v=$1
    printf "\\$(printf '%03o' $((v & 255)))\\$(printf '%03o' $(((v >> 8) & 255)))\\$(printf '%03o' $(((v >> 16) & 255)))\\$(printf '%03o' $(((v >> 24) & 255)))"
}

# patch config: payload_sectors at 0x188 (payload_lba=2048 is the default)
le32 "$SECT" | dd of="$OUT" bs=1 seek=$((0x188)) conv=notrunc status=none
# patch partition table: start LBA at 0x1C6, size at 0x1CA
le32 2048    | dd of="$OUT" bs=1 seek=$((0x1C6)) conv=notrunc status=none
le32 "$SECT" | dd of="$OUT" bs=1 seek=$((0x1CA)) conv=notrunc status=none

echo "NZUSB image: $OUT ($((TOTAL / 2048)) MB, payload $SECT sectors)"
echo "Write to USB:  dd if=$OUT of=/dev/sdX bs=4M  (Linux)"
echo "           or  Rufus -> DD mode -> $OUT      (Windows)"
