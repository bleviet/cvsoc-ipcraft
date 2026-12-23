# How debugging on Linux works

[Debug in VS Code](howto_debug_in_vscode.md#debug-a-program-on-linux) says which keys to press. This page
explains what happens then, with `led_server` of phase 11 as the example.

## Two ways to stop a program

Without an operating system, GDB stops the **processor**: OpenOCD reaches it through the USB-Blaster (JTAG),
and nothing on the chip runs any more. On Linux that would also stop the network, the SD card driver and all
other programs. So here GDB stops only **one program**, and asks Linux to do it.

| | Without an operating system (phase 09) | On Linux (phase 11) |
|---|---|---|
| What stops | the processor | one program, with all its threads |
| Who does it | the debug hardware of the chip | the Linux kernel, with `ptrace` |
| GDB talks to | OpenOCD on the PC | `gdbserver` on the board |
| Connection | USB-Blaster | network, through SSH |
| Who loads the program | GDB, into the memory | Linux, from a file |
| Addresses | those of the hardware | virtual, only valid in this program |

## The parts

```text
 PC                                                    Board (Linux)

 VS Code ── C/C++ extension                            led_server
                  │                                        ^
                  v                                        │ ptrace
                 GDB ──> localhost:2346 ══ SSH ══> gdbserver (port 2346)
                  │
                  └── reads build/debug/led_server (lines, variables) and the C files
```

- **GDB** runs on the PC and knows the program: which address belongs to which line, and where each variable
  is.
- **`gdbserver`** runs on the board and knows nothing about C. It only carries out simple orders: read these
  bytes, write those, go on, stop.

That is why the board needs neither the source code nor a complete GDB, only one file of about 1 MB.

## What F5 does

`F5` runs `make debug-server` ([`linux_debug.mk`](../common/make/linux_debug.mk)) and then starts GDB:

1. **Build** the program a second time, into `build/debug/`: `-g` adds the table of lines and variables, `-O0`
   turns the optimization off. So each line has its own instructions, and each variable is in memory.
2. **Find the board** and copy the program, `gdbserver` and a small script to `/tmp/debug`. `/tmp` is in the
   RAM, so nothing changes on the SD card.
3. **Pause the LED servers** of the image. Only one program can use UDP port 5005.
4. **Start** `gdbserver`, which starts the program and stops it before its first instruction. It prints
   `Listening on port 2346`. VS Code waits for this line.
5. **Connect GDB**, set your breakpoints and let the program run to `main()`.

At the first stop the program is not in `main()` yet, but in the *dynamic linker* `ld-linux-armhf.so.3`. It
loads the C library and then calls the program.

## What a breakpoint is

The kernel lets one program control another one: that is `ptrace`. It is how `gdbserver` reads and writes the
memory and the processor registers of `led_server`.

For a breakpoint, GDB replaces an instruction in the memory of the running program. This was read from the
board, at line 14 of `led_protocol.c` (`uint8_t status = OK;`):

| The program | State in Linux | Bytes at line 14 |
|---|---|---|
| waits for a request | `S (sleeping)` | `01 de`: an instruction that does not exist |
| is stopped at the breakpoint | `t (tracing stop)` | `00 23`: the original, `movs r3, #0` |

1. The processor reaches `01 de`, cannot execute it and calls the kernel.
2. The kernel stops the program and tells `gdbserver`, not the program itself.
3. GDB puts the original bytes back, looks up the address in its table and shows line 14.
4. When you continue, GDB executes this one instruction, writes `01 de` again and lets the program run.

The file in `/tmp/debug` never changes, only the copy in memory.

## Why the source lines fit

**Addresses.** Linux loads the program to another address at each start (*PIE*, a protection against attacks).
Line 14 is at `0xb58` in the file, and was at `0x430b58` in one run and at `0x420b58` in the next. `gdbserver`
tells GDB the start address, and GDB adds it.

**Paths.** The compiler runs in a container, where the repository is `/work`. So the table says
`/work/11_ethernet_hps_led/...`, which does not exist on your PC. The line `set substitute-path /work ...` in
`.vscode/launch.json` translates it.

**The C library** has no such table. If you press Pause, the program is mostly in `recvfrom` without a source
line. Click `udp_serve` below it in the **Call Stack**.

## The registers of the FPGA

A program on Linux cannot use `0xFF200000` directly.
[`fpga_bridge_open()`](../common/software/linux/fpga_bridge.c) asks the kernel to show this area at a virtual
address, through `/dev/mem`. The variable `leds` contains that address.

GDB **cannot** read the registers there:

```text
-exec x/2xw leds
Cannot access memory at address 0xb6e23000
```

`gdbserver` does not read the address itself, it asks the kernel. On 32-bit ARM, the kernel does that for
normal memory only, not for hardware registers. The program itself can read them. So let it call its driver:

```text
-exec print/x led_read(leds)
-exec call led_write(leds, 0x0f)
```

This works where the program is stopped in a file that uses these functions, for example in `led_answer()`.
The LEDs really change.

## The way to the board

`gdbserver` listens only on `localhost` of the board, because it has no password: whoever reaches it can run
any program. SSH checks your key and carries port 2346 of the PC to port 2346 of the board (`ssh -L`).

With a cable directly from the PC to the board there are two more obstacles, which
[`board-ssh.sh`](../common/scripts/board-ssh.sh) removes:

- **WSL2 has a network of its own** and does not see the cable. Windows does. So a small PowerShell program
  passes the bytes of the SSH connection on.
- **The address is new after each start.** Without a router the board makes its IPv6 address from its MAC
  address, and that is random here. The script asks all devices on the cable for their LED pattern. The LED
  server answers, and the answer contains its address.

## The end

If you stop debugging, GDB ends the program. `gdbserver` then ends as well, because `--once` allows only one
session, and the script on the board starts the LED servers again.

If VS Code or the connection breaks off, nobody would tell `gdbserver`. So
[`debug-on-board.sh`](../common/scripts/debug-on-board.sh) looks once per second whether GDB is still
connected, and cleans up if it is not.

## What follows from this

- **The world goes on while your program is stopped.** Requests wait in the kernel, but a client on the PC may
  give up: `led_server` answers only after you continue.
- **The debug build is slower** than the program of the image. A problem that depends on timing can disappear.
- **Only programs, not the kernel.** `ptrace` cannot stop a driver such as `fpga_load`.
