/*
 * color_table.h — a 3D color table for the FPGA (ip/image_enhance) from a .cube file, the
 * format that programs for photos and films use for their looks.
 *
 * A .cube file maps colors as a monitor gets them (sRGB). The FPGA works with values that are
 * linear in light, so it needs two tables: `shaper` puts the linear values on the sRGB
 * scale, and the nodes give linear values back. The gamma table of the camera
 * comes after that, as without a color table.
 *
 * Pure functions, unit-tested on the host (test_look.c).
 */
#ifndef COLOR_TABLE_H
#define COLOR_TABLE_H

#include <stddef.h>
#include <stdint.h>

#define COLOR_NODES         17
#define COLOR_SHAPER_SIZE   4096
#define COLOR_CUBE_MAX      65          /* nodes per axis in a file */

struct color_table {
    uint16_t node[COLOR_NODES][COLOR_NODES][COLOR_NODES][3];    /* [r][g][b], linear, 12 bit */
};

/* The curve before the table: linear 12-bit value -> place, 256 per node. */
uint32_t color_shaper(uint32_t linear);
/* The table that changes nothing. */
void color_table_identity(struct color_table *t);
/* Read a .cube file with a 3D table of any size up to COLOR_CUBE_MAX. Returns 0, or -1 with
 * *error set to a text. */
int color_table_parse(const char *text, size_t len, struct color_table *t, const char **error);

#endif /* COLOR_TABLE_H */
