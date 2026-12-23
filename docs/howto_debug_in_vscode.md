# How to debug and navigate the programs in VS Code

VS Code uses the same `make` targets and the same GDB as the terminal, see
[08_nios2_debug](../08_nios2_debug/README.md) and [09_hps_debug](../09_hps_debug/README.md). It works for
the programs without an operating system (phases 04 to 09, 14 and 15) and for the
[programs on Linux](#debug-a-program-on-linux) (10, 11, 16, 17 and 18).

You need the extension **C/C++** (`ms-vscode.cpptools`), which VS Code recommends when you open the
repository, and the [tools](howto_install_the_tools.md) of the phase. With WSL2, open the folder in WSL.

## Debug a program without an operating system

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

## Debug a program on Linux

The board runs Linux from an SD card with SSH: the image of phase 11, 16 or 17. After debugging without an
operating system, Linux is stopped: turn the power of the board off and on, then wait about 20 seconds.

Choose for example `11 Linux: led_server` and press `F5`. VS Code builds the program without optimization, copies
it to the board, starts it there under `gdbserver` and stops in `main()`. GDB uses the SSH connection.
The output of the program is in the terminal `debug-server ...`. What happens there in detail:
[How debugging on Linux works](explanation_linux_debugging.md).

- **The LED servers of the image pause** during that time, because they use the same network ports.
  Afterwards they start again. The program that you debug is only in `/tmp` of the board.
- **The first time** takes about five minutes more: `gdbserver` is built once.
- **The address:** if the board is connected directly to a Windows PC, it is found automatically, if
  the LED server of the image runs (phases 11 and 16, not 17). Otherwise put the address into `~/.bashrc`
  and start VS Code again: `export BOARD=192.168.1.100`.
- **The SSH key** must be on the board: `ssh-copy-id root@192.168.1.100`, or with the direct cable:

  ```bash
  common/scripts/board-ssh.sh -o BatchMode=no root@auto \
    'mkdir -p .ssh; cat >> .ssh/authorized_keys' < ~/.ssh/id_ed25519.pub
  ```

  For a key with another name, write it into `~/.ssh/config`: `Host de10nano` and `IdentityFile ~/.ssh/<key>`.
  That is the name of the board with the direct cable.

A breakpoint in a server waits for a request. With a router, send one from the PC, for example
`make -C 11_ethernet_hps_led set-led`. With the direct cable, send it on the board itself:

```bash
common/scripts/board-ssh.sh root@auto 'python3 -c "import socket
socket.socket(socket.AF_INET6, socket.SOCK_DGRAM).sendto(b\"\\x01\\xa5\", (\"::1\", 5005))"'
```

GDB cannot read the registers of the FPGA with `x` here. Call the driver in the **Debug Console**, while the program is
stopped in `led_answer()`: `-exec print/x led_read(leds)`.

`18 Linux: camd` uses the test pattern (`--sim`), so it needs neither the camera nor its FPGA design. Other
arguments: `ARGS=` in `.vscode/tasks.json`. In the terminal the same works with `make debug-server` and `make debug`.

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
| `No board found`, or `ssh` ends with a timeout | Linux does not run or has not started yet, or the address is wrong |
| `Permission denied (publickey,password)` | Your SSH key is not on the board, see above |
| Port 2345, 2346 or 3333 is in use | A `make gdb-server` or `make debug-server` still runs in a terminal or in the workbench: stop it |

The Nios V phases (04b, 06b, 08b) are not included.
The settings are in `.vscode/`: `launch.json`, `tasks.json` and `settings.json`.
