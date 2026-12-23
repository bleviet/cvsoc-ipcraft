# 06b: Interrupts with the Nios V

[Phase 06](../06_nios2_interrupts/README.md) with the RISC-V processor of
[04b](../04b_niosv_led/README.md): the same two cores, at the same addresses, with the same
interrupt number.

<!-- run: setup -->

```bash
cd 06b_niosv_interrupts
make                 # Quartus 25.1, and the RiscFree tools for the firmware
make program-sof
make download-elf
```

<!-- run: hardware -->

<!-- run: app -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

**KEY0** rotates the pattern, **KEY1** counts. `make board-link` presses them
[from the computer](../docs/explanation_live_view.md).

<!-- run: observe -->

Compare the two programs:

```bash
diff ../06_nios2_interrupts/software/app/main.c software/app/main.c
```

Inside, a lot is different. The Nios II has an interrupt controller of its own, and the Nios
V/m uses the interrupts of the RISC-V standard. Altera's HAL hides this: both programs call
`alt_ic_isr_register()`. The drivers of the cores are the same files.

Next: [07_hps_interrupts](../07_hps_interrupts/README.md)
