# fpga.mk - from the cores and the Platform Designer system to the .sof.
#
# Included by hdl.mk, nios2.mk, niosv.mk, hps_system.mk and linux.mk. A phase sets:
#   PHASE    name of its folder
#   CORES    the IPCraft cores from ip/ that it uses
#   SYSTEM   name of its Platform Designer system, made by qsys/system.tcl (optional)
#   HARDWARE folder of another phase, if this one uses the design of that phase
#            and has only software of its own (optional)
# and has project.tcl, which lists what goes into the Quartus project.
# Everything that is generated goes to build/.
#
#   make ... HDL=systemverilog   use the SystemVerilog variants of the cores (ip_sv/)
#                                and build in build-sv/; only phases with HDL_CHOICE

PROJECT_NAME  = $(PHASE)
REVISION_NAME = de10_nano
HARDWARE     ?= .
SOF           = $(HARDWARE)/$(FPGA_BUILD)/$(REVISION_NAME).sof
SOPCINFO      = $(HARDWARE)/$(FPGA_BUILD)/$(SYSTEM).sopcinfo

include $(dir $(lastword $(MAKEFILE_LIST)))quartus.mk

HDL_CHOICE ?= vhdl
ifeq ($(filter $(HDL),$(HDL_CHOICE)),)
  $(error $(PHASE) cannot be built with HDL=$(HDL), only with: $(HDL_CHOICE))
endif

QSYS_LANG ?= VHDL
COMMA     := ,
EMPTY     :=
SPACE     := $(EMPTY) $(EMPTY)

# Platform Designer finds a core by the _hw.tcl that IPCraft generates. Only the
# cores in CORES are visible, so a phase cannot use one that it does not name.
# The $ at the end stands for Altera's own components.
# A core without a SystemVerilog variant is used in VHDL.
CORE_DIR    = $(if $(filter systemverilog,$(HDL)),$(if $(wildcard ../ip_sv/$(1)/),ip_sv,ip),ip)/$(1)
CORE_PATHS  = $(foreach c,$(CORES),$(QROOT)/$(call CORE_DIR,$(c))/altera/*_hw.tcl)
SEARCH_PATH = --search-path="$(subst $(SPACE),$(COMMA),$(strip $(CORE_PATHS))),$$"

CORE_FILES   = $(foreach c,$(CORES),$(wildcard $(addprefix ../$(call CORE_DIR,$(c))/,rtl/*.vhd rtl/*.sv altera/*_hw.tcl)))
SYSTEM_STAMP = $(if $(SYSTEM),$(FPGA_BUILD)/$(SYSTEM).stamp)

.PHONY: system project compile check_timing rbf program-sof clean

compile: $(SOF)

ifneq ($(HARDWARE),.)

# The Makefile of the other phase knows whether its files are up to date.
.PHONY: hardware
hardware:
	$(MAKE) -C $(HARDWARE) compile
$(SOF) $(SOPCINFO): hardware ;

check_timing:
	$(MAKE) -C $(HARDWARE) check_timing

else

system: $(SYSTEM_STAMP)

ifneq ($(SYSTEM),)
$(SYSTEM_STAMP): qsys/system.tcl $(wildcard ../common/qsys/*.tcl) $(CORE_FILES)
	$(call QTOOL, \
	  qsys-script --script=../qsys/system.tcl $(SEARCH_PATH) && \
	  qsys-generate $(SYSTEM).qsys --synthesis=$(QSYS_LANG) \
	    --output-directory=$(SYSTEM) $(SEARCH_PATH))
	$(AFTER_SYSTEM)
	@touch $@
$(SOPCINFO): $(SYSTEM_STAMP) ;
endif

project: $(SYSTEM_STAMP)
	$(call QTOOL,quartus_sh -t ../project.tcl)

# Without the license of a core Quartus writes no .sof, gives only a warning and
# reports success.
NO_SOF = echo "Error: Quartus wrote no $(REVISION_NAME).sof. A core in the design has no license:" >&2; \
         grep -h "Unlicensed IP" $(FPGA_BUILD)/*.asm.rpt >&2; \
         echo "See docs/howto_install_the_tools.md, \"License for the Nios V\"." >&2

COMPILE_FLOW ?= quartus_sh --flow compile $(PROJECT_NAME) -c $(REVISION_NAME)

$(SOF): $(SYSTEM_STAMP) project.tcl $(wildcard hdl/* *.sdc ../common/board/de10_nano/*) $(CORE_FILES)
	$(call QTOOL,quartus_sh -t ../project.tcl && $(COMPILE_FLOW))
	@test -f $@ || { $(NO_SOF); exit 1; }

check_timing: $(SOF)
	$(call QTOOL,python3 ../../common/scripts/check_timing_slacks.py $(REVISION_NAME).sta.rpt)

endif

# The design as Linux loads it into the FPGA. The switches of the DE10-Nano
# (MSEL) are set for compressed files.
RBF = $(FPGA_BUILD)/$(REVISION_NAME).rbf

rbf: $(RBF)
$(RBF): $(SOF)
	$(call QTOOL,quartus_cpf -c --option=bitstream_compression=on ../$(SOF) $(@F))

PROGRAM_RECIPE ?= $(QUARTUS_PROGRAM)

program-sof: usb-ready $(SOF)
	$(PROGRAM_RECIPE)

clean:
	rm -rf $(FPGA_BUILD)
