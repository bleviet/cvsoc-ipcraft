# niosv.mk - phases with a Nios V/m processor. See soft_cpu.mk for the targets.
#
# Nios V/m needs Quartus 25.1. The firmware needs Altera's RISC-V tools as well,
# "RiscFree IDE for Altera FPGAs", a download of its own next to that of Quartus.
# Install them into the folder of Quartus.

QUARTUS_SUPPORTED ?= 25.1
QUARTUS_DEFAULT   ?= 25.1

SYSTEM           ?= niosv_system
CMAKE_BUILD_TYPE ?= Release
ELF         = build/app/build/$(APP).elf
DOWNLOAD    = niosv-download --go
TERMINAL    = juart-terminal
GDB_SERVER  = ash-riscv-gdb-server --auto-detect true --probe-type usb-blaster-2 \
                --gdb-port $(GDB_PORT)
GDB         = riscv32-unknown-elf-gdb -ex "set arch riscv:rv32"

include $(dir $(lastword $(MAKEFILE_LIST)))soft_cpu.mk

# The Docker image has these in its PATH.
ifeq ($(QUARTUS_RUNNER),local)
  RISCFREE = $(QUARTUS_HOME)/riscfree
  TOOL_ENV = export PATH="$(RISCFREE)/build_tools/bin:$(RISCFREE)/build_tools/cmake/bin:$(RISCFREE)/toolchain/riscv32-unknown-elf/bin:$(RISCFREE)/RiscFree:$(RISCFREE)/debugger/gdbserver-riscv:$$PATH";
endif

$(BSP_DIR)/system.h: $(SOPCINFO)
	$(call QTOOL,$(TOOL_ENV) \
	  mkdir -p bsp && \
	  niosv-bsp -c --type=hal --cpu-instance=cpu \
	    --sopcinfo=../$(SOPCINFO) --bsp-dir=bsp bsp/settings.bsp)
	@touch $@

NEED_COMPILER = command -v riscv32-unknown-elf-gcc >/dev/null || { \
  echo "The FPGA design is ready, but the firmware needs the RiscFree tools:" >&2; \
  echo "download \"RiscFree IDE for Altera FPGAs\" and install it into $(QUARTUS_HOME)" >&2; \
  exit 1; }

# niosv-app writes the CMakeLists.txt.
$(ELF): $(APP_SOURCES) $(APP_HEADERS) $(BSP_DIR)/system.h
	$(call QTOOL,$(TOOL_ENV) \
	  $(NEED_COMPILER) && \
	  mkdir -p app && \
	  niosv-app --bsp-dir=bsp --app-dir=app --elf-name=$(APP).elf \
	    --srcs=$(subst $(SPACE),$(COMMA),$(addprefix ../,$(APP_SOURCES))) \
	    --incs=$(subst $(SPACE),$(COMMA),$(strip $(APP_INCLUDES) $(QROOT)/common/software/niosv_shell)) && \
	  cmake -S app -B app/build -DCMAKE_BUILD_TYPE=$(CMAKE_BUILD_TYPE) && \
	  cmake --build app/build)
