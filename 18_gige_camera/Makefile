# The DE10-Nano with a TRDB-D5M camera as a GigE Vision camera.
#
#   make                          tests on this PC, no board needed
#   make sim                      run the camera on this PC, with a test pattern
#   make viewer                   show its images in the browser
#   make verify-stream            check every pixel of the test patterns
#                                 (both: BOARD=<ip> for the camera on the board)
#   make compile check_timing     the FPGA design (HDL=systemverilog: with the cores of ip_sv/)
#   make app-cross                build the programs for the board
#
# On a board that runs the image of 11_ethernet_hps_led or a later phase:
#   make load-fpga BOARD=<ip>     load the FPGA design
#   make run-camd BOARD=<ip>      copy and start the camera program
#                                 (CAMD_ARGS="--exposure-us 20000 --gain 2" for start
#                                 values; build/host/camd --help lists them)
#   make load-driver BOARD=<ip>   faster access to the images, before run-camd. Needs the
#                                 kernel of the board's image, built here (KERNEL=<folder>)
#   make firmware                 pack design, program and driver into a signed update
#                                 (VERSION=1.2.3 for another version than that of camd.c)
#   make install-firmware BOARD=<ip>   the camera with its update service, in the RAM of
#                                 the board; PERMANENT=1: on the SD card, starts with it
#   make update-firmware BOARD=<ip>    send the update to a board that has the service (over
#                                 SSH; the button in the viewer and client/firmware.py
#                                 send it over the connection of the camera)
#   make firmware-status BOARD=<ip>    which versions it has
#   make sensor-test BOARD=<ip>   check the data lines of the camera
#                                 (both: PIXCLK_MHZ=96, 48, 32 or 24 for the pixel clock;
#                                 without it 96, or slower if the camera needs it)
#
# Network throughput, measured before the camera was built (doc/engineering-notebook.md):
#   make deploy-spike BOARD=<ip>  copy the measuring programs
#   make probe-mtu BOARD=<ip>     find the largest packet the board can send
#   make sweep BOARD=<ip>         measure packet sizes and batches
#                                 (SIZES, BATCHES, DURATION, SINK_HOST, SINK_BIN, DEST_IP)

PHASE  := 18_gige_camera
CORES  := cam_frame_writer hdmi_preview temporal_denoise sensor_correction image_enhance
SYSTEM := hps_system
HDL_CHOICE = vhdl systemverilog

include ../common/make/hps_system.mk
include ../common/make/board-ssh.mk
include ../common/make/linux_debug.mk
include ../common/make/firmware_update.mk

.DEFAULT_GOAL := test
.PHONY: host app-cross test sim viewer verify-stream load-fpga driver loader load-driver run-camd sensor-test deploy-spike probe-mtu sweep \
        firmware install-firmware update-firmware firmware-status

PROGRAMS = camd spike
DEBUG_LDFLAGS = -static

host:
	$(foreach p,$(PROGRAMS),$(MAKE) -C software/$(p) OUT=$(CURDIR)/build/host &&) true

# Static, so that they run on the image of every phase
app-cross:
	$(call SWTOOL,$(foreach p,$(PROGRAMS),make -C software/$(p) CC=arm-linux-gnueabihf-gcc \
	  LDFLAGS=-static OUT=/work/$(PHASE)/build/arm &&) true)

test: host test-update-library
	$(MAKE) -C software/camd OUT=$(CURDIR)/build/host check
	python3 client/test_camd.py
	python3 client/test_console.py
	python3 software/update/test_camera_update.py
	python3 client/test_spike.py

sim: host
	build/host/camd --sim

CAMERA = $(or $(BOARD),127.0.0.1)
# The stream of a real board does not reach WSL: use the Python of Windows there.
STREAM_PYTHON = $(if $(BOARD),../common/scripts/stream-python.sh,python3)

viewer:
	$(STREAM_PYTHON) client/viewer.py --host '$(CAMERA)' $(VIEWER_ARGS)

verify-stream:
	$(STREAM_PYTHON) client/verify_stream.py --host '$(CAMERA)'

# ── Board ────────────────────────────────────────────────────────────────────
BOARD ?=
SSH    = $(BOARD_SSH) 'root@$(BOARD)'
define REQUIRE_BOARD
@test -n '$(BOARD)' || { echo "Name the board: make $@ BOARD=192.168.1.100" >&2; exit 1; }
endef

# $(call SEND,<file>,<path on the board>): works without an SFTP server there. The new
# file replaces the old one when it is complete: a transfer that broke off may still
# have the old one open, and then it could neither be loaded nor started.
SEND = $(SSH) 'cat > $(2).new && mv $(2).new $(2)' < $(1)

# Ends camd and waits until it is gone: it needs a moment to stop the camera.
# Loading a design while a program still uses the bridge to the FPGA hangs the bus of
# the ARM cores, and then only switching the power off helps.
STOP_CAMD = killall camd 2>/dev/null; n=0; while killall -0 camd 2>/dev/null; do \
	  test $$n -lt 50 || { echo "Error: camd does not stop" >&2; exit 1; }; \
	  sleep 0.2; n=$$((n+1)); done

# The driver software/cam_buffers and the loader of FPGA designs, for the kernel that one of the Linux phases has built
KERNEL       ?= $(patsubst %/Module.symvers,%,$(firstword $(wildcard \
                  $(REPO_ROOT)/1*/build/buildroot/build/linux-[0-9]*/Module.symvers)))
KERNEL_CROSS ?= $(abspath $(KERNEL)/../../host/bin)/arm-linux-

# The server for the LEDs writes to address 0 of the bridge, where the ID of the
# camera core is in this design. So stop it first. The file stays in the RAM of the
# board: the kernel looks in firmware_class/parameters/path before /lib/firmware.
load-fpga: $(RBF) app-cross $(if $(KERNEL),loader)
	$(REQUIRE_BOARD)
	$(SEND_CAMD)
	$(call SEND,$(RBF),/tmp/cam.rbf)
	$(if $(KERNEL),$(call SEND,build/loader/fpga_load.ko,/tmp/fpga_load.ko))
	$(SSH) 'for s in /etc/init.d/S4*led*; do test -x $$s && $$s stop; done; $(STOP_CAMD); \
	  printf /tmp > /sys/module/firmware_class/parameters/path; \
	  chmod +x /tmp/camd && /tmp/camd --stop-fpga || exit 1; \
	  rmmod fpga_load 2>/dev/null; \
	  { $(if $(KERNEL),insmod /tmp/fpga_load.ko firmware=cam.rbf,false) || modprobe fpga_load firmware=cam.rbf; } && \
	  echo "Camera core: $$(devmem 0xFF200000 32) (0x43564335 is right)"'

driver loader: software-modules = $(if $(filter loader,$@),$(REPO_ROOT)/common/software/linux/fpga_load,software/cam_buffers)
driver loader:
	@test -n '$(KERNEL)' || { echo "No kernel found. Build one (make -C ../10_linux_led buildroot) or name its folder: KERNEL=<folder>" >&2; exit 1; }
	mkdir -p build/$@
	cp $(software-modules)/* build/$@/
	$(MAKE) -C '$(KERNEL)' M='$(CURDIR)/build/$@' ARCH=arm CROSS_COMPILE='$(KERNEL_CROSS)' modules

load-driver: driver
	$(REQUIRE_BOARD)
	$(call SEND,build/driver/cam_buffers.ko,/tmp/cam_buffers.ko)
	$(SSH) '$(STOP_CAMD); rmmod cam_buffers 2>/dev/null; insmod /tmp/cam_buffers.ko && ls -l /dev/cam_buffers'

# Pixel clock of the sensor in MHz; empty: camd takes 96, or 32 or 24 if it must
PIXCLK_MHZ ?=
CAMD_CLOCK  = $(if $(PIXCLK_MHZ),--pixclk-mhz $(PIXCLK_MHZ))
# More options of camd. The viewer shows them for the settings in use.
CAMD_ARGS  ?=

# MTU of the board's network port, for large packets: 3796 is the most it can send. Empty:
# leave it. It is set twice, because the driver of Linux 6.6 restarts the port before it
# stores the new value: after the first time the port still rejects large packets. The
# link is away for some seconds, so the board does this on its own, and we wait.
BOARD_MTU ?= 3796

define SET_MTU
$(if $(BOARD_MTU),$(SSH) 'test "$$(cat /sys/class/net/eth0/mtu)" = $(BOARD_MTU) || \
  { echo "Setting the MTU of the board to $(BOARD_MTU)"; \
    nohup sh -c "sleep 1; ip link set eth0 mtu $$(($(BOARD_MTU) - 4)); ip link set eth0 mtu $(BOARD_MTU)" >/dev/null 2>&1 & }'
@n=0; until $(SSH) 'test "$$(cat /sys/class/net/eth0/mtu)" = $(BOARD_MTU)' 2>/dev/null; do \
  n=$$((n+1)); test $$n -lt 20 || { echo "Error: the board does not come back" >&2; exit 1; }; sleep 1; done)
endef

define SEND_CAMD
$(REQUIRE_BOARD)
$(SSH) '$(STOP_CAMD)'
$(call SEND,build/arm/camd,/tmp/camd)
endef

run-camd: app-cross
	$(REQUIRE_BOARD)
	$(SET_MTU)
	$(SEND_CAMD)
	$(SSH) 'chmod +x /tmp/camd; nohup /tmp/camd --fpga $(CAMD_CLOCK) $(CAMD_ARGS) > /tmp/camd.log 2>&1 & \
	  n=0; until grep -q "GVCP on UDP" /tmp/camd.log || ! kill -0 $$! || test $$n -ge 60; do sleep 1; n=$$((n+1)); done; \
	  cat /tmp/camd.log; grep -q "GVCP on UDP" /tmp/camd.log || { echo "Error: camd did not start" >&2; exit 1; }'

# ── Updates ──────────────────────────────────────────────────────────────────
# Design, program and driver in one signed package (common/make/firmware_update.mk)
VERSION ?= $(shell sed -n 's/^#define CAMD_VERSION "\(.*\)"/\1/p' software/camd/camd.c)
FIRMWARE       = build/firmware/camera-$(VERSION).tar
FIRMWARE_FILES = $(RBF) build/firmware/$(VERSION)/camd build/driver/cam_buffers.ko build/loader/fpga_load.ko

firmware: $(RBF) driver loader $(UPDATE_KEY)
	$(call SWTOOL,make -C software/camd CC=arm-linux-gnueabihf-gcc CAMD_VERSION=$(VERSION) \
	  LDFLAGS=-static OUT=/work/$(PHASE)/build/firmware/$(VERSION))
	$(PACK_UPDATE) package --key '$(UPDATE_KEY)' --product cvsoc-camera --version $(VERSION) \
	  $(FIRMWARE_FILES:%=--file %) --output $(FIRMWARE)

# In the RAM, or with PERMANENT=1 on the SD card
PERMANENT   ?=
FIRMWARE_DIR = $(if $(PERMANENT),/opt/camera,/tmp/camera)
# For a command in double quotes
UPDATE_TOOL  = d=/tmp/camera; test -d \$$d || d=/opt/camera; python3 \$$d/camera_update.py

install-firmware: firmware build/update_key.json
	$(REQUIRE_BOARD)
	rm -rf build/service && mkdir -p build/service/firmware_update
	cp software/update/camera_update.py software/update/S60camera client/gev.py build/service/
	cp build/update_key.json build/service/key.json
	cp $(addprefix $(UPDATE_LIBRARY)/,__init__.py signature.py bundle.py slots.py local_server.py board.py) build/service/firmware_update/
	tar -C build/service -cf - . | $(SSH) 'for s in /tmp/camera /opt/camera; do test ! -x $$s/S60camera || $$s/S60camera stop || exit 1; done; \
	  mkdir -p $(FIRMWARE_DIR) && tar -C $(FIRMWARE_DIR) -xf - && chmod +x $(FIRMWARE_DIR)/S60camera $(FIRMWARE_DIR)/camera_update.py \
	  $(if $(PERMANENT),&& ln -sf $(FIRMWARE_DIR)/S60camera /etc/init.d/S60camera) && $(FIRMWARE_DIR)/S60camera start'
	$(MAKE) --no-print-directory send-firmware

update-firmware: firmware
	$(MAKE) --no-print-directory send-firmware

.PHONY: send-firmware
send-firmware:
	$(REQUIRE_BOARD)
	$(call SEND,$(FIRMWARE),/tmp/camera-update.tar)
	@# The network can be away for some seconds (MTU), so the board works on its own.
	@id=$$(date +%s); result=build/firmware/result.txt; \
	$(SSH) "nohup sh -c '{ $(UPDATE_TOOL) install /tmp/camera-update.tar; echo exit \$$?; } \
	  > /tmp/camera-update-$$id.new 2>&1; mv /tmp/camera-update-$$id.new /tmp/camera-update-$$id.txt' >/dev/null 2>&1 &" && \
	echo "The board installs the update..." && \
	n=0; until $(SSH) "cat /tmp/camera-update-$$id.txt" > $$result 2>/dev/null; do \
	  n=$$((n+1)); test $$n -lt 60 || { echo "Error: no answer from the board. See: make firmware-status" >&2; exit 1; }; \
	  sleep 1; done; \
	cat $$result; grep -qx 'exit 0' $$result

firmware-status:
	$(REQUIRE_BOARD)
	$(SSH) "$(UPDATE_TOOL) status"

sensor-test: app-cross
	$(SEND_CAMD)
	$(SSH) 'chmod +x /tmp/camd; /tmp/camd --sensor-test $(CAMD_CLOCK)'

# ── Network throughput ───────────────────────────────────────────────────────
DURATION  ?= 10
SIZES     ?= 1472
BATCHES   ?= 1,8,32,64
SINK_HOST ?=
SINK_BIN  ?=
DEST_IP   ?=

deploy-spike: app-cross
	$(REQUIRE_BOARD)
	$(call SEND,build/arm/gvsp_blast,/tmp/gvsp_blast)
	$(call SEND,build/arm/eth_pause,/tmp/eth_pause)
	$(SSH) 'chmod +x /tmp/gvsp_blast /tmp/eth_pause'

probe-mtu:
	$(REQUIRE_BOARD)
	python3 client/m0_sweep.py --host '$(BOARD)' --probe-mtu

sweep: host deploy-spike
	python3 client/m0_sweep.py --host '$(BOARD)' \
	  --sizes '$(SIZES)' --batches '$(BATCHES)' --duration $(DURATION) \
	  $(if $(DEST_IP),--dest-ip '$(DEST_IP)') \
	  $(if $(SINK_HOST),--sink-host '$(SINK_HOST)' --sink-bin '$(SINK_BIN)')
