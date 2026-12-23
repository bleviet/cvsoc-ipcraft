# fpga-mgr-load - kernel module that loads a design into the FPGA

FPGA_MGR_LOAD_VERSION = 1.0
FPGA_MGR_LOAD_SITE = $(BR2_EXTERNAL_DE10_NANO_PATH)/../software/linux/fpga_load
FPGA_MGR_LOAD_SITE_METHOD = local
FPGA_MGR_LOAD_LICENSE = GPL-2.0

$(eval $(kernel-module))
$(eval $(generic-package))
