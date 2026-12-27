/*
 * mesh.h — the mesh of factors over the image that sensor_correction and image_enhance
 * share (ip/sensor_correction/rtl/mesh_gain.vhd): 16 x 12 cells, so 17 x 13 nodes.
 */
#ifndef MESH_H
#define MESH_H

#include <math.h>
#include <stdint.h>

#define MESH_CELLS_X    16
#define MESH_CELLS_Y    12
#define MESH_NODES_X    (MESH_CELLS_X + 1)
#define MESH_NODES_Y    (MESH_CELLS_Y + 1)
#define MESH_UNIT       512.0           /* a factor of 1.0 */
#define MESH_VALUE_MAX  4095

static inline uint32_t mesh_value(double gain)
{
    double v = gain * MESH_UNIT + 0.5;

    return v < 0.0 ? 0 : v > MESH_VALUE_MAX ? MESH_VALUE_MAX : (uint32_t)v;
}

/* Cells per pixel, in 1/65536. */
static inline uint32_t mesh_step(uint32_t cells, uint32_t pixels)
{
    return cells * 65536u / pixels;
}

#endif /* MESH_H */
