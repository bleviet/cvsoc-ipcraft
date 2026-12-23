# 16: Updates over the network

A board in the field gets a new FPGA design and a new program over the network. If something goes
wrong, it returns to the old version by itself.

## Two slots

```text
/opt/firmware/
├── slot_a/   de10_nano.rbf, led_server, manifest.json     version 1.0.0
├── slot_b/   (the next update goes here)
└── active -> slot_a
```

`ota_daemon` on the board receives an update on port 8090 and

1. unpacks it into the slot that is not in use and compares the checksums,
2. stops the program, loads the FPGA design and starts the new program,
3. asks the program over UDP whether it works,
4. moves the link `active` to the new slot, or goes back to the old one.

FPGA design and program are always exchanged together, because the program needs the registers of
exactly this design.

## Without the board

<!-- run: setup -->

```bash
cd 16_field_update
make test            # a good update, damaged files, designs and programs that fail
make bundles         # packs five updates into build/bundles/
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

Now three updates that must fail. Each command succeeds if the board handles the error in the
right way, and `make status` still shows 2.0.0:

```bash
make push-corrupt BOARD=192.168.1.100   # a wrong checksum: rejected
make push-bad-rbf BOARD=192.168.1.100   # the FPGA does not accept the design: rollback
make push-crash   BOARD=192.168.1.100   # the program ends at once: rollback
```

<!-- run: push-corrupt -->

<!-- run: push-bad-rbf -->

<!-- run: push-crash -->

## What is missing for a product

The checksums find damage, not attacks: anyone on the network can send an update. A product would
sign its updates, as in [phase 13](../13_secure_boot/README.md).

Next: [17_opcua_hps_led](../17_opcua_hps_led/README.md)
