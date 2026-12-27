/* test_columns.c — host unit test of the column correction (make check). */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "columns.h"

static int failures;

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "%s:%d: FAIL %s\n", __FILE__, __LINE__, #cond); \
        failures++; \
    } \
} while (0)

#define W 64
#define H 128

static struct columns c;
static uint8_t frame[W * H];
static int16_t table[2][COLUMNS_WIDTH_MAX];

/* What a column adds, in 8-bit steps; other values in the odd rows. */
static double offset(int x, int y)
{
    return ((x * 7 + (y & 1) * 5) % 9 - 4) * 0.6;
}

/* Dark images as the sensor sends them: noise larger than a step, whole numbers. */
static void add_frames(int n, double level)
{
    for (int i = 0; i < n; i++) {
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++) {
                double noise = (rand() / (double)RAND_MAX + rand() / (double)RAND_MAX - 1.0) * 5.0;
                double v = floor(level + (x & 1) + offset(x, y) + noise);

                frame[y * W + x] = (uint8_t)(v < 0 ? 0 : v > 255 ? 255 : v);
            }
        columns_add(&c, frame, H);
    }
}

static void test_table(void)
{
    double worst = 0.0, level;

    columns_start(&c, W);
    CHECK(columns_table(&c, table) < 0);              /* no images */
    add_frames(COLUMNS_ROWS / H, 13.0);
    level = columns_table(&c, table);
    CHECK(level > 12.0 && level < 14.0);
    for (int y = 0; y < 2; y++)
        for (int color = 0; color < 2; color++) {
            double mean = 0.0, sum = 0.0;

            for (int x = color; x < W; x += 2) {
                mean += offset(x, y) / (W / 2);
                sum += table[y][x];
            }
            CHECK(fabs(sum / (W / 2)) < 1.0);         /* the level of a color stays */
            for (int x = color; x < W; x += 2)
                worst = fmax(worst, fabs(table[y][x] / 64.0 - (offset(x, y) - mean)));
        }
    CHECK(worst < 0.2);                               /* of an 8-bit step */

    /* Light in the images: not the sensor's own pattern. */
    columns_start(&c, W);
    add_frames(4, 30.0);
    CHECK(columns_table(&c, table) < 0);

    /* A defect column stays within what the FPGA can store. */
    columns_start(&c, W);
    for (int i = 0; i < W * H; i++)
        frame[i] = i % W == 10 ? 200 : 10;
    columns_add(&c, frame, H);
    CHECK(columns_table(&c, table) > 0);
    CHECK(table[0][10] == COLUMNS_VALUE_MAX && table[1][10] == COLUMNS_VALUE_MAX);
}

static void test_scale(void)
{
    uint32_t last = 0;

    CHECK(columns_scale(15.75, 2.25) == 256);   /* as measured */
    CHECK(columns_scale(15.75, 4.5) == 512);
    CHECK(columns_scale(15.75, 1.125) == 128);
    CHECK(columns_scale(8.0, 1.125) == 0);
    CHECK(columns_scale(1.0, 1.125) == 0);
    CHECK(columns_scale(15.75, 100.0) == 4095);
    for (double a = 8.0; a <= 15.75; a += 0.25) {     /* fades in without a jump */
        uint32_t v = columns_scale(a, 1.125);

        CHECK(v >= last && v - last <= 9);
        last = v;
    }
}

int main(void)
{
    srand(1);
    test_table();
    test_scale();
    if (failures) {
        fprintf(stderr, "test_columns: %d failure(s)\n", failures);
        return EXIT_FAILURE;
    }
    printf("test_columns: OK\n");
    return EXIT_SUCCESS;
}
