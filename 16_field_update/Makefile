# See common/make/linux.mk for the image and `flash`.
#
#   make test                      tests on this PC, no board needed
#   make bundles                   pack the updates into build/bundles/
#   make status BOARD=<ip>         what runs on the board
#   make push-v2 BOARD=<ip>        update the board to 2.0.0
#   make push-v1 BOARD=<ip>        after that: an older version, the board refuses it
#   make push-foreign BOARD=<ip>   signed with another key: the board refuses it
#   make push-corrupt BOARD=<ip>   damaged in transfer: the board refuses it
#   make push-bad-rbf BOARD=<ip>   an FPGA design that does not load: rollback
#   make push-crash BOARD=<ip>     a program that crashes: rollback

PHASE       := 16_field_update
LINUX_TREES := ../10_linux_led/buildroot

include ../common/make/linux.mk
include ../common/make/firmware_update.mk

.PHONY: test bundles status

test: test-update-library
	python3 daemon/test_ota_daemon.py

# first-slot.sh signs version 1.0.0 and puts the public key on the board.
export UPDATE_KEY
buildroot: | $(UPDATE_KEY)

# ── Updates ──────────────────────────────────────────────────────────────────
BUNDLES = build/bundles
APP     = build/arm/$(1)/led_server
PACK    = python3 client/pack_bundle.py --key '$(or $(4),$(UPDATE_KEY))' --rbf $(RBF) --output $(BUNDLES)/$(1).tar \
          --app $(call APP,$(2)) --version $(3)
# $(call BUILD,folder,settings): one version of the program, for the board
BUILD   = $(call SWTOOL,make -C software/led_server CC=arm-linux-gnueabihf-gcc \
          OUT=/work/$(PROJECT_NAME)/build/arm/$(1) $(2))

# Some other key, as an attacker would have it
FOREIGN_KEY = build/foreign.pem
$(FOREIGN_KEY):
	$(PACK_UPDATE) key $@

bundles: $(RBF) $(UPDATE_KEY) $(FOREIGN_KEY)
	$(call BUILD,v1,APP_VERSION=1.0.0 STARTUP_PATTERN=0x0F)
	$(call BUILD,v2,APP_VERSION=2.0.0 STARTUP_PATTERN=0xA5)
	$(call BUILD,crash,APP_VERSION=2.0.0-broken CRASH=1)
	$(call PACK,v1,v1,1.0.0)
	$(call PACK,v2,v2,2.0.0)
	$(call PACK,corrupt,v2,2.0.0) --corrupt-payload
	$(call PACK,bad-rbf,v2,2.0.0) --bad-rbf
	$(call PACK,crash,crash,2.0.0-broken)
	$(call PACK,foreign,v2,2.0.0,$(FOREIGN_KEY))

status:
	$(REQUIRE_BOARD)
	python3 client/ota_client.py --host '$(BOARD)' status

push-corrupt push-foreign push-v1: EXPECT = --expect-status rejected
push-bad-rbf push-crash: EXPECT = --expect-status rolled_back

push-%: bundles
	$(REQUIRE_BOARD)
	python3 client/ota_client.py --host '$(BOARD)' push $(BUNDLES)/$*.tar $(EXPECT)
