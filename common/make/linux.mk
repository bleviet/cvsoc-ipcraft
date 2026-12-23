# linux.mk - phases with Linux on the ARM cores, built with Buildroot.
#
#   make                       build the SD card image
#   make flash SDCARD=/dev/sdX write it to an SD card
#   make rbf                   the FPGA design alone, as Linux loads it
#   make app-cross             build the programs of the phase for the board
#   make deploy BOARD=<ip>     build PROGRAM and restart it on a running board
#   make debug-server          run PROGRAM on the board for GDB, see linux_debug.mk
#   make menuconfig            look at the settings of Buildroot
#
# A phase sets PHASE and:
#   HARDWARE     folder of the phase with the FPGA design (default ../05_hps_led)
#   PROGRAMS     folders below software/ with a program of its own
#   PROGRAM      the one that `make deploy` installs, and SERVICE, the script in
#                /etc/init.d that starts it
#   LINUX_TREES  Buildroot trees of other phases whose packages it uses, too
#
# The image consists of common/buildroot/ (boot loader, kernel, FPGA loader) and
# the buildroot/ folder of the phase:
#   phase.config   settings, appended to common/buildroot/de10_nano.config
#   rootfs/        files that are copied into the root file system
#   package/       Buildroot packages, one per program

QUARTUS_SUPPORTED ?= 23.1 25.1
QUARTUS_DEFAULT   ?= 23.1

HARDWARE    ?= ../05_hps_led
LINUX_TREES ?=
PROGRAMS    ?=

.DEFAULT_GOAL := all
.PHONY: all buildroot buildroot-config menuconfig flash app-cross deploy

include $(dir $(lastword $(MAKEFILE_LIST)))fpga.mk
include $(dir $(lastword $(MAKEFILE_LIST)))board-ssh.mk
include $(dir $(lastword $(MAKEFILE_LIST)))linux_debug.mk

all: buildroot

# ── Buildroot ────────────────────────────────────────────────────────────────
# All phases share its sources and downloads. The output of a phase is in its
# build/ folder.
BUILDROOT_VERSION = 2024.11.1
BUILDROOT_CACHE  ?= $(REPO_ROOT)/.buildroot
BUILDROOT_SRC     = $(BUILDROOT_CACHE)/buildroot-$(BUILDROOT_VERSION)
BUILDROOT_URL     = https://buildroot.org/downloads/buildroot-$(BUILDROOT_VERSION).tar.xz
BR_OUT            = $(CURDIR)/build/buildroot
SDCARD_IMG        = $(BR_OUT)/images/sdcard.img

LINUX_TREE_PATHS = $(REPO_ROOT)/common/buildroot $(abspath $(LINUX_TREES)) $(CURDIR)/buildroot
LOCAL_PACKAGES   = $(notdir $(wildcard $(addsuffix /package/*,$(LINUX_TREE_PATHS))))

# Buildroot 2024.11.1 does not build with gcc 15 or newer: use an older one that
# is installed. To choose it yourself: BUILDROOT_HOST="HOSTCC=gcc-12 HOSTCXX=g++-12"
BUILDROOT_HOST ?= $(shell \
  major=$$(gcc -dumpversion | cut -d. -f1); \
  [ "$${major:-0}" -lt 15 ] && exit; \
  for v in 14 13 12 11; do \
    if command -v gcc-$$v >/dev/null && command -v g++-$$v >/dev/null; then \
      echo "HOSTCC=gcc-$$v HOSTCXX=g++-$$v"; exit; \
    fi; \
  done; \
  echo "gcc $$major is too new for Buildroot. Run: sudo apt install gcc-13 g++-13" >&2)

# Buildroot refuses a PATH with spaces, which WSL2 inherits from Windows.
CLEAN_PATH := $(shell echo "$$PATH" | tr ':' '\n' | grep -v ' ' | paste -sd:)
BUILDROOT = PATH="$(CLEAN_PATH)" FPGA_RBF="$(CURDIR)/$(RBF)" $(MAKE) -C $(BUILDROOT_SRC) \
            O=$(BR_OUT) BR2_DL_DIR=$(BUILDROOT_CACHE)/dl $(BUILDROOT_HOST) \
            BR2_EXTERNAL="$(subst $(SPACE),:,$(strip $(LINUX_TREE_PATHS)))"

# Unpacked under another name first, so an interrupted download leaves no
# folder that looks complete.
$(BUILDROOT_SRC)/Makefile:
	mkdir -p $(BUILDROOT_CACHE)/unpack
	wget -q --show-progress -O $(BUILDROOT_CACHE)/buildroot.tar.xz $(BUILDROOT_URL)
	tar -C $(BUILDROOT_CACHE)/unpack -xf $(BUILDROOT_CACHE)/buildroot.tar.xz
	mv $(BUILDROOT_CACHE)/unpack/buildroot-$(BUILDROOT_VERSION) $(BUILDROOT_SRC)
	rm $(BUILDROOT_CACHE)/buildroot.tar.xz

build/defconfig: ../common/buildroot/de10_nano.config buildroot/phase.config
	mkdir -p build
	cat $^ > $@

$(BR_OUT)/.config: build/defconfig $(BUILDROOT_SRC)/Makefile
	$(BUILDROOT) BR2_DEFCONFIG=$(CURDIR)/build/defconfig defconfig

buildroot-config: $(BR_OUT)/.config

# Buildroot does not notice changes in the sources of our packages: build them
# again every time. The first run takes about half an hour, later ones a minute.
buildroot: $(RBF) $(BR_OUT)/.config
	$(BUILDROOT) $(addsuffix -dirclean,$(LOCAL_PACKAGES))
	$(BUILDROOT)
	@echo "SD card image: $(SDCARD_IMG)"
	@echo "Write it to a card: make flash SDCARD=/dev/sdX"

menuconfig: $(BR_OUT)/.config
	$(BUILDROOT) menuconfig

SDCARD ?=
flash:
	@test -f $(SDCARD_IMG) || { echo "No image yet: run make buildroot" >&2; exit 1; }
	@test -b "$(SDCARD)" || { echo "Name the SD card: make flash SDCARD=/dev/sdX (see lsblk)" >&2; exit 1; }
	@lsblk -o NAME,SIZE,MODEL,MOUNTPOINTS "$(SDCARD)"
	@echo "Everything on $(SDCARD) will be erased. Press Ctrl+C within 5 seconds to stop."
	@sleep 5
	sudo dd if=$(SDCARD_IMG) of=$(SDCARD) bs=4M status=progress conv=fsync

# ── Programs of the phase ────────────────────────────────────────────────────
app-cross:
	$(call SWTOOL,$(foreach p,$(PROGRAMS),make -C software/$(p) CC=arm-linux-gnueabihf-gcc \
	  OUT=/work/$(PROJECT_NAME)/build/arm &&) true)

BOARD ?=
define REQUIRE_BOARD
@test -n '$(BOARD)' || { echo "Name the board: make $@ BOARD=192.168.1.100" >&2; exit 1; }
endef

# Needs your SSH key on the board: ssh-copy-id root@<ip>
deploy: app-cross
	$(call BOARD_INSTALL,$(BOARD),build/arm/$(PROGRAM),$(PROGRAM),/etc/init.d/$(SERVICE) stop,/etc/init.d/$(SERVICE) start)
