# Architecture

This page explains how the repository is divided and why.

## Layers

```text
 ip/<core>/          one core: YAML, VHDL, driver, tests. Knows no phase and no processor.
 ip_sv/<core>/       the same core in SystemVerilog: only the RTL, the rest is that of ip/
      │
 common/             what phases share, as building blocks
      ├── board/     pins, clocks, Quartus project of the DE10-Nano
      ├── qsys/      processor systems for Platform Designer
      ├── make/      build flows
      ├── software/  start-up code, network server, command line
      └── buildroot/ the Linux image
      │
 NN_<phase>/         only what is special about this phase
```

A layer uses only the layers above it in this picture. A phase never copies files of another
one. It can use the FPGA design of another phase by naming it: `HARDWARE := ../05_hps_led`.

`workbench/` and `docs-site/` are beside these layers: they show the tutorials in the browser and run
the same `make` targets that you type. No phase knows about them. The 3D board is part of both:
[how it gets its data](explanation_live_view.md).

## The cores

A core has up to two descriptions:

- `<core>.ip.yml`: name, version, parameters, clocks, resets, ports, bus interfaces, files.
- `<core>.mm.yml`: registers and fields. Only for cores that have registers.

IPCraft generates the rest with a *scaffold pack*, a set of templates in
`.vscode/ipcraft/packs/`. Every core names its pack in the `.ip.yml`:

- **`cvsoc`** generates the bus interface and the registers. You write only `rtl/<core>_core.vhd`.
- **`cvsoc-rtl`** is for VHDL that already has its registers. Only the component, the C header, the
  documentation and the symbol are generated, and a test compares the description with the VHDL.

- **`cvsoc-sv`** and **`cvsoc-sv-rtl`** are the same two for the SystemVerilog variants in [`ip_sv/`](../ip_sv/README.md).

The first two packs add two templates to those of IPCraft: the C header `sw/<core>_regs.h` and the
register reference `docs/<core>_registers.md`. Cores of the library `camera` also get `sw/<core>_genicam.xml`,
with which the camera of phase 18 describes its registers to GigE Vision clients.

The generated files are in the repository. So the phases build without IPCraft, and a review shows
what a change of the YAML does to the VHDL. `make verify` compares all of them with a fresh
generation.

### Why cores are easy to combine

All cores with registers have the clock `clk`, the reset `rst` and the register interface
`csr`. `add_core` in `common/qsys/system.tcl` relies on that and connects any of them with one line.
(The two camera cores have more than one clock and an active-low reset `reset_n`, so
`18_gige_camera/qsys/system.tcl` connects them itself.)

`led_controller` shows the result: sixteen phases use the same VHDL and the same driver, with
Nios II, Nios V, ARM without an operating system, Linux and Zephyr.

## One register map for hardware and software

```text
              led_controller.mm.yml
              ┌─────────┴──────────┐
 rtl/led_controller_regs.vhd   sw/led_controller_regs.h     generated
              │                    │
 rtl/led_controller_core.vhd   sw/led_controller.h          written by hand
                                   │
              Nios main.c, ARM main.c, Linux programs, Zephyr
```

The driver takes the address of the core as a parameter. Where that comes from differs: `system.h`
of the BSP, a constant from `qsys/system.tcl`, `mmap()`, or a device tree.

## The build

Each phase has a `Makefile` that says what it consists of:

```make
PHASE := 07_hps_interrupts
CORES := led_controller button_controller

include ../common/make/hps.mk
```

The fragments build on each other:

```text
quartus.mk               find Quartus or its Docker image, USB-Blaster
└── fpga.mk              Platform Designer, compile, check the timing, program, .rbf
    ├── hdl.mk           00, 01
    ├── soft_cpu.mk      BSP, firmware, GDB
    │   ├── nios2.mk     04, 06, 08
    │   └── niosv.mk     04b, 06b, 08b
    ├── hps_system.mk    compile flow for the DDR3 pins of the HPS: 18
    │   └── hps.mk       ARM programs, OpenOCD, GDB: 05, 07, 09, 14, 15
    ├── linux.mk         Buildroot, programs for Linux: 10, 11, 16, 17, 19
    └── (directly)       13
```

With `HDL=systemverilog` a phase uses the cores of `ip_sv/`, and the design goes to `<phase>/build-sv/`.

Everything else that is built goes to `<phase>/build/`. If you delete that folder, only build time is
lost. (In 13 the development keys are in it, too.)

Every change of a file in `common/board/` or `common/qsys/` makes all designs compile again, because
Quartus needs to read them.

## The Linux image

`common/buildroot/` is a Buildroot *external tree* with the board: boot loader, kernel, device
tree, the module that loads the FPGA. Each Linux phase has a second, small tree with its programs. The
sources and downloads of Buildroot are in `.buildroot/` and shared by all phases.

## Updates in the field

`common/software/firmware_update/` updates an FPGA design together with its program. It does not know what
it updates:

```text
 PC      pack.py             signs a package (common/make/firmware_update.mk)
           │
 board   16: HTTP            18, 19: local socket         front ends: how a package arrives
           └────────┬──────────────┘
         slots.py                                         two slots, commit, rollback, start of the board
           ├── bundle.py, signature.py                    is a package or a slot genuine and complete?
           └── Product                                    stop, load the FPGA, start, check
                 ├── LedProduct      16_field_update/daemon/ota_daemon.py
                 ├── CameraProduct   18_gige_camera/software/update/camera_update.py
                 └── OpcUaProduct    19_opcua_secure_update/software/update/opcua_update.py
```

In phase 18 two programs use the local socket: `camera_update.py install` for a file that came over SSH, and
camd for one that came over the connection of the camera. camd (`file_access.c`) does not look into the package. It only
offers the standard GenICam features for files, and passes the request on.

In phase 19 `opcua_server` does the same with methods of OPC UA, but without root rights: the socket is open for
its user, too. So the program that talks to the network and the one that may write to a slot are different
programs with different rights. `board.py` has what the products of 18 and 19 share: loading a design, starting a
program. `update_service.c` is the C side of the socket.

A new way to send updates is a new front end, a new device is a new `Product`. Neither can go around the
signature, because only `SlotManager.apply()` writes to a slot.

The signature check is in Python, because the images have no OpenSSL. It compares the whole block with the
expected one and does not parse it, which is where such code usually fails.

## Which phase needs which

| Phase | FPGA design of | Also needs |
|---|---|---|
| 08, 08b, 09 | 06, 06b, 07 | |
| 10, 11, 16, 17, 19 | 05 | |
| 12 | 05 | an SD card of 10, 11, 16 or 17 in the board |
| 13 | 05 | the image files of 10 |
| 14, 15 | 05, its own | an SD card of 10, 11, 16 or 17 in the board |
| 18 | its own | an SD card of 11, 16 or 17 in the board |

`make` builds what is missing, except the SD cards. If the used phase changes, `make` updates its
design first.
