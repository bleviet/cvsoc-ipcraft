# ADR-011: Corrections and look are two more cores in the pixel path

- **Status**: Accepted
- **Date**: 2026-12-27

## Context

The image pipeline did what every color camera needs. Altera's white paper
[WP-01337](https://docs.altera.com/v/u/docs/827445/high-performance-image-signal-processing-and-camera-sensor-pipeline-design-on-fpgas-white-paper)
describes a longer one: correction of defect pixels and vignetting, statistics for exposure and white balance, sharpening,
local tone mapping and a 3D color table. Altera sells these blocks as IP cores. Here they are VHDL that can be read,
without a license.

Some steps work on the Bayer pixels of the sensor, others need finished colors. All must keep up with 96 million
pixels per second, and none may hold the pixels back, because the sensor does not wait.

## Decision

- **Two cores, one for each kind of pixel.** `ip/sensor_correction` works on Bayer pixels before the white balance: defect
  pixels, vignetting, and the measurement of the white balance zones. `ip/image_enhance` works on linear RGB after the binning:
  sharpening, tone mapping, color table, histograms. `cam_frame_writer` sends its pixels out and takes them back, as it does
  for `temporal_denoise` (conduits `linear`/`flat` and `rgb`/`graded`).
- **Everything that touches a pixel is VHDL, everything that happens once per image is C.** The FPGA measures zones, tiles and
  histograms, and multiplies, compares and looks up. camd computes the factors, the exposure and the tables from that.
  The C functions are pure and have unit tests (`test_look.c`); only `pipeline.c` knows the registers.
- **Both cores start neutral.** An image is the same, bit for bit, as without them until software switches something on.
  From version 0.6.1 `camd` switches the defect correction on when it starts, because every sensor has such pixels.
- **A defect stands alone, a detail does not.** The usual rule compares a pixel with its 8 neighbors of the same color. It also
  hits lines and text one pixel wide. Light comes through the lens, though, and reaches the direct neighbors, which have other
  colors. If they rise in the same direction, the pixel stays (`KEEP_DETAIL`, from version 0.6.2).
- **No table of known defects, no limit that follows the gain.** The rule leaves few visible defects, and a table would have to
  be measured again when the sensor gets warmer or older. A limit that rises with the gain left more defects in the image, and
  the noise that it spared was better replaced, too (numbers in the engineering notebook).
- **Smooth factors come from a mesh** of 16 x 12 cells, interpolated along both axes (`mesh_gain.vhd`). Vignetting and tone
  mapping share it. It has two banks, so an image never sees half of a new mesh.
- **The color table is linear on both sides.** A small table before it puts the values on the sRGB scale, where 17 nodes per
  axis are enough, and its nodes give linear values back. So the gamma table stays where it was. The table has one bank: camd
  switches it off for a few images while it loads a new one.
- **No geometric correction (warp).** It needs the image from the memory in another order, and the way to the DDR3 is the
  scarcest resource of this board.

## Consequences

- Every pixel leaves 4 lines later (`RGB8`, `Mono8`). The blanking of the sensor of at least 9 lines is enough.
- The design has 9,186 ALMs (22 %), 348 memory blocks (63 %) and 68 DSP blocks (61 %). Before it had 5,820, 163 and 43. A third
  of the memory is left for other cores.
- `BayerGR8` leaves the pipeline before the white balance and has none of it.
- The vignetting has to be measured once for a lens, with a white sheet of paper.
- The white balance from zones needs a rough model of the color filters. Its color temperature is an estimate.
