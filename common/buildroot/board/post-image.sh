#!/bin/bash
# Buildroot runs this before it makes the SD card image: adds the files of the
# boot partition that Buildroot does not make itself.
set -e
BOARD_DIR="$(dirname "$0")"
install -m 0644 "${FPGA_RBF:?build with the Makefile of the phase}" "${BINARIES_DIR}/de10_nano.rbf"
# mkimage comes with U-Boot. Buildroot does not install it.
"${BUILD_DIR}"/uboot-2*/tools/mkimage -A arm -O linux -T script -C none -n "DE10-Nano boot script" \
    -d "${BOARD_DIR}/boot.cmd" "${BINARIES_DIR}/boot.scr"
