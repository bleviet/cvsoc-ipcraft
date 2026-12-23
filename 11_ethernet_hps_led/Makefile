# See common/make/linux.mk for the image, the programs for the board and `flash`.
#
#   make test                       tests on this PC, no board needed
#   make find-board                 show the devices on the network
#   make set-led BOARD=<ip> VAL=0xA5   (get-led, animate; *-pb uses protobuf)
#   make deploy BOARD=<ip>          install a new led_server on a running board
#   make deploy-pb BOARD=<ip>       the same for led_server_pb
#   make dashboard BOARD=<ip>       web page at http://localhost:8080
#   make proto                      after a change of proto/led_command.proto

PHASE       := 11_ethernet_hps_led
LINUX_TREES := ../10_linux_led/buildroot
PROGRAMS    := led_server led_server_pb
PROGRAM     := led_server
SERVICE     := S40led_server

include ../common/make/linux.mk

VENV    := build/venv
VENV_PY := $(CURDIR)/$(VENV)/bin/python3

$(VENV)/.installed: dashboard/requirements.txt requirements-proto.txt
	@python3 -m venv $(VENV) || { echo "Run: sudo apt install python3-venv" >&2; exit 1; }
	$(VENV_PY) -m pip install --quiet -r dashboard/requirements.txt -r requirements-proto.txt
	@touch $@

.PHONY: test test-protocol test-pb test-dashboard test-servers proto dashboard deploy-pb \
        find-board set-led get-led animate set-led-pb get-led-pb animate-pb

# ── Tests on the PC ──────────────────────────────────────────────────────────
test: test-protocol test-pb test-dashboard test-servers

test-protocol:
	cd client && python3 test_protocol.py

test-pb: $(VENV)/.installed
	cd client && $(VENV_PY) test_protocol_pb.py

test-dashboard: $(VENV)/.installed
	cd dashboard && $(VENV_PY) test_gateway.py

test-servers: $(VENV)/.installed
	$(foreach p,$(PROGRAMS),$(MAKE) -C software/$(p) OUT=$(CURDIR)/build/host &&) true
	cd client && $(VENV_PY) test_servers.py

# ── Generated protobuf code ──────────────────────────────────────────────────
proto: $(VENV)/.installed
	cd proto && PATH="$(CURDIR)/$(VENV)/bin:$$PATH" nanopb_generator \
	  -D ../software/led_server_pb led_command.proto
	$(VENV_PY) -m grpc_tools.protoc --proto_path=proto --python_out=client led_command.proto

# ── LEDs of a board ──────────────────────────────────────────────────────────
VAL       ?= 0xA5
ANIMATION ?= all

find-board:
	python3 client/find_board.py

set-led set-led-pb: ARGS = --pattern '$(VAL)'
get-led get-led-pb: ARGS = --get
animate animate-pb: ARGS = --animate '$(ANIMATION)'

set-led get-led animate:
	$(REQUIRE_BOARD)
	python3 client/send_led_pattern.py --host '$(BOARD)' $(ARGS)

set-led-pb get-led-pb animate-pb: $(VENV)/.installed
	$(REQUIRE_BOARD)
	$(VENV_PY) client/send_led_pattern_pb.py --host '$(BOARD)' $(ARGS)

deploy-pb:
	$(MAKE) deploy PROGRAM=led_server_pb SERVICE=S41led_server_pb

dashboard: $(VENV)/.installed
	$(REQUIRE_BOARD)
	$(VENV_PY) dashboard/gateway.py --host '$(BOARD)'
