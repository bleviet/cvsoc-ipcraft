# nios2.mk - phases with a Nios II processor. See soft_cpu.mk for the targets.
#
# Nios II needs Quartus 23.1: Altera removed the processor from later versions.

QUARTUS_SUPPORTED ?= 23.1
QUARTUS_DEFAULT   ?= 23.1

SYSTEM     ?= nios2_system
ELF         = build/app/$(APP).elf
DOWNLOAD    = nios2-download -g
TERMINAL    = nios2-terminal
GDB_SERVER  = nios2-gdb-server --tcpport $(GDB_PORT) $(if $(GDB_ONCE),,--tcppersist) --tcpdebug
GDB         = nios2-elf-gdb

include $(dir $(lastword $(MAKEFILE_LIST)))soft_cpu.mk

NIOS2EDS = $(if $(QUARTUS_HOME),$(QUARTUS_HOME)/nios2eds,/opt/intelFPGA/nios2eds)

$(BSP_DIR)/system.h: $(SOPCINFO)
	$(call QTOOL, \
	  mkdir -p bsp && \
	  nios2-bsp-create-settings --type hal --cpu-name cpu \
	    --sopc ../$(SOPCINFO) --settings bsp/settings.bsp --bsp-dir bsp \
	    --script $(NIOS2EDS)/sdk2/bin/bsp-set-defaults.tcl && \
	  $(MAKE) -C bsp WINDOWS_EXE=)
	@touch $@

NIOS2_CFLAGS = -Os -g -Wall -Wextra -mno-hw-div -mno-hw-mul \
               -DALT_SINGLE_THREADED=1 -DNIOS2 \
               -Ibsp -Ibsp/HAL/inc -Ibsp/drivers/inc $(addprefix -I,$(APP_INCLUDES))

# For IntelliSense, see common/scripts/compile_commands.py: compiler|folder|flags|sources
.PHONY: compile-flags
compile-flags:
	@echo 'nios2-elf-gcc|build|$(NIOS2_CFLAGS)|$(addprefix ../,$(APP_SOURCES))'

# -msys-crt0 is the start code of the HAL. That of the compiler neither copies the
# initial values of variables nor switches interrupts on.
$(ELF): $(APP_SOURCES) $(APP_HEADERS) $(BSP_DIR)/system.h
	$(call QTOOL, \
	  mkdir -p app && \
	  nios2-elf-gcc $(NIOS2_CFLAGS) $(addprefix ../,$(APP_SOURCES)) -o ../$@ \
	    -Tbsp/linker.x -Lbsp -msys-crt0=bsp/obj/HAL/src/crt0.o -msys-lib=hal_bsp -Wl$(COMMA)--gc-sections && \
	  nios2-elf-size ../$@)
