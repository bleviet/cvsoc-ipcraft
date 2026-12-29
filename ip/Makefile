# Makefile of the IP library: generate, check and simulate the cores.
#
#   make list                  the cores and their versions
#   make generate [CORE=name]  regenerate everything that is derived from the YAML
#   make verify   [CORE=name]  check that the generated files are up to date
#   make test     [CORE=name]  run the cocotb tests with GHDL
#                             (WAVES=1 or WAVES=ghw,vcd also writes waveforms to .sim/<core>/)
#   make render   [CORE=name]  draw the symbol of each core to docs/images/
#
# `generate` stops when a register layout changed. Raise `version` in the .ip.yml
# and record it with POLICY=adopt, or, before a release, use POLICY=overwrite.

# ip_sv/Makefile includes this file for the SystemVerilog variants of the cores.

SHELL := bash

HDL_LANG ?= vhdl
TESTS    ?= testing $(CORES)
IPCRAFT  ?= ipcraft
# The command line does not search the workspace for scaffold packs, so name the
# folder of the pack that the .ip.yml of core $$c selects.
PACK    := $(abspath ../.vscode/ipcraft/packs)/$$(sed -n 's/^scaffold_pack: *//p' $$c/$$c.ip.yml)
VENV    := $(abspath ../.venv)
POLICY  ?=

# Every folder with an .ip.yml, unless CORE names one or more.
ALL_CORES := $(sort $(patsubst %/,%,$(dir $(wildcard */*.ip.yml))))
CORES     := $(if $(CORE),$(CORE),$(ALL_CORES))

FLAGS := --target quartus --lang $(HDL_LANG) --pack $(PACK)

.PHONY: list generate verify test render

list:
	@for c in $(ALL_CORES); do \
	  printf '%-17s %-8s %s\n' $$c \
	    "$$(sed -n 's/^  version: *//p' $$c/$$c.ip.yml | head -1)" \
	    "$$(sed -n 's/^description: *//p' $$c/$$c.ip.yml | head -1)"; \
	done

generate:
	@for c in $(CORES); do \
	  out=$$($(IPCRAFT) generate $$c/$$c.ip.yml $(FLAGS) \
	    $(if $(POLICY),--register-set-policy $(POLICY)) 2>&1) \
	    || { echo "FAILED      $$c"; echo "$$out" | grep -v INFO; exit 1; }; \
	  echo "generated   $$c"; echo "$$out" | grep '^Register set' || true; \
	done

verify:
	@status=0; for c in $(CORES); do \
	  if out=$$($(IPCRAFT) verify $$c/$$c.ip.yml $$c $(FLAGS) 2>&1); then \
	    echo "up to date  $$c"; \
	  else \
	    echo "STALE       $$c"; echo "$$out" | grep -v INFO; status=1; \
	  fi; \
	done; exit $$status

$(VENV)/.ready: ../ip/requirements.txt
	uv venv -q --seed --allow-existing $(VENV) 2>/dev/null || python3 -m venv $(VENV)
	$(VENV)/bin/python -m pip install -q -r $<
	touch $@

test: $(VENV)/.ready
	@PATH="$(VENV)/bin:$$PATH" pytest -q -n auto --dist worksteal $(TESTS)

render:
	@set -e; for c in $(CORES); do \
	  $(IPCRAFT) render $$c/$$c.ip.yml --out ../docs/images/$$c.svg --no-grid 2>&1 | grep -v INFO; \
	done
