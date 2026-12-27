/*
 * tone.h — local tone mapping: dark parts of the image become brighter, bright parts stay.
 *
 * The FPGA measures the mean brightness of 16 x 12 tiles and multiplies each pixel with a
 * factor between those at the nodes of a mesh (ip/image_enhance). This computes the
 * factors. A tile that is n times darker than the image as a whole gets brighter by
 * n^(strength / 2), at most TONE_GAIN_MAX. Neighbors are averaged, so there are no visible
 * borders, and in time the factors move slowly, so the image does not flicker.
 *
 * No factor is below 1: that would turn saturated white into grey. To keep more of the
 * bright parts, meter for the highlights (ae.h).
 *
 * Pure functions, unit-tested on the host (test_look.c).
 */
#ifndef TONE_H
#define TONE_H

#include <stdint.h>

#include "mesh.h"

#define TONE_GAIN_MAX   4.0

struct tile {
    uint32_t sum;                       /* of the brightness, 12-bit values */
    uint32_t pixels;
};

/* Move `nodes` towards the factors for an image with these tiles. strength: 0 to 1.
 * step: the part of the way to go, 1 = at once. */
void tone_mesh(const struct tile tiles[MESH_CELLS_Y][MESH_CELLS_X], double strength,
               double step, double nodes[MESH_NODES_Y][MESH_NODES_X]);

#endif /* TONE_H */
