/*
 * tone.c — local tone mapping (see tone.h).
 */
#include <math.h>

#include "tone.h"

#define DARKEST     8.0                 /* 12-bit; below it there is only noise */

static int clampi(int v, int hi)
{
    return v < 0 ? 0 : v > hi ? hi : v;
}

void tone_mesh(const struct tile tiles[MESH_CELLS_Y][MESH_CELLS_X], double strength,
               double step, double nodes[MESH_NODES_Y][MESH_NODES_X])
{
    static const double weight[3] = { 1.0, 2.0, 1.0 };
    double level[MESH_CELLS_Y][MESH_CELLS_X], smooth[MESH_CELLS_Y][MESH_CELLS_X];
    double middle = 0.0;

    /* The eye sees ratios, so work with logarithms. */
    for (int y = 0; y < MESH_CELLS_Y; y++)
        for (int x = 0; x < MESH_CELLS_X; x++) {
            const struct tile *t = &tiles[y][x];
            double mean = t->pixels ? (double)t->sum / t->pixels : 0.0;

            level[y][x] = log2(mean > DARKEST ? mean : DARKEST);
            middle += level[y][x] / (MESH_CELLS_X * MESH_CELLS_Y);
        }
    for (int y = 0; y < MESH_CELLS_Y; y++)
        for (int x = 0; x < MESH_CELLS_X; x++) {
            smooth[y][x] = 0.0;
            for (int j = -1; j <= 1; j++)
                for (int i = -1; i <= 1; i++)
                    smooth[y][x] += level[clampi(y + j, MESH_CELLS_Y - 1)]
                                         [clampi(x + i, MESH_CELLS_X - 1)] *
                                    weight[j + 1] * weight[i + 1] / 16.0;
        }

    for (int y = 0; y < MESH_NODES_Y; y++)
        for (int x = 0; x < MESH_NODES_X; x++) {
            int x0 = clampi(x - 1, MESH_CELLS_X - 1), x1 = clampi(x, MESH_CELLS_X - 1);
            int y0 = clampi(y - 1, MESH_CELLS_Y - 1), y1 = clampi(y, MESH_CELLS_Y - 1);
            double here = (smooth[y0][x0] + smooth[y0][x1] + smooth[y1][x0] + smooth[y1][x1]) / 4.0;
            double want = (middle - here) * strength / 2.0;
            double now = nodes[y][x] > 0.0 ? log2(nodes[y][x]) : 0.0;

            if (want < 0.0)
                want = 0.0;
            if (want > log2(TONE_GAIN_MAX))
                want = log2(TONE_GAIN_MAX);
            nodes[y][x] = exp2(now + (want - now) * step);
        }
}
