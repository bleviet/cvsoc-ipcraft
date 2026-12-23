# led-server - set and read the LEDs of the FPGA over the network

LED_SERVER_VERSION = 1.0
LED_SERVER_SITE = $(BR2_EXTERNAL_ETHERNET_LED_PATH)/../software
LED_SERVER_SITE_METHOD = local
LED_SERVER_LICENSE = MIT

LED_SERVER_PROGRAMS = led_server led_server_pb

define LED_SERVER_BUILD_CMDS
	$(foreach p,$(LED_SERVER_PROGRAMS),\
		$(MAKE) $(TARGET_CONFIGURE_OPTS) REPO_ROOT=$(BR2_EXTERNAL_DE10_NANO_PATH)/../.. -C $(@D)/$(p)
	)
endef

define LED_SERVER_INSTALL_TARGET_CMDS
	$(foreach p,$(LED_SERVER_PROGRAMS),\
		$(INSTALL) -D -m 0755 $(@D)/$(p)/$(p) $(TARGET_DIR)/usr/bin/$(p)
	)
endef

$(eval $(generic-package))
