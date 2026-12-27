/*
 * test_look.c — host unit test of what the image corrections compute (make check):
 * vignetting.c, tone.c, white.c and color_table.c.
 */
#define _POSIX_C_SOURCE 200809L
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "color_table.h"
#include "tone.h"
#include "vignetting.h"
#include "white.h"

static int failures;

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "%s:%d: FAIL %s\n", __FILE__, __LINE__, #cond); \
        failures++; \
    } \
} while (0)

static const struct sensor_window full = { 0, 0, 2592, 1944, 2592, 1944 };

/* ── Vignetting ─────────────────────────────────────────────────────────── */

/* A lens: what is left of each color at a distance r from the middle */
static double lens(int color, double r)
{
    static const double a[3] = { -0.45, -0.35, -0.30 }, b[3] = { 0.05, 0.02, 0.03 };

    return 1.0 + a[color] * r * r + b[color] * r * r * r * r;
}

/* A sheet with light from one side (`slope`: brighter to the right, over the half diagonal). */
static void sheet(struct zone zones[ZONES_Y][ZONES_X], double level, double slope)
{
    double half = hypot(full.width, full.height) / 2.0;

    memset(zones, 0, ZONES_Y * sizeof(zones[0]));
    for (int y = 0; y < (int)full.height; y += 27)
        for (int x = 0; x < (int)full.width; x += 27) {
            struct zone *z = &zones[y * ZONES_Y / (int)full.height][x * ZONES_X / (int)full.width];
            double dx = (x + 13.5 - full.width / 2) / half, dy = (y + 13.5 - full.height / 2) / half;

            for (int c = 0; c < 3; c++)
                z->sum[c] += (uint32_t)(level * (lens(c, hypot(dx, dy)) + slope * dx));
            z->cells++;
        }
}

static void test_vignetting(void)
{
    static struct zone zones[ZONES_Y][ZONES_X];
    double nodes[MESH_NODES_Y][MESH_NODES_X];
    struct sensor_window middle = { 648, 486, 1296, 972, 2592, 1944 };
    struct vignetting v, again;
    char path[] = "/tmp/test_look_XXXXXX";
    int fd;

    /* The result is that of the lens alone, although the light comes from one side. */
    sheet(zones, 2000.0, 0.1);
    CHECK(vignetting_fit(zones, &full, &v) == VIGNETTING_OK && v.valid);
    for (int c = 0; c < 3; c++)
        for (double r = 0.0; r <= 1.0; r += 0.1)
            CHECK(fabs(vignetting_gain(&v, c, r) * lens(c, r) - 1.0) < 0.01);

    /* Mesh: 1 in the middle, largest in the corners, symmetric */
    vignetting_mesh(&v, 0, &full, nodes);
    CHECK(fabs(nodes[MESH_CELLS_Y / 2][MESH_CELLS_X / 2] - 1.0) < 1e-6);
    CHECK(fabs(nodes[0][0] - vignetting_gain(&v, 0, 1.0)) < 1e-6);
    CHECK(fabs(nodes[0][0] - nodes[MESH_CELLS_Y][MESH_CELLS_X]) < 1e-6);
    CHECK(nodes[0][0] > nodes[0][8] && nodes[0][8] > nodes[3][8]);
    /* An image of the middle of the sensor needs only the factors of the middle. */
    vignetting_mesh(&v, 0, &middle, nodes);
    CHECK(fabs(nodes[0][0] - vignetting_gain(&v, 0, 0.5)) < 1e-6);

    /* What is not a white sheet does not change the correction. */
    sheet(zones, 100.0, 0.0);
    CHECK(vignetting_fit(zones, &full, &again) == VIGNETTING_DARK && !again.valid);
    sheet(zones, 2000.0, 0.0);
    zones[2][3].saturated = zones[2][3].cells;
    CHECK(vignetting_fit(zones, &full, &again) == VIGNETTING_SATURATED);
    sheet(zones, 2000.0, 0.0);
    for (int i = 0; i < 8; i++)
        zones[i % ZONES_Y][i].sum[1] /= 2;
    CHECK(vignetting_fit(zones, &full, &again) == VIGNETTING_UNEVEN);
    memset(zones, 0, sizeof(zones));
    CHECK(vignetting_fit(zones, &full, &again) == VIGNETTING_DARK);

    /* The file */
    fd = mkstemp(path);
    CHECK(fd >= 0 && vignetting_load(&again, path) < 0 && !again.valid);
    CHECK(vignetting_save(&v, path) == 0 && vignetting_load(&again, path) == 0 && again.valid);
    CHECK(fabs(again.a[2] - v.a[2]) < 1e-5 && fabs(again.b[1] - v.b[1]) < 1e-5);
    remove(path);
    CHECK(vignetting_load(&again, path) < 0);
}

/* ── Local tone mapping ─────────────────────────────────────────────────── */

static void test_tone(void)
{
    static struct tile tiles[MESH_CELLS_Y][MESH_CELLS_X];
    double nodes[MESH_NODES_Y][MESH_NODES_X] = { { 0 } }, first, largest = 0.0, step = 0.0;

    /* An even image stays. */
    for (int i = 0; i < MESH_CELLS_X * MESH_CELLS_Y; i++)
        tiles[i / MESH_CELLS_X][i % MESH_CELLS_X] = (struct tile){ 500 * 100, 100 };
    tone_mesh(tiles, 1.0, 1.0, nodes);
    CHECK(fabs(nodes[0][0] - 1.0) < 1e-9 && fabs(nodes[6][8] - 1.0) < 1e-9);

    /* The left half is 16 times darker. */
    for (int i = 0; i < MESH_CELLS_X * MESH_CELLS_Y; i++)
        tiles[i / MESH_CELLS_X][i % MESH_CELLS_X].sum = i % MESH_CELLS_X < 8 ? 100 * 100 : 1600 * 100;
    tone_mesh(tiles, 1.0, 1.0, nodes);
    CHECK(fabs(nodes[6][0] - 2.0) < 1e-6 && nodes[6][MESH_CELLS_X] == 1.0);
    for (int y = 0; y < MESH_NODES_Y; y++)
        for (int x = 0; x < MESH_NODES_X; x++) {
            largest = fmax(largest, nodes[y][x]);
            CHECK(nodes[y][x] >= 1.0);
            if (x)
                step = fmax(step, fabs(nodes[y][x] - nodes[y][x - 1]));
        }
    CHECK(largest <= TONE_GAIN_MAX && step < 0.7);  /* the border is spread over several nodes */

    /* Slowly to a new strength, and with strength 0 back to 1 */
    first = nodes[6][0];
    tone_mesh(tiles, 0.0, 0.2, nodes);
    CHECK(nodes[6][0] < first && nodes[6][0] > 1.5);
    for (int i = 0; i < 60; i++)
        tone_mesh(tiles, 0.0, 0.2, nodes);
    CHECK(fabs(nodes[6][0] - 1.0) < 1e-3);

    /* A black image, also one without any pixel */
    memset(tiles, 0, sizeof(tiles));
    tone_mesh(tiles, 1.0, 1.0, nodes);
    CHECK(nodes[0][0] == 1.0);
}

/* ── White balance ──────────────────────────────────────────────────────── */

static void paint(struct zone *z, double red, double blue)
{
    z->cells = 1000;
    z->sum[1] = 1000 * 800;
    z->sum[0] = (uint32_t)(z->sum[1] * red);
    z->sum[2] = (uint32_t)(z->sum[1] * blue);
}

static void test_white(void)
{
    static struct zone zones[ZONES_Y][ZONES_X];
    double red, blue, distance, wr = 0.0, wb = 0.0, last = 0.0;

    /* There and back; warm light has more red */
    for (double k = 2500.0; k <= 10000.0; k += 500.0) {
        white_of(k, &red, &blue);
        CHECK(fabs(white_kelvin(red, blue, &distance) / k - 1.0) < 0.01 && distance < 0.01);
        CHECK(blue / red > last);
        last = blue / red;
    }
    white_kelvin(0.3, 0.3, &distance);
    CHECK(distance > 0.45);                         /* green */

    /* Grey walls at 4000 K, 20 zones of green plants, and gains of the sensor */
    white_of(4000.0, &red, &blue);
    for (int i = 0; i < ZONES_X * ZONES_Y; i++)
        if (i < 20)
            paint(&zones[i / ZONES_X][i % ZONES_X], 0.3 * 1.25, 0.25 * 1.5);
        else
            paint(&zones[i / ZONES_X][i % ZONES_X], red * 1.25, blue * 1.5);
    CHECK(white_zones(zones, 1.25, 1.5, &wr, &wb) == 28);
    CHECK(fabs(wr * red - 1.0) < 0.01 && fabs(wb * blue - 1.0) < 0.01);

    /* Nothing that could be white: leave the balance alone */
    for (int i = 0; i < ZONES_X * ZONES_Y; i++)
        paint(&zones[i / ZONES_X][i % ZONES_X], 0.3, 0.25);
    wr = 7.0;
    CHECK(white_zones(zones, 1.0, 1.0, &wr, &wb) == 0 && wr == 7.0);
    memset(zones, 0, sizeof(zones));
    CHECK(white_zones(zones, 1.0, 1.0, &wr, &wb) == 0);
}

/* ── Color table ────────────────────────────────────────────────────────── */

/* A .cube file in which `swap` exchanges red and blue */
static size_t cube(char *text, size_t size, int nodes, int swap)
{
    size_t n = (size_t)snprintf(text, size, "TITLE \"test\"\r\n# comment\n\nLUT_3D_SIZE %d\r\n", nodes);

    for (int b = 0; b < nodes; b++)
        for (int g = 0; g < nodes; g++)
            for (int r = 0; r < nodes; r++) {
                double m = nodes - 1;

                n += (size_t)snprintf(text + n, size - n, "%.6f %.6f %.6f\n",
                                      (swap ? b : r) / m, g / m, (swap ? r : b) / m);
            }
    return n;
}

static int broken(const char *text)
{
    static struct color_table t;
    const char *error = NULL;

    return color_table_parse(text, strlen(text), &t, &error) < 0 && error != NULL;
}

static void test_color_table(void)
{
    static struct color_table same, t;
    static char text[2 << 20];
    const char *error;
    size_t n;

    /* The curve starts with 0, never falls, and uses the whole range. */
    CHECK(color_shaper(0) == 0 && color_shaper(COLOR_SHAPER_SIZE - 1) == 4095);
    for (uint32_t i = 1; i < COLOR_SHAPER_SIZE; i++)
        CHECK(color_shaper(i) >= color_shaper(i - 1));

    /* A file that changes nothing gives the table that changes nothing, of any size. */
    color_table_identity(&same);
    CHECK(same.node[0][0][0][0] == 0 && same.node[16][16][16][2] == 4095);
    for (int nodes = 2; nodes <= 33; nodes = 2 * nodes - 1) {
        n = cube(text, sizeof(text), nodes, 0);
        CHECK(color_table_parse(text, n, &t, &error) == 0);
        for (int i = 0; i < COLOR_NODES * COLOR_NODES * COLOR_NODES * 3; i++)
            CHECK(abs((&t.node[0][0][0][0])[i] - (&same.node[0][0][0][0])[i]) <= 1);
    }

    /* The order of the axes, and the last line without its end */
    n = cube(text, sizeof(text), 17, 1);
    CHECK(color_table_parse(text, n - 1, &t, &error) == 0);
    CHECK(t.node[16][0][0][0] == 0 && t.node[16][0][0][1] == 0 && t.node[16][0][0][2] == 4095);
    CHECK(t.node[0][0][16][0] == 4095 && t.node[0][16][0][1] == 4095);

    CHECK(broken(""));
    CHECK(broken("hello\n"));
    CHECK(broken("LUT_1D_SIZE 2\n0 0 0\n1 1 1\n"));
    CHECK(broken("LUT_3D_SIZE 1\n0 0 0\n"));
    CHECK(broken("LUT_3D_SIZE 66\n"));
    CHECK(broken("LUT_3D_SIZE 2\n0 0 0\n"));
    CHECK(broken("0 0 0\nLUT_3D_SIZE 2\n"));
    CHECK(broken("LUT_3D_SIZE 2\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n"));
    CHECK(broken("LUT_3D_SIZE 2\nDOMAIN_MAX 0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n0 0 0\n"));
    CHECK(broken("LUT_3D_SIZE 2\n0 0 nan\n"));
}

int main(void)
{
    test_vignetting();
    test_tone();
    test_white();
    test_color_table();
    if (failures) {
        fprintf(stderr, "test_look: %d failure(s)\n", failures);
        return EXIT_FAILURE;
    }
    printf("test_look: OK\n");
    return EXIT_SUCCESS;
}
