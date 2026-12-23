#!/bin/bash
# Buildroot runs this before it packs the root file system ($1).
# linux.mk sets FPGA_RBF, the FPGA design as a compressed .rbf file.
set -e
install -D -m 0644 "${FPGA_RBF:?build with the Makefile of the phase}" \
    "$1/lib/firmware/de10_nano.rbf"
