# The version to build. `make bundles` in the phase folder builds all three:
#   1.0.0 shows 0x0F, 2.0.0 shows 0xA5, and one ends at once (CRASH=1).
APP_VERSION     ?= 1.0.0
STARTUP_PATTERN ?= 0x0F
CRASH           ?=

PROGRAM = led_server
CORES   = led_controller

LED_PROTOCOL = $(REPO_ROOT)/11_ethernet_hps_led/software/led_server
SOURCES  = led_server.c $(LED_PROTOCOL)/led_protocol.c
PROGRAM_CPPFLAGS = -I$(LED_PROTOCOL) -DAPP_VERSION='"$(APP_VERSION)"' \
                   -DSTARTUP_PATTERN=$(STARTUP_PATTERN) $(if $(CRASH),-DCRASH_AT_START)

include $(or $(REPO_ROOT),../../..)/common/software/linux/program.mk
