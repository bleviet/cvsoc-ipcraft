# 01: A running light

One light moves across the LEDs, two steps per second. The design is that of
[00](../00_led_blinking/README.md) with another core: only one line of `project.tcl` and
one instance in the top level differ.

<!-- run: setup -->

```bash
cd 01_led_running
make
make program-sof
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: observe -->

![Symbol of led_runner](../docs/images/led_runner.svg)

## Parameters make a core reusable

`led_runner` has a register of eight bits that rotates. How often it rotates, and for which
clock, are parameters in `ip/led_runner/led_runner.ip.yml`. They become generics in VHDL
and fields in Platform Designer:

```yaml
parameters:
  - name: G_CLK_FREQ_HZ
    dataType: integer
    value: 50000000
```

The simulation uses this, too. One step takes 25 million clock cycles on the board.
`ip/led_runner/tb/test_led_runner_behavior.py` sets other values, so that the test takes a
second:

```bash
make -C ../ip test CORE=led_runner
```

<!-- run: core-test -->

## Try it

- Change `G_STEP_FREQ_HZ` in `hdl/de10_nano_top.vhd` and build again.
- Look at the reports in `build/`: `de10_nano.fit.summary` shows how little of the FPGA
  this design needs.

Next: [04_nios2_led](../04_nios2_led/README.md), where software sets the LEDs.
