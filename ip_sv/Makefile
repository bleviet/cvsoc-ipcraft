# Makefile of the SystemVerilog variants, see README.md.
#
#   make list                  the cores and their versions
#   make generate [CORE=name]  regenerate everything that is derived from the YAML
#   make verify   [CORE=name]  check that the generated files are up to date
#   make test     [CORE=name]  run the cocotb tests of ip/ with Verilator
#                 [REFERENCE=1]  and compare with the VHDL cores

.DEFAULT_GOAL := list

HDL_LANG := systemverilog
export REFERENCE
TESTS     = test_cores.py $(if $(CORE),-k '$(CORE)')

include ../ip/Makefile
