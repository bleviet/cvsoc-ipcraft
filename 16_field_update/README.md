# 16: Updates over the network

A board in the field gets a new FPGA design and a new program over the network. If something goes
wrong, it returns to the old version by itself.

## Two slots

```text
/opt/firmware/
├── slot_a/   de10_nano.rbf, led_server, manifest.json, manifest.sig     version 1.0.0
├── slot_b/   (the next update goes here)
└── active -> slot_a
```

`ota_daemon` on the board receives an update on port 8090 and

1. checks the signature and the checksums, and that the version is not older than the running one,
2. writes it into the slot that is not in use,
3. stops the program, loads the FPGA design and starts the new program,
4. asks the program over UDP whether it works,
5. makes the new slot the valid one, or goes back to the old one.

FPGA design and program are always exchanged together, because the program needs the registers of
exactly this design.

If the power fails before step 5, the board starts with the old version again. At every start it checks the
files of the valid slot, and takes the other one if they are damaged.

## Signed updates

The checksums find damage. The signature finds everything else: `manifest.json` lists the files with their
checksums, `manifest.sig` is its RSA signature, and the board has the public key
(`/etc/firmware_update/key.json`). Whoever does not have the private key cannot make an update that the board
accepts.

`make` creates the private key at the first use: `.keys/update.pem` in the folder of the repository, which Git
ignores. **Keep a copy.** A board accepts only updates that this key has signed. For a new key it
needs a new SD card image.

A signature is valid for ever. So the board also refuses versions that are older than the running one: otherwise
somebody could send it an old, correctly signed version with a known weakness.

| Folder | What it does |
|---|---|
| `common/software/firmware_update/` | signature, package, slots; [phase 18](../18_gige_camera/README.md) uses it, too |
| `daemon/ota_daemon.py` | the HTTP server; stops, starts and checks `led_server` |
| `client/` | packs updates, sends them |

## Without the board

<!-- run: setup -->

```bash
cd 16_field_update
make test            # a good update, damaged files, designs and programs that fail
make bundles         # packs six updates into build/bundles/
```

<!-- run: test -->

<!-- run: bundles -->

## With the board

```bash
make                                    # SD card image; see phase 10 for `make flash`
make status       BOARD=192.168.1.100   # 1.0.0, the LEDs show 0x0F
make push-v2      BOARD=192.168.1.100   # 2.0.0, the LEDs show 0xA5
```

<!-- run: rbf -->

<!-- run: linux -->

<!-- run: card -->

<!-- run: boot -->

<!-- run: status -->

<!-- run: push -->

Now updates that must fail. Each command succeeds if the board handles the error in the
right way, and `make status` still shows 2.0.0:

```bash
make push-corrupt BOARD=192.168.1.100   # a wrong checksum: rejected
make push-foreign BOARD=192.168.1.100   # signed with another key: rejected
make push-v1      BOARD=192.168.1.100   # older than the running version: rejected
make push-bad-rbf BOARD=192.168.1.100   # the FPGA does not accept the design: rollback
make push-crash   BOARD=192.168.1.100   # the program ends at once: rollback
```

<!-- run: push-corrupt -->

<!-- run: push-foreign -->

<!-- run: push-old -->

<!-- run: push-bad-rbf -->

<!-- run: push-crash -->

## What is missing for a product

- The signature protects the way to the board, not the SD card: who can take the card out can change the
  public key or the service. Secure boot closes that gap: [phase 13](../13_secure_boot/README.md).
- Only the FPGA design and the program are updated, not Linux itself.
- Everybody on the network can read the versions, and make the board check packages.

Next: [17_opcua_hps_led](../17_opcua_hps_led/README.md)
