# 18: A GigE Vision camera

The DE10-Nano with a Terasic TRDB-D5M camera board becomes a network camera that standard software
such as Aravis understands. This is the largest project here: two cores with 72 registers, a DDR3 frame
buffer, HDMI output and a server in C.

It is still being developed in cvsoc. This is its state of December 2026.

## Without the board

<!-- run: setup -->

```bash
cd 18_gige_camera
make                 # tests of the camera program
make sim             # a camera on your PC, with test images
```

<!-- run: test -->

<!-- run: sim -->

While `make sim` runs, open a second terminal:

```bash
make viewer          # opens the page in the browser
make verify-stream   # checks that every pixel of the test patterns arrives
```

<!-- run: viewer -->

<!-- run: verify -->

The image is black at first, because there is no sensor. Select a test pattern as the source.
A camera sends to one client only, so stop the viewer before `make verify-stream`.

## How an image travels

```text
D5M ──> cam_frame_writer ──> DDR3 ──> camd (Linux) ──> network ──> viewer
        demosaic, white        └────> hdmi_preview ──> monitor
        balance, gamma
```

| Part | Where |
|---|---|
| Capture, image pipeline, frame writer | [`ip/cam_frame_writer`](../ip/cam_frame_writer/docs/cam_frame_writer_registers.md) |
| HDMI output of the newest frame | [`ip/hdmi_preview`](../ip/hdmi_preview/docs/hdmi_preview_registers.md) |
| System and top level | `qsys/system.tcl`, `hdl/de10_nano_top.vhd` |
| Camera program: sensor, exposure, GigE Vision | `software/camd/` |
| Clients and tests | `client/` |

![Symbol of cam_frame_writer](../docs/images/cam_frame_writer.svg)

## IPCraft for existing VHDL

The cores of the other phases were made with IPCraft from the start: it generates their registers.
These two are older. Their VHDL was complete, including the register decoder. Here the IPCraft
description was added afterwards, with another scaffold pack:

| | `scaffold_pack: cvsoc` | `scaffold_pack: cvsoc-rtl` |
|---|---|---|
| Bus and registers | generated | your VHDL |
| Component, C header, documentation | generated | generated |
| Do description and VHDL agree? | always, one follows from the other | `make test` compares them |

`software/camd/source_fpga.c` uses the generated headers, so the 72 registers are no longer defined
a second time in C. The comparison is in `ip/testing/register_map.py`.

```bash
make -C ../ip test CORE="cam_frame_writer hdmi_preview"      # needs GHDL, about 90 seconds
```

<!-- run: core-test -->

## With the board

You need the D5M on the GPIO header JP1 (GPIO 0), a board with the image of
[phase 11](../11_ethernet_hps_led/README.md) or later, and your SSH key on it (`ssh-copy-id`).

![The D5M stands on JP1, its lens looks away from the board](../docs/images/the_camera.png)

Plug the camera in or out only while the board has no power.

1. Keep Linux away from the last 64 MB of the memory, where the images go. On the board:

   ```bash
   mount /dev/mmcblk0p2 /mnt
   echo 'extra_args=mem=960M' > /mnt/uEnv.txt
   umount /mnt && reboot
   ```

   After the restart `cat /proc/cmdline` ends with `mem=960M`.

<!-- run: memory -->

2. Build and start:

   ```bash
   make compile check_timing rbf
   make load-fpga   BOARD=192.168.1.100
   make sensor-test BOARD=192.168.1.100     # checks the data lines of the camera
   make run-camd    BOARD=192.168.1.100
   make verify-stream BOARD=192.168.1.100   # checks every pixel of the test patterns
   make viewer      BOARD=192.168.1.100
   ```

<!-- run: build -->

<!-- run: rbf -->

<!-- run: load -->

<!-- run: sensor -->

<!-- run: camera -->

<!-- run: verify-board -->

<!-- run: viewer-board -->

The sensor's pixel clock is 32 MHz. With the D5M directly on the header, without a cable, it can be faster:
`make run-camd BOARD=… PIXCLK_MHZ=96` (or 48). Run `sensor-test` with the same `PIXCLK_MHZ` first: it
shows how much margin is left. See [the measurements](doc/engineering-notebook.md#without-the-cable-48-and-96-mhz).

`load-fpga` lasts until the next restart of the board; it writes nothing to the SD card.

WSL cannot receive the stream of the board. There, `verify-stream` and `viewer` use the Python of Windows;
if it is missing, install it on Windows: `winget install astral-sh.uv`, then `uv python install`.

## Read more

- [Engineering notebook](doc/engineering-notebook.md): measurements, findings and operation in detail
- Decisions: [packets](doc/adr/ADR-001-gvsp-packetization.md),
  [the way to the DDR3](doc/adr/ADR-008-frame-write-path.md), [I2C](doc/adr/ADR-009-sensor-i2c.md)
