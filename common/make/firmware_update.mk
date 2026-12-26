# firmware_update.mk - signed updates (common/software/firmware_update).
#
#   $(PACK_UPDATE) <options>   make a package: common/software/firmware_update/pack.py
#   $(UPDATE_KEY)              the private key that signs; made at the first use
#   build/update_key.json      its public half, for the board
#   make test-update-library   its tests
#
# The key is not in build/: `make clean` must not delete it, because a board accepts only
# updates that the key it knows has signed. For a product keep the key somewhere safe:
#   make ... UPDATE_KEY=<file>

UPDATE_LIBRARY = $(REPO_ROOT)/common/software/firmware_update
UPDATE_KEY    ?= $(REPO_ROOT)/.keys/update.pem
PACK_UPDATE    = python3 $(UPDATE_LIBRARY)/pack.py

export PYTHONPATH := $(REPO_ROOT)/common/software$(if $(PYTHONPATH),:$(PYTHONPATH))

.PHONY: test-update-library

$(UPDATE_KEY):
	$(PACK_UPDATE) key '$@'

build/update_key.json: $(UPDATE_KEY)
	mkdir -p build
	$(PACK_UPDATE) public '$(UPDATE_KEY)' $@

test-update-library:
	python3 $(UPDATE_LIBRARY)/test_firmware_update.py
