#!/bin/bash
# Buildroot runs this before it packs the root file system ($1): fills slot A with
# version 1.0.0, which the board starts at its first boot, and leaves slot B empty.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
install -m 0755 "${HERE}/../daemon/ota_daemon.py" "$1/usr/bin/ota_daemon.py"
python3 "${HERE}/../client/pack_bundle.py" --rbf "${FPGA_RBF}" --app "$1/usr/bin/led_server" \
    --version 1.0.0 --description "First version, LEDs start with 0x0F" \
    --output "$1/opt/firmware/first.tar"
mkdir -p "$1/opt/firmware/slot_a" "$1/opt/firmware/slot_b"
tar -C "$1/opt/firmware/slot_a" -xf "$1/opt/firmware/first.tar"
rm "$1/opt/firmware/first.tar"
ln -sfn slot_a "$1/opt/firmware/active"
