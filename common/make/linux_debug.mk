# linux_debug.mk - debug a Linux program on the running board with GDB.
#
# Included by linux.mk and by 18_gige_camera. VS Code uses it, see
# docs/howto_debug_in_vscode.md. In two terminals:
#   make debug-server [BOARD=<ip>] [PROGRAM=<name>] [ARGS="<arguments>"]
#   make debug [PROGRAM=<name>]
#
# Without BOARD it looks for a board on a network cable of the Windows PC. The
# program gets a build of its own, without optimization, in build/debug/. On the board
# everything is in /tmp, so a restart removes it. The board needs your SSH key.

DEBUG_PORT    ?= 2346
DEBUG_CFLAGS  ?= -g -O0 -Wall -Wextra
DEBUG_LDFLAGS ?=
PROGRAM       ?= $(firstword $(PROGRAMS))
ARGS          ?=

GDBSERVER_IMAGE = cvsoc/gdbserver:14.2
GDBSERVER       = $(REPO_ROOT)/.buildroot/gdbserver-14.2/gdbserver

.PHONY: debug-build debug-server debug

# A static program for all images. Building it takes about two minutes, once.
$(GDBSERVER):
	docker build -t $(GDBSERVER_IMAGE) -f $(REPO_ROOT)/common/docker/Dockerfile.gdbserver $(REPO_ROOT)/common/docker
	mkdir -p $(@D)
	docker run --rm $(GDBSERVER_IMAGE) > $@.partial
	chmod +x $@.partial
	mv $@.partial $@

debug-build:
	$(call SWTOOL,make -C software/$(PROGRAM) CC=arm-linux-gnueabihf-gcc CFLAGS="$(DEBUG_CFLAGS)" \
	  LDFLAGS="$(DEBUG_LDFLAGS)" OUT=/work/$(PROJECT_NAME)/build/debug)

# One SSH connection copies the files, a second one runs the program and carries GDB.
debug-server: debug-build $(GDBSERVER)
	@board=$$($(BOARD_SSH) --address '$(or $(BOARD),auto)') || exit 1; \
	echo "Copying $(PROGRAM) to $$board..."; \
	tar -cf - -C $(CURDIR)/build/debug $(PROGRAM) -C $(dir $(GDBSERVER)) gdbserver \
	  -C $(REPO_ROOT)/common/scripts debug-on-board.sh | \
	  $(BOARD_SSH) "root@$$board" 'mkdir -p /tmp/debug && tar -xf - -C /tmp/debug' && \
	$(BOARD_SSH) -tt -o ExitOnForwardFailure=yes -L $(DEBUG_PORT):localhost:$(DEBUG_PORT) "root@$$board" \
	  '/tmp/debug/debug-on-board.sh $(DEBUG_PORT) /tmp/debug/$(PROGRAM) $(ARGS)'

debug:
	$(call SWTOOL_GDB,arm-none-eabi-gdb -ex "target remote localhost:$(DEBUG_PORT)" -ex "break main" \
	  -ex continue build/debug/$(PROGRAM))
