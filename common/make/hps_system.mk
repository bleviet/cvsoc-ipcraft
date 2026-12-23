# hps_system.mk - the FPGA design of a phase with the HPS in its system.
#
# Included by hps.mk (bare-metal programs) and by phases whose programs run on
# the Linux of another phase. See fpga.mk for the targets and variables.

QUARTUS_SUPPORTED ?= 23.1 25.1
QUARTUS_DEFAULT   ?= 23.1

SYSTEM    ?= hps_system
QSYS_LANG  = VERILOG

# The pins of the DDR3 controller are assigned by a script that needs the result
# of a first synthesis. So this is not `quartus_sh --flow compile`.
QUARTUS_ARGS = --read_settings_files=on --write_settings_files=off $(PROJECT_NAME) -c $(REVISION_NAME)
COMPILE_FLOW = quartus_map $(QUARTUS_ARGS) && \
  quartus_sta -t $(SYSTEM)/synthesis/submodules/hps_sdram_p0_pin_assignments.tcl $(REVISION_NAME) && \
  quartus_map $(QUARTUS_ARGS) && \
  quartus_fit $(QUARTUS_ARGS) && \
  quartus_asm $(QUARTUS_ARGS) && \
  quartus_sta $(PROJECT_NAME) -c $(REVISION_NAME)

# Correct a mistake in the DDR3 files that Platform Designer generates.
AFTER_SYSTEM = $(call QTOOL,python3 ../../common/scripts/patch_oct.py \
  $(SYSTEM)/synthesis/submodules/altdq_dqs2_acv_connect_to_hard_phy_cyclonev.sv)

PROGRAM_RECIPE = $(QUARTUS_PROGRAM_HPS)

include $(dir $(lastword $(MAKEFILE_LIST)))fpga.mk
