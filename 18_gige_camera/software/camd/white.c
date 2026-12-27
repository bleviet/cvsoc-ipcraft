/*
 * white.c — white balance from zones (see white.h).
 */
#include <math.h>
#include <stdlib.h>

#include "white.h"

#define ZONES           (ZONES_X * ZONES_Y)
#define ZONES_MIN       4               /* fewer do not decide */
#define CELLS_MIN       0.1             /* part of the cells of an average zone */
#define DISTANCE_MAX    0.45            /* from the color of a black body, log2 */

/* MT9P001 with its color filters, read from the curves in its data sheet: the wavelength of
 * the largest response, its width (standard deviation) and its height. */
static const struct { double peak_nm, width_nm, height; } filters[3] = {
    { 610.0, 38.0, 0.44 },              /* red */
    { 535.0, 42.0, 0.52 },              /* green */
    { 460.0, 36.0, 0.42 },              /* blue */
};

static double response(double kelvin, int color)
{
    double sum = 0.0;

    for (double nm = 400.0; nm <= 700.0; nm += 10.0) {
        double d = (nm - filters[color].peak_nm) / filters[color].width_nm;
        /* Photons, not energy: the sensor counts them. */
        double light = pow(nm / 550.0, -4.0) / (exp(1.4388e7 / (nm * kelvin)) - 1.0);

        sum += light * filters[color].height * exp(-d * d / 2.0);
    }
    return sum;
}

void white_of(double kelvin, double *red, double *blue)
{
    double green = response(kelvin, 1);

    *red = response(kelvin, 0) / green;
    *blue = response(kelvin, 2) / green;
}

double white_kelvin(double red, double blue, double *distance)
{
    /* The eye sees equal steps in 1/T. */
    enum { STEPS = 48 };
    static double table[STEPS + 1][3];
    double lr = log2(red), lb = log2(blue), best = 1e9, kelvin = 0.0;

    if (table[0][0] == 0.0)
        for (int i = STEPS; i >= 0; i--) {
            double r, b, t = 1.0 / (1.0 / WHITE_KELVIN_MAX + i * (1.0 / WHITE_KELVIN_MIN -
                                    1.0 / WHITE_KELVIN_MAX) / STEPS);

            white_of(t, &r, &b);
            table[i][1] = log2(r);
            table[i][2] = log2(b);
            table[i][0] = t;
        }
    for (int i = 0; i < STEPS; i++) {                 /* the nearest point of each piece */
        double dr = table[i + 1][1] - table[i][1], db = table[i + 1][2] - table[i][2];
        double k = ((lr - table[i][1]) * dr + (lb - table[i][2]) * db) / (dr * dr + db * db), d;

        k = k < 0.0 ? 0.0 : k > 1.0 ? 1.0 : k;
        d = hypot(lr - table[i][1] - k * dr, lb - table[i][2] - k * db);
        if (d < best) {
            best = d;
            kelvin = 1.0 / ((1.0 - k) / table[i][0] + k / table[i + 1][0]);
        }
    }
    if (distance)
        *distance = best;
    return kelvin;
}

static int ascending(const void *a, const void *b)
{
    double x = *(const double *)a, y = *(const double *)b;

    return (x > y) - (x < y);
}

static double median(double *v, int n)
{
    qsort(v, (size_t)n, sizeof(v[0]), ascending);
    return (v[(n - 1) / 2] + v[n / 2]) / 2.0;
}

int white_zones(const struct zone zones[ZONES_Y][ZONES_X], double gain_red, double gain_blue,
                double *wb_red, double *wb_blue)
{
    double lr[ZONES], lb[ZONES], cells = 0.0;
    int n = 0;

    for (int i = 0; i < ZONES; i++)
        cells += zones[i / ZONES_X][i % ZONES_X].cells;
    for (int i = 0; i < ZONES; i++) {
        const struct zone *z = &zones[i / ZONES_X][i % ZONES_X];
        double r, b, distance;

        if (z->cells < 16 || z->cells < CELLS_MIN * cells / ZONES || !z->sum[0] || !z->sum[1] || !z->sum[2])
            continue;
        r = (double)z->sum[0] / z->sum[1] / gain_red;
        b = (double)z->sum[2] / z->sum[1] / gain_blue;
        white_kelvin(r, b, &distance);
        if (distance > DISTANCE_MAX)
            continue;
        lr[n] = log2(r);
        lb[n] = log2(b);
        n++;
    }
    if (n < ZONES_MIN)
        return 0;
    *wb_red = exp2(-median(lr, n));
    *wb_blue = exp2(-median(lb, n));
    return n;
}
