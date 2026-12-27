# opcua_server: see opcua_server.c. The libraries come from ../libraries.

PROGRAM = opcua_server
SOURCES = opcua_server.c led_nodes.c update_nodes.c nodes.c access.c identity.c \
          users.c upload.c json_text.c $(UPDATE)/update_service.c
CORES   = led_controller

# Folder with the sources of the libraries, and the one with libopcua.a for this processor
LIBRARIES ?= ../../build/libraries
LIBRARY_OUT ?= $(LIBRARIES)/host

UPDATE = $(REPO_ROOT)/common/software/firmware_update
INCLUDES = -I$(UPDATE) -isystem $(LIBRARIES)/open62541 -isystem $(LIBRARIES)/mbedtls/include
# For versions that are packed as updates: SERVER_VERSION, STARTUP_PATTERN, CRASH=1
VERSION_FLAGS = $(if $(SERVER_VERSION),'-DSERVER_VERSION="$(SERVER_VERSION)"') \
                $(if $(STARTUP_PATTERN),-DSTARTUP_PATTERN=$(STARTUP_PATTERN)) $(if $(CRASH),-DCRASH)
# If there is an error in the program after all, these make it harder to use.
HARDENING = -fstack-protector-strong -D_FORTIFY_SOURCE=2 -fPIE
PROGRAM_CPPFLAGS = $(INCLUDES) $(VERSION_FLAGS) $(HARDENING)
override LDFLAGS += -pie -Wl,-z,relro,-z,now
LDLIBS = $(LIBRARY_OUT)/libopcua.a

include $(or $(REPO_ROOT),../../..)/common/software/linux/program.mk

$(OUT)/$(PROGRAM): $(LIBRARY_OUT)/libopcua.a $(UPDATE)/update_service.h

$(LIBRARY_OUT)/libopcua.a:
	@echo "The libraries are missing: start with make in the folder of the phase" >&2; exit 1

# Tests of the parts that know nothing about OPC UA, with checks of every memory access
.PHONY: check
check: $(OUT)/test_parts
	$(OUT)/test_parts

$(OUT)/test_parts: test_parts.c users.c upload.c json_text.c users.h upload.h json_text.h $(LIBRARY_OUT)/libopcua.a
	mkdir -p $(OUT)
	$(CC) $(CPPFLAGS) $(CFLAGS) -fsanitize=address,undefined -o $@ $(filter %.c,$^) $(LIBRARY_OUT)/libopcua.a
