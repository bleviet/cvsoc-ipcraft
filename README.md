# cvsoc with IPCraft

Tutorials for the Terasic **DE10-Nano** (Intel Cyclone V SoC: an FPGA and two ARM
Cortex-A9 cores in one chip), from a blinking LED to Linux with network updates.

They are the phases of [cvsoc](https://github.com/bleviet/cvsoc), rebuilt with
[IPCraft](https://github.com/bleviet/ipcraft-vscode): each IP core is described once in
YAML, and its bus interface, registers, Platform Designer component, C header, register
documentation and register tests are generated from that. (The two camera cores of phase
18 keep their hand-written VHDL.) See
[what that changes, and what it does not](docs/explanation_with_and_without_ipcraft.md).

```text
  led_controller.ip.yml ──┐                  ┌─> rtl/*.vhd          bus, registers, top level
  (interfaces)            ├─ ipcraft ────────┼─> altera/*_hw.tcl    Platform Designer component
  led_controller.mm.yml ──┘  generate        ├─> sw/*_regs.h        offsets and masks for C
  (registers)                                ├─> docs/*_registers.md
                                             └─> tb/                register tests
  You write: rtl/led_controller_core.vhd (the logic) and sw/led_controller.h (the driver)
```

## Start here

1. [Install the tools](docs/howto_install_the_tools.md).
2. `make -C 00_led_blinking` and follow [its tutorial](00_led_blinking/README.md).
3. Continue with the next phase. Each one adds one idea.

Or work in the browser: `make -C workbench` shows these tutorials with a **Run** button at each
command ([workbench](workbench/README.md)). A [3D model of the board](docs/explanation_live_view.md) shows
what happens at each step, and can show the LEDs of your own board.

![The DE10-Nano as a 3D model](docs/images/the_board_top.png)

## Phases

| Folder | You learn | Cores |
|---|---|---|
| [00_led_blinking](00_led_blinking/README.md) | a first IPCraft core in a VHDL design | `reset_generator`, `led_blinker` |
| [01_led_running](01_led_running/README.md) | parameters of a core | `led_runner` |
| [04_nios2_led](04_nios2_led/README.md) | a core with registers, used by a Nios II processor | `led_controller` |
| [04b_niosv_led](04b_niosv_led/README.md) | the same core with a RISC-V processor (Nios V) and C++ | `led_controller` |
| [05_hps_led](05_hps_led/README.md) | the same core with the ARM processor, without an operating system | `led_controller` |
| [06_nios2_interrupts](06_nios2_interrupts/README.md) | a core that interrupts the processor | `button_controller`, `virtual_buttons` |
| [06b_niosv_interrupts](06b_niosv_interrupts/README.md) | the same with the Nios V | `button_controller`, `virtual_buttons` |
| [07_hps_interrupts](07_hps_interrupts/README.md) | the same with the ARM processor and its interrupt controller | `button_controller`, `virtual_buttons` |
| [08_nios2_debug](08_nios2_debug/README.md), [08b_niosv_debug](08b_niosv_debug/README.md), [09_hps_debug](09_hps_debug/README.md) | debugging with GDB over JTAG | those of 06, 06b, 07 |
| [14_ddr3_hps_test](14_ddr3_hps_test/README.md) | the DDR3 memory, tested by the ARM processor | `led_controller` |
| [15_ddr3_fpga_hps](15_ddr3_fpga_hps/README.md) | a core that is a bus master: FPGA and ARM share memory | `ddr3_test_master` |
| [10_linux_led](10_linux_led/README.md) | Linux with Buildroot, the core from C and Python | `led_controller` |
| [11_ethernet_hps_led](11_ethernet_hps_led/README.md) | LEDs over UDP, protobuf and a web page | `led_controller` |
| [12_zephyr_led](12_zephyr_led/README.md) | the real-time operating system Zephyr | `led_controller` |
| [13_secure_boot](13_secure_boot/README.md) | encrypted FPGA design, signed Linux | `led_controller` |
| [16_field_update](16_field_update/README.md) | updates over the network with rollback | `led_controller` |
| [17_opcua_hps_led](17_opcua_hps_led/README.md) | OPC UA, the protocol of industrial automation | `led_controller` |
| [19_opcua_secure_update](19_opcua_secure_update/README.md) | OPC UA with certificates, users, encryption and signed updates | `led_controller` |
| [18_gige_camera](18_gige_camera/README.md) | a GigE Vision camera; hand-written cores described with IPCraft | `cam_frame_writer`, `hdmi_preview`, `temporal_denoise`, `sensor_correction`, `image_enhance` |

The folders have the numbers of cvsoc. The table is in the order in which to work
through them: 14 and 15 belong to the bare-metal phases. 19 is not in cvsoc.

## Documentation

- [With and without IPCraft](docs/explanation_with_and_without_ipcraft.md): the same phases in cvsoc and here
- [Architecture](docs/explanation_architecture.md): how cores, systems, build and phases fit together
- [The board](docs/reference_the_board.md): its parts and switches; [the board in the browser](docs/explanation_live_view.md)
- [How debugging on Linux works](docs/explanation_linux_debugging.md): GDB, `gdbserver`, breakpoints and the way to the board
- [The IP library](ip/README.md): the cores, and their generated register references
- [The cores in SystemVerilog](ip_sv/README.md): build a phase with `HDL=systemverilog`
- How to [install the tools](docs/howto_install_the_tools.md), [add an IP core](docs/howto_add_an_ip_core.md), [change the registers of a core](docs/howto_change_registers.md), [debug in VS Code](docs/howto_debug_in_vscode.md)

## License

[MIT](LICENSE). Files with their own notice keep their license: the device tree of the board
(`common/buildroot/board/de10_nano.dts`) and the fonts of the documentation site.
