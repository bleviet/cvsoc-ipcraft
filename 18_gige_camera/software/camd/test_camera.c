/*
 * test_camera.c — host unit test of the registers that come from the FPGA (make check).
 *
 * A fake source stands for the FPGA: two registers at 0x100, nothing around them.
 */
#include <arpa/inet.h>
#include <stdio.h>
#include <string.h>

#include "camera.h"
#include "source.h"
#include "util.h"

static int failures;

#define CHECK(cond) do { \
    if (!(cond)) { \
        fprintf(stderr, "%s:%d: FAIL %s\n", __FILE__, __LINE__, #cond); \
        failures++; \
    } \
} while (0)

static int fake_read(struct frame_source *src, uint32_t offset, uint32_t *value)
{
    (void)src;
    if (offset != 0x100 && offset != 0x104)
        return -1;
    *value = 0xA0000000u + offset;
    return 0;
}

static void fake_counters(struct frame_source *src, struct capture_counters *count)
{
    (void)src;
    *count = (struct capture_counters){ .frames = 7, .overflows = 2, .bad_frames = 3 };
}

static struct color_table taken;
static int tables;

static void fake_table(struct frame_source *src, const struct color_table *table)
{
    (void)src;
    taken = *table;
    tables++;
}

static uint32_t fake_histogram(struct frame_source *src, unsigned bin)
{
    (void)src;
    return 1000 + bin;
}

static void test_look(struct camera *c, const struct sockaddr_in *peer)
{
    static const struct { uint32_t reg, max, start; } settings[] = {
        { REG_DEFECT_CORRECTION, 1, 1 }, { REG_VIGNETTING_CORRECTION, 1 }, { REG_COLOR_TABLE, 1 },
        { REG_SHARPNESS, LOOK_MAX }, { REG_TONE_MAPPING, LOOK_MAX },
        { REG_EXPOSURE_METERING, AE_METER_HIGHLIGHTS }, { REG_BALANCE_METHOD, BALANCE_ZONES },
    };
    static const uint32_t results[] = { REG_DEFECT_PIXELS, REG_VIGNETTING_STATUS,
                                        REG_COLOR_TABLE_LOADED, REG_COLOR_TEMPERATURE,
                                        REG_HISTOGRAM, REG_HISTOGRAM + 4 * (AE_BINS - 1) };
    uint8_t b[8];

    /* All but the defect correction start with 0: the image is as without them */
    for (size_t i = 0; i < sizeof(settings) / sizeof(settings[0]); i++) {
        CHECK(cam_read(c, settings[i].reg, b, 4, peer) == GEV_STATUS_SUCCESS &&
              get_be32(b) == settings[i].start);
        CHECK(cam_write_reg(c, settings[i].reg, settings[i].max, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_read(c, settings[i].reg, b, 4, peer) == GEV_STATUS_SUCCESS &&
              get_be32(b) == settings[i].max);
        CHECK(cam_write_reg(c, settings[i].reg, settings[i].max + 1, peer) == GEV_STATUS_INVALID_PARAMETER);
        CHECK(cam_write_reg(c, settings[i].reg, settings[i].start, peer) == GEV_STATUS_SUCCESS);
    }
    CHECK(cam_write_reg(c, REG_VIGNETTING_CALIBRATE, 1, peer) == GEV_STATUS_SUCCESS);
    for (size_t i = 0; i < sizeof(results) / sizeof(results[0]); i++) {
        CHECK(cam_read(c, results[i], b, 4, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_write_reg(c, results[i], 0, peer) == GEV_STATUS_WRITE_PROTECT);
    }
    CHECK(cam_read(c, REG_HISTOGRAM + 4 * (AE_BINS - 2), b, 8, peer) == GEV_STATUS_SUCCESS);
    CHECK(get_be32(b) == 1000 + AE_BINS - 2 && get_be32(b + 4) == 1000 + AE_BINS - 1);
    CHECK(cam_read(c, REG_HISTOGRAM + 4 * AE_BINS, b, 4, peer) == GEV_STATUS_INVALID_ADDRESS);
}

/* Send a file in parts through the buffer. Returns the status of Close. */
static uint32_t send_table(struct camera *c, const struct sockaddr_in *peer, const char *text)
{
    static uint8_t part[FILE_BUFFER_SIZE];
    uint32_t size = (uint32_t)strlen(text), n;
    uint8_t b[4];

    CHECK(cam_write_reg(c, REG_FILE_SELECTOR, FILE_COLOR_TABLE, peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_reg(c, REG_FILE_OPEN_MODE, FILE_MODE_WRITE, peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_reg(c, REG_FILE_OPERATION, FILE_OPEN, peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_reg(c, REG_FILE_EXECUTE, 1, peer) == GEV_STATUS_SUCCESS);
    for (uint32_t at = 0; at < size; at += n) {
        n = size - at < 64 ? size - at : 64;
        memset(part, 0, sizeof(part));
        memcpy(part, text + at, n);
        CHECK(cam_write_mem(c, REG_FILE_BUFFER, part, 64, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_write_reg(c, REG_FILE_OFFSET, at, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_write_reg(c, REG_FILE_LENGTH, n, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_write_reg(c, REG_FILE_OPERATION, FILE_WRITE, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_write_reg(c, REG_FILE_EXECUTE, 1, peer) == GEV_STATUS_SUCCESS);
        CHECK(cam_read(c, REG_FILE_STATUS, b, 4, peer) == GEV_STATUS_SUCCESS && b[3] == FILE_SUCCESS);
    }
    CHECK(cam_write_reg(c, REG_FILE_OPERATION, FILE_CLOSE, peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_reg(c, REG_FILE_EXECUTE, 1, peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_read(c, REG_FILE_STATUS, b, 4, peer) == GEV_STATUS_SUCCESS);
    return get_be32(b);
}

int main(void)
{
    static struct camera c;
    static const uint8_t xml[4];
    const struct cam_identity id = {
        .manufacturer = "m", .model = "m", .version = "v", .info = "i", .serial = "s",
        .sensor_width = 640, .sensor_height = 480, .max_packet_size = 1500,
        .xml = xml, .xml_len = sizeof(xml), .xml_name = "x.xml",
        .update_socket = "/nonexistent/socket",
    };
    struct frame_source fpga = { .name = "fake", .paced = 1, .read_fpga = fake_read,
                                 .counters = fake_counters,
                                 .histogram = fake_histogram, .set_color_table = fake_table };
    struct frame_source sim = { .name = "sim", .paced = 1 };
    struct sockaddr_in peer = { .sin_family = AF_INET, .sin_port = htons(1) };
    uint8_t b[12];

    cam_init(&c, &id);
    cam_attach_source(&c, &fpga);

    CHECK(cam_read(&c, REG_FPGA_AVAILABLE, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 1);
    CHECK(cam_read(&c, FPGA_ADDR + 0x100, b, 8, &peer) == GEV_STATUS_SUCCESS);
    CHECK(get_be32(b) == 0xA0000100u && get_be32(b + 4) == 0xA0000104u);

    /* Nothing beside the cores, and nothing beside the window */
    CHECK(cam_read(&c, FPGA_ADDR + 0x100, b, 12, &peer) == GEV_STATUS_INVALID_ADDRESS);
    CHECK(cam_read(&c, FPGA_ADDR, b, 4, &peer) == GEV_STATUS_INVALID_ADDRESS);
    CHECK(cam_read(&c, FPGA_ADDR + FPGA_SIZE + 0x100, b, 4, &peer) == GEV_STATUS_INVALID_ADDRESS);

    /* Read-only, also for the client that controls the camera */
    CHECK(cam_write_reg(&c, FPGA_ADDR + 0x100, 1, &peer) == GEV_STATUS_ACCESS_DENIED);
    CHECK(cam_write_reg(&c, BS_CCP, CCP_CONTROL, &peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_reg(&c, FPGA_ADDR + 0x100, 1, &peer) == GEV_STATUS_WRITE_PROTECT);
    memset(b, 0, sizeof(b));
    CHECK(cam_write_mem(&c, FPGA_ADDR + 0x100, b, 8, &peer) == GEV_STATUS_WRITE_PROTECT);

    /* Each counter in its own register */
    CHECK(cam_read(&c, REG_CAPTURE_FRAMES, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 7);
    CHECK(cam_read(&c, REG_CAPTURE_OVERFLOWS, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 2);
    CHECK(cam_read(&c, REG_CAPTURE_BAD_FRAMES, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 3);
    CHECK(cam_write_reg(&c, REG_CAPTURE_FRAMES, 1, &peer) == GEV_STATUS_WRITE_PROTECT);

    /* Files: no update service here, so nothing can be sent or installed */
    CHECK(cam_write_reg(&c, REG_FILE_OPEN_MODE, FILE_MODE_WRITE, &peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_reg(&c, REG_FILE_EXECUTE, 1, &peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_read(&c, REG_FILE_STATUS, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == FILE_FAILURE);
    CHECK(cam_write_reg(&c, REG_FIRMWARE_INSTALL, 1, &peer) == GEV_STATUS_ERROR);
    CHECK(cam_write_reg(&c, REG_FILE_SIZE, 1, &peer) == GEV_STATUS_WRITE_PROTECT);
    CHECK(cam_write_reg(&c, REG_FILE_LENGTH, FILE_BUFFER_SIZE + 1, &peer) == GEV_STATUS_INVALID_PARAMETER);
    put_be32(b, 0x01020304);
    CHECK(cam_write_mem(&c, REG_FILE_BUFFER + FILE_BUFFER_SIZE - 4, b, 4, &peer) == GEV_STATUS_SUCCESS);
    CHECK(cam_write_mem(&c, REG_FILE_BUFFER + FILE_BUFFER_SIZE - 4, b, 8, &peer) == GEV_STATUS_INVALID_ADDRESS);

    test_look(&c, &peer);

    /* A color table: the inverse. One with an error changes nothing. */
    CHECK(send_table(&c, &peer, "LUT_3D_SIZE 2\n1 1 1\n0 1 1\n1 0 1\n0 0 1\n"
                                "1 1 0\n0 1 0\n1 0 0\n0 0 0\n") == FILE_SUCCESS);
    CHECK(cam_read(&c, REG_COLOR_TABLE_LOADED, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 1);
    CHECK(tables == 1 && taken.node[0][0][0][0] == 4095 && taken.node[COLOR_NODES - 1][0][0][0] == 0 &&
          taken.node[COLOR_NODES - 1][0][0][1] == 4095);
    CHECK(send_table(&c, &peer, "LUT_3D_SIZE 2\n1 1 1\n") == FILE_FAILURE && tables == 1);
    CHECK(cam_write_reg(&c, REG_FILE_SELECTOR, FILE_COLOR_TABLE + 1, &peer) == GEV_STATUS_INVALID_PARAMETER);

    /* A camera without an FPGA */
    cam_attach_source(&c, &sim);
    CHECK(cam_read(&c, REG_FPGA_AVAILABLE, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 0);
    CHECK(cam_read(&c, REG_CAPTURE_FRAMES, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 0);
    CHECK(cam_read(&c, FPGA_ADDR + 0x100, b, 4, &peer) == GEV_STATUS_INVALID_ADDRESS);

    if (!failures)
        printf("test_camera: OK\n");
    return failures != 0;
}
