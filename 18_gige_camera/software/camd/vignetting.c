/*
 * vignetting.c — correction of the dark corners (see vignetting.h).
 */
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "vignetting.h"

#define TERMS           5               /* 1, x, y, r^2, r^4 */
#define SUBSAMPLES      8               /* of a zone along each axis, for its mean position */
#define SATURATED_MAX   0.01            /* part of all cells */
#define SIGNAL_MIN      200.0           /* 12-bit value of the darkest zone */
#define RESIDUAL_MAX    0.03            /* rms, relative to the level */
#define GAIN_LIMIT      4.0             /* in a corner */

static double square(double v)
{
    return v * v;
}

/* Position of a point of the sensor, relative to its middle; r = 1 in the corners. */
static void position(const struct sensor_window *w, double sx, double sy, double *x, double *y)
{
    double half = hypot(w->sensor_width, w->sensor_height) / 2.0;

    *x = (sx - w->sensor_width / 2.0) / half;
    *y = (sy - w->sensor_height / 2.0) / half;
}

/* The mean of each term of the model over a zone. */
static void zone_terms(const struct sensor_window *w, int zx, int zy, double t[TERMS])
{
    memset(t, 0, TERMS * sizeof(t[0]));
    for (int j = 0; j < SUBSAMPLES; j++)
        for (int i = 0; i < SUBSAMPLES; i++) {
            double x, y, r2;

            position(w, w->left + w->width * (zx + (i + 0.5) / SUBSAMPLES) / ZONES_X,
                     w->top + w->height * (zy + (j + 0.5) / SUBSAMPLES) / ZONES_Y, &x, &y);
            r2 = x * x + y * y;
            t[0] += 1.0;
            t[1] += x;
            t[2] += y;
            t[3] += r2;
            t[4] += r2 * r2;
        }
    for (int k = 0; k < TERMS; k++)
        t[k] /= SUBSAMPLES * SUBSAMPLES;
}

/* Solve m x = v (Gauss with pivoting); v becomes the solution. */
static int solve(double m[TERMS][TERMS], double v[TERMS])
{
    for (int c = 0; c < TERMS; c++) {
        int p = c;

        for (int r = c + 1; r < TERMS; r++)
            if (fabs(m[r][c]) > fabs(m[p][c]))
                p = r;
        if (fabs(m[p][c]) < 1e-12)
            return -1;
        for (int k = 0; k < TERMS; k++) {
            double h = m[c][k];

            m[c][k] = m[p][k];
            m[p][k] = h;
        }
        { double h = v[c]; v[c] = v[p]; v[p] = h; }
        for (int r = 0; r < TERMS; r++) {
            double f = m[r][c] / m[c][c];

            if (r == c)
                continue;
            for (int k = c; k < TERMS; k++)
                m[r][k] -= f * m[c][k];
            v[r] -= f * v[c];
        }
    }
    for (int c = 0; c < TERMS; c++)
        v[c] /= m[c][c];
    return 0;
}

enum vignetting_error vignetting_fit(const struct zone zones[ZONES_Y][ZONES_X],
                                     const struct sensor_window *w, struct vignetting *v)
{
    double terms[ZONES_Y][ZONES_X][TERMS];
    double cells = 0.0, saturated = 0.0;

    v->valid = 0;
    for (int zy = 0; zy < ZONES_Y; zy++)
        for (int zx = 0; zx < ZONES_X; zx++) {
            cells += zones[zy][zx].cells + zones[zy][zx].saturated;
            saturated += zones[zy][zx].saturated;
            zone_terms(w, zx, zy, terms[zy][zx]);
        }
    if (cells < 1.0)
        return VIGNETTING_DARK;
    if (saturated > SATURATED_MAX * cells)
        return VIGNETTING_SATURATED;

    for (int c = 0; c < VIGNETTING_COLORS; c++) {
        double m[TERMS][TERMS] = { { 0 } }, s[TERMS] = { 0 }, residual = 0.0;

        for (int zy = 0; zy < ZONES_Y; zy++)
            for (int zx = 0; zx < ZONES_X; zx++) {
                const struct zone *z = &zones[zy][zx];
                const double *t = terms[zy][zx];
                double mean = z->cells ? (double)z->sum[c] / z->cells : 0.0;

                if (mean < SIGNAL_MIN)
                    return VIGNETTING_DARK;
                for (int i = 0; i < TERMS; i++) {
                    for (int k = 0; k < TERMS; k++)
                        m[i][k] += t[i] * t[k];
                    s[i] += t[i] * mean;
                }
            }
        if (solve(m, s) < 0 || s[0] <= 0.0)
            return VIGNETTING_UNEVEN;
        for (int zy = 0; zy < ZONES_Y; zy++)
            for (int zx = 0; zx < ZONES_X; zx++) {
                double model = 0.0;

                for (int i = 0; i < TERMS; i++)
                    model += s[i] * terms[zy][zx][i];
                residual += square((double)zones[zy][zx].sum[c] / zones[zy][zx].cells - model);
            }
        if (sqrt(residual / (ZONES_X * ZONES_Y)) > RESIDUAL_MAX * s[0])
            return VIGNETTING_UNEVEN;
        v->a[c] = s[3] / s[0];
        v->b[c] = s[4] / s[0];
        /* A lens does not make the corners brighter. A little is the noise of the fit. */
        for (int i = 1; i <= 20; i++) {
            double r2 = square(i / 20.0), left = 1.0 + v->a[c] * r2 + v->b[c] * r2 * r2;

            if (left < 1.0 / GAIN_LIMIT || left > 1.05)
                return VIGNETTING_UNEVEN;
        }
    }
    v->valid = 1;
    return VIGNETTING_OK;
}

const char *vignetting_error_text(enum vignetting_error e)
{
    switch (e) {
    case VIGNETTING_OK:        return "done";
    case VIGNETTING_SATURATED: return "the image is too bright";
    case VIGNETTING_DARK:      return "the image is too dark";
    case VIGNETTING_UNEVEN:    return "the image does not show an evenly lit white sheet";
    }
    return "unknown";
}

double vignetting_gain(const struct vignetting *v, int color, double r)
{
    double r2 = r * r, left = 1.0 + v->a[color] * r2 + v->b[color] * r2 * r2;

    if (!v->valid)
        return 1.0;
    return left < 1.0 / GAIN_LIMIT ? GAIN_LIMIT : 1.0 / left;
}

void vignetting_mesh(const struct vignetting *v, int color, const struct sensor_window *w,
                     double nodes[MESH_NODES_Y][MESH_NODES_X])
{
    for (int j = 0; j < MESH_NODES_Y; j++)
        for (int i = 0; i < MESH_NODES_X; i++) {
            double x, y;

            position(w, w->left + w->width * i / MESH_CELLS_X,
                     w->top + w->height * j / MESH_CELLS_Y, &x, &y);
            nodes[j][i] = vignetting_gain(v, color, hypot(x, y));
        }
}

int vignetting_save(const struct vignetting *v, const char *path)
{
    char tmp[256];
    FILE *f;
    int ok = 1;

    /* A power cut must not leave half a file. */
    if (snprintf(tmp, sizeof(tmp), "%s.new", path) >= (int)sizeof(tmp) || !(f = fopen(tmp, "w")))
        return -1;
    fputs("vignetting 1", f);
    for (int c = 0; c < VIGNETTING_COLORS; c++)
        ok &= fprintf(f, " %.6f %.6f", v->a[c], v->b[c]) > 0;
    ok &= fputs("\n", f) >= 0;
    ok &= fclose(f) == 0;
    return ok && rename(tmp, path) == 0 ? 0 : -1;
}

int vignetting_load(struct vignetting *v, const char *path)
{
    FILE *f = fopen(path, "r");
    int n = 0, version = 0;

    v->valid = 0;
    if (!f)
        return -1;
    if (fscanf(f, "vignetting %d", &version) == 1 && version == 1)
        for (int c = 0; c < VIGNETTING_COLORS; c++)
            n += fscanf(f, "%lf %lf", &v->a[c], &v->b[c]);
    fclose(f);
    if (n != 2 * VIGNETTING_COLORS)
        return -1;
    for (int c = 0; c < VIGNETTING_COLORS; c++)
        if (!isfinite(v->a[c]) || !isfinite(v->b[c]))
            return -1;
    v->valid = 1;
    return 0;
}
