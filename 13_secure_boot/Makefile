# Encrypt the FPGA design and sign the Linux system.
#
#   make               everything below
#   make keys          generate the AES key for the FPGA and the RSA key pair
#   make encrypt       encrypt the design of 05_hps_led
#   make sign_fit      pack kernel, device tree and design of 10_linux_led into
#                      one file, sign it and check the signature
#
# These are development keys: they are in build/, and `make clean` deletes them.

PHASE    := 13_secure_boot
HARDWARE := ../05_hps_led

QUARTUS_SUPPORTED ?= 23.1 25.1
QUARTUS_DEFAULT   ?= 23.1

.DEFAULT_GOAL := all
.PHONY: all keys encrypt sign_fit

include ../common/make/fpga.mk

all: encrypt sign_fit

# ── Keys ─────────────────────────────────────────────────────────────────────
AES_KEY    = build/keys/aes.key
AES_KEY_ID = dev_key_1
RSA_KEY    = build/keys/dev_key.key

keys: $(AES_KEY) $(RSA_KEY)
$(AES_KEY):
	bash scripts/generate_aes_key.sh $@ $(AES_KEY_ID)
$(RSA_KEY):
	bash scripts/generate_rsa_keys.sh $@

# ── FPGA design ──────────────────────────────────────────────────────────────
ENCRYPTED_RBF = build/de10_nano_encrypted.rbf

encrypt: $(ENCRYPTED_RBF)
$(ENCRYPTED_RBF): $(AES_KEY) $(SOF) scripts/encrypt_bitstream.sh
	$(call QTOOL,bash ../scripts/encrypt_bitstream.sh \
	  ../$(AES_KEY) $(AES_KEY_ID) ../$(SOF) $(@F))

# ── Linux ────────────────────────────────────────────────────────────────────
LINUX        = ../10_linux_led
LINUX_IMAGES = $(addprefix $(LINUX)/build/buildroot/images/,zImage de10_nano.dtb de10_nano.rbf)
SIGNED_FIT   = build/linux_signed.itb
# The build of U-Boot includes the tools that make and check signed images.
UBOOT        = $(LINUX)/build/buildroot/build/uboot-2*

$(LINUX_IMAGES):
	@echo "$@ is missing: building $(LINUX), about half an hour the first time."
	$(MAKE) -C $(LINUX) buildroot

sign_fit: $(SIGNED_FIT)
$(SIGNED_FIT): $(RSA_KEY) fit_image.its scripts/sign_fit.sh $(LINUX_IMAGES)
	bash scripts/sign_fit.sh $(wildcard $(UBOOT)) fit_image.its $(dir $(RSA_KEY)) $@
