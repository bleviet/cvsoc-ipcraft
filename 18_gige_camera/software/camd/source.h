/*
 * source.h — where camd's frames come from.
 *
 * sim:  frames are generated in software (no FPGA needed).
 * fpga: frames are written to reserved DDR by the FPGA
 *       (ip/cam_frame_writer): from the D5M sensor when TestPattern is
 *       Off, otherwise from its test-pattern generator.
 */
#ifndef SOURCE_H
#define SOURCE_H

#include <stddef.h>
#include <stdint.h>

#include "camera.h"
#include "color_table.h"

struct capture_counters {
    uint32_t frames, overflows, bad_frames;
};

struct frame_source {
    const char *name;
    /*
     * 1: the streamer paces frames by AcquisitionFrameRate (sim).
     * 0: next() blocks until the hardware has produced a frame.
     */
    int paced;
    /* Return the image (cam_payload_size bytes) for frame `frame_no`, or
     * NULL on error. */
    const uint8_t *(*next)(struct frame_source *src, const struct image_cfg *img,
                           uint32_t frame_no);
    /* Optional: called before `len` bytes at `data`, a part of the image, are read
     * (e.g. to drop old data from the caches). Any thread. */
    void (*prepare)(struct frame_source *src, const uint8_t *data, size_t len);
    /* Optional: acquisition stopped (e.g. stop the hardware writer). */
    void (*idle)(struct frame_source *src);
    /* Optional, replaces idle: no client streams, keep producing frames with
     * `img` for a local display (HDMI). Called about every 100 ms. */
    void (*preview)(struct frame_source *src, const struct image_cfg *img);
    /* Optional: housekeeping, called about once a second from the main loop
     * (e.g. reconfigure the HDMI transmitter after a hot-plug). */
    void (*poll)(struct frame_source *src);
    /* Optional: highest AcquisitionFrameRate `img` allows (default
     * FRAME_RATE_MAX). Cheap and lock-free: called under the camera lock. */
    float (*max_frame_rate)(struct frame_source *src, const struct image_cfg *img);
    /* Optional: frames from the sensor since camd started, those of them lost to FIFO
     * overflows and those dropped for a size mismatch. */
    void (*counters)(struct frame_source *src, struct capture_counters *count);
    /* Optional, both or none: the settings as they are now, and new ones, which take
     * effect with one of the next frames. Called under the camera lock. */
    void (*get_controls)(struct frame_source *src, const struct image_cfg *img,
                         struct sensor_controls *ctl, struct sensor_info *info);
    void (*set_controls)(struct frame_source *src, const struct sensor_controls *ctl);
    /* Optional: use this 3D color table (it is copied). GVCP thread. */
    void (*set_color_table)(struct frame_source *src, const struct color_table *table);
    /* Optional: a bin of the brightness histogram (ae.h); bin 0 takes a new one. GVCP thread. */
    uint32_t (*histogram)(struct frame_source *src, unsigned bin);
    /* Optional: the register of an FPGA core at `offset` (qsys/system.tcl), a multiple of 4.
     * Returns 0, or -1 if no core is there. Cheap, any thread. */
    int (*read_fpga)(struct frame_source *src, uint32_t offset, uint32_t *value);
    void (*close)(struct frame_source *src);
    int has_sensor;                     /* TestPattern Off shows a real image */
    int rgb_needs_sensor;               /* no RGB8 test patterns */
    void *priv;
};

/* Options of camd's command line. The controls are the start values: a client can change
 * them later. */
struct sensor_opts {
    double pixclk_hz;                   /* sensor pixel clock; 0: the default */
    int    dout_slew;                   /* sensor DOUT slew rate 0..7; -1: default */
    const char *vignetting_path;        /* keeps the measurement of the lens; NULL: nothing does */
    struct sensor_controls controls;
};

struct frame_source *source_sim_open(uint32_t sensor_width, uint32_t sensor_height);
struct frame_source *source_fpga_open(uint32_t sensor_width, uint32_t sensor_height,
                                      uint32_t fb_base, uint32_t fb_size,
                                      const struct sensor_opts *opts);
/* Bring the FPGA cores of a camd that was killed to rest (camd --stop-fpga), before another
 * design is loaded. Also right if there is another design. Returns 0 if that is done. */
int source_fpga_stop(void);
/* Bring-up check of the D5M pixel bus with the sensor's test patterns (camd
 * --sensor-test): the sampling phase margin, then every data line. Returns 0
 * if all is well. dout_slew < 0: the default. */
int source_fpga_sensor_test(double pixclk_hz, int dout_slew);
/* Bring-up: read ("0x49") or write ("0x49=0x00a8") sensor registers in
 * order, then print the capture statistics (camd --sensor-reg). */
int source_fpga_sensor_regs(char **specs, int n);

/*
 * Test-pattern definition shared by the sim source, the FPGA generator and
 * the Python model (ip/cam_frame_writer/tb/tpg_model.py). (x, y) are sensor coordinates,
 * so an ROI shows a crop of the same pattern.
 *
 *   Off                       0
 *   GreyHorizontalRampMoving  (x + n) mod 256
 *   ColorBar                  8 vertical 100 % bars (white, yellow, cyan,
 *                             green, magenta, red, blue, black), bar index
 *                             x * 8 / sensor_width. BayerGR8 emits the CFA
 *                             sample (row even: G R, row odd: B G); Mono8
 *                             emits Y = (77 R + 150 G + 29 B) >> 8.
 *
 * RGB8 (sim source only) uses tpg_rgb: the bar's colour, or the ramp's grey
 * in all three channels.
 */
void tpg_rgb(uint32_t pattern, uint32_t x, uint32_t n, uint32_t sensor_width, uint8_t rgb[3]);
uint8_t tpg_pixel(uint32_t pattern, uint32_t pixel_format, uint32_t x, uint32_t y,
                  uint32_t n, uint32_t sensor_width);

#endif /* SOURCE_H */
