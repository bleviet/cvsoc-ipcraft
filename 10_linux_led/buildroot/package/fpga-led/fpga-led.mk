# fpga-led - show patterns on the LEDs of the FPGA

FPGA_LED_VERSION = 1.0
FPGA_LED_SITE = $(BR2_EXTERNAL_LINUX_LED_PATH)/../software/fpga_led
FPGA_LED_SITE_METHOD = local
FPGA_LED_LICENSE = MIT

define FPGA_LED_BUILD_CMDS
	$(MAKE) $(TARGET_CONFIGURE_OPTS) REPO_ROOT=$(BR2_EXTERNAL_DE10_NANO_PATH)/../.. -C $(@D)
endef

define FPGA_LED_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/fpga_led $(TARGET_DIR)/usr/bin/fpga_led
	$(INSTALL) -D -m 0755 $(@D)/fpga_led.py $(TARGET_DIR)/usr/bin/fpga_led.py
endef

$(eval $(generic-package))
