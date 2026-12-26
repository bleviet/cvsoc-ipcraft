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
                                 .counters = fake_counters };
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

    /* A camera without an FPGA */
    cam_attach_source(&c, &sim);
    CHECK(cam_read(&c, REG_FPGA_AVAILABLE, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 0);
    CHECK(cam_read(&c, REG_CAPTURE_FRAMES, b, 4, &peer) == GEV_STATUS_SUCCESS && b[3] == 0);
    CHECK(cam_read(&c, FPGA_ADDR + 0x100, b, 4, &peer) == GEV_STATUS_INVALID_ADDRESS);

    if (!failures)
        printf("test_camera: OK\n");
    return failures != 0;
}
