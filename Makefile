# What concerns all phases. Each phase is built in its own folder.
#
#   make            this list
#   make phases     all phases, with their FPGA design and cores
#   make verify     check that the generated files of the cores are up to date
#   make test-ip    simulate the cores
#   make test       tests of the network phases on this PC
#   make compare PHASE=15 [DIFF=1]   this phase with and without IPCraft (needs cvsoc)
#   make intellisense   tell VS Code how the C programs are compiled

.DEFAULT_GOAL := help
.PHONY: help phases verify test-ip test compare intellisense

help:
	@sed -n 's/^#   //p' Makefile

phases:
	@for m in [0-9]*/Makefile; do \
	  d=$${m%/Makefile}; \
	  hw=$$(sed -n 's/^HARDWARE *:= *..\///p' $$m); \
	  cores=$$(sed -n 's/^CORES *:= *//p' $$m); \
	  case $$m in 1[0-267]_*) hw=05_hps_led; cores=led_controller;; esac; \
	  printf '%-22s %-22s %s\n' $$d "$${hw:-own design}" "$$cores"; \
	done

verify test-ip:
	$(MAKE) -C ip $(if $(filter verify,$@),verify,test)
	$(MAKE) -C ip_sv $(if $(filter verify,$@),verify,test)

TESTED = 11_ethernet_hps_led 16_field_update 17_opcua_hps_led 18_gige_camera 19_opcua_secure_update
test:
	@set -e; for p in $(TESTED); do $(MAKE) -C $$p test; done

CVSOC ?= ../cvsoc
compare:
	@test -n '$(PHASE)' || { echo "Name the phase: make compare PHASE=15" >&2; exit 1; }
	@common/scripts/compare.py '$(PHASE)' --cvsoc '$(CVSOC)' $(if $(DIFF),--diff)

intellisense:
	@common/scripts/compile_commands.py
