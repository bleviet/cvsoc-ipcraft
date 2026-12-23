# 10: Linux and the LED core

You build a Linux system for the board with Buildroot. At boot it loads the FPGA design of
[phase 05](../05_hps_led/README.md), and programs in C and Python set the LEDs. All later
Linux phases start from this image.

## Build the SD card

<!-- run: setup -->

```bash
cd 10_linux_led
make                        # FPGA design and Linux: the first time about an hour
make flash SDCARD=/dev/sdX  # find the name with lsblk; everything on the card is erased
```

<!-- run: rbf -->

<!-- run: linux -->

You can also write `build/buildroot/images/sdcard.img` with a tool of your choice, for example
on Windows if the card reader is not visible in WSL2.

<!-- run: card -->

## Start it

1. Set the switches MSEL[4:0] on the board to `01010`: the ARM cores load the FPGA, with a
   compressed design.
2. Insert the card and connect the USB port labelled UART.
3. Open the serial port with 115200 baud: `picocom -b 115200 /dev/ttyUSB0`.
4. Switch the board on and log in as `root`, without a password.

<!-- run: boot -->

```bash
fpga_led                    # all patterns, one after the other
fpga_led --pattern chase    # one pattern; Ctrl+C ends it
fpga_led 0xA5               # set the LEDs
fpga_led.py --pattern chase # the same in Python
devmem 0xFF200000 32 0x55   # without a program
devmem 0xFF200004           # version of the core: 0x00010000
```

<!-- run: on-board -->

## How a program reaches the core

Linux gives each program its own virtual addresses. To reach a core, the program asks for a
window to the physical address `0xFF200000`, where the bridge to the FPGA is:

```c
uintptr_t bridge = fpga_bridge_open(simulation_file);   /* mmap() of /dev/mem */
led_write(bridge + LEDS, value);
```

`fpga_bridge_open()` is in `common/software/linux/`. After it, the driver
`led_controller.h` from phase 04 works as before.

`/dev/mem` shows everything to `root`. A cleaner way is UIO: the device tree describes the
core, and Linux makes a file for its registers only. `fpga_led.py --uio` uses `/dev/uio0`:

```dts
leds: led-controller@ff200000 {
        compatible = "generic-uio";
        reg = <0xff200000 0x1000>;
};
```

## Try a program without the board

```bash
make -C software/fpga_led OUT=/tmp/led
truncate -s 4096 /tmp/leds
/tmp/led/fpga_led --mock-mem /tmp/leds 0xA5 && xxd -l 4 /tmp/leds      # a500 0000
```

<!-- run: mock -->

A file takes the place of the FPGA. The tests of the next phases work like this.

## Where things are

| | |
|---|---|
| `software/` | the programs |
| `buildroot/phase.config` | what this phase adds to the image |
| `buildroot/package/` | tells Buildroot how to build the programs |
| `../common/buildroot/` | boot loader, kernel, device tree, SD card layout, the module that loads the FPGA |

The boot script `/etc/init.d/S30fpga_load` loads the design from
`/lib/firmware/de10_nano.rbf`.

U-Boot starts Linux with the commands in `../common/buildroot/board/boot.cmd`. To give the kernel
more arguments, put a file `uEnv.txt` with a line such as `extra_args=quiet` on the FAT partition.
Without it U-Boot reports `Failed to load 'uEnv.txt'`, which is normal.

Next: [11_ethernet_hps_led](../11_ethernet_hps_led/README.md)
