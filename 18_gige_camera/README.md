# 18: A GigE Vision camera

The DE10-Nano with a Terasic TRDB-D5M camera board becomes a network camera that standard software
such as Aravis understands. This is the largest project here: three cores with 81 registers, a DDR3 frame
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
          │     ▲
          ▼     │
        temporal_denoise <──> average of the last frames in the DDR3
        sensor_correction     defect pixels, dark corners
        image_enhance         sharpness, shadows, color table
```

| Part | Where |
|---|---|
| Capture, image pipeline, frame writer | [`ip/cam_frame_writer`](../ip/cam_frame_writer/docs/cam_frame_writer_registers.md) |
| Noise reduction over time | [`ip/temporal_denoise`](../ip/temporal_denoise/docs/temporal_denoise_registers.md) |
| Corrections of the sensor and the lens, white balance zones | [`ip/sensor_correction`](../ip/sensor_correction/docs/sensor_correction_registers.md) |
| Sharpness, tone mapping, color table, histograms | [`ip/image_enhance`](../ip/image_enhance/docs/image_enhance_registers.md) |
| HDMI output of the newest frame | [`ip/hdmi_preview`](../ip/hdmi_preview/docs/hdmi_preview_registers.md) |
| System and top level | `qsys/system.tcl`, `hdl/de10_nano_top.vhd` |
| Camera program: sensor, exposure, GigE Vision | `software/camd/` |
| Clients and tests | `client/` |

![Symbol of cam_frame_writer](../docs/images/cam_frame_writer.svg)

## IPCraft for existing VHDL

The cores of the other phases were made with IPCraft from the start: it generates their registers.
`temporal_denoise`, `sensor_correction` and `image_enhance` are among them. The other two are older. Their VHDL was complete, including the register decoder. Here the IPCraft
description was added afterwards, with another scaffold pack:

| | `scaffold_pack: cvsoc` | `scaffold_pack: cvsoc-rtl` |
|---|---|---|
| Bus and registers | generated | your VHDL |
| Component, C header, GenICam description, documentation | generated | generated |
| Do description and VHDL agree? | always, one follows from the other | `make test` compares them |

`software/camd/source_fpga.c` uses the generated headers, so the registers are no longer defined
a second time in C. The comparison is in `ip/testing/register_map.py`.

```bash
make -C ../ip test CORE="cam_frame_writer hdmi_preview temporal_denoise sensor_correction image_enhance"   # needs GHDL, some minutes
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
   make load-driver BOARD=192.168.1.100     # optional, see below
   make sensor-test BOARD=192.168.1.100     # checks the data lines of the camera
   make run-camd    BOARD=192.168.1.100
   make verify-stream BOARD=192.168.1.100   # checks every pixel of the test patterns
   make viewer      BOARD=192.168.1.100
   ```

<!-- run: build -->

<!-- run: rbf -->

<!-- run: load -->

<!-- run: driver -->

<!-- run: sensor -->

<!-- run: camera -->

<!-- run: verify-board -->

<!-- run: viewer-board -->

The sensor's pixel clock is 96 MHz, for 14 fps in full resolution. That needs the D5M directly on the header. Over a cable
camd finds no clean way to read the sensor at 96 MHz and takes 32 MHz after about 25 s (4.7 fps); `make run-camd BOARD=… PIXCLK_MHZ=32`
starts with that at once. `sensor-test` shows how much margin is left. See [the measurements](doc/engineering-notebook.md#without-the-cable-48-and-96-mhz).

`load-driver` loads a small driver ([`software/cam_buffers`](software/cam_buffers/cam_buffers.c)) that lets the
ARM cores read the images through their caches. The camera works without it, but sending then takes nearly all of both
cores, and with noise reduction the full 14 fps are not reached. The driver must fit the kernel on the SD card, so it
needs the kernel that a Linux phase has built here (`make -C ../11_ethernet_hps_led buildroot`).

For the full frame rate the PC must accept large packets: switch on jumbo frames (4 KB or more) in the settings of its
network adapter. `run-camd` sets up the board's side, and the clients find out by themselves how large the packets may be.

Exposure time, gain and white balance are automatic. The viewer's **Sensor** tab switches to manual values, and has the settings
of the monitor and an aid for focusing. They take effect while the stream goes on, and stay until camd is restarted. The button
`>_` (or the key T) shows the commands behind the settings: what the viewer sent to the camera, and the command lines that do the
same without the viewer:

```bash
python3 client/gev.py --host 192.168.1.100 get                    # all settings; "set" needs the viewer stopped
python3 client/gev.py --host 192.168.1.100 set ExposureAuto=0 ExposureTime=20000 Gain=2
make run-camd BOARD=192.168.1.100 CAMD_ARGS="--exposure-us 20000 --gain 2"     # values to start with
```

The chip button (or the key R) opens the registers of the FPGA cores, with the meaning of every field and values that are
read once a second. The same in the terminal, also while the viewer runs:

```bash
python3 client/gev.py --host 192.168.1.100 registers temporal_denoise          # without a name: all cores
```

They can only be read: writing them would go around the limits that camd checks. The viewer does not know the registers
itself. IPCraft generates their description from the memory maps
([`sw/<core>_genicam.xml`](../ip/temporal_denoise/sw/temporal_denoise_genicam.xml)), camd carries it as a part of its GenICam
description, and every GigE Vision client can read it from the camera.

`load-fpga` lasts until the next restart of the board; it writes nothing to the SD card.

### Corrections and look

The FPGA can do more with an `RGB8` or `Mono8` image. Only the correction of defect pixels is on at first. The
viewer has it in the tab **Look**:

| Setting | What it does |
|---|---|
| Sharpness | makes edges stand out and leaves the noise alone |
| Shadows | brightens the dark parts of the image, not the bright ones (local tone mapping) |
| Color table | replaces every color as a `.cube` file says, the format of photo and film programs |
| Defect pixels | replaces single pixels that shine or stay dark, and leaves thin lines and small text alone; most show with a long exposure and a high gain |
| Dark corners | makes the corners as bright as the middle |

For **Dark corners** the camera has to measure its lens once: hold an evenly lit white sheet of paper in front of it, so that it
fills the image, and press *Measure the lens*. It keeps the result in `/var/lib/camd-vignetting.txt`.

To try a color table without a photo program:

```bash
python3 client/color_table.py write sepia build/sepia.cube      # also: vivid, warm, cool, red-only, neutral
```

Choose the file in the viewer, or send it without the viewer:

```bash
python3 client/color_table.py --host 192.168.1.100 send build/sepia.cube
python3 client/gev.py --host 192.168.1.100 set ColorTable=1
```

The tab **Sensor** has two more choices for the automatics. *Metering* says what the exposure is judged by; with *Highlights* bright
parts do not turn white. *White is taken from: Zones* finds the white balance also from a wrong start. How all this works and what it
brings is in the [notebook](doc/engineering-notebook.md#corrections-and-look-in-the-fpga), the reasons are in
[ADR-011](doc/adr/ADR-011-corrections-and-look.md).

### Serial console

The connector button (or the key U) opens the serial console of the board under the picture, so no PuTTY is needed. Connect the
UART socket of the board (J4, Mini-USB) to the PC. The viewer takes the first port with a chip of FTDI, as the board has one, at
115200 baud. Another one can be chosen in the panel, or with `VIEWER_ARGS="--serial COM5"`.

- **A board that does not answer:** `make viewer BOARD=…` starts anyway and goes on trying. The console shows what U-Boot and Linux
  write, and the picture comes by itself when the camera is ready.
- **The start of the board stays visible:** the viewer keeps the last 256 KB, also while the panel is closed or the page is loaded
  again. **Save log** writes them into a text file.
- **Keys:** everything goes to the board, also Ctrl+C. With a selection Ctrl+C copies, and Ctrl+V pastes. F6 leaves the terminal, then
  the keys of the viewer work again. The browser keeps a few for itself, for example Ctrl+W, which closes the page.
- **Long lines or `vi` look wrong:** a serial line does not tell the board how large the window is. Type `resize` there.
- **"In use by another program":** a port belongs to one program at a time. Close PuTTY, then press **Connect**. The other way round,
  **Disconnect** gives the port to other programs.

The console has three layers: [`serial_port.py`](client/serial_port.py) opens the port on Windows or Linux,
[`console.py`](client/console.py) keeps it open and remembers the output, and the page draws it with
[xterm.js](client/vendor/xterm/SOURCE.txt). As with every serial console, whoever can use it can log in on the board. Therefore the
viewer answers only this PC, and refuses requests from other web pages.

### Updates

`load-fpga`, `load-driver` and `run-camd` are for development. For a camera that is in use there is one signed package with
the FPGA design, camd and the kernel modules, as in [phase 16](../16_field_update/README.md):

```bash
make install-firmware BOARD=192.168.1.100                  # the update service and this version
make firmware-status  BOARD=192.168.1.100
make update-firmware  BOARD=192.168.1.100 VERSION=0.4.1    # later: another version
```

The viewer can do the last step without SSH. `make firmware VERSION=0.4.1` writes the package to `build/firmware/`; the button
with the version at the top right installs it and shows the result. The picture goes on while the package is sent. Then the
camera is away for some seconds, and its settings return to their start values. On the command line, with the viewer stopped:

```bash
python3 client/firmware.py --host 192.168.1.100 install build/firmware/camera-0.4.1.tar     # or: status
```

Both use the features of the GenICam standard for files (`FileAccessControl`), so other GenICam programs can send
a package too: write it to the file `FirmwareUpdate`, then execute `FirmwareInstall`. GigE Vision has no login and no encryption.
Anyone in the network can send a package, but the board installs only those with the right signature,
and none that is older than the running version.

[`software/update/camera_update.py`](software/update/camera_update.py) says how the camera is stopped, started and checked. The
rest is shared with phase 16: two slots, signatures, and the way back. An update counts as good only if camd answers and
everything still works that worked before: the sensor, and the pictures that arrive from it. Otherwise the old version comes
back by itself.

`install-firmware` puts the service into the RAM of the board, so a restart removes it. With `PERMANENT=1` it goes to the SD
card (`/opt/camera`) and the camera starts with Linux. It then replaces the LED programs of the image, because
only one design can be in the FPGA. To undo that: `rm /etc/init.d/S60camera` on the board, and restart it.

The first package creates the private key `.keys/update.pem`. Keep a copy: the board accepts only updates that this key has
signed. The update service itself is not a part of the package: `install-firmware` renews it.

WSL cannot receive the stream of the board. There, `verify-stream` and `viewer` use the Python of Windows;
if it is missing, install it on Windows: `winget install astral-sh.uv`, then `uv python install`.

## Read more

- [Engineering notebook](doc/engineering-notebook.md): measurements, findings and operation in detail
- Decisions: [packets](doc/adr/ADR-001-gvsp-packetization.md),
  [the way to the DDR3](doc/adr/ADR-008-frame-write-path.md), [I2C](doc/adr/ADR-009-sensor-i2c.md),
  [noise reduction](doc/adr/ADR-010-noise-reduction.md)
