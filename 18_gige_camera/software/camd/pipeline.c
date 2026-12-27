/*
 * pipeline.c — the cores sensor_correction and image_enhance (see pipeline.h).
 *
 * Settings take effect together with COMMIT, at the start of a frame. The meshes have two
 * banks each: one is in use while the other one is written. The color table has only
 * one, so it is switched off for two frames while it is loaded.
 */
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "image_enhance_regs.h"
#include "pipeline.h"
#include "sensor_correction_regs.h"
#include "white.h"

/* Registers as an index into an array of words */
#define CORRECT(name)       p->csr[(CORRECT_BASE + SENSOR_CORRECTION_##name##_OFFSET) / 4]
#define ENHANCE(name)       p->csr[(ENHANCE_BASE + IMAGE_ENHANCE_##name##_OFFSET) / 4]
/* A value in the place of a field */
#define C_FIELD(field, v)   ((uint32_t)(v) << SENSOR_CORRECTION_##field##_SHIFT & SENSOR_CORRECTION_##field##_MASK)
#define E_FIELD(field, v)   ((uint32_t)(v) << IMAGE_ENHANCE_##field##_SHIFT & IMAGE_ENHANCE_##field##_MASK)

#define VERSION_MAJOR       1u          /* of both cores */

/* Sharpening */
#define AMOUNT_MAX          64          /* 4 times the edge, for sharpness 100 */
#define LIMIT               64          /* change of a pixel: up to 1/4 of the brightness */
#define NOISE_OFFSET        3.0         /* 12-bit steps, and more with the gain */
#define NOISE_PER_GAIN      1.5
#define NOISE_SLOPE         5           /* 2 % of the brightness */

/* A defect lies this far outside its neighbors: 64 of 4095 is just visible in a dark part of the
 * image. The sensor has hundreds of such pixels at a long exposure and a high gain. */
#define DEFECT_OFFSET       64          /* 12-bit steps, and in addition ... */
#define DEFECT_FACTOR       3           /* ... 3/16 of the neighbor */

/* What counts as white: what a black body can look like, and this factor more */
#define WHITE_MARGIN        1.5
#define WHITE_LEVEL         96          /* 12-bit value of green */

#define TONE_FRAMES_WAIT    2           /* the first statistics are not from this stream */
#define TONE_STEP           0.12        /* of the way, per frame */

#define CALIBRATION_WAIT    4           /* frames until the settings are in the statistics */
#define CALIBRATION_FRAMES  8

static uint32_t limit(double v, uint32_t max)
{
    return v < 0.0 ? 0 : v > max ? max : (uint32_t)lround(v);
}

int pipeline_init(struct pipeline *p, volatile uint32_t *csr, const char *calibration_path)
{
    memset(p, 0, sizeof(*p));
    p->csr = csr;
    p->path = calibration_path;
    p->gain = p->gain_red = p->gain_blue = 1.0;
    if ((CORRECT(VERSION) & SENSOR_CORRECTION_VERSION_MAJOR_MASK) >> SENSOR_CORRECTION_VERSION_MAJOR_SHIFT != VERSION_MAJOR ||
        (ENHANCE(VERSION) & IMAGE_ENHANCE_VERSION_MAJOR_MASK) >> IMAGE_ENHANCE_VERSION_MAJOR_SHIFT != VERSION_MAJOR) {
        fprintf(stderr, "camd: no sensor_correction and image_enhance in the FPGA\n");
        return -1;
    }
    if (p->path && vignetting_load(&p->vignetting, p->path) == 0) {
        p->calibration = CALIBRATION_DONE;
        fprintf(stderr, "camd: vignetting calibration from %s\n", p->path);
    }
    return 0;
}

/* ── sensor_correction ───────────────────────────────────────────────────── */

static int calibrating(const struct pipeline *p)
{
    return p->calibration == CALIBRATION_RUNNING;
}

static void correct_commit(struct pipeline *p)
{
    double red_low, red_high, blue_low, blue_high;

    /* Warm light has the most red, cold light the most blue. */
    white_of(WHITE_KELVIN_MIN, &red_high, &blue_low);
    white_of(WHITE_KELVIN_MAX, &red_low, &blue_high);
    if (calibrating(p)) {                             /* every pixel counts */
        CORRECT(WHITE_RED) = SENSOR_CORRECTION_WHITE_RED_MAX_MASK;
        CORRECT(WHITE_BLUE) = SENSOR_CORRECTION_WHITE_BLUE_MAX_MASK;
        CORRECT(WHITE_LEVEL) = 0;
    } else {
        double red = 256.0 * p->gain_red, blue = 256.0 * p->gain_blue;

        CORRECT(WHITE_RED) = C_FIELD(WHITE_RED_MIN, limit(red * red_low / WHITE_MARGIN, 4095)) |
                             C_FIELD(WHITE_RED_MAX, limit(red * red_high * WHITE_MARGIN, 4095));
        CORRECT(WHITE_BLUE) = C_FIELD(WHITE_BLUE_MIN, limit(blue * blue_low / WHITE_MARGIN, 4095)) |
                              C_FIELD(WHITE_BLUE_MAX, limit(blue * blue_high * WHITE_MARGIN, 4095));
        CORRECT(WHITE_LEVEL) = C_FIELD(WHITE_LEVEL_MIN, WHITE_LEVEL);
    }
    CORRECT(DEFECT_LIMIT) = C_FIELD(DEFECT_LIMIT_OFFSET, DEFECT_OFFSET) |
                            C_FIELD(DEFECT_LIMIT_FACTOR, DEFECT_FACTOR) |
                            SENSOR_CORRECTION_DEFECT_LIMIT_KEEP_DETAIL_MASK;
    CORRECT(CTRL) = C_FIELD(CTRL_DEFECTS, p->look.defect_correction) |
                    C_FIELD(CTRL_VIGNETTING, p->look.vignetting_correction &&
                                             p->vignetting.valid && !calibrating(p)) |
                    C_FIELD(CTRL_BANK, p->correct_bank) | SENSOR_CORRECTION_CTRL_COMMIT_MASK;
}

static void load_vignetting(struct pipeline *p)
{
    unsigned bank = !p->correct_bank;

    if (!p->vignetting.valid || !p->running)
        return;
    for (int c = 0; c < VIGNETTING_COLORS; c++) {
        double nodes[MESH_NODES_Y][MESH_NODES_X];

        vignetting_mesh(&p->vignetting, c, &p->image.window, nodes);
        for (int y = 0; y < MESH_NODES_Y; y++)
            for (int x = 0; x < MESH_NODES_X; x++)
                CORRECT(MESH) = C_FIELD(MESH_GAIN, mesh_value(nodes[y][x])) |
                                C_FIELD(MESH_NODE_X, x) | C_FIELD(MESH_NODE_Y, y) |
                                C_FIELD(MESH_COLOR, c) | C_FIELD(MESH_BANK, bank) |
                                SENSOR_CORRECTION_MESH_WRITE_MASK;
    }
    p->correct_bank = bank;
}

/* ── image_enhance ───────────────────────────────────────────────────────── */

static void enhance_commit(struct pipeline *p)
{
    unsigned amount = (p->look.sharpness * AMOUNT_MAX + 50) / 100;

    ENHANCE(SHARPEN) = E_FIELD(SHARPEN_AMOUNT, amount) | E_FIELD(SHARPEN_LIMIT, LIMIT);
    ENHANCE(CORING) = E_FIELD(CORING_OFFSET, limit(NOISE_OFFSET + NOISE_PER_GAIN * p->gain, 4095)) |
                      E_FIELD(CORING_SLOPE, NOISE_SLOPE);
    ENHANCE(CTRL) = E_FIELD(CTRL_SHARPEN, amount > 0) |
                    E_FIELD(CTRL_TONE, p->look.tone_mapping > 0) |
                    E_FIELD(CTRL_TONE_BANK, p->tone_bank) |
                    E_FIELD(CTRL_LUT, p->look.color_table && p->table_ready && !p->table_pending) |
                    IMAGE_ENHANCE_CTRL_COMMIT_MASK;
}

static void load_tone(struct pipeline *p)
{
    unsigned bank = !p->tone_bank;

    for (int y = 0; y < MESH_NODES_Y; y++)
        for (int x = 0; x < MESH_NODES_X; x++)
            ENHANCE(MESH) = E_FIELD(MESH_GAIN, mesh_value(p->tone[y][x])) |
                            E_FIELD(MESH_NODE_X, x) | E_FIELD(MESH_NODE_Y, y) |
                            E_FIELD(MESH_BANK, bank) | IMAGE_ENHANCE_MESH_WRITE_MASK;
    p->tone_bank = bank;
}

static void reset_tone(struct pipeline *p)
{
    for (int y = 0; y < MESH_NODES_Y; y++)
        for (int x = 0; x < MESH_NODES_X; x++)
            p->tone[y][x] = 1.0;
    p->tone_frames = 0;
    load_tone(p);
}

static void run_tone(struct pipeline *p)
{
    struct tile tiles[MESH_CELLS_Y][MESH_CELLS_X];

    if (!p->look.tone_mapping || ++p->tone_frames <= TONE_FRAMES_WAIT)
        return;
    for (int y = 0; y < MESH_CELLS_Y; y++)
        for (int x = 0; x < MESH_CELLS_X; x++) {
            ENHANCE(RESULT_SELECT) = E_FIELD(RESULT_SELECT_TILE_X, x) | E_FIELD(RESULT_SELECT_TILE_Y, y);
            tiles[y][x].sum = ENHANCE(TILE_SUM);
            tiles[y][x].pixels = ENHANCE(TILE_PIXELS);
        }
    if (ENHANCE(FRAMES) != p->frames)
        return;                                       /* another frame in between: take the next */
    tone_mesh((const struct tile (*)[MESH_CELLS_X])tiles, p->look.tone_mapping / 100.0,
              p->tone_frames == TONE_FRAMES_WAIT + 1 ? 1.0 : TONE_STEP, p->tone);
    load_tone(p);
    enhance_commit(p);
}

static void load_table(struct pipeline *p)
{
    for (uint32_t i = 0; i < COLOR_SHAPER_SIZE; i++)
        ENHANCE(SHAPER) = E_FIELD(SHAPER_INPUT, i) | E_FIELD(SHAPER_OUTPUT, color_shaper(i)) |
                          IMAGE_ENHANCE_SHAPER_WRITE_MASK;
    for (int r = 0; r < COLOR_NODES; r++)
        for (int g = 0; g < COLOR_NODES; g++)
            for (int b = 0; b < COLOR_NODES; b++) {
                const uint16_t *v = p->table.node[r][g][b];

                ENHANCE(LUT_COLOR) = E_FIELD(LUT_COLOR_RED, v[0]) | E_FIELD(LUT_COLOR_GREEN, v[1]);
                ENHANCE(LUT_NODE) = E_FIELD(LUT_NODE_BLUE, v[2]) | E_FIELD(LUT_NODE_NODE_R, r) |
                                    E_FIELD(LUT_NODE_NODE_G, g) | E_FIELD(LUT_NODE_NODE_B, b) |
                                    IMAGE_ENHANCE_LUT_NODE_WRITE_MASK;
            }
    p->table_ready = 1;
    p->table_pending = 0;
}

/* ── Calibration of the vignetting ───────────────────────────────────────── */

static void run_calibration(struct pipeline *p)
{
    static struct zone zones[ZONES_Y][ZONES_X];
    enum vignetting_error e;
    struct vignetting v;

    if (!calibrating(p) || ++p->calibration_frames <= 0 || pipeline_zones(p, zones) < 0)
        return;
    for (int y = 0; y < ZONES_Y; y++)
        for (int x = 0; x < ZONES_X; x++) {
            for (int c = 0; c < VIGNETTING_COLORS; c++)
                p->calibration_sum[y][x][c] += zones[y][x].sum[c];
            p->calibration_sum[y][x][3] += zones[y][x].cells;
            p->calibration_sum[y][x][4] += zones[y][x].saturated;
        }
    if (p->calibration_frames < CALIBRATION_FRAMES)
        return;

    for (int y = 0; y < ZONES_Y; y++)                 /* the mean image */
        for (int x = 0; x < ZONES_X; x++) {
            const uint64_t *sum = p->calibration_sum[y][x];

            for (int c = 0; c < VIGNETTING_COLORS; c++)
                zones[y][x].sum[c] = (uint32_t)(sum[c] / CALIBRATION_FRAMES);
            zones[y][x].cells = (uint32_t)(sum[3] / CALIBRATION_FRAMES);
            zones[y][x].saturated = (uint32_t)(sum[4] / CALIBRATION_FRAMES);
        }
    e = p->image.whole ? vignetting_fit((const struct zone (*)[ZONES_X])zones, &p->image.window, &v)
                       : VIGNETTING_UNEVEN;
    if (e == VIGNETTING_OK) {
        p->vignetting = v;
        p->calibration = CALIBRATION_DONE;
        load_vignetting(p);
        fprintf(stderr, "camd: vignetting measured: factor in the corners R %.2f G %.2f B %.2f\n",
                vignetting_gain(&v, 0, 1.0), vignetting_gain(&v, 1, 1.0), vignetting_gain(&v, 2, 1.0));
        if (p->path && vignetting_save(&v, p->path) < 0)
            fprintf(stderr, "camd: cannot write %s\n", p->path);
    } else {
        p->calibration = CALIBRATION_FAILED;
        fprintf(stderr, "camd: vignetting not measured: %s\n",
                p->image.whole ? vignetting_error_text(e) : "the image must show the whole sensor");
    }
    correct_commit(p);
}

void pipeline_calibrate(struct pipeline *p)
{
    p->calibration = CALIBRATION_RUNNING;
    p->calibration_frames = -CALIBRATION_WAIT;
    memset(p->calibration_sum, 0, sizeof(p->calibration_sum));
    correct_commit(p);
}

/* ── Settings ────────────────────────────────────────────────────────────── */

void pipeline_start(struct pipeline *p, const struct pipeline_image *image,
                    const struct pipeline_look *look)
{
    p->image = *image;
    p->look = *look;
    p->running = 1;
    p->frames = ENHANCE(FRAMES);
    if (calibrating(p))
        pipeline_calibrate(p);                        /* again, with the new image */

    CORRECT(GRID) = C_FIELD(GRID_STEP_X, mesh_step(MESH_CELLS_X, image->raw_width)) |
                    C_FIELD(GRID_STEP_Y, mesh_step(MESH_CELLS_Y, image->raw_height));
    ENHANCE(GRID) = E_FIELD(GRID_STEP_X, mesh_step(MESH_CELLS_X, image->width)) |
                    E_FIELD(GRID_STEP_Y, mesh_step(MESH_CELLS_Y, image->height));
    ENHANCE(METER_X) = E_FIELD(METER_X_FIRST, image->width / 4) |
                       E_FIELD(METER_X_LAST, image->width - image->width / 4 - 1);
    ENHANCE(METER_Y) = E_FIELD(METER_Y_FIRST, image->height / 4) |
                       E_FIELD(METER_Y_LAST, image->height - image->height / 4 - 1);
    load_vignetting(p);
    reset_tone(p);
    if (p->table_pending)
        load_table(p);                                /* no image is on its way */
    correct_commit(p);
    enhance_commit(p);
}

void pipeline_set_look(struct pipeline *p, const struct pipeline_look *look)
{
    int tone_on = look->tone_mapping && !p->look.tone_mapping;

    if (!memcmp(look, &p->look, sizeof(*look)))
        return;
    p->look = *look;
    if (tone_on)
        reset_tone(p);
    correct_commit(p);
    enhance_commit(p);
}

void pipeline_set_gains(struct pipeline *p, double gain, double red, double blue)
{
    p->gain = gain;
    p->gain_red = red;
    p->gain_blue = blue;
    correct_commit(p);
    enhance_commit(p);
}

void pipeline_set_table(struct pipeline *p, const struct color_table *table)
{
    p->table = *table;
    /* The frame that is just being processed may use the old table, and so may the next. */
    p->table_pending = ENHANCE(FRAMES) + 3;
    if (!p->table_pending)
        p->table_pending = 1;
    enhance_commit(p);
}

void pipeline_frame(struct pipeline *p)
{
    uint32_t frames = ENHANCE(FRAMES);

    if (!p->running || frames == p->frames)
        return;
    p->frames = frames;
    if (p->table_pending && (int32_t)(frames - p->table_pending) >= 0) {
        load_table(p);
        enhance_commit(p);
    }
    run_calibration(p);
    run_tone(p);
}

void pipeline_stop(struct pipeline *p)
{
    p->running = 0;
}

/* ── Statistics ──────────────────────────────────────────────────────────── */

int pipeline_zones(const struct pipeline *p, struct zone zones[ZONES_Y][ZONES_X])
{
    for (int tries = 0; tries < 3; tries++) {
        uint32_t frames = CORRECT(FRAMES);

        for (int y = 0; y < ZONES_Y; y++)
            for (int x = 0; x < ZONES_X; x++) {
                uint32_t v[4];

                for (int i = 0; i < 4; i++) {
                    CORRECT(ZONE_SELECT) = C_FIELD(ZONE_SELECT_ZONE_X, x) | C_FIELD(ZONE_SELECT_ZONE_Y, y) |
                                           C_FIELD(ZONE_SELECT_VALUE, i);
                    v[i] = CORRECT(ZONE_DATA);
                }
                zones[y][x] = (struct zone){ { v[0], v[1], v[2] }, v[3] & 0xFFFF, v[3] >> 16 };
            }
        if (CORRECT(FRAMES) == frames)                /* all from one frame */
            return frames ? 0 : -1;
    }
    return -1;
}

int pipeline_histogram(const struct pipeline *p, struct ae_histogram *h)
{
    for (int tries = 0; tries < 3; tries++) {
        uint32_t frames = ENHANCE(FRAMES);

        for (int i = 0; i < AE_BINS; i++) {
            ENHANCE(RESULT_SELECT) = E_FIELD(RESULT_SELECT_BIN, i);
            h->image[i] = ENHANCE(BIN_PIXELS);
            ENHANCE(RESULT_SELECT) = E_FIELD(RESULT_SELECT_BIN, i) | IMAGE_ENHANCE_RESULT_SELECT_WINDOW_MASK;
            h->middle[i] = ENHANCE(BIN_PIXELS);
        }
        if (ENHANCE(FRAMES) == frames)
            return frames ? 0 : -1;
    }
    return -1;
}

uint32_t pipeline_defects(const struct pipeline *p)
{
    return CORRECT(DEFECTS);
}
