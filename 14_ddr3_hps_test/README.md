# 14: Testing the DDR3 memory

The programs so far fit into 64 KB on-chip RAM. The board also has 1 GB DDR3. In this phase a
program runs from the DDR3 and tests 62 MB of it.

The FPGA design is that of [phase 05](../05_hps_led/README.md): the DDR3 controller is part of
the HPS, and phase 05 already has its settings.

## Prepare an SD card

After power-on the DDR3 does not work yet. Its controller must be set up and measure the delay
of each data line. U-Boot does this, the boot loader of Linux. So put an SD card with the image
of [10_linux_led](../10_linux_led/README.md) into the board. The program does not change the card.

<!-- run: card -->

## Build and load it

<!-- run: setup -->

```bash
cd 14_ddr3_hps_test
make
make program-sof
make download-elf    # waits until U-Boot has set up the DDR3
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

A light moves over LEDs 0 to 5. LEDs 6 and 7 show the number of the test. After the last test
all LEDs are on. If a test fails, one LED blinks:

| LED | Test | Finds |
|---|---|---|
| 0 | a single 1 in each of the 32 bits | broken or connected data lines |
| 1 | each word holds its own address | wrong address lines |
| 2 | `0xAAAAAAAA`, then `0x55555555` | lines that influence each other |

<!-- run: observe -->

## Why the address test writes everything first

Suppose address line 20 is broken, so two addresses 1 MB apart mean the same word. A test that
writes a word and reads it back at once finds nothing. `test_address_as_data()` writes all
words before it reads the first one, so the second address has overwritten the first.

## The linker decides where the program is

```make
RUN_FROM := ddr3
```

This selects `common/software/hps/ddr3.ld` with the program at `0x00100000`, and makes
`download-elf` wait for U-Boot. `main.c` tests the memory from `0x00200000` on, above itself.

Next: [15_ddr3_fpga_hps](../15_ddr3_fpga_hps/README.md)
