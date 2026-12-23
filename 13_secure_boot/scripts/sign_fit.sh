#!/bin/bash
# Build a signed FIT image and check its signature the way U-Boot does.
#
#   sign_fit.sh <build directory of U-Boot> <image.its> <directory with the keys> <output.itb>
set -euo pipefail

UBOOT="$1"
ITS="$2"
KEYS="$3"
ITB="$4"

export PATH="$UBOOT/tools:$UBOOT/scripts/dtc:$PATH"

# mkimage adds the public key to a device tree. In a product that is the one of
# U-Boot, which then refuses everything that this key does not verify.
PUBLIC="${ITB%.itb}_public_key.dtb"
echo '/dts-v1/; / { };' | dtc -q -O dtb -o "$PUBLIC"
mkimage -f "$ITS" -k "$KEYS" -K "$PUBLIC" -r "$ITB"

echo
echo "Checking the signature with the public key:"
fit_check_sign -f "$ITB" -k "$PUBLIC"
