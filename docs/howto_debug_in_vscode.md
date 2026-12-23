# How to debug and navigate the programs in VS Code

VS Code uses the same `make` targets and the same GDB as the terminal, see
[08_nios2_debug](../08_nios2_debug/README.md) and [09_hps_debug](../09_hps_debug/README.md). It works for
the programs without an operating system: phases 04 to 09, 14 and 15.

You need the extension **C/C++** (`ms-vscode.cpptools`), which VS Code recommends when you open the
repository, and the [tools](howto_install_the_tools.md) of the phase. With WSL2, open the folder in WSL.

## Debug

1. Load the FPGA design: **Terminal > Run Task > program FPGA**, then choose the phase. Do this again after
   power-up and when you change to a phase with another design.
2. Open **Run and Debug** (`Ctrl+Shift+D`), choose the program, for example `09 ARM: hps_debug`, and press
   `F5`.

VS Code builds the program, starts the GDB server, loads the program and stops in `main()`. Set
breakpoints with a click beside the line number. When you stop debugging, the server ends too and the
USB-Blaster is free again.

In the **Debug Console** every GDB command works after `-exec`:

```text
-exec x/2xw 0xFF200000         the registers of led_controller, ARM
-exec x/2xw 0x10010            the same, Nios II
-exec hbreak button_isr        a breakpoint in hardware, ARM
```

The programs are compiled with `-Os`. So the yellow line sometimes jumps, some variables are
`<optimized out>`, and a breakpoint on a line without code of its own, for example a `led_write()`, can
stop a few lines later.

## Navigate

```bash
make intellisense       # or: Terminal > Run Task > intellisense
```

After that, **Go to Definition** (`F12`), **Find All References** (`Shift+F12`) and the error marks work in all C
programs, also those for Linux. Each file is seen as its own Makefile compiles it: `system.h` is that of the
same phase, and `stdint.h` that of the cross compiler.

Run it again after you add a C file or change flags. Build a Nios II phase once before
(`make -C 08_nios2_debug app`), because that creates its `system.h`.

## If something goes wrong

| What you see | What to do |
|---|---|
| "The preLaunchTask terminated with exit code 2" | The terminal `gdb-server ...` shows the reason: an error in the program, or the board is not connected |
| `There are no Nios II processors available` | Another design is in the FPGA: run the task **program FPGA** |
| `The HPS bus hangs` | Unplug the power of the board for a few seconds, then run **program FPGA** |
| It takes 30 seconds until the program starts | With WSL2 the USB-Blaster is sometimes not free sooner. Wait |
| Port 2345 or 3333 is in use | A `make gdb-server` still runs in a terminal or in the workbench: stop it |

The Nios V phases (04b, 06b, 08b) are not included.
The settings are in `.vscode/`: `launch.json`, `tasks.json` and `settings.json`.
