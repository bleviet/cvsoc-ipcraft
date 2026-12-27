/* columns.c — see columns.h. */
#include "columns.h"

#include <math.h>
#include <string.h>

void columns_start(struct columns *c, uint32_t width)
{
    memset(c, 0, sizeof(*c));
    c->width = width > COLUMNS_WIDTH_MAX ? COLUMNS_WIDTH_MAX : width;
}

void columns_add(struct columns *c, const uint8_t *frame, uint32_t height)
{
    for (uint32_t y = 0; y < height; y++) {
        const uint8_t *row = frame + (size_t)y * c->width;
        uint32_t *sum = c->sum[y & 1];

        for (uint32_t x = 0; x < c->width; x++)
            sum[x] += row[x];
        c->rows[y & 1]++;
    }
}

double columns_table(const struct columns *c, int16_t table[2][COLUMNS_WIDTH_MAX])
{
    double level = 0.0;

    if (!c->rows[0] || !c->rows[1] || c->width < 2)
        return -1.0;
    memset(table, 0, 2 * sizeof(table[0]));
    for (uint32_t y = 0; y < 2; y++)
        for (uint32_t first = 0; first < 2; first++) {      /* one color of the Bayer pattern */
            double mean = 0.0;

            for (uint32_t x = first; x < c->width; x += 2)
                mean += c->sum[y][x];
            mean /= (double)c->rows[y] * ((c->width - first + 1) / 2);
            level += mean / 4.0;
            for (uint32_t x = first; x < c->width; x += 2) {
                /* 8-bit steps to quarters of 12-bit steps */
                double v = ((double)c->sum[y][x] / c->rows[y] - mean) * 16.0 * 4.0;

                v = v > COLUMNS_VALUE_MAX ? COLUMNS_VALUE_MAX :
                    v < -COLUMNS_VALUE_MAX ? -COLUMNS_VALUE_MAX : v;
                table[y][x] = (int16_t)lround(v);
            }
        }
    return level > COLUMNS_LEVEL_MAX ? -level : level;
}

uint32_t columns_scale(double analog, double digital)
{
    double part = (analog - COLUMNS_ANALOG_MIN) / (COLUMNS_ANALOG_MAX - COLUMNS_ANALOG_MIN);
    long v;

    if (part <= 0.0)
        return 0;
    v = lround(256.0 * (part > 1.0 ? 1.0 : part) * digital / COLUMNS_DIGITAL);
    return v > 4095 ? 4095 : (uint32_t)v;
}
