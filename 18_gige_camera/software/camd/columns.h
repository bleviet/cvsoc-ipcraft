/*
 * columns.h — the column correction: vertical lines that the sensor adds.
 *
 * Each column of the sensor has an amplifier with a small offset of its own, one for
 * the even and one for the odd rows. At a high gain the offsets show as vertical
 * lines. They do not depend on the light, so camd measures them in nearly dark images
 * (the shortest exposure) and the FPGA subtracts them (ip/cam_frame_writer,
 * isp_columns.vhd).
 *
 * One measurement at COLUMNS_GAIN serves all gains: above the highest analog gain the
 * lines grow with the digital gain alone. Below it they become weaker and take another
 * form, so the correction fades out. Measured on the board (2026-12-27): see "Vertical
 * lines" in doc/engineering-notebook.md.
 *
 * Pure functions, unit-tested on the host (test_columns.c).
 */
#ifndef COLUMNS_H
#define COLUMNS_H

#include <stdint.h>

#define COLUMNS_WIDTH_MAX   2592
#define COLUMNS_GAIN        31.5        /* the sensor makes it of COLUMNS_ANALOG_MAX ... */
#define COLUMNS_DIGITAL     2.25        /* ... and this digital gain */
#define COLUMNS_ROWS        4096        /* rows to add up: the noise of a value is then 1/45 */
#define COLUMNS_ANALOG_MIN  12.0        /* the correction starts above this analog gain ... */
#define COLUMNS_ANALOG_MAX  15.75       /* ... and is complete here */
#define COLUMNS_LEVEL_MAX   18.0        /* 8-bit mean; more is light: black is about 13 */
#define COLUMNS_VALUE_MAX   511         /* 10 bits, signed, in 1/4 of a 12-bit step */

struct columns {
    uint32_t width;
    uint32_t rows[2];                   /* added up so far: even, odd */
    uint32_t sum[2][COLUMNS_WIDTH_MAX];
};

void columns_start(struct columns *c, uint32_t width);
/* Add a BayerGR8 image, `height` rows of the width given to columns_start. */
void columns_add(struct columns *c, const uint8_t *frame, uint32_t height);
/* The values to subtract at COLUMNS_GAIN, table[row mod 2][column]: how far each column
 * is from the mean of its color. Returns the mean level, or a negative number if there are
 * no images or if they are too bright to show the sensor's own pattern. */
double columns_table(const struct columns *c, int16_t table[2][COLUMNS_WIDTH_MAX]);
/* The factor for the table at a gain, in 1/256; 0: no correction. analog and digital are
 * the two parts of the gain. */
uint32_t columns_scale(double analog, double digital);

#endif /* COLUMNS_H */
