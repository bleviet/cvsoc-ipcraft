#!/bin/bash
# Buildroot runs this before it packs the root file system ($1): installs the update
# service with the public key, fills slot A with version 1.0.0, which the board starts at
# its first boot, and leaves slot B empty.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
export PYTHONPATH="${HERE}/../../common/software"
LIBRARY="${PYTHONPATH}/firmware_update"

# Python looks for modules beside the script, also if it is started through a link.
install -D -m 0755 "${HERE}/../daemon/ota_daemon.py" "$1/usr/lib/ota/ota_daemon.py"
install -D -m 0644 -t "$1/usr/lib/ota/firmware_update" "${LIBRARY}"/{__init__,signature,bundle,slots}.py
ln -sfn ../lib/ota/ota_daemon.py "$1/usr/bin/ota_daemon.py"
mkdir -p "$1/etc/firmware_update"
python3 "${LIBRARY}/pack.py" public "${UPDATE_KEY}" "$1/etc/firmware_update/key.json"

python3 "${HERE}/../client/pack_bundle.py" --key "${UPDATE_KEY}" --rbf "${FPGA_RBF}" \
    --app "$1/usr/bin/led_server" --version 1.0.0 \
    --description "First version, LEDs start with 0x0F" --output "$1/opt/firmware/first.tar"
mkdir -p "$1/opt/firmware/slot_a" "$1/opt/firmware/slot_b"
tar -C "$1/opt/firmware/slot_a" -xf "$1/opt/firmware/first.tar"
chmod 0755 "$1/opt/firmware/slot_a/led_server"
rm "$1/opt/firmware/first.tar"
ln -sfn slot_a "$1/opt/firmware/active"
