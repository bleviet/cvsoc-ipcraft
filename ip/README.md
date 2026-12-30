# The IP library

| Core | What it does | Registers | Pack |
|---|---|---|---|
| [`reset_generator`](reset_generator/reset_generator.ip.yml) | reset after the start of the FPGA | none | `cvsoc` |
| [`led_blinker`](led_blinker/led_blinker.ip.yml) | blinks one LED | none | `cvsoc` |
| [`led_runner`](led_runner/led_runner.ip.yml) | a light that runs over the LEDs | none | `cvsoc` |
| [`led_controller`](led_controller/led_controller.ip.yml) | LEDs, set by software | [2](led_controller/docs/led_controller_registers.md) | `cvsoc` |
| [`button_controller`](button_controller/button_controller.ip.yml) | debounced buttons with interrupt | [4](button_controller/docs/button_controller_registers.md) | `cvsoc` |
| [`virtual_buttons`](virtual_buttons/virtual_buttons.ip.yml) | presses the buttons from the computer, over JTAG | none | `cvsoc-rtl` |
| [`ddr3_test_master`](ddr3_test_master/ddr3_test_master.ip.yml) | writes and checks memory as a bus master | [6](ddr3_test_master/docs/ddr3_test_master_registers.md) | `cvsoc` |
| [`cam_frame_writer`](cam_frame_writer/cam_frame_writer.ip.yml) | camera capture, image pipeline, frame buffer | [63](cam_frame_writer/docs/cam_frame_writer_registers.md) | `cvsoc-rtl` |
| [`temporal_denoise`](temporal_denoise/temporal_denoise.ip.yml) | noise reduction for a camera, averages over time | [9](temporal_denoise/docs/temporal_denoise_registers.md) | `cvsoc` |
| [`sensor_correction`](sensor_correction/sensor_correction.ip.yml) | defect pixels, vignetting and white balance zones of a camera | [12](sensor_correction/docs/sensor_correction_registers.md) | `cvsoc` |
| [`image_enhance`](image_enhance/image_enhance.ip.yml) | sharpness, tone mapping, 3D color table and histograms | [16](image_enhance/docs/image_enhance_registers.md) | `cvsoc` |
| [`hdmi_preview`](hdmi_preview/hdmi_preview.ip.yml) | shows a frame buffer on HDMI | [9](hdmi_preview/docs/hdmi_preview_registers.md) | `cvsoc-rtl` |

## Folder of a core

```text
led_controller/
├── led_controller.ip.yml            interfaces                               you
├── led_controller.mm.yml            registers                                you
├── rtl/led_controller_core.vhd      logic                                    you
├── rtl/*.vhd                        bus, registers, top level                generated
├── altera/led_controller_hw.tcl     component for Platform Designer          generated
├── sw/led_controller.h              driver                                   you
├── sw/led_controller_regs.h         offsets and masks                        generated
├── docs/led_controller_registers.md register reference                       generated
├── tb/led_controller_behavior.py    tests of the logic                       you
└── tb/...                           tests of the registers                   generated
```

The camera cores also have `sw/<core>_genicam.xml`, generated: their registers for GigE Vision clients.

IPCraft also writes `.ipcraft/baseline/`: what it generated last. With that it recognizes changes
that somebody made by hand. The folder belongs in version control.

## Commands

```bash
make list                                  # cores and versions
make generate CORE=led_controller          # after a change of the YAML
make verify                                # are the generated files up to date?
make test                                  # simulate all cores
make test CORE=led_controller WAVES=1      # with waveforms, in .sim/led_controller/ (or WAVES=ghw,vcd)
make render                                # symbols, in ../docs/images/
```

`generate` and `verify` need an IPCraft newer than 1.8.0; an older one stops with an error. `IPCRAFT=` takes another
one than the installed command, for example one that you built from its repository:

```bash
make verify IPCRAFT="node $HOME/.cache/ipcraft-main/dist/cli.js"
```

`testing/` has the helpers of the tests: a bus master that knows the register names, a memory model, and
the comparison of a memory map with hand-written VHDL and with the GenICam description.

- [How to add a core](../docs/howto_add_an_ip_core.md)
- [How to change registers](../docs/howto_change_registers.md)
