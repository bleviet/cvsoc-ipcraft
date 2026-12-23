# The board in the browser

Beside each tutorial, the website shows a 3D model of the DE10-Nano. It follows the text: at each step it
shows which cables are in, which parts matter and what the LEDs do.

There are two sources for the LEDs:

- **Simulation**, on every website. A small program in the browser does what the design of the phase
  does. KEY0, KEY1, HPS_KEY and SW10 work there, too.
- **Live**, only in the [workbench](../workbench/README.md). **Connect to your board** shows the real
  LEDs, buttons and switches, and KEY0 and KEY1 on the screen press the buttons of the design in your
  FPGA.

## Reading the pins without a core in the design

Every FPGA has a chain of cells between its pins and its logic, the *boundary scan* of JTAG. With
the instruction `SAMPLE`, the cells take a picture of all pins while the design goes on running. So
the live view works with every design, also with one that Linux has loaded, and changes nothing in it.

`workbench/board_link.tcl` takes about 12 pictures per second. Of the 1485 cells it needs these:

| Pins | Cells |
|---|---|
| LED0 … LED7 | 969, 963, 966, 957, 999, 996, 978, 960 |
| KEY0, KEY1 | 1155, 1152 |
| SW0 … SW3 | 870, 861, 882, 873 |

The numbers were measured with designs that use only one pin at a time. A light that changes more than
about five times per second is too fast for this: some of its states are not in any picture.

## Pressing a button from the computer

`SAMPLE` can only read. For the buttons, the designs of phases 06, 06b and 07 have the core
[`virtual_buttons`](../ip/virtual_buttons/virtual_buttons.ip.yml):

```text
 KEY1, KEY0 ──> virtual_buttons ──> button_controller ──> interrupt ──> program
                      ^
 computer ── JTAG ────┘   Altera's "In-System Sources and Probes"
```

The buttons are active-low, so an AND joins the pin and the virtual button: the design sees a press if
one of both is pressed. The program cannot tell the difference. Phases 08, 08b and 09 use the same
designs and have the virtual buttons, too.

HPS_KEY and the reset buttons are not connected to the FPGA. The live view cannot press them.

## One cable for all

Only one program at a time can use the USB Blaster. If you load a design or start GDB in the
workbench, the live view pauses, shows the simulation and connects again when the step is done. With WSL2,
connecting sometimes takes half a minute. If you use the USB Blaster in a terminal, disconnect first.

Without the browser:

```bash
make -C 06_nios2_interrupts board-link     # Ctrl+D ends it
```

It prints a line for each change: whether the FPGA has a design, then LED7 to LED0, KEY1 and KEY0, SW3 to
SW0. `press 1` holds KEY0, `press 2` KEY1, `press 0` lets them go.
