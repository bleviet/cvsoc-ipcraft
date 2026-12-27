# opcua-server - the OPC UA server with encryption, and the user that it runs as

OPCUA_SERVER_VERSION = 1.0.0
OPCUA_SERVER_PHASE = $(BR2_EXTERNAL_OPCUA_UPDATE_PATH)/..
OPCUA_SERVER_SITE = $(OPCUA_SERVER_PHASE)/software
OPCUA_SERVER_SITE_METHOD = local
OPCUA_SERVER_LICENSE = MIT, MPL-2.0 (open62541), Apache-2.0 (Mbed TLS)

# The sources that `make -C software/libraries sources` has prepared
OPCUA_SERVER_LIBRARIES = $(OPCUA_SERVER_PHASE)/build/libraries

define OPCUA_SERVER_BUILD_CMDS
	$(MAKE) -C $(@D)/libraries library CC="$(TARGET_CC)" AR="$(TARGET_AR)" \
		SOURCES=$(OPCUA_SERVER_LIBRARIES) OUT=$(@D)/arm
	$(MAKE) $(TARGET_CONFIGURE_OPTS) REPO_ROOT=$(BR2_EXTERNAL_DE10_NANO_PATH)/../.. \
		LIBRARIES=$(OPCUA_SERVER_LIBRARIES) LIBRARY_OUT=$(@D)/arm -C $(@D)/opcua_server
endef

# first-slot.sh moves it into the first slot.
define OPCUA_SERVER_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/opcua_server/opcua_server $(TARGET_DIR)/opt/opcua/opcua_server
endef

define OPCUA_SERVER_USERS
	opcua -1 opcua -1 * - - - OPC UA server
endef

$(eval $(generic-package))
