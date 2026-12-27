/*
 * color_table.c — 3D color tables (see color_table.h).
 */
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "color_table.h"

static double to_srgb(double x)
{
    return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1.0 / 2.4) - 0.055;
}

static double to_linear(double y)
{
    y = y < 0.0 ? 0.0 : y > 1.0 ? 1.0 : y;
    return y <= 0.04045 ? y / 12.92 : pow((y + 0.055) / 1.055, 2.4);
}

static uint16_t node_value(double srgb)
{
    return (uint16_t)lround(4095.0 * to_linear(srgb));
}

uint32_t color_shaper(uint32_t linear)
{
    long v = lround(256.0 * (COLOR_NODES - 1) * to_srgb(linear / 4095.0));

    return v > 4095 ? 4095 : (uint32_t)v;
}

void color_table_identity(struct color_table *t)
{
    for (int i = 0; i < COLOR_NODES * COLOR_NODES * COLOR_NODES; i++) {
        int at[3] = { i / COLOR_NODES / COLOR_NODES, i / COLOR_NODES % COLOR_NODES, i % COLOR_NODES };

        for (int c = 0; c < 3; c++)
            t->node[at[0]][at[1]][at[2]][c] = node_value((double)at[c] / (COLOR_NODES - 1));
    }
}

/* The value of the file's table at a place from 0 to 1 per axis, between its nodes. In the
 * file red changes fastest. */
static double sample(const float *values, int size, const double at[3], int channel)
{
    int low[3];
    double part[3], sum = 0.0;

    for (int k = 0; k < 3; k++) {
        double p = at[k] * (size - 1);

        low[k] = p >= size - 1 ? size - 2 : (int)p;
        part[k] = p - low[k];
    }
    for (int corner = 0; corner < 8; corner++) {
        double weight = 1.0;
        size_t index = 0;

        for (int k = 2; k >= 0; k--) {
            int up = corner >> k & 1;

            weight *= up ? part[k] : 1.0 - part[k];
            index = index * (size_t)size + (size_t)(low[k] + up);
        }
        sum += weight * values[3 * index + (size_t)channel];
    }
    return sum;
}

/* Up to three numbers of a line. Returns how many there are, -1: something else, too. */
static int numbers(const char *line, double v[3])
{
    int n = 0;

    for (;;) {
        char *end;
        double x;

        line += strspn(line, " \t\r");
        if (!*line)
            return n;
        x = strtod(line, &end);
        if (end == line || n == 3 || !isfinite(x))
            return -1;
        v[n++] = x;
        line = end;
    }
}

int color_table_parse(const char *text, size_t len, struct color_table *t, const char **error)
{
    double low[3] = { 0.0, 0.0, 0.0 }, high[3] = { 1.0, 1.0, 1.0 };
    float *values = NULL;
    size_t count = 0, total = 0;
    int size = 0;

    *error = NULL;
    for (const char *p = text, *end = text + len; p < end && !*error; ) {
        const char *eol = memchr(p, '\n', (size_t)(end - p));
        size_t n = (size_t)((eol ? eol : end) - p);
        char line[256];
        double v[3];

        if (n >= sizeof(line)) {
            *error = "a line is too long";
            break;
        }
        memcpy(line, p, n);
        line[n] = 0;
        p += n + 1;
        line[strcspn(line, "#")] = 0;
        if (!line[strspn(line, " \t\r")] || !strncmp(line, "TITLE", 5))
            continue;
        if (!strncmp(line, "LUT_3D_SIZE", 11)) {
            if (values || numbers(line + 11, v) != 1 || v[0] < 2 || v[0] > COLOR_CUBE_MAX || v[0] != floor(v[0])) {
                *error = "LUT_3D_SIZE must be from 2 to 65";
                break;
            }
            size = (int)v[0];
            total = (size_t)size * (size_t)size * (size_t)size;
            values = malloc(3 * total * sizeof(values[0]));
            if (!values)
                *error = "out of memory";
        } else if (!strncmp(line, "DOMAIN_MIN", 10)) {
            if (numbers(line + 10, low) != 3)
                *error = "DOMAIN_MIN needs three numbers";
        } else if (!strncmp(line, "DOMAIN_MAX", 10)) {
            if (numbers(line + 10, high) != 3)
                *error = "DOMAIN_MAX needs three numbers";
        } else if (!strncmp(line, "LUT_1D", 6)) {
            *error = "this file has a 1D table, not a 3D table";
        } else if (numbers(line, v) != 3) {
            *error = "not a .cube file";
        } else if (!values) {
            *error = "LUT_3D_SIZE must come before the values";
        } else if (count == total) {
            *error = "too many values";
        } else {
            for (int c = 0; c < 3; c++)
                values[3 * count + (size_t)c] = (float)v[c];
            count++;
        }
    }
    if (!*error && (!values || count < total))
        *error = values ? "too few values" : "not a .cube file";
    for (int c = 0; c < 3 && !*error; c++)
        if (!(high[c] > low[c]))
            *error = "DOMAIN_MAX must be larger than DOMAIN_MIN";

    for (int i = 0; i < COLOR_NODES * COLOR_NODES * COLOR_NODES && !*error; i++) {
        int node[3] = { i / COLOR_NODES / COLOR_NODES, i / COLOR_NODES % COLOR_NODES, i % COLOR_NODES };
        double at[3];

        for (int k = 0; k < 3; k++) {
            at[k] = ((double)node[k] / (COLOR_NODES - 1) - low[k]) / (high[k] - low[k]);
            at[k] = at[k] < 0.0 ? 0.0 : at[k] > 1.0 ? 1.0 : at[k];
        }
        for (int c = 0; c < 3; c++)
            t->node[node[0]][node[1]][node[2]][c] = node_value(sample(values, size, at, c));
    }
    free(values);
    return *error ? -1 : 0;
}
