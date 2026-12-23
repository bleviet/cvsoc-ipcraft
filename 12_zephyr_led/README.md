# 12: Zephyr

[Zephyr](https://zephyrproject.org) is a real-time operating system: small, with threads that
start within microseconds. It runs here on an ARM core in place of Linux and uses the FPGA
design of [phase 05](../05_hps_led/README.md).

## Build it

You need the Zephyr SDK ([installation](../docs/howto_install_the_tools.md)).

<!-- run: setup -->

```bash
cd 12_zephyr_led
make                 # downloads Zephyr at the first run, about 800 MB
```

<!-- run: build -->

## Start it

Put the SD card of [phase 10](../10_linux_led/README.md) into the board and let Linux start. It
sets up the DDR3 and loads the FPGA. Then:

<!-- run: card -->

```bash
make flash
```

<!-- run: usb -->

<!-- run: flash -->

This stops Linux, puts Zephyr into the DDR3 over JTAG and starts it. The card is not changed: after
a power cycle Linux is back. The serial port (115200 baud) shows, after a time stamp:

```text
<inf> zephyr_led: led_controller 1.0.0 at 0xff200000
<inf> zephyr_led: press HPS_KEY for the next pattern
```

**HPS_KEY** selects the next of four patterns.

<!-- run: observe -->

## Three parts that work together

```text
button interrupt ──semaphore──> button thread ──message──> LED thread ──> led_controller
```

- The interrupt only reports a press, so it is over at once.
- The button thread waits until the contacts are quiet.
- The LED thread is the only one that uses the LEDs.

Because the LED thread waits for a message and for its next step at the same time, a press shows
the new pattern at once.

## Where the address comes from

In Zephyr a device tree describes the hardware, as in Linux.
`app/boards/cyclonev_socdk.overlay` adds the core, and the program asks for its address:

```c
#define LEDS DT_REG_ADDR(DT_NODELABEL(leds))
```

`app/CMakeLists.txt` adds `ip/led_controller/sw/` to the include path. The driver is the same
file as on the Nios II and in Linux.

## Look inside

```bash
make debug           # stops in GDB at main()
```

<!-- run: debug -->

Set `break led_thread` or `print patterns`, and `continue`.

Next: [13_secure_boot](../13_secure_boot/README.md)
