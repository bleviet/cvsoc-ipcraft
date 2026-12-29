# hdl.mk - phases without a processor.
#
#   make              compile the design and check the timing
#   make program-sof  load it into the FPGA

QUARTUS_SUPPORTED ?= 23.1 25.1
QUARTUS_DEFAULT   ?= 23.1
HDL_CHOICE         = vhdl systemverilog

.DEFAULT_GOAL := all
.PHONY: all

include $(dir $(lastword $(MAKEFILE_LIST)))fpga.mk

all: compile check_timing
