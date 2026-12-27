# The two libraries of opcua_server: open62541 (OPC UA) and Mbed TLS (encryption).
#
#   make sources              download, check and prepare them; on the PC
#   make OUT=<dir> [CC=...]   compile them into <dir>/libopcua.a
#
# Buildroot has both, but in versions with known weaknesses: open62541 1.3.12 (fixed in
# 1.3.19 and 1.4.18: CISA advisory ICSA-26-211-08) and Mbed TLS 2.28, which gets no more
# corrections. For an update change the version here and the checksum in SHA256SUMS.

OPEN62541 = open62541-1.4.23
MBEDTLS   = mbedtls-3.6.8

SOURCES ?= $(abspath ../../build/libraries)
OUT     ?= $(SOURCES)/host
CC      ?= gcc
AR      ?= ar
CMAKE   ?= cmake

UA  = $(SOURCES)/open62541
TLS = $(SOURCES)/mbedtls
OBJ = $(OUT)/objects

.DEFAULT_GOAL := library
.PHONY: library sources
library: $(OUT)/libopcua.a
sources: $(UA)/open62541.c $(TLS)/library/aes.c

# ── Sources ──────────────────────────────────────────────────────────────────
$(SOURCES)/$(OPEN62541).tar.gz: URL = https://github.com/open62541/open62541/archive/refs/tags/v1.4.23.tar.gz
$(SOURCES)/$(MBEDTLS).tar.bz2:  URL = https://github.com/Mbed-TLS/mbedtls/releases/download/$(MBEDTLS)/$(MBEDTLS).tar.bz2

# The file gets its name only if its checksum is right.
$(SOURCES)/%.tar.gz $(SOURCES)/%.tar.bz2: | $(SOURCES)
	curl -fsSL -o $@.download '$(URL)'
	echo "$$(grep ' $(@F)$$' SHA256SUMS | cut -d' ' -f1)  $@.download" | sha256sum --check --quiet
	mv $@.download $@

$(SOURCES):
	mkdir -p $@

$(TLS)/library/aes.c: $(SOURCES)/$(MBEDTLS).tar.bz2
	mkdir -p $(TLS)
	tar -C $(TLS) --strip-components=1 -xf $<
	touch $@

# open62541 can put itself into one .c and one .h file. What is not used is left out: what
# is not there cannot be attacked.
$(UA)/open62541.c: $(SOURCES)/$(OPEN62541).tar.gz $(TLS)/library/aes.c
	tar -C $(SOURCES) -xf $<
	$(CMAKE) -S $(SOURCES)/$(OPEN62541) -B $(UA) -DCMAKE_BUILD_TYPE=Release \
	  -DOPEN62541_VERSION=v1.4.23 -DGIT_EXECUTABLE=NO \
	  -DUA_ENABLE_AMALGAMATION=ON -DUA_NAMESPACE_ZERO=REDUCED -DUA_ENABLE_ENCRYPTION=MBEDTLS \
	  -DUA_ENABLE_PUBSUB=OFF -DUA_ENABLE_PUBSUB_INFORMATIONMODEL=OFF -DUA_ENABLE_DISCOVERY=OFF \
	  -DUA_ENABLE_HISTORIZING=OFF -DUA_ENABLE_NODEMANAGEMENT=OFF -DUA_ENABLE_DIAGNOSTICS=OFF \
	  -DMBEDTLS_INCLUDE_DIRS=$(TLS)/include -DMBEDTLS_LIBRARY=none -DMBEDX509_LIBRARY=none \
	  -DMBEDCRYPTO_LIBRARY=none > $(SOURCES)/cmake.log || { cat $(SOURCES)/cmake.log >&2; exit 1; }
	$(CMAKE) --build $(UA) --target open62541-amalgamation-source open62541-amalgamation-header >> $(SOURCES)/cmake.log
	touch $@

# ── Library ──────────────────────────────────────────────────────────────────
OBJECTS = $(OBJ)/open62541.o $(patsubst $(TLS)/library/%.c,$(OBJ)/%.o,$(sort $(wildcard $(TLS)/library/*.c)))
FLAGS   = -O2 -fPIC -fstack-protector-strong -D_FORTIFY_SOURCE=2 -w

$(OUT)/libopcua.a: $(OBJECTS)
	rm -f $@
	$(AR) rcs $@ $^

$(OBJ)/open62541.o: $(UA)/open62541.c | $(OBJ)
	$(CC) $(FLAGS) -std=gnu99 -I$(UA) -I$(TLS)/include -c -o $@ $<

$(OBJ)/%.o: $(TLS)/library/%.c | $(OBJ)
	$(CC) $(FLAGS) -I$(TLS)/include -I$(TLS)/library -c -o $@ $<

$(OBJ):
	mkdir -p $@
