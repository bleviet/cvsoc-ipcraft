# quartus.mk - run Quartus, Nios and ARM tools, installed locally or in Docker.
#
# The flow fragments (hdl.mk, nios2.mk, niosv.mk, hps.mk) include this file.
# They set PROJECT_NAME, REVISION_NAME, QUARTUS_SUPPORTED and QUARTUS_DEFAULT.
#
# Provides:
#   QUARTUS_VERSION      the version in use (detected, or given by you)
#   QUARTUS_HOME         root of the local installation, empty with Docker
#   QROOT                this repository as the tools see it: /work in Docker.
#                        Use it inside QTOOL and SWTOOL, REPO_ROOT elsewhere.
#   $(call QTOOL,cmd)    run a Quartus tool in <phase>/$(FPGA_BUILD)/
#   $(call SWTOOL,cmd)   run a software tool in the tools container, in <phase>/
#   $(call JTAG_RUN,cmd[,docker options])  run a command that uses the USB-Blaster
#   QTOOL_GDB, SWTOOL_GDB  the same for a GDB client: with terminal and localhost
#   QUARTUS_PROGRAM      program the .sof (recipe)
#   QUARTUS_PROGRAM_HPS  the same for a design with the HPS: stops the HPS first
#   HPS_OPENOCD          OpenOCD connected to the ARM processor
# Targets: quartus-info, jtag-chain, board-link, usb-ready, usb-linux, usb-wsl, usb-windows

REPO_ROOT ?= $(realpath $(dir $(lastword $(MAKEFILE_LIST)))/../..)

# The language of the cores, see fpga.mk. Each has its own folder for the design,
# so both can exist at the same time. Programs do not depend on it: build/app.
HDL        ?= vhdl
FPGA_BUILD := build$(if $(filter systemverilog,$(HDL)),-sv)

QUARTUS_SUPPORTED ?= 23.1
QUARTUS_DEFAULT   ?= 23.1

ALTERA_LITE_ROOT ?= $(HOME)/tools/altera_lite
TOOLS_IMAGE ?= cvsoc/tools:1.0

# Extra `docker run` options for the Quartus and tools containers.
DOCKER_RUN_ARGS ?=

# Give containers a terminal only if make has one.
DOCKER_TTY := $(shell test -t 0 && echo -it)

# Hides the WSL kernel name from Altera's scripts inside a container.
UNAME_SHIM = $(REPO_ROOT)/common/docker/uname_shim.sh

USBIPD       ?= usbipd.exe
# Where Windows has the USB-Blaster (vendor 09fb): the first column of `usbipd list`
USBIPD_BUSID ?= $(shell $(USBIPD) list 2>/dev/null | sed -n 's/^ *\([0-9.-]*\) *09fb:.*/\1/p' | head -n 1)
DEVICE_INDEX ?= 2

# Auto-select how the host exposes the USB-Blaster. Override USB_HOST only
# when auto-detection is unsuitable (supported values: linux, wsl).
HOST_OS := $(shell uname -s)
IS_WSL  := $(shell test -r /proc/sys/kernel/osrelease && \
                  grep -qi microsoft /proc/sys/kernel/osrelease && echo 1 || echo 0)
ifeq ($(IS_WSL),1)
  USB_HOST_DEFAULT := wsl
else ifeq ($(HOST_OS),Linux)
  USB_HOST_DEFAULT := linux
else
  USB_HOST_DEFAULT := unsupported
endif
USB_HOST ?= $(USB_HOST_DEFAULT)

# ── Version resolution ────────────────────────────────────────────────────────
ifneq ($(strip $(QUARTUS_VERSION)),)
  # Explicit override: must be supported.
  ifeq ($(filter $(QUARTUS_VERSION),$(QUARTUS_SUPPORTED)),)
    $(error $(PROJECT_NAME) does not support Quartus $(QUARTUS_VERSION) (supported: $(QUARTUS_SUPPORTED)))
  endif
else
  # Auto-detect: local install first, then Docker default.
  DETECTED := $(shell $(REPO_ROOT)/common/scripts/detect-quartus.sh $(QUARTUS_SUPPORTED))
  ifneq ($(strip $(DETECTED)),)
    QUARTUS_VERSION := $(DETECTED)
  else
    QUARTUS_VERSION := $(QUARTUS_DEFAULT)
  endif
endif

# ── Runner selection ──────────────────────────────────────────────────────────
QUARTUS_HOME := $(ALTERA_LITE_ROOT)/$(QUARTUS_VERSION)std
ifeq ($(shell test -x "$(QUARTUS_HOME)/quartus/bin/quartus_sh" && echo yes),yes)
  QUARTUS_BIN   := $(QUARTUS_HOME)/quartus/bin
  QUARTUS_RUNNER := local
else
  QUARTUS_HOME  :=
  QUARTUS_BIN   :=
  QUARTUS_RUNNER := docker
endif

# ── QROOT: repo root as seen by the executing context ─────────────────────────
ifeq ($(QUARTUS_RUNNER),local)
  QROOT := $(REPO_ROOT)
else
  QROOT := /work
endif

# ── QTOOL: run a Quartus toolchain command in $(FPGA_BUILD)/ ───────────────
ifeq ($(QUARTUS_RUNNER),local)
  QUARTUS_PATH = $(QUARTUS_BIN):$(QUARTUS_HOME)/quartus/sopc_builder/bin:$(QUARTUS_HOME)/nios2eds/bin:$(QUARTUS_HOME)/nios2eds/sdk2/bin:$(QUARTUS_HOME)/nios2eds/bin/gnu/H-x86_64-pc-linux-gnu/bin:$(QUARTUS_HOME)/niosv/bin
  # Local: prepend the install's bin dirs to PATH and run directly.
  # PATH is exported so chained commands inside a single QTOOL call
  # (e.g. "all" recipes that run several quartus_sh steps) all see it.
  QTOOL = mkdir -p $(REPO_ROOT)/$(PROJECT_NAME)/$(FPGA_BUILD) && \
          cd $(QROOT)/$(PROJECT_NAME)/$(FPGA_BUILD) && \
          export PATH="$(QUARTUS_PATH):$$PATH" QUARTUS_ROOTDIR="$(QUARTUS_HOME)/quartus" \
                 SOPC_KIT_NIOS2="$(QUARTUS_HOME)/nios2eds" && \
          $(1)
  QTOOL_GDB = $(QTOOL)
else
  # Docker: run inside the versioned Quartus container, workspace at /work.
  DOCKER_IMAGE ?= cvsoc/quartus:$(QUARTUS_VERSION)
  ifneq ($(strip $(QUARTUS_VERSION)),$(strip $(QUARTUS_DEFAULT)))
    $(warning Quartus $(QUARTUS_VERSION) not found locally; falling back to Docker image $(DOCKER_IMAGE))
  endif
  # HOME: the PLL generator needs a folder where it may write.
  QTOOL = docker run --rm $(DOCKER_RUN_ARGS) -e HOME=/tmp --user $$(id -u):$$(id -g) \
          -v $(REPO_ROOT):/work \
          $(DOCKER_IMAGE) \
          bash -c 'mkdir -p /work/$(PROJECT_NAME)/$(FPGA_BUILD) && cd /work/$(PROJECT_NAME)/$(FPGA_BUILD) && $(1)'
  QTOOL_GDB = docker run --rm $(DOCKER_TTY) $(DOCKER_RUN_ARGS) --user $$(id -u):$$(id -g) \
          --network host -e TERM -e HOME=/tmp -v $(REPO_ROOT):/work \
          $(DOCKER_IMAGE) \
          bash -c 'mkdir -p /work/$(PROJECT_NAME)/$(FPGA_BUILD) && cd /work/$(PROJECT_NAME)/$(FPGA_BUILD) && $(1)'
endif

# ── SWTOOL: run a software tool in the tools container ────────────────────────
SWTOOL = docker run --rm $(DOCKER_RUN_ARGS) --user $$(id -u):$$(id -g) \
         -v $(REPO_ROOT):/work \
         $(TOOLS_IMAGE) \
         bash -c 'cd /work/$(PROJECT_NAME) && $(1)'
SWTOOL_GDB = docker run --rm $(DOCKER_TTY) $(DOCKER_RUN_ARGS) --user $$(id -u):$$(id -g) \
         --network host -e TERM -e HOME=/tmp -v $(REPO_ROOT):/work \
         $(TOOLS_IMAGE) \
         bash -c 'cd /work/$(PROJECT_NAME) && $(1)'

# ── USB-Blaster host preparation (native Linux / WSL2) ─────────────────────
# Host-neutral prerequisite used by all programming, download, and debug
# targets. Native Linux needs no attach operation; WSL2 uses usbipd-win.
.PHONY: usb-ready usb-linux usb-wsl usb-windows quartus-info jtag-chain board-link

quartus-info:
	@echo "runner=$(QUARTUS_RUNNER) version=$(QUARTUS_VERSION) image=$(DOCKER_IMAGE) home=$(QUARTUS_HOME)"

# True when the kernel sees an Altera/Intel USB device (vendor 09fb).
BLASTER_VISIBLE = grep -qsx 09fb /sys/bus/usb/devices/*/idVendor

ifeq ($(USB_HOST),wsl)
usb-ready: usb-wsl
else ifeq ($(USB_HOST),linux)
usb-ready: usb-linux
else
usb-ready:
	@echo "Unsupported programming host '$(HOST_OS)'. Set USB_HOST=linux or USB_HOST=wsl." >&2
	@false
endif

usb-linux:
	@if [ "$(HOST_OS)" != "Linux" ] || [ "$(IS_WSL)" = "1" ]; then \
	  echo "usb-linux requires a native Linux host." >&2; exit 1; \
	fi
	@test -d /dev/bus/usb || { \
	  echo "/dev/bus/usb is unavailable; cannot access the USB-Blaster." >&2; exit 1; \
	}
	@echo "Using USB-Blaster directly from native Linux."

usb-wsl:
	@if [ "$(IS_WSL)" != "1" ]; then \
	  echo "usb-wsl requires WSL2; use 'make usb-ready' for automatic host selection." >&2; exit 1; \
	fi
	@command -v $(USBIPD) >/dev/null 2>&1 || { \
	  echo "$(USBIPD) was not found; install usbipd-win or set USBIPD." >&2; exit 1; \
	}
	@if $(BLASTER_VISIBLE); then \
	  echo "USB-Blaster is already attached to WSL2."; exit 0; \
	fi; \
	busid="$(USBIPD_BUSID)"; \
	test -n "$$busid" || { echo "Windows does not see a USB-Blaster: check the cable and the power of the board." >&2; exit 1; }; \
	echo "Connecting USB-Blaster (busid $$busid) to WSL2..."; \
	$(USBIPD) attach --wsl --busid "$$busid"; \
	for i in 1 2 3 4 5; do $(BLASTER_VISIBLE) && exit 0; sleep 1; done; \
	echo "The USB-Blaster was not attached. If it is not shared yet, run once in PowerShell as administrator:" >&2; \
	echo "  usbipd bind --busid $$busid" >&2; \
	exit 1

usb-windows:
	@if [ "$(IS_WSL)" != "1" ]; then \
	  echo "usb-windows is only available under WSL2." >&2; exit 1; \
	fi
	@command -v $(USBIPD) >/dev/null 2>&1 || { \
	  echo "$(USBIPD) was not found; install usbipd-win or set USBIPD." >&2; exit 1; \
	}
	@echo "Detaching USB-Blaster (busid $(USBIPD_BUSID)) from WSL2 → Windows..."
	$(USBIPD) detach --busid $(USBIPD_BUSID) 2>/dev/null || true
	@sleep 1

# ── JTAG_RUN: run a command that uses the USB-Blaster ─────────────────────────
# Starts Altera's JTAG daemon, runs the command from the folder of the phase, and ends with
# the exit status of the command. The daemon is stopped at the end, also after
# Ctrl+C: it would keep the USB-Blaster to itself. With WSL2 the next command
# sometimes waits 30 seconds for the cable: a USB transfer was still open.
JTAG_SESSION = trap "kill \$$(pgrep jtagd) 2>/dev/null" EXIT; trap "exit 143" INT TERM; \
               jtagd; sleep 2; $(1); exit $$?
ifeq ($(QUARTUS_RUNNER),local)
JTAG_RUN = cd $(REPO_ROOT)/$(PROJECT_NAME) && \
           export PATH="$(QUARTUS_PATH):$$PATH"; $(JTAG_SESSION)
else
JTAG_RUN = docker run --rm $(DOCKER_TTY) $(DOCKER_RUN_ARGS) --user $$(id -u):$$(id -g) --privileged \
           -v /dev/bus/usb:/dev/bus/usb \
           -v $(REPO_ROOT):/work \
           -v $(UNAME_SHIM):/usr/local/bin/uname:ro \
           $(2) $(DOCKER_IMAGE) \
           bash -c 'cd /work/$(PROJECT_NAME); $(JTAG_SESSION)'
endif

# The first use after power-up loads the USB-Blaster's firmware, and so does the
# first use of another Quartus version. Its USB device restarts then and WSL2
# loses it. In that case attach it again and run the command once more.
JTAG_RETRY = @( $(call JTAG_RUN,$(1),$(2)) ) || { status=$$?; sleep 2; \
  $(BLASTER_VISIBLE) && [ "$(IS_WSL)" = 1 ] && exit $$status; \
  echo "Trying again: the USB-Blaster restarts the first time it is used."; \
  sleep 1; $(MAKE) --no-print-directory usb-ready && ( $(call JTAG_RUN,$(1),$(2)) ); }

# ── QUARTUS_PROGRAM: JTAG-program the .sof ────────────────────────────────────
PROGRAM_SOF = quartus_pgm -m jtag -o "p;$(SOF)@$(DEVICE_INDEX)"
QUARTUS_PROGRAM = $(call JTAG_RETRY,$(PROGRAM_SOF))

# ── HPS_OPENOCD: OpenOCD connected to the ARM processor ───────────────────────
# The host's OpenOCD with its own USB-Blaster II driver, without jtagd: Altera's
# OpenOCD loses the JTAG chain when the HPS restarts. Add -c "init" and so on.
# Quartus 25.1 has an openocd too, without that driver: not that one, if it is in PATH.
OPENOCD    ?= $(firstword $(filter-out %/quartus/bin/openocd,$(shell which -a openocd)) openocd)
BLASTER_FW ?= $(firstword $(wildcard $(QUARTUS_HOME)/quartus/linux64/blaster_6810.hex) \
              $(REPO_ROOT)/12_zephyr_led/zephyr/boards/intel/socfpga_std/cyclonev_socdk/support/blaster_6810.hex)
HPS_OPENOCD = $(OPENOCD) -c "set BLASTER_FW $(BLASTER_FW)" \
              -f $(REPO_ROOT)/common/openocd/de10_nano_hps_ublast2.cfg \
              -f $(REPO_ROOT)/common/openocd/hps_restart.tcl

# If software uses the HPS-to-FPGA bridge while the FPGA is configured, its
# transfer never ends and the bus of the HPS hangs until the board is
# power-cycled. So restart the HPS and leave it halted; download-elf starts it
# again. The FPGA is programmed even if the HPS cannot be stopped.
define QUARTUS_PROGRAM_HPS
@echo "Stopping the HPS..."
@out=$$($(HPS_OPENOCD) -c "gdb_port disabled" -c "init" -c "hps_restart now" -c "shutdown" 2>&1) || \
  echo "$$out" | grep -E "HPS|not found" || echo "The HPS could not be stopped."
$(QUARTUS_PROGRAM)
endef

jtag-chain: usb-ready
	$(call JTAG_RETRY,jtagconfig)

# Shows what the LEDs, buttons and switches of the board do. For the live view of
# the workbench, see workbench/board_link.tcl; Ctrl+D ends it.
board-link: usb-ready
	$(call JTAG_RETRY,quartus_stp -t $(QROOT)/workbench/board_link.tcl,-i)
