# ADR-010: Noise reduction over time is a core of its own, before demosaicing

- **Status**: Accepted
- **Date**: 2026-12-26

## Context

At 14 fps in a room the image is grainy: the exposure ends at 71 ms and the auto exposure needs a high gain.
Averaging over time removes the grain without blurring the picture. The viewer can do that, but
only in the browser: other GigE Vision clients and the HDMI monitor do not profit, and `RGB8` arrives after
demosaicing and gamma, where the noise is no longer that of single pixels.

The average of a full frame needs 8 MB (12 bits per pixel and a count per block), so it has to be in the DDR3. For
every frame it is read and written once: 114 MB/s each way at 96 MHz pixel clock, at the pace of the sensor.

## Decision

- **`ip/temporal_denoise` is a core of its own**, made with IPCraft. `cam_frame_writer` sends every captured pixel
  out through the conduit `raw` and takes it back through `clean`. Switched off, the core passes the pixels unchanged
  and does not touch the memory.
- **It works on the 12-bit Bayer values**, before the image pipeline. So all formats, the statistics for the
  auto exposure and the HDMI preview get the cleaned pixels.
- **Motion is decided per block of 5 x 4 pixels** (5 pixels fill one memory word). The change of a block is compared
  with the noise at its brightness, which the core measures in every frame. Nothing has to be calibrated for a gain.
- **One Avalon port for reading and one for writing.** With a single port, Platform Designer's interconnect
  (`ENFORCE_ORDER` in the traffic limiter) lets reading and writing change only when all answers are there. A
  load test on the board reached 69 MB/s each way that way, however much it asked for.
- **A slow memory costs quality, never pixels.** If the average does not arrive in time, the rest of the frame passes
  unchanged and the average starts again. `FAULTS` counts such frames.

## Consequences

- Every pixel leaves 4 lines later. The last 4 lines follow after the sensor's last one, at its pace, because the FIFO
  of `cam_frame_writer` cannot take `RGB8` faster. The sensor's blanking of at least 9 lines is enough for that.
- `RGB8` and the average together exceed what the way to the DDR3 carries at the sensor's shortest lines. camd makes
  the lines longer then: full resolution runs at 9 instead of 14 fps. The network carries less than that anyway.
- The traffic slows the ARM cores down. For 14 fps they need the driver `software/cam_buffers`, which lets them read the
  images through their caches.
- The average takes the last 8 MB of the 64 MB for images while the filter is on. `RGB8` at full resolution then has
  3 buffers instead of 4, so camd sends only frames that are complete just then.
- The gain in signal to noise ends where the picture moves: a moving block starts again. If the whole camera
  moves, there is little gain.
- Values with more than 12 bits would need another memory format.
