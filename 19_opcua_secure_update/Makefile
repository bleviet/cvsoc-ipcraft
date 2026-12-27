# See common/make/linux.mk for the image and `flash`.
#
#   make test                       tests on this PC, no board needed
#   make sim                        the server and its update service on this PC
#   make pki                        certificates and passwords in .keys/opcua/ (done when needed)
#   make provision BOARD=<ip>       tell a board whom it may trust; once per board
#
#   make endpoints BOARD=<ip>       which connections the board offers
#   make browse BOARD=<ip> ROLE=observer      what this user sees and may do
#   make write BOARD=<ip> VAL=0xA5            as operator; also read and invert
#   make status BOARD=<ip>                    the versions, as engineer
#   make packages                   signed updates in build/packages/
#   make update-v2 BOARD=<ip>       install one of them: v2, old, foreign, bad-rbf, crash
#   make attack-<name> BOARD=<ip>   unencrypted, anonymous, stranger, guess, operator-update,
#                                   engineer-leds: succeeds if the board refuses it
#   make client PC=laptop                     a certificate for one more computer
#   make revoke PC=laptop BOARD=<ip>          it does not count any more; tries it
#
# BOARD=localhost talks to `make sim`.

PHASE       := 19_opcua_secure_update
LINUX_TREES := ../10_linux_led/buildroot

include ../common/make/linux.mk
include ../common/make/firmware_update.mk

PORT ?= 4840
VAL  ?= 0xA5

.PHONY: test test-parts test-server sim pki provision endpoints browse read write invert status \
        host programs-arm packages packages-host client revoke

# ── Tools on the PC ──────────────────────────────────────────────────────────
VENV    := build/venv
VENV_PY := $(CURDIR)/$(VENV)/bin/python3
PKI     := $(VENV_PY) client/pki.py
KEYS    := $(REPO_ROOT)/.keys/opcua
CLIENT   = $(VENV_PY) client/opcua_tool.py --board '$(BOARD)' --port $(PORT)

$(VENV)/.installed: requirements.txt
	@python3 -m venv $(VENV) || { echo "Run: sudo apt install python3-venv" >&2; exit 1; }
	$(VENV_PY) -m pip install --quiet -r requirements.txt
	@touch $@

pki: $(KEYS)/ca.crt.pem
$(KEYS)/ca.crt.pem: | $(VENV)/.installed
	$(PKI) init

# ── Programs ─────────────────────────────────────────────────────────────────
V1    = SERVER_VERSION=1.0.0 STARTUP_PATTERN=0x0F
V2    = SERVER_VERSION=2.0.0 STARTUP_PATTERN=0xA5
CRASH = SERVER_VERSION=2.1.0 CRASH=1

# $(call SERVER,folder,settings): one version of the server, for this PC
SERVER = $(MAKE) --no-print-directory -C software/opcua_server REPO_ROOT=$(abspath $(REPO_ROOT)) \
         OUT=$(CURDIR)/build/$(1) $(2)
# The same for the board, in the tools container
IN_TOOLS   = /work/$(PROJECT_NAME)
SERVER_ARM = make -C software/opcua_server CC=arm-linux-gnueabihf-gcc LIBRARY_OUT=$(IN_TOOLS)/build/libraries/arm \
             OUT=$(IN_TOOLS)/build/arm/$(1) $(2)
JOBS = $(shell nproc)

build/libraries/.sources: software/libraries/Makefile software/libraries/SHA256SUMS | $(VENV)/.installed
	@rm -f build/libraries/open62541/open62541.c   # made again: other settings give another file
	$(MAKE) --no-print-directory -C software/libraries sources CMAKE=$(CURDIR)/$(VENV)/bin/cmake
	@touch $@

build/libraries/host/libopcua.a: build/libraries/.sources
	$(MAKE) --no-print-directory -s -j$(JOBS) -C software/libraries

host: build/libraries/host/libopcua.a
	$(call SERVER,host/v1,$(V1))
	$(call SERVER,host/v2,$(V2))
	$(call SERVER,host/crash,$(CRASH))

programs-arm: build/libraries/.sources
	$(call SWTOOL,make -s -j$(JOBS) -C software/libraries CC=arm-linux-gnueabihf-gcc AR=arm-linux-gnueabihf-ar \
	    OUT=$(IN_TOOLS)/build/libraries/arm && \
	  $(call SERVER_ARM,v1,$(V1)) && $(call SERVER_ARM,v2,$(V2)) && $(call SERVER_ARM,crash,$(CRASH)))

# first-slot.sh signs version 1.0.0 and puts the public key on the board.
export UPDATE_KEY
buildroot: build/libraries/.sources | $(UPDATE_KEY)

# ── Tests ────────────────────────────────────────────────────────────────────
test: test-update-library test-parts test-server

test-parts: build/libraries/host/libopcua.a
	$(call SERVER,host,check)

# Each group has a board of its own, so they run at the same time.
TEST_GROUPS = ConnectionTest StartTest UpdateTest HealthTest
test-server: host $(VENV)/.installed
	$(MAKE) --no-print-directory -j4 -k --output-sync=target $(TEST_GROUPS:%=run-%)

run-%:
	$(VENV_PY) client/test_opcua.py $*

# ── Updates ──────────────────────────────────────────────────────────────────
PACK = $(PACK_UPDATE) package --product cvsoc-opcua

# Some other key, as an attacker would have it
FOREIGN_KEY = build/bad/foreign.pem
$(FOREIGN_KEY):
	$(PACK_UPDATE) key $@

# $(call PACKAGES,folder of the programs,design,folder for the packages)
define PACKAGES
	@printf 'BROKEN' > build/bad/de10_nano.rbf
	@$(PACK) --key '$(UPDATE_KEY)' --version 1.0.0 --file $(2) --file $(1)/v1/opcua_server --output $(3)/old.tar
	@$(PACK) --key '$(UPDATE_KEY)' --version 2.0.0 --file $(2) --file $(1)/v2/opcua_server --output $(3)/v2.tar
	@$(PACK) --key $(FOREIGN_KEY) --version 9.0.0 --file $(2) --file $(1)/v2/opcua_server --output $(3)/foreign.tar
	@$(PACK) --key '$(UPDATE_KEY)' --version 2.1.0 --file $(2) --file $(1)/crash/opcua_server --output $(3)/crash.tar
	@$(PACK) --key '$(UPDATE_KEY)' --version 2.1.0 --file build/bad/de10_nano.rbf --file $(1)/v2/opcua_server \
	  --output $(3)/bad-rbf.tar
endef

packages: programs-arm $(RBF) $(UPDATE_KEY) $(FOREIGN_KEY)
	$(call PACKAGES,build/arm,$(RBF),build/packages/arm)

# The simulated board gets programs for the PC. Its FPGA takes any file but the broken one.
packages-host: host $(UPDATE_KEY) $(FOREIGN_KEY)
	@mkdir -p build/sim
	@echo "simulated design" > build/sim/de10_nano.rbf
	$(call PACKAGES,build/host,build/sim/de10_nano.rbf,build/packages/host)

update-old update-foreign: EXPECT = --expect rejected
update-bad-rbf update-crash: EXPECT = --expect rolled_back

update-%: | $(KEYS)/ca.crt.pem
	$(REQUIRE_BOARD)
	$(MAKE) --no-print-directory $(if $(filter localhost,$(BOARD)),packages-host,packages)
	$(CLIENT) --as engineer update build/packages/$(if $(filter localhost,$(BOARD)),host,arm)/$*.tar $(EXPECT)

# ── Simulation ───────────────────────────────────────────────────────────────
# Starts with version 1.0.0 each time. The server keeps its key.
sim: packages-host build/update_key.json | $(KEYS)/ca.crt.pem
	rm -rf build/sim/slots
	mkdir -p build/sim/slots/slot_a
	tar -C build/sim/slots/slot_a -xf build/packages/host/old.tar
	chmod +x build/sim/slots/slot_a/opcua_server
	cp build/update_key.json build/sim/key.json
	$(PKI) device build/sim/etc
	build/host/v1/opcua_server --folder build/sim/etc --create-identity
	cp build/sim/etc/own/server.crt.der "$$($(PKI) server-file localhost)"
	@echo "The board on this PC: opc.tcp://localhost:$(PORT). Ctrl+C stops it."
	@exec python3 software/update/simulate.py build/sim --port $(PORT)

# ── Client ───────────────────────────────────────────────────────────────────
# Who logs in: observer, operator or engineer
ROLE ?= $(if $(filter status,$@),engineer,operator)

endpoints browse read write invert status: | $(KEYS)/ca.crt.pem
	$(REQUIRE_BOARD)
	$(CLIENT) --as $(ROLE) $@ $(if $(filter write,$@),'$(VAL)')

attack-%: | $(KEYS)/ca.crt.pem
	$(REQUIRE_BOARD)
	$(CLIENT) --client '$(if $(filter revoked,$*),$(PC),workstation)' attack $*

# ── Trust ────────────────────────────────────────────────────────────────────
PC ?= laptop
SSH = $(BOARD_SSH) 'root@$(BOARD)'

# Over SSH, which knows both sides. The board makes its own key; only the certificate comes back.
# At the end the board takes no more passwords for SSH, only your key.
provision: | $(KEYS)/ca.crt.pem
	$(REQUIRE_BOARD)
	$(PKI) device build/device
	$(SSH) "date -u -s @$$(date +%s) >/dev/null"
	tar -C build/device -cf - . | $(SSH) opcua-provision
	$(SSH) 'cat /etc/opcua/own/server.crt.der' > build/server.crt.der
	cp build/server.crt.der "$$($(PKI) server-file '$(BOARD)')"
	@echo "The board trusts the clients of this CA, and this PC knows the board."

client: | $(KEYS)/ca.crt.pem
	$(PKI) client '$(PC)'

revoke: | $(KEYS)/ca.crt.pem
	$(REQUIRE_BOARD)
	$(PKI) revoke '$(PC)'
ifeq ($(BOARD),localhost)
	cp $(KEYS)/ca.crl.pem build/sim/etc/ca.crl.new
	mv build/sim/etc/ca.crl.new build/sim/etc/revoked/ca.crl.pem
else
	$(SSH) 'umask 022; cat > /etc/opcua/ca.crl.new && mv /etc/opcua/ca.crl.new /etc/opcua/revoked/ca.crl.pem' \
	  < $(KEYS)/ca.crl.pem
endif
	$(CLIENT) --client '$(PC)' attack revoked
