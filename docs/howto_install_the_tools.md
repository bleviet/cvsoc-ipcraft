# How to install the tools

You do not need all of them. Install what your phase needs.

| Tool | For | How |
|---|---|---|
| Linux or WSL2 with `make`, `git`, Docker | everything | |
| Quartus Prime Lite | FPGA designs | [below](#quartus) |
| IPCraft | changing or adding a core | [below](#ipcraft) |
| GHDL, Python 3.10 or newer | simulating the cores | `sudo apt install ghdl python3-venv` |
| `cvsoc/tools:1.0` (Docker image) | ARM programs | `docker build -t cvsoc/tools:1.0 -f common/docker/Dockerfile.tools common/docker/` |
| License file and RiscFree IDE for Altera FPGAs | Nios V phases, see [below](#license-for-the-nios-v); RiscFree: the compiler | from Altera's download page, into the folder of Quartus 25.1 |
| OpenOCD | loading ARM programs | `sudo apt install openocd` |
| gcc 11 to 14 | Buildroot | only if your gcc is 15 or newer: `sudo apt install gcc-13 g++-13` |
| Zephyr SDK 1.0.x | `12_zephyr_led` | [Zephyr documentation](https://docs.zephyrproject.org/latest/develop/toolchains/zephyr_sdk.html), into `~/zephyr-sdk-1.0.1` |

<!-- run: setup -->

## Quartus

A phase uses the first of these that it finds:

1. Quartus 23.1 or 25.1 in `~/tools/altera_lite/23.1std` or `25.1std`
   (`ALTERA_LITE_ROOT=` for another folder),
2. the Docker image `cvsoc/quartus:23.1`:
   `docker build -t cvsoc/quartus:23.1 -f common/docker/Dockerfile common/docker/`.

<!-- run: image -->

Nios II exists only in 23.1, Nios V only in 25.1. All other designs build with both.
`make quartus-info` in a phase shows what it uses, `make QUARTUS_VERSION=25.1` chooses.

<!-- run: tools -->

### License for the Nios V

The Nios V phases (04b, 06b, 08b) need a license file for the processor, also with the free Lite
edition. Without it Quartus compiles the design but writes no `.sof`, and `make` ends with "A core in the
design has no license". The license for the Nios V/m is free: request it in Altera's
[licensing center](https://licensing.altera.com/) under "Sign up for Evaluation or Free License", and tell
Quartus where the file is:

```bash
export LM_LICENSE_FILE=~/licenses/niosv.dat      # for example in ~/.bashrc
```

## IPCraft

Install the VS Code extension **IPCraft**. In VS Code run **IPCraft: Install
'ipcraft' Command in PATH**, then in a terminal:

```bash
ipcraft --help
make verify        # in the root folder: "up to date" for each core
```

The cores need a version newer than 1.8.0. [The IP library](../ip/README.md#commands) shows how to use
one that you built yourself.

You can build every phase without IPCraft, because the generated files are in the
repository.

<!-- run: verify -->

## The board

Connect the USB port next to the HDMI connector (USB-Blaster II). Then:

```bash
make -C 00_led_blinking jtag-chain     # shows the HPS and the FPGA
```

In WSL2 the USB device must be handed over from Windows. The Makefiles do that with
[usbipd-win](https://github.com/dorssel/usbipd-win), once you have allowed it in PowerShell as
administrator: `usbipd list` shows the bus ID of the USB-Blaster, `usbipd bind --busid <id>` shares it.
`make usb-windows` gives it back to Windows.

<!-- run: usb -->

<!-- run: jtag -->
