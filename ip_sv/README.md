# The cores in SystemVerilog

IPCraft generates VHDL and SystemVerilog. The tutorials use the VHDL cores in [`ip/`](../ip/README.md).
Here is a SystemVerilog variant of each of them. They do the same and have the same names, so a phase
can be built with either:

```bash
cd 07_hps_interrupts
make HDL=systemverilog                  # in build-sv/; the VHDL design stays in build/
make program-sof HDL=systemverilog
make download-elf                       # the program is the same
make test-registers                     # tests the registers on the board
```

| Phase | Cores in SystemVerilog |
|---|---|
| 00, 01 | `reset_generator`, `led_blinker`, `led_runner`, and the top level |
| 05, 14 | `led_controller` |
| 07, 09 | `led_controller`, `button_controller`, `virtual_buttons` |
| 15 | `led_controller`, `ddr3_test_master` |
| 18 | `cam_frame_writer`, `hdmi_preview`, `temporal_denoise`, `sensor_correction`, `image_enhance` |

The other phases stop with a message.

IPCraft generates the package, the registers, the bus interface and the top level of six cores: `led_controller`,
`button_controller`, `ddr3_test_master`, `temporal_denoise`, `sensor_correction` and `image_enhance`. Only their logic
is written by hand. The RTL of the other six is written by hand completely, and IPCraft generates only the
component: `reset_generator`, `led_blinker` and `led_runner` have no registers, and `cam_frame_writer`,
`hdmi_preview` and `virtual_buttons` use the pack `cvsoc-sv-rtl`.

## What is shared

Only the RTL and the component for Platform Designer are here. Everything else is in `ip/<core>/`:

- the registers, `<core>.mm.yml`: the `.ip.yml` here imports them,
- the driver, the C header and the documentation,
- the tests.

```text
ip_sv/led_controller/
├── led_controller.ip.yml            as in ip/, but with other files          you
├── rtl/led_controller_core.sv       logic                                    you
├── rtl/*.sv                         bus, registers, top level                generated
└── altera/led_controller_hw.tcl     component for Platform Designer          generated
```

The interface is in both `.ip.yml` files. If they differ, `make test` reports it.

## Commands

```bash
make list                               # cores and versions
make generate CORE=led_controller       # after a change of the YAML
make verify                             # are the generated files up to date?
make test                               # the tests of ip/ on these cores, with Verilator
make test REFERENCE=1                   # the same, and compare with the VHDL cores
```

With `REFERENCE=1` the VHDL core runs next to its variant ([`reference.py`](reference.py)). GHDL translates it to
Verilog for that. All outputs must be equal at every clock edge. So after a change of a VHDL core this shows whether
the variant still does the same. It does not work for `virtual_buttons`, which has an Altera component inside.

After a change of registers, generate the core in `ip/` first. It records the new register layout.

## A VHDL top level and a SystemVerilog core

`entity work.led_blinker` finds only VHDL. Quartus reports `design library "work" does not contain primary unit`
for a SystemVerilog module. So phases 00 and 01 have a second top level, `hdl/de10_nano_top.sv`. A VHDL top level
with a component declaration works, too. Phase 07 does it for `virtual_buttons`, and all phases for their system of
Platform Designer.

## What only Quartus rejects

Verilator accepts these, Quartus 21.1 and 25.1 do not:

- `for (genvar i = 0; …)` at module level. Write `genvar i;` and put the loop between `generate` and `endgenerate`.
- An assignment to a field of a `struct` with a name like `first`, `last`, `len` or `sum`. IPCraft calls such fields
  `first_reg` and so on.

Phase 18 needs Quartus 25.1 with these cores. With 21.1.1 the design misses the hold time of the pixel clock by 0.01 ns
(two seeds tried). The VHDL cores meet it with both versions.
