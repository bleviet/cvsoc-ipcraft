# Zephyr RTOS on an ARM core of the HPS.
#
#   make               build the program (downloads Zephyr at the first run)
#   make flash         load it into the DDR3 over JTAG and start it
#   make debug         the same, and stop in GDB at main()
#   make menuconfig    look at the settings of Zephyr
#
# `make flash` needs an SD card with the image of 10_linux_led or a later phase
# in the board: U-Boot sets up the DDR3 and Linux loads the FPGA. Nothing is
# written to the card.
#
# Zephyr SDK: https://docs.zephyrproject.org/latest/develop/toolchains/zephyr_sdk.html

PHASE        := 12_zephyr_led
PROJECT_NAME := $(PHASE)

QUARTUS_SUPPORTED ?= 23.1 25.1
include ../common/make/quartus.mk

ZEPHYR_BOARD ?= cyclonev_socdk
ZEPHYR_SDK_INSTALL_DIR ?= $(HOME)/zephyr-sdk-1.0.1
export ZEPHYR_SDK_INSTALL_DIR

.DEFAULT_GOAL := all
.PHONY: all build menuconfig flash debug clean

all: build

# ── Zephyr ───────────────────────────────────────────────────────────────────
# west, the tool that downloads and builds Zephyr, uses this folder as its
# workspace: it creates zephyr/, modules/ and .west/. Its Python packages go to
# .venv/.
VENV := $(CURDIR)/.venv
WEST  = PATH="$(VENV)/bin:$$PATH" $(VENV)/bin/west

$(VENV)/bin/west:
	python3 -m venv $(VENV) || { echo "Run: sudo apt install python3-venv" >&2; exit 1; }
	$(VENV)/bin/pip install --quiet west

# Only the commits that west.yml names, without their history
.west/ready: app/west.yml | $(VENV)/bin/west
	test -f .west/config || $(WEST) init -l app
	$(WEST) update --narrow -o=--depth=1
	$(VENV)/bin/pip install --quiet -r zephyr/scripts/requirements-base.txt
	touch $@

build: .west/ready
	$(WEST) build -b $(ZEPHYR_BOARD) --build-dir build app

menuconfig: build
	$(WEST) build --build-dir build -t menuconfig

# ── Board ────────────────────────────────────────────────────────────────────
# Not with `west flash`: Zephyr's script for this board uses the wrong debug
# port, which blocks the HPS until its power is off.
ZEPHYR_BIN  = $(CURDIR)/build/zephyr/zephyr.bin
ZEPHYR_ELF  = $(CURDIR)/build/zephyr/zephyr.elf
ZEPHYR_GDB  = $(firstword $(wildcard $(ZEPHYR_SDK_INSTALL_DIR)/gnu/arm-zephyr-eabi/bin/arm-zephyr-eabi-gdb \
                $(ZEPHYR_SDK_INSTALL_DIR)/arm-zephyr-eabi/bin/arm-zephyr-eabi-gdb))
ZEPHYR_LOAD = -f scripts/load_zephyr.tcl -c "init" -c "zephyr_load $(ZEPHYR_BIN)"

flash: usb-ready build
	$(HPS_OPENOCD) $(ZEPHYR_LOAD) -c "resume" -c "shutdown"
	@echo "Zephyr is running. Its messages are on the serial port, 115200 baud."

# OpenOCD runs in the background and ends together with GDB.
debug: usb-ready build
	@test -n "$(ZEPHYR_GDB)" || { echo "No GDB in $(ZEPHYR_SDK_INSTALL_DIR): install the Zephyr SDK." >&2; exit 1; }
	@log=build/openocd.log; \
	setsid $(HPS_OPENOCD) $(ZEPHYR_LOAD) -c "echo zephyr-ready" > $$log 2>&1 & server=$$!; \
	trap "kill $$server 2>/dev/null" EXIT; trap "exit 143" TERM; \
	echo "Loading Zephyr ..."; \
	until grep -q zephyr-ready $$log 2>/dev/null; do \
	  kill -0 $$server 2>/dev/null || { grep -v DEPRECATED $$log >&2; exit 1; }; sleep 0.5; done; \
	$(ZEPHYR_GDB) -q -ex "set confirm off" -ex "set remotetimeout 30" \
	  -ex "target extended-remote :3333" -ex "hbreak main" -ex "continue" $(ZEPHYR_ELF)

clean:
	rm -rf build
