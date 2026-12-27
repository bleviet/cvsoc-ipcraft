/*
 * camera.h — camd's device model: bootstrap registers, camera features,
 * the GenICam XML, control-channel privilege, and heartbeat.
 *
 * All state is behind `lock`. The GVCP thread changes it; the stream thread
 * waits on `changed` and takes snapshots.
 */
#ifndef CAMERA_H
#define CAMERA_H

#include <netinet/in.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>

#include "ae.h"
#include "file_access.h"
#include "gev.h"
#include "look.h"

/* ── Device-specific registers (described by genicam/cvsoc_camera.xml) ────── */
#define REG_WIDTH_MAX           0x00010000  /* RO: sensor size / binning */
#define REG_HEIGHT_MAX          0x00010004  /* RO */
#define REG_WIDTH               0x00010008
#define REG_HEIGHT              0x0001000C
#define REG_OFFSET_X            0x00010010
#define REG_OFFSET_Y            0x00010014
#define REG_PIXEL_FORMAT        0x00010018
#define REG_PAYLOAD_SIZE        0x0001001C  /* RO */
#define REG_ACQ_MODE            0x00010020
#define REG_ACQ_START           0x00010024  /* write 1 */
#define REG_ACQ_STOP            0x00010028  /* write 1 */
#define REG_FRAME_RATE          0x0001002C  /* IEEE 754 float, frames/s */
#define REG_TEST_PATTERN        0x00010030
#define REG_TL_PARAMS_LOCKED    0x00010034
#define REG_FRAMES_SENT         0x00010038  /* RO, diagnostics */
#define REG_FRAME_RATE_MAX      0x0001003C  /* RO float: depends on ROI and source */
#define REG_CAPTURE_OVERFLOWS   0x00010040  /* RO, diagnostics */
#define REG_CAPTURE_BAD_FRAMES  0x00010044  /* RO, diagnostics */
#define REG_BINNING             0x00010048  /* 1, 2 or 4: horizontal and vertical */
#define REG_BINNING_SKIP_ROWS   0x0001004C  /* 1: skip rows instead of binning them */
#define REG_SENSOR_WIDTH        0x00010050  /* RO */
#define REG_SENSOR_HEIGHT       0x00010054  /* RO */
/* Image pipeline in the FPGA (RGB8 and Mono8 from the sensor) */
#define REG_DIGITAL_BINNING     0x00010058  /* average 1, 2 or 4 pixels each way */
#define REG_COLOR_CORRECTION    0x0001005C  /* 1: colour correction matrix on */
#define REG_GAMMA_SRGB          0x00010060  /* 1: sRGB curve, 0: linear */
/* Noise reduction over time in the FPGA, for all formats from the sensor: the mean of
 * so many frames where nothing moves; 0: off, up to NOISE_REDUCTION_MAX */
#define REG_NOISE_REDUCTION     0x00010064
#define NOISE_REDUCTION_MAX     15
/* Sensor and monitor (struct sensor_controls). They can be written while images are sent.
 * The values that an automatic is setting are read-only. */
#define REG_EXPOSURE_AUTO       0x00010068  /* 1: camd sets the exposure time and the gain */
#define REG_EXPOSURE_TIME       0x0001006C  /* float, us */
#define REG_EXPOSURE_TIME_MAX   0x00010070  /* RO float: the frame time */
#define REG_GAIN                0x00010074  /* float, factor */
#define REG_EXPOSURE_AUTO_TARGET 0x00010078 /* mean pixel value it aims at */
#define REG_BALANCE_WHITE_AUTO  0x0001007C  /* 1: camd sets the red and the blue ratio */
#define REG_BALANCE_RATIO_RED   0x00010080  /* float: red gain / green gain */
#define REG_BALANCE_RATIO_BLUE  0x00010084
#define REG_HDMI_MODE           0x00010088  /* enum hdmi_mode */
#define REG_HDMI_LINEAR         0x0001008C  /* 1: no display curve */
#define REG_HDMI_MIRROR         0x00010090  /* 1: left and right exchanged */
#define REG_FOCUS_AID           0x00010094  /* 1: measure the sharpness once a second */
#define REG_FOCUS_MEASURE       0x00010098  /* RO float, 0: none (RGB8, exposure moving) */
#define REG_SENSOR_PIXEL_CLOCK  0x0001009C  /* RO float, Hz; 0: no sensor */
#define REG_FPGA_AVAILABLE      0x000100A0  /* RO, 1: there are registers at FPGA_ADDR */
#define REG_CAPTURE_FRAMES      0x000100A4  /* RO: pictures from the sensor, also without a stream */
/* Files (file_access.h). The names are those of the GenICam standard. */
#define REG_FILE_SELECTOR       0x000100A8  /* enum file_selector */
#define REG_FILE_OPERATION      0x000100AC  /* enum file_operation */
#define REG_FILE_EXECUTE        0x000100B0  /* write 1; done when the ack arrives */
#define REG_FILE_OPEN_MODE      0x000100B4  /* enum file_open_mode */
#define REG_FILE_OFFSET         0x000100B8
#define REG_FILE_LENGTH         0x000100BC
#define REG_FILE_STATUS         0x000100C0  /* RO, enum file_status */
#define REG_FILE_RESULT         0x000100C4  /* RO: bytes read or written */
#define REG_FILE_SIZE           0x000100C8  /* RO */
#define REG_FIRMWARE_INSTALL    0x000100CC  /* write 1: install FirmwareUpdate */
/* 1: subtract the vertical lines that the sensor adds at a high gain (columns.h). Image
 * pipeline (RGB8 and Mono8 from the sensor) */
#define REG_COLUMN_CORRECTION   0x000100D0
/* Corrections and look of the image (pipeline.h). RGB8 and Mono8 from the sensor. They can be
 * written while images are sent. */
#define REG_DEFECT_CORRECTION   0x000100D4  /* 1: replace single wrong pixels */
#define REG_DEFECT_PIXELS       0x000100D8  /* RO: such pixels in the last image, also without the correction */
#define REG_VIGNETTING_CORRECTION 0x000100DC /* 1: make the corners as bright as the middle */
#define REG_VIGNETTING_CALIBRATE 0x000100E0 /* write 1: the image shows a white sheet, measure it */
#define REG_VIGNETTING_STATUS   0x000100E4  /* RO, enum calibration_state */
#define REG_SHARPNESS           0x000100E8  /* 0 (off) .. LOOK_MAX */
#define REG_TONE_MAPPING        0x000100EC  /* 0 (off) .. LOOK_MAX: brighter dark parts */
#define REG_COLOR_TABLE         0x000100F0  /* 1: use the table of the file ColorTable */
#define REG_COLOR_TABLE_LOADED  0x000100F4  /* RO */
#define REG_EXPOSURE_METERING   0x000100F8  /* enum ae_metering */
#define REG_BALANCE_METHOD      0x000100FC  /* enum balance_method */
#define REG_COLOR_TEMPERATURE   0x00010100  /* RO float, K: estimate from the balance ratios */
#define LOOK_MAX                100
#define REG_FILE_BUFFER         0x00040000  /* FILE_BUFFER_SIZE bytes */
/* RO, AE_BINS words: how many pixels have which brightness (ae.h). A read of the first
 * word takes the values of the latest image. */
#define REG_HISTOGRAM           0x00060000

/* The registers of the FPGA cores, read-only: writing them would go around the limits of
 * the settings above. The offset is that of qsys/system.tcl; IPCraft describes them
 * (ip/<core>/sw/<core>_genicam.xml). */
#define FPGA_ADDR               0x00020000
#define FPGA_SIZE               0x00010000

#define EXPOSURE_TIME_MIN  50.0             /* us */
#define GAIN_MIN           1.0
#define GAIN_MAX           63.0             /* analog 15.75 x digital 4 */
#define BALANCE_RATIO_MIN  0.25
#define BALANCE_RATIO_MAX  4.0
#define EXPOSURE_TARGET_MIN 20              /* above the black level */
#define EXPOSURE_TARGET_MAX 230             /* below saturation */

#define XML_ADDR                0x00100000

#define WIDTH_MIN       64
#define WIDTH_INC       8
#define HEIGHT_MIN      2
#define HEIGHT_INC      2
/* Rows the sensor's 4x binned readout needs as a margin (mt9p001.h). */
#define BINNING4_HEIGHT_LOSS 2
#define FRAME_RATE_MIN  1.0f
#define FRAME_RATE_MAX  60.0f           /* test patterns; the sensor is slower */
#define PACKET_SIZE_MIN 576

enum test_pattern {
    TEST_PATTERN_OFF = 0,               /* sensor image (camd --fpga with a D5M) */
    TEST_PATTERN_GREY_HRAMP_MOVING = 1,
    TEST_PATTERN_COLOR_BAR = 2,
};

/* What BalanceWhiteAuto takes for white */
enum balance_method {
    BALANCE_NEUTRAL_PIXELS = 0,         /* pixels that are nearly grey already (ae.h) */
    BALANCE_ZONES = 1,                  /* zones with a color that light can have (white.h) */
};

enum hdmi_mode { HDMI_MODE_COLOR = 0, HDMI_MODE_GREY = 1, HDMI_MODE_BARS = 2 };

/* Settings of the sensor and the monitor that take effect without a restart of the
 * stream. While an automatic is on, it sets the values that belong to it. */
struct sensor_controls {
    int      auto_exposure;             /* sets exposure_us and gain */
    double   exposure_us;
    double   gain;
    double   ae_target;                 /* desired 8-bit frame mean */
    unsigned metering;                  /* enum ae_metering */
    int      auto_wb;                   /* sets wb_red and wb_blue */
    double   wb_red, wb_blue;           /* red, blue gain / green gain */
    unsigned balance_method;            /* enum balance_method */
    struct pipeline_look look;
    unsigned calibrate;                 /* counts the requests to measure the vignetting */
    unsigned hdmi_mode;                 /* enum hdmi_mode */
    int      hdmi_linear;               /* no display curve (raw linear values) */
    int      hdmi_mirror;               /* left and right exchanged on the monitor */
    int      focus;                     /* focus measure once a second */
};

#define SENSOR_CONTROLS_DEFAULT { \
    .auto_exposure = 1, .exposure_us = 20000, .gain = 2.0, .ae_target = AE_TARGET_DEFAULT, \
    .auto_wb = 1, .wb_red = 1.0, .wb_blue = 1.0, \
    .look = { .defect_correction = 1 } }

/* What the source knows about its sensor. */
struct sensor_info {
    double exposure_max_us;             /* at the current frame rate */
    double pixclk_hz;                   /* 0: no sensor */
    double focus;                       /* latest focus measure, 0: none */
    double kelvin;                      /* color temperature, 0: none */
    unsigned defects;                   /* pixels corrected in the last image */
    unsigned calibration;               /* enum calibration_state */
};

struct image_cfg {
    uint32_t width, height, offset_x, offset_y;
    uint32_t pixel_format;
    uint32_t test_pattern;
    float    frame_rate;
    /* Sensor binning: width, height and the offsets count binned pixels, and
     * the largest image is the sensor size / binning. Test patterns are not
     * scaled: they show the top left part of the pattern. */
    uint32_t binning;                   /* 1, 2 or 4 */
    uint32_t skip_rows;                 /* binning: skip rows (faster) */
    /* Image pipeline (RGB8, Mono8): binning after demosaicing, on top of the
     * sensor's. Width, height and offsets count pixels of the final image. */
    uint32_t digital_binning;           /* 1, 2 or 4 */
    uint32_t color_correction;          /* colour matrix on */
    uint32_t srgb;                      /* sRGB curve (0: linear) */
    uint32_t column_correction;         /* subtract the sensor's vertical lines */
    uint32_t noise_reduction;           /* frames averaged, 0: off */
};

struct stream_cfg {
    struct sockaddr_in dest;           /* sin_port == 0: not configured */
    uint32_t packet_size;              /* incl. IP/UDP/GVSP headers */
    int      do_not_fragment;
    uint32_t packet_delay;
};

struct cam_identity {
    const char *manufacturer, *model, *version, *info, *serial;
    uint32_t sensor_width, sensor_height;
    uint32_t max_packet_size;
    const uint8_t *xml;
    size_t   xml_len;
    const char *xml_name;
    const char *update_socket;         /* of the update service */
};

struct frame_source;

struct camera {
    pthread_mutex_t lock;
    pthread_cond_t  changed;

    uint8_t  bs[BS_SIZE];              /* bootstrap block, big-endian image */
    struct image_cfg img;
    int      acquiring;
    uint32_t tl_locked;
    uint32_t sensor_width, sensor_height;
    uint32_t max_packet_size;
    uint32_t frames_sent;
    int      fire_test_packet;

    int      owned;                    /* control channel privilege held */
    struct sockaddr_in owner;
    uint64_t owner_seen_ns;

    const uint8_t *xml;
    size_t   xml_len;
    uint64_t ts_epoch_ns;              /* timestamp counter reset point */

    struct frame_source *src;          /* frame-rate limit, capture counters, controls */
    struct sensor_controls controls;   /* only if the source has none of its own */
    struct file_access files;          /* for the GVCP thread, not behind `lock` */
};

void     cam_init(struct camera *c, const struct cam_identity *id);
void     cam_set_network(struct camera *c, const uint8_t mac[6],
                         struct in_addr ip, struct in_addr mask);
/* The UDP port the stream is sent from (SCSP), for firewall traversal. */
void     cam_set_stream_source_port(struct camera *c, uint16_t port);
/* Attach the frame source; with a sensor, TestPattern starts at Off and the frame rate
 * at its maximum. */
void     cam_attach_source(struct camera *c, struct frame_source *src);
uint64_t cam_timestamp(const struct camera *c);   /* ns since reset */

/* GVCP-facing accessors; return a GEV_STATUS_* code. Caller holds no lock.
 * A NULL `peer` bypasses access control (used for the discovery ack). */
uint16_t cam_read(struct camera *c, uint32_t addr, uint8_t *out, size_t len,
                  const struct sockaddr_in *peer);
uint16_t cam_write_reg(struct camera *c, uint32_t addr, uint32_t value,
                       const struct sockaddr_in *peer);
uint16_t cam_write_mem(struct camera *c, uint32_t addr, const uint8_t *data,
                       size_t len, const struct sockaddr_in *peer);

/* Refresh the heartbeat if `peer` is the controlling application. */
void     cam_seen(struct camera *c, const struct sockaddr_in *peer, uint64_t now_ns);
/* Release control and stop streaming if the heartbeat expired. */
int      cam_heartbeat_check(struct camera *c, uint64_t now_ns);

/* Snapshot for the stream thread. The caller holds `lock` (it waits on
 * `changed` between frames). */
void     cam_snapshot(struct camera *c, struct image_cfg *img, struct stream_cfg *st,
                      int *acquiring);
uint32_t cam_payload_size(const struct image_cfg *img);

#endif /* CAMERA_H */
