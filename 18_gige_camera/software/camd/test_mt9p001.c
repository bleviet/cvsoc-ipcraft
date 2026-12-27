/*
 * test_mt9p001.c — host unit test of the MT9P001 timing model and of the
 * registers the driver writes (make check).
 *
 * Expected values follow from the datasheet equations in mt9p001.h.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

#include "columns.h"
#include "mt9p001.h"

static int failures;

#define WHITE (1 << 8)          /* digital gain 1 + 1/8, in every gain code */

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "%s:%d: FAIL %s\n", __FILE__, __LINE__, #cond); \
        failures++; \
    } \
} while (0)

static struct mt9p001_mode full_res(double fps, double pixclk)
{
    return (struct mt9p001_mode){
        .width = 2592, .height = 1944, .frame_rate = fps, .exposure_us = 10000,
        .gain = 1.0, .wb_red = 1.0, .wb_blue = 1.0, .pixclk_hz = pixclk, .hb_min = MT9P001_HBMIN_DEFAULT,
    };
}

/* A sensor on the I2C bus that keeps what is written to its registers. */
struct sensor {
    int scl, sda, bits;                 /* line levels; bits of the transfer so far */
    uint32_t shift;
    uint16_t reg[256];
};

static void sensor_drive(void *ctx, int scl_low, int sda_low)
{
    struct sensor *s = ctx;
    int scl = !scl_low, sda = !sda_low;

    if (scl && s->scl && sda != s->sda) {
        s->bits = 0;                    /* START or STOP */
    } else if (scl && !s->scl) {
        if (s->bits % 9 != 8)           /* every ninth bit is the acknowledge */
            s->shift = s->shift << 1 | (uint32_t)sda;
        if (++s->bits == 36)            /* address, register, value */
            s->reg[s->shift >> 16 & 0xFF] = (uint16_t)s->shift;
    }
    s->scl = scl;
    s->sda = sda;
}

static int sensor_sense(void *ctx)
{
    struct sensor *s = ctx;

    return s->scl | (s->bits % 9 == 0 ? 0 : s->sda) << 1;       /* always acknowledges */
}

static void test_registers(void)
{
    struct sensor s = { .scl = 1, .sda = 1 };
    struct i2c_bus bus = { &s, sensor_drive, sensor_sense, 0 };
    struct mt9p001_mode m = full_res(14.0, 96e6);
    struct mt9p001_regs r;

    CHECK(mt9p001_setup(&bus, 24e6, 24e6) == 0);
    CHECK(s.reg[MT9P001_READ_MODE_2] == MT9P001_READ_MODE_2_RUN);
    /* The analog black level is raised, and the high delta threshold is not
     * below the high target threshold. */
    CHECK(s.reg[MT9P001_BLC_TARGET_THRESHOLDS] == 0x433D);
    CHECK(s.reg[MT9P001_BLC_DELTA_THRESHOLDS] >> 8 >= s.reg[MT9P001_BLC_TARGET_THRESHOLDS] >> 8);

    /* An image: Row BLC on, every gain with the digital step for full white. */
    mt9p001_compute(&m, &r);
    CHECK(mt9p001_apply(&bus, &r) == 0);
    CHECK(s.reg[MT9P001_GREEN1_GAIN] == (WHITE | 8) && s.reg[MT9P001_GREEN2_GAIN] == (WHITE | 8));

    /* A test pattern must arrive as written, also after an image: the
     * calibration of the pixel bus compares exact values. */
    CHECK(mt9p001_test_colors(&bus, 0x249, 0xDB6, 0x924) == 0);
    CHECK(s.reg[MT9P001_TEST_GREEN] == 0x249 && s.reg[MT9P001_TEST_RED] == 0xDB6);
    CHECK(s.reg[MT9P001_TEST_BLUE] == 0x924 && s.reg[MT9P001_TEST_PATTERN] == 1);
    CHECK(!(s.reg[MT9P001_READ_MODE_2] & MT9P001_READ_MODE_2_DEFAULT));
    CHECK(s.reg[MT9P001_ROW_BLACK_OFFSET] == 0);
    for (int i = MT9P001_GREEN1_GAIN; i <= MT9P001_GREEN2_GAIN; i++)
        CHECK(mt9p001_gain_value(s.reg[i]) == 1.0);

    /* And back to an image. */
    CHECK(mt9p001_color_field(&bus, 0, 0) == 0);
    CHECK(mt9p001_apply(&bus, &r) == 0);
    CHECK(s.reg[MT9P001_READ_MODE_2] == MT9P001_READ_MODE_2_RUN && !s.reg[MT9P001_TEST_PATTERN]);
    CHECK(s.reg[MT9P001_ROW_BLACK_OFFSET] == MT9P001_ROW_BLACK_OFFSET_DEFAULT);
    CHECK(s.reg[MT9P001_RED_GAIN] == (WHITE | 8));
}

int main(void)
{
    struct mt9p001_regs r;
    struct mt9p001_mode m;

    /* The sensor reads the kept image plus one pixel on every side
     * (MT9P001_TRIM): 2594 x 1946, LROW = 1297 + 450 = 1747. */
    /* 96 MHz full resolution: the datasheet's ~14 fps. */
    m = full_res(1.0, 96e6);
    CHECK(fabs(mt9p001_max_frame_rate(&m) - 14.054) < 0.01);
    /* 25 MHz (XCLKIN = clk / 2, PLL off): ~3.66 fps. */
    m = full_res(1.0, 25e6);
    CHECK(fabs(mt9p001_max_frame_rate(&m) - 3.6599) < 0.001);

    /* 3 Hz: shortest rows, VB = round(25e6 / 3 / 3494 - 1946) = 439. */
    m = full_res(3.0, 25e6);
    mt9p001_compute(&m, &r);
    CHECK(r.horz_blank == 0);
    CHECK(r.vert_blank == 438);
    CHECK(r.line_pixclks == 3494);
    CHECK(fabs(r.frame_rate - 3.0) < 0.002);

    /* 1 Hz needs more than VB_MAX rows: rows get longer instead. */
    m = full_res(1.0, 25e6);
    mt9p001_compute(&m, &r);
    CHECK(r.vert_blank <= MT9P001_VB_MAX - 1);
    CHECK(r.horz_blank > 0);
    CHECK(fabs(r.frame_rate - 1.0) < 0.001);

    /* Asking for more than the sensor can do gives its maximum. */
    m = full_res(60.0, 25e6);
    mt9p001_compute(&m, &r);
    CHECK(r.vert_blank == MT9P001_VB_MIN - 1);
    CHECK(fabs(r.frame_rate - mt9p001_max_frame_rate(&m)) < 1e-9);

    /* Exposure: SW = round((10 ms * 12.5 MHz + 398) / 1747) = 72 rows,
     * tEXP = (72 * 1747 - 398) * 2 / 25 MHz = 10030.88 us. */
    m = full_res(3.0, 25e6);
    mt9p001_compute(&m, &r);
    CHECK(r.shutter_upper == 0 && r.shutter_lower == 72);
    CHECK(fabs(r.exposure_us - 10030.88) < 0.01);

    /* An exposure longer than the frame is clamped to H + VB - 1 rows. */
    m = full_res(3.0, 25e6);
    m.exposure_us = 1e6;
    mt9p001_compute(&m, &r);
    CHECK(r.shutter_lower == 1946 + 439 - 1);
    CHECK(fabs(r.frame_rate - 3.0) < 0.002);

    /* Full frame, mirrored, with the trim: rows 54..1999 and columns
     * 16..2609 (even starts, odd sizes as the sensor requires). */
    m = full_res(3.0, 25e6);
    mt9p001_compute(&m, &r);
    CHECK(r.row_start == 54 && r.column_start == 16);
    CHECK(r.row_size == 1945 && r.column_size == 2593);

    /* ROI: offsets count from the top left of the upright image, so the
     * window comes from the opposite corner of the array. */
    m = full_res(3.0, 25e6);
    m.width = 640;
    m.height = 480;
    m.offset_x = 976;
    m.offset_y = 732;
    mt9p001_compute(&m, &r);
    CHECK(r.column_start == 16 + 2592 - 976 - 640 && r.row_start == 54 + 1944 - 732 - 480);
    CHECK(r.column_size == 641 && r.row_size == 481);

    /* Binning 2, full field of view (1296 x 972): the window doubles, trim
     * included, and starts at row 50 and column 14 (4n + 2, as the mirrored
     * binned readout requires). Rows binned: HBmin 450 + 346 - 20,
     * LROW = 649 + 776, the line period measured on the board (2848 at
     * 1296 columns) plus the two trim columns. */
    m = full_res(60.0, 25e6);
    m.width = 1296;
    m.height = 972;
    m.binning = 2;
    mt9p001_compute(&m, &r);
    CHECK(r.row_start == 50 && r.column_start == 14);
    CHECK(r.row_size == 2 * 974 - 1 && r.column_size == 2 * 1298 - 1);
    CHECK(r.row_addr_mode == 0x11 && r.column_addr_mode == 0x11);
    CHECK(r.line_pixclks == 2850);
    CHECK(fabs(r.frame_rate - 8.923) < 0.001);
    /* Rows skipped: Row_Bin 0, shorter rows (2156 + 2), 11.8 fps. */
    m.skip_rows = 1;
    mt9p001_compute(&m, &r);
    CHECK(r.row_addr_mode == 0x01 && r.column_addr_mode == 0x11);
    CHECK(r.line_pixclks == 2158);
    CHECK(fabs(r.frame_rate - 11.785) < 0.001);

    /* Binning 4: 648 x 484 (MT9P001_BIN4_HEIGHT_MAX), Row_Start 44. */
    m = full_res(60.0, 25e6);
    m.width = 648;
    m.height = MT9P001_BIN4_HEIGHT_MAX;
    m.binning = 4;
    mt9p001_compute(&m, &r);
    CHECK(r.row_start == 44 && r.column_start == 12);
    CHECK(r.row_size == 4 * 486 - 1 && r.column_size == 4 * 650 - 1);
    CHECK(r.row_addr_mode == 0x33 && r.column_addr_mode == 0x33);
    CHECK(r.line_pixclks == 3566);
    m.skip_rows = 1;
    mt9p001_compute(&m, &r);
    CHECK(r.line_pixclks == 1490);
    CHECK(fabs(r.frame_rate - 25e6 / (1490.0 * (486 + 9))) < 1e-6);
    /* A binned ROI: offsets count binned pixels from the top left. */
    m.width = 320;
    m.height = 240;
    m.offset_x = 160;
    m.offset_y = 120;
    mt9p001_compute(&m, &r);
    CHECK(r.column_start == 12 + 4 * (648 - 160 - 320));
    CHECK(r.row_start == 44 + 4 * (484 - 120 - 240));

    /* PLL from XCLKIN = 25 MHz: 50 MHz = 25 / 2 * 16 / 4 (reference 12.5 MHz,
     * VCO 200 MHz), 96 MHz within 1 %, and nothing for 400 MHz. */
    {
        struct mt9p001_pll pll;

        CHECK(mt9p001_pll(25e6, 50e6, &pll) == 50e6);
        CHECK(25e6 / pll.n >= 2e6 && 25e6 / pll.n <= 13.5e6);
        CHECK(25e6 / pll.n * pll.m >= 180e6 && 25e6 / pll.n * pll.m <= 360e6);
        CHECK(25e6 * pll.m / (pll.n * pll.p1) == 50e6);
        CHECK(fabs(mt9p001_pll(25e6, 96e6, &pll) / 96e6 - 1.0) <= 0.01);
        /* camd's clocks: XCLKIN 24 MHz gives 96 and 48 MHz exactly, which
         * the FPGA's fixed 96 MHz sampling clock needs. */
        CHECK(mt9p001_pll(24e6, 96e6, &pll) == 96e6);
        CHECK(24e6 * pll.m / (pll.n * pll.p1) == 96e6);
        CHECK(mt9p001_pll(24e6, 48e6, &pll) == 48e6);
        CHECK(pll.p1 == 4 && 24e6 * pll.m / pll.n == 192e6);     /* the VCO that works */
        CHECK(mt9p001_pll(24e6, 32e6, &pll) == 32e6);
        CHECK(pll.p1 == 6 && 24e6 * pll.m / pll.n == 192e6);
        CHECK(mt9p001_pll(24e6, 96e6, &pll) == 96e6);
        CHECK(pll.p1 == 2 && pll.m == 16 && pll.n == 2);
        /* Gain register values back to gains. */
        CHECK(mt9p001_gain_value(0x0008) == 1.0);
        CHECK(mt9p001_gain_value(0x003F) == 7.875);
        CHECK(mt9p001_gain_value(0x0060) == 8.0);
        CHECK(mt9p001_gain_value(0x087F) == 15.75 * 2.0);
        CHECK(mt9p001_pll(25e6, 400e6, &pll) == 0.0);
    }

    /* Gain: 1/8 steps up to 7.875, then the 2x multiplier. */
    m = full_res(3.0, 25e6);
    m.gain = 2.0;
    mt9p001_compute(&m, &r);
    CHECK(r.gain_green == (WHITE | 16));
    m.gain = 10.0;
    mt9p001_compute(&m, &r);
    CHECK(r.gain_green == (WHITE | 1 << 6 | 40));

    /* White balance: red and blue gains relative to green. */
    m.gain = 2.0;
    m.wb_red = 1.5;
    m.wb_blue = 0.25;
    mt9p001_compute(&m, &r);
    CHECK(r.gain_green == (WHITE | 16) && r.gain_red == (WHITE | 24) && r.gain_blue == (WHITE | 8));   /* blue: 1.0 minimum */
    /* Past the analog maximum, the digital gain (1 + n/8) makes up the rest:
     * 15.75 * 1.875 * 1.125 = 15.75 analog x (1 + 9/8), rounded. */
    m.gain = 15.75;
    m.wb_red = 1.0;
    m.wb_blue = 1.875;
    mt9p001_compute(&m, &r);
    CHECK(r.gain_green == (WHITE | 1 << 6 | 63) && r.gain_blue == (9 << 8 | 1 << 6 | 63));
    /* Every gain keeps the digital step that brings a clipped pixel to full
     * scale, and the steps between the ranges are no larger than a code. */
    m.wb_blue = 1.0;
    for (double g = 1.0, last = 0; g <= 63.0; g *= 1.01) {
        double got;

        m.gain = g;
        mt9p001_compute(&m, &r);
        got = mt9p001_gain_value(r.gain_green) / MT9P001_WHITE_GAIN;
        CHECK((r.gain_green >> 8) >= 1);
        CHECK(got >= last);
        CHECK(fabs(got / g - 1.0) < 0.07);
        last = got;
    }

    /* The gain at which the column correction is measured (columns.h) */
    m.gain = COLUMNS_GAIN;
    mt9p001_compute(&m, &r);
    CHECK(mt9p001_analog_gain(r.gain_green) == COLUMNS_ANALOG_MAX);
    CHECK(mt9p001_digital_gain(r.gain_green) == COLUMNS_DIGITAL);

    /* A longer shortest row: the blanking register makes it, the rate follows. */
    m = full_res(100.0, 96e6);
    m.line_min = 2500;
    mt9p001_compute(&m, &r);
    CHECK(r.line_pixclks == 5000);
    CHECK(r.horz_blank == 2500 - (2592 / 2 + 1) - 1);
    CHECK(fabs(r.frame_rate - mt9p001_max_frame_rate(&m)) < 1e-6);
    CHECK(fabs(r.frame_rate - 96e6 / (5000.0 * (1946 + 9))) < 1e-6);
    m.line_min = 1000;                  /* shorter than the sensor's own: no effect */
    mt9p001_compute(&m, &r);
    CHECK(r.horz_blank == 0);

    test_registers();

    if (failures) {
        fprintf(stderr, "test_mt9p001: %d failure(s)\n", failures);
        return EXIT_FAILURE;
    }
    printf("test_mt9p001: OK\n");
    return EXIT_SUCCESS;
}
