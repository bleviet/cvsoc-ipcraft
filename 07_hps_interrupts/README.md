# 07: Interrupts with the ARM processor

The buttons of [phase 06](../06_nios2_interrupts/README.md) interrupt the ARM core of
[phase 05](../05_hps_led/README.md). There is no HAL here, so you see the whole way of an
interrupt.

<!-- run: setup -->

```bash
cd 07_hps_interrupts
make                 # about 10 minutes
make program-sof
make download-elf
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

**KEY0** rotates the pattern, **KEY1** counts. `make board-link` presses them
[from the computer](../docs/explanation_live_view.md).

<!-- run: observe -->

## The way of an interrupt

```text
button_controller.irq
  -> FPGA interrupt 0          qsys/system.tcl: -irq 0
  -> GIC, interrupt ID 72      common/software/hps/gic.c
  -> irq_entry                 common/software/hps/startup.S
  -> button_isr()              software/app/main.c
```

The *generic interrupt controller* (GIC) of the ARM cores collects up to 180 interrupts.
Those from the FPGA start at ID 72. In `qsys/system.tcl` the bridge for them must be on:

```tcl
hps_system    -interrupts 1
add_core      buttons button_controller 0x00001000 -irq 0
```

`main()` sets up both ends, from the processor to the button:

```c
gic_init();
gic_connect(GIC_FPGA_IRQ(0), button_isr);
button_enable_irq(BUTTONS, 0x3);
hps_enable_irq();
```

`startup.S` saves the registers, asks the GIC which interrupt it was, calls the routine and
tells the GIC that it is done. The driver `button_controller.h` is the one from phase 06.

## Try it

Comment out `button_enable_irq()` and press a button. Nothing happens: the presses are in
`EDGE_CAPTURE`, but the mask holds the interrupt back.
[Phase 09](../09_hps_debug/README.md) shows how to look at such registers.

Next: [08_nios2_debug](../08_nios2_debug/README.md)
