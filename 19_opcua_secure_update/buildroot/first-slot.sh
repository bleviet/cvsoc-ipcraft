#!/bin/bash
# Buildroot runs this before it packs the root file system ($1): installs the update service
# with the public key, and fills slot A with version 1.0.0.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
export PYTHONPATH="${HERE}/../../common/software"
LIBRARY="${PYTHONPATH}/firmware_update"
OPCUA="$1/opt/opcua"

# The service loads the design of the active slot, not the script of the other phases.
rm -f "$1/etc/init.d/S30fpga_load"

install -D -m 0644 -t "${OPCUA}/service" "${HERE}"/../software/update/{opcua_update,probe,clock}.py
install -D -m 0644 -t "${OPCUA}/service/firmware_update" \
    "${LIBRARY}"/{__init__,signature,bundle,slots,local_server,board}.py
python3 "${LIBRARY}/pack.py" public "${UPDATE_KEY}" "${OPCUA}/service/key.json"

mkdir -p "${OPCUA}/slots/slot_a" "${OPCUA}/slots/slot_b"
if [ -f "${OPCUA}/opcua_server" ]; then
    python3 "${LIBRARY}/pack.py" package --key "${UPDATE_KEY}" --product cvsoc-opcua --version 1.0.0 \
        --description "First version" --file "${FPGA_RBF}" --file "${OPCUA}/opcua_server" --output "${OPCUA}/first.tar"
    tar -C "${OPCUA}/slots/slot_a" -xf "${OPCUA}/first.tar"
    chmod 0755 "${OPCUA}/slots/slot_a/opcua_server"
    rm "${OPCUA}/first.tar" "${OPCUA}/opcua_server"
fi
ln -sfn slot_a "${OPCUA}/slots/active"
