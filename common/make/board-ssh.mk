# common/make/board-ssh.mk — install a program on the running board over SSH.
#
#   $(call BOARD_INSTALL,<board>,<local file>,<program name>,<shell commands before>,<shell commands after>)
#
# <board> is an address or `auto`: see common/scripts/board-ssh.sh. The file goes
# through the SSH connection itself: Dropbear on the board has no SFTP server, which a
# current scp needs. It is first written to /tmp and then moved, because a running
# program cannot be overwritten.

BOARD_SSH = $(REPO_ROOT)/common/scripts/board-ssh.sh

define BOARD_INSTALL
@test -n '$(1)' || { echo "Error: the address of the board is missing; see 'make help'" >&2; exit 1; }
@echo "Copying $(3) to $(1)..."
@$(BOARD_SSH) 'root@$(1)' 'cat > /tmp/$(3) && chmod +x /tmp/$(3)' < $(2)
@echo "Restarting $(3)..."
@$(BOARD_SSH) 'root@$(1)' '$(4); mv /tmp/$(3) /usr/bin/$(3) && $(5)'
@echo "Done: the new $(3) runs on the board."
endef
