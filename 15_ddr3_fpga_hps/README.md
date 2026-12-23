# 15: FPGA and ARM share the DDR3

So far the processor was the only one that started transfers. `ddr3_test_master` is a core
that reads and writes the DDR3 on its own. This is how cameras, network cards and other
hardware move data without the processor.

You need an SD card with U-Boot as in [phase 14](../14_ddr3_hps_test/README.md).

<!-- run: setup -->

```bash
cd 15_ddr3_fpga_hps
make                 # about 10 minutes
make program-sof
make download-elf
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

One more LED goes on with each step. At the end all eight are on.

| LEDs | Step |
|---|---|
| `0x01` | ARM writes 1 MB to region A |
| `0x03` | FPGA writes 1 MB to region B |
| `0x07` | ARM checks region B |
| `0x0F` | FPGA checks region A |
| `0xFF` | everything was right |

If a check fails, the LEDs of that step blink.

<!-- run: observe -->

## A core with two bus interfaces

![Symbol of ddr3_test_master](../docs/images/ddr3_test_master.svg)

In `ip/ddr3_test_master/ddr3_test_master.ip.yml` there are two interfaces of the same type:

```yaml
busInterfaces:
  - name: csr
    mode: slave          # the ARM core writes the registers
    memoryMapRef: DDR3_TEST_MASTER_CSR
  - name: mem
    mode: master         # the core reads and writes the DDR3
```

Only `csr` has a memory map: a master has no registers. IPCraft generates the registers and the
bus for `csr` and passes the signals of `mem` through to `rtl/ddr3_test_master_core.vhd`, where
a state machine makes the transfers.

`qsys/system.tcl` connects `mem` to a port of the DDR3 controller:

```tcl
hps_system    -fpga_to_hps 1
add_core      ddr3_test ddr3_test_master 0x00001000
add_connection ddr3_test.mem hps.f2h_sdram0_data
```

## Who sees what

FPGA and ARM use the same addresses, but there is a trap. The ARM core has caches, and the FPGA
goes to the DDR3 directly. If data were still in a cache, the FPGA would read old values. In
this program the caches are off, and `hps_barrier()` waits until the last write has left the
processor before the FPGA starts.

## The memory in the simulation

`make -C ../ip test CORE=ddr3_test_master` runs the core against a model of a memory that makes
it wait at random and delivers data late, as a real DDR3 does.

<!-- run: core-test -->

## Try it

Make a check fail: in `main.c` change one word of region A before the FPGA checks it, for
example `*(volatile uint32_t *)REGION_A = 0;`. The first four LEDs blink.

Next: [10_linux_led](../10_linux_led/README.md)
