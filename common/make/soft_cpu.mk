# soft_cpu.mk - what nios2.mk and niosv.mk have in common.
#
#   make               compile the design, check the timing, build the firmware
#   make program-sof   load the design into the FPGA
#   make download-elf  load the firmware and start it
#   make terminal      show what the firmware prints (Ctrl+C to leave)
#   make gdb-server    debug: run this in one terminal ...
#   make gdb           ... and this in a second one (gdb-tui: with source view)
#                      GDB_ONCE=1: the server of the Nios II ends with the first GDB (for VS Code)
#
# A phase sets APP, the name of its firmware. The sources are in software/app/.

BSP_DIR     = build/bsp
APP_SOURCES = $(wildcard software/app/*.c software/app/*.cpp)
APP_HEADERS = $(wildcard software/app/*.h software/app/*.hpp ../ip/*/sw/*.h \
                ../common/software/niosv_shell/*.hpp)
GDB_SCRIPT ?= $(firstword $(wildcard scripts/*.gdb))
GDB_PORT   ?= 2345

# Where the compiler finds the drivers of the cores (those with registers have one).
APP_INCLUDES = $(foreach c,$(CORES),$(if $(wildcard ../ip/$(c)/sw),$(QROOT)/ip/$(c)/sw))

.DEFAULT_GOAL := all
.PHONY: all bsp app download-elf terminal gdb-server gdb gdb-tui

include $(dir $(lastword $(MAKEFILE_LIST)))fpga.mk

bsp: $(BSP_DIR)/system.h
app: $(ELF)

all: compile check_timing app

download-elf: usb-ready $(ELF)
	$(call JTAG_RUN,$(TOOL_ENV) $(DOWNLOAD) $(ELF))

terminal: usb-ready
	$(call JTAG_RUN,$(TOOL_ENV) $(TERMINAL))

gdb-server: usb-ready
	$(call JTAG_RUN,$(TOOL_ENV) $(GDB_SERVER),-p $(GDB_PORT):$(GDB_PORT))

gdb gdb-tui: $(ELF)
	$(call QTOOL_GDB,$(TOOL_ENV) $(GDB) $(if $(filter gdb-tui,$@),-tui) \
	  -ex "set pagination off" -x ../$(GDB_SCRIPT) ../$(ELF))
