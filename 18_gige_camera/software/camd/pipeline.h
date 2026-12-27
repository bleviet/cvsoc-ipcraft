/*
 * pipeline.h — the two cores in the FPGA that correct and improve the image:
 * ip/sensor_correction (defect pixels, vignetting, white balance zones) and
 * ip/image_enhance (sharpening, local tone mapping, 3D color table, histograms).
 *
 * This knows the registers and when they may change. What the values should be is computed in
 * vignetting.h, tone.h, white.h and color_table.h. The stream thread alone calls it.
 */
#ifndef PIPELINE_H
#define PIPELINE_H

#include <stdint.h>

#include "ae.h"
#include "color_table.h"
#include "look.h"
#include "tone.h"
#include "vignetting.h"

/* Where the cores are, see qsys/system.tcl */
#define CORRECT_BASE        0x300u
#define ENHANCE_BASE        0x400u

/* The image that the cores get. */
struct pipeline_image {
    struct sensor_window window;        /* the part of the sensor */
    uint32_t raw_width, raw_height;     /* before the demosaicing */
    uint32_t width, height;             /* after the binning */
    int      whole;                     /* shows the whole sensor */
};

struct pipeline {
    volatile uint32_t *csr;             /* registers of all cores */
    const char *path;                   /* of the vignetting calibration, or NULL */

    struct pipeline_look  look;
    struct pipeline_image image;
    double   gain, gain_red, gain_blue; /* of the sensor; red and blue relative to green */
    int      running;

    struct vignetting vignetting;
    enum calibration_state calibration;
    int      calibration_frames;        /* so far, below 0: still waiting */
    uint64_t calibration_sum[ZONES_Y][ZONES_X][5];

    unsigned correct_bank, tone_bank;   /* meshes in use */
    double   tone[MESH_NODES_Y][MESH_NODES_X];
    int      tone_frames;               /* since the start */

    struct color_table table;
    int      table_ready;
    uint32_t table_pending;             /* 0, or load the table from this frame on */

    uint32_t frames;                    /* of image_enhance, at the last pipeline_frame */
};

/* Check that the cores are there. Returns 0, or -1. */
int  pipeline_init(struct pipeline *p, volatile uint32_t *csr, const char *calibration_path);
/* Before the first image of a stream; the capture is stopped. */
void pipeline_start(struct pipeline *p, const struct pipeline_image *image,
                    const struct pipeline_look *look);
void pipeline_set_look(struct pipeline *p, const struct pipeline_look *look);
void pipeline_set_gains(struct pipeline *p, double gain, double red, double blue);
/* Copies the table and uses it as soon as no image needs the old one. */
void pipeline_set_table(struct pipeline *p, const struct color_table *table);
/* Measure the vignetting with the next images: they must show a white sheet. */
void pipeline_calibrate(struct pipeline *p);
/* Once per image. */
void pipeline_frame(struct pipeline *p);
void pipeline_stop(struct pipeline *p);

/* Statistics of the last complete image. Return 0, or -1 if there is none. */
int  pipeline_zones(const struct pipeline *p, struct zone zones[ZONES_Y][ZONES_X]);
int  pipeline_histogram(const struct pipeline *p, struct ae_histogram *h);
uint32_t pipeline_defects(const struct pipeline *p);

#endif /* PIPELINE_H */
