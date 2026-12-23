# 08b: Debugging the Nios V

[Phase 08](../08_nios2_debug/README.md) with the RISC-V processor. The FPGA design is that of
[06b](../06b_niosv_interrupts/README.md). GDB and its server come with the RiscFree tools.

<!-- run: setup -->

```bash
cd 08b_niosv_debug
make
make program-sof
make gdb-server      # stays open
make gdb             # in a second terminal
```

<!-- run: hardware -->

<!-- run: app -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: server -->

<!-- run: gdb -->

The commands and the program are those of phase 08, so you can follow its tutorial. What
differs is behind them: the debug module of the Nios V follows the RISC-V standard, and the
server is Ashling's `ash-riscv-gdb-server`.

Next: [09_hps_debug](../09_hps_debug/README.md)
