# See common/make/linux.mk for the image, `flash` and `deploy BOARD=<ip>`.
#
#   make test                       tests on this PC, no board needed
#   make compare                    bytes per request here and in 11_ethernet_hps_led
#   make sim                        run the server on this PC with simulated LEDs
#   make browse BOARD=<ip>          show the address space of the server
#   make read BOARD=<ip>            read a node     (NODE=fpga.led_pattern)
#   make write BOARD=<ip> VAL=0xA5  write a node
#   make call BOARD=<ip>            call the method that inverts the LEDs
#   make subscribe BOARD=<ip>       show every change of a node
#   make pubsub-listen              show the PubSub messages
#
# BOARD=localhost talks to `make sim`.

PHASE       := 17_opcua_hps_led
LINUX_TREES := ../10_linux_led/buildroot
PROGRAMS    := led_opcua_server
PROGRAM     := led_opcua_server
SERVICE     := S40led_opcua_server

include ../common/make/linux.mk

PORT ?= 4840
NODE ?= fpga.led_pattern
VAL  ?= 0xA5

.PHONY: test compare sim server-host browse read write call subscribe pubsub-listen

server-host:
	$(MAKE) -C software/$(PROGRAM) OUT=$(CURDIR)/build/host

test: server-host
	python3 client/test_opcua.py

compare:
	python3 client/compare_protocols.py

sim: server-host
	build/host/$(PROGRAM) --sim --port $(PORT)

browse:    COMMAND = browse
read:      COMMAND = read --node '$(NODE)'
write:     COMMAND = write --node '$(NODE)' --value '$(VAL)'
call:      COMMAND = call --method fpga.invert_pattern
subscribe: COMMAND = subscribe --node '$(NODE)'

browse read write call subscribe:
	$(REQUIRE_BOARD)
	python3 client/opcua_client.py --host '$(BOARD)' --port $(PORT) $(COMMAND)

pubsub-listen:
	python3 client/opcua_client.py pubsub-listen
