# 06: Buttons that interrupt the processor

A program can ask a button again and again whether it is pressed. In this phase the button
tells the processor: `button_controller` raises an interrupt.

## Build and load it

<!-- run: setup -->

```bash
cd 06_nios2_interrupts
make
make program-sof
make download-elf
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

- **KEY0** rotates the pattern on the LEDs.
- **KEY1** counts its presses and shows the number in binary.

<!-- run: observe -->

You can also press them from the computer. The core `virtual_buttons` sits between the pins and
`button_controller` ([how it works](../docs/explanation_live_view.md)):

```bash
make board-link      # shows LEDs and buttons; type "press 1", "press 0"; Ctrl+D ends it
```

## The core

![Symbol of button_controller](../docs/images/button_controller.svg)

`button_controller` synchronizes and debounces the two buttons. It has four
[registers](../ip/button_controller/docs/button_controller_registers.md):

| Offset | Register | |
|---|---|---|
| `0x00` | `DATA` | buttons that are held down now |
| `0x04` | `VERSION` | version of the core |
| `0x08` | `IRQ_MASK` | buttons that may interrupt |
| `0x0C` | `EDGE_CAPTURE` | presses since the last clear; write 1 to clear |

`EDGE_CAPTURE` shows a kind of register that hardware and software share. One word in the
`.mm.yml` says so, and IPCraft generates the logic for it:

```yaml
access: read-write-1-to-clear
```

The interrupt itself is an entry in the `.ip.yml`. In `qsys/system.tcl` it gets a number:

```tcl
add_core      buttons button_controller 0x00010020 -irq 1
```

## What happens at a press

1. The core sets the bit in `EDGE_CAPTURE` and raises `irq`.
2. The Nios II stops `main()` and calls `button_isr()`.
3. `button_take_presses()` reads the bits and clears exactly those. With that, `irq` ends. A
   press that arrives in between keeps its bit and causes the next interrupt.
4. `main()` goes on and shows the new pattern.

`led_pattern` is `volatile`: without it, the compiler could keep the value in a register and
never see what the interrupt routine wrote.

## Try it

- Let only KEY0 interrupt: `button_enable_irq(BUTTONS_BASE, 0x1)`.
- Look at the tests of the core, `ip/button_controller/tb/button_controller_behavior.py`.
  They press buttons that bounce. Run them with `make -C ../ip test CORE=button_controller`.

Next: [06b_niosv_interrupts](../06b_niosv_interrupts/README.md) or, with the ARM processor,
[07_hps_interrupts](../07_hps_interrupts/README.md)
