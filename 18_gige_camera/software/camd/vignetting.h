/*
 * vignetting.h — the lens makes the corners of an image darker than its middle, and not
 * equally for all colors. This finds the correction from images of an evenly lit white
 * sheet of paper, and computes the factors for the FPGA (ip/sensor_correction).
 *
 * The brightness is modeled as
 *
 *     s(x, y) = level + slope_x x + slope_y y + level (a r^2 + b r^4)
 *
 * x, y and r are distances from the middle of the sensor; r is 1 in the corners. The two
 * slopes describe light that comes from one side. No sheet is lit perfectly, so they are
 * dropped, and the correction is symmetric around the middle.
 *
 * Pure functions, unit-tested on the host (test_look.c).
 */
#ifndef VIGNETTING_H
#define VIGNETTING_H

#include <stdint.h>

#include "mesh.h"

#define VIGNETTING_COLORS   3           /* red, green, blue */
#define ZONES_X             8
#define ZONES_Y             6

/* Sums of the pixels of a zone, as ip/sensor_correction measures them. */
struct zone {
    uint32_t sum[VIGNETTING_COLORS];
    uint32_t cells;                     /* 2x2 cells in the sums */
    uint32_t saturated;                 /* 2x2 cells left out for a saturated pixel */
};

struct vignetting {
    int    valid;
    double a[VIGNETTING_COLORS], b[VIGNETTING_COLORS];
};

/* The part of the sensor that an image shows, in pixels of the sensor. */
struct sensor_window {
    double left, top, width, height;
    double sensor_width, sensor_height;
};

enum vignetting_error {
    VIGNETTING_OK = 0,
    VIGNETTING_SATURATED,               /* too bright */
    VIGNETTING_DARK,                    /* too dark, or zones without a value */
    VIGNETTING_UNEVEN,                  /* not a plain sheet */
};

/* Fit the model to the zones of an image that shows the whole sensor. */
enum vignetting_error vignetting_fit(const struct zone zones[ZONES_Y][ZONES_X],
                                     const struct sensor_window *w, struct vignetting *v);
const char *vignetting_error_text(enum vignetting_error e);

/* The factor at a distance r from the middle (corner: 1). */
double vignetting_gain(const struct vignetting *v, int color, double r);
/* The factors at the nodes of the mesh. */
void vignetting_mesh(const struct vignetting *v, int color, const struct sensor_window *w,
                     double nodes[MESH_NODES_Y][MESH_NODES_X]);

/* One line of text, to keep the result. Return 0, or -1. */
int vignetting_save(const struct vignetting *v, const char *path);
int vignetting_load(struct vignetting *v, const char *path);

#endif /* VIGNETTING_H */
