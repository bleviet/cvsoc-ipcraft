# 13: Secure boot

An attacker with an SD card reader can copy the FPGA design of a product or replace its Linux. This
phase shows the two countermeasures: encryption of the design and a signature over the system.
It works on files on your PC. Nothing is changed on the board.

<!-- run: setup -->

```bash
cd 13_secure_boot
make keys            # an AES key and an RSA key pair, in build/keys/
make encrypt         # the design of phase 05
make sign_fit        # the Linux of phase 10; builds it if necessary
```

<!-- run: keys -->

## Encrypt the FPGA design

`scripts/encrypt_bitstream.sh` makes from `de10_nano.sof` an `.rbf` that only an FPGA with the
right key can load, and an `.ekp` file that programs the key into the FPGA.

The free Lite edition of Quartus does not do that. It ends with error 213052, which the script
explains. With the Standard edition the same command works.

<!-- run: encrypt -->

> The key goes into fuses, and fuses cannot be reset. Do not program an `.ekp` before you are
> sure that you have the key and that the encrypted design works.

## Sign Linux

`fit_image.its` lists the kernel, the device tree and the FPGA design. `mkimage` packs them into
`build/linux_signed.itb`, with a checksum for each and an RSA signature over the
configuration. At the end the script checks the signature as U-Boot does.

<!-- run: sign -->

Change one byte and check again:

```bash
UBOOT=$(echo ../10_linux_led/build/buildroot/build/uboot-2*)
cp build/linux_signed.itb build/changed.itb
printf '\xff' | dd of=build/changed.itb bs=1 seek=1000000 conv=notrunc
$UBOOT/tools/fit_check_sign -f build/changed.itb -k build/linux_signed_public_key.dtb
```

The result is `Signature check bad` instead of `Signature check OK`. The byte is inside the kernel,
so its checksum no longer matches. The messages about a missing `ramdisk` are harmless: there is none in
this image.

## What a product needs in addition

- The public key in the device tree of U-Boot, and U-Boot set to refuse everything else. Here it is
  in a file of its own, `build/linux_signed_public_key.dtb`.
- A U-Boot that nobody can replace. The boot ROM of the Cyclone V does not check a signature. So
  the first stage must be in memory that an attacker cannot write.
- Private keys outside of the build PC, for example in a hardware security module. The keys in
  `build/keys/` are for trying things out.

Next: [16_field_update](../16_field_update/README.md)
