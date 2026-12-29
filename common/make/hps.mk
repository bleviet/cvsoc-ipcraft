# hps.mk - phases with a bare-metal program on the ARM cores (HPS).
#
#   make               compile the design, check the timing, build the program
#   make program-sof   load the design into the FPGA
#   make download-elf  load the program over JTAG and start it
#   make test-registers  test the registers of the cores while the program runs; stops it
#   make deploy-elf    copy the program to a board that runs Linux
#   make gdb-server    debug: run this in one terminal ...
#   make gdb           ... and this in a second one (gdb-tui: with source view)
#                      GDB_ONCE=1: the server ends with the first GDB (for VS Code)
#
# A phase sets APP, the name of its program, and RUN_FROM: ocram (the on-chip RAM)
# or ddr3, which needs an SD card with U-Boot in the board. The sources are in
# software/app/, the start-up code and helpers in common/software/hps/.

HDL_CHOICE = vhdl systemverilog
RUN_FROM  ?= ocram
GDB_PORT  ?= 3333
HPS_IP    ?= 192.168.1.100
HPS_USER  ?= root

ELF = build/app/$(APP).elf
BIN = build/app/$(APP).bin

.DEFAULT_GOAL := all
.PHONY: all app download-elf test-registers deploy-elf gdb-server gdb gdb-tui compile-flags

include $(dir $(lastword $(MAKEFILE_LIST)))hps_system.mk

all: compile check_timing app
app: $(ELF)

ARM_CC   ?= arm-linux-gnueabihf-
HPS_LIB   = ../common/software/hps
# The floating-point unit is off after a reset, so the program must not use its
# registers. libgcc has the division, which the Cortex-A9 lacks.
ARM_FLAGS = -mcpu=cortex-a9 -mfpu=neon -mgeneral-regs-only -ffreestanding -nostdlib -Os -g \
            -Wall -Wextra -ffunction-sections -Wl,--gc-sections,--build-id=none \
            -I$(HPS_LIB) $(foreach c,$(CORES),-I../ip/$(c)/sw)
APP_SOURCES = $(wildcard software/app/*.c)

$(ELF): $(APP_SOURCES) $(wildcard software/app/*.h $(HPS_LIB)/* ../ip/*/sw/*.h)
	$(call SWTOOL, \
	  mkdir -p build/app && \
	  $(ARM_CC)gcc $(ARM_FLAGS) -L$(HPS_LIB) -T $(RUN_FROM).ld \
	    $(HPS_LIB)/startup.S $(HPS_LIB)/hps.c $(HPS_LIB)/gic.c $(APP_SOURCES) -lgcc -o $@ && \
	  $(ARM_CC)objcopy -O binary $@ $(BIN) && \
	  $(ARM_CC)size $@)

# For IntelliSense, see common/scripts/compile_commands.py: compiler|folder|flags|sources
compile-flags:
	@echo '$(ARM_CC)gcc|.|$(ARM_FLAGS)|$(HPS_LIB)/hps.c $(HPS_LIB)/gic.c $(APP_SOURCES)'

# What hps_restart.tcl waits for in the boot loader, and where the program goes.
ifeq ($(RUN_FROM),ddr3)
  RESTART_WHEN = ddr3
  LOAD_ADDRESS = 0x00100000
else
  RESTART_WHEN = clocks
  LOAD_ADDRESS = 0xFFFF0000
endif

# Restarts the HPS and stops it early in its boot, so this also works while Linux
# runs from an SD card.
download-elf: usb-ready $(ELF)
	$(HPS_OPENOCD) \
	  -c "init" \
	  -c "hps_restart $(RESTART_WHEN)" \
	  -c "load_image $(BIN) $(LOAD_ADDRESS) bin" \
	  -c "arm mcr 15 0 7 5 0 0" \
	  -c "resume $(LOAD_ADDRESS)" \
	  -c "shutdown"
	@echo "$(APP) is running."

test-registers: usb-ready
	@$(REPO_ROOT)/common/scripts/board_registers.py $(PHASE) $(HPS_OPENOCD)

deploy-elf: $(ELF)
	scp $(ELF) $(BIN) $(HPS_USER)@$(HPS_IP):/tmp/

gdb-server: usb-ready
	$(HPS_OPENOCD) $(if $(GDB_ONCE),-c "fpgasoc.cpu.0 configure -event gdb-detach shutdown") \
	  -c "gdb_port $(GDB_PORT)" -c "init" -c "hps_restart $(RESTART_WHEN)" -c "echo {Ready for GDB}"

gdb gdb-tui: $(ELF)
	$(call SWTOOL_GDB,arm-none-eabi-gdb $(if $(filter gdb-tui,$@),-tui) \
	  -ex "set pagination off" -x $(firstword $(wildcard scripts/*.gdb)) $(ELF))
