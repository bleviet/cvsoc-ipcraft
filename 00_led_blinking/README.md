# 00: Blinking LEDs

All eight LEDs blink once per second. You build an FPGA design from two IPCraft cores,
load it into the board and change it.

## Build and load it

<!-- run: setup -->

```bash
cd 00_led_blinking
make                 # compile and check the timing, about 2 minutes
make program-sof     # load it into the FPGA over USB
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

`make` ends with the timing slacks. All are positive: every signal arrives in time. After
`program-sof` the LEDs blink. The FPGA forgets the design when the power goes off.

<!-- run: observe -->

## What is in it

```text
fpga_clk1_50 ──┬─> reset_generator ── rst ──┐
               └────────────────────────────┴─> 8 x led_blinker ──> led[7:0]
```

`hdl/de10_nano_top.vhd` connects two kinds of cores from `ip/`:

- `reset_generator` holds the design in reset for the first clock cycles.
- `led_blinker` divides the 50 MHz clock and toggles one LED. The top level has eight
  of them.

![Symbol of led_blinker](../docs/images/led_blinker.svg)

`project.tcl` lists what belongs to the Quartus project:

```tcl
board_project 00_led_blinking
add_core      reset_generator led_blinker
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds
```

The pins and the clock constraint are the same for all phases, so they are in
`common/board/de10_nano/`.

## A core described with IPCraft

Open `ip/led_blinker/led_blinker.ip.yml`, in VS Code to see it as a diagram. It says what
the core looks like from outside: parameters, clock, reset, ports.

```yaml
parameters:
  - name: G_BLINK_FREQ_HZ
    dataType: integer
    value: 1
    min: 1
```

A core this small has no registers, so there is no `.mm.yml`, and the logic in
`rtl/led_blinker.vhd` is hand-written. IPCraft generates the rest from the description:
the component for Platform Designer (`altera/led_blinker_hw.tcl`) and a test bench (`tb/`).

```bash
make -C ../ip test CORE=led_blinker       # needs GHDL
```

<!-- run: core-test -->

This simulates the core. `tb/led_blinker_behavior.py` measures how often the LED toggles.

## Try it

In `hdl/de10_nano_top.vhd` give each LED its own frequency and build again:

```vhdl
G_BLINK_FREQ_HZ => i + 1
```

Next: [01_led_running](../01_led_running/README.md)
