PHASE    := 14_ddr3_hps_test
# The design is that of phase 05: the DDR3 controller is part of every HPS system.
HARDWARE := ../05_hps_led
CORES    := led_controller
APP      := ddr3_hps_test

# Needs an SD card with U-Boot in the board: it sets up the DDR3.
RUN_FROM := ddr3

include ../common/make/hps.mk
