/*
 * file_access.h — the files of the camera, as clients see them: the feature group
 * FileAccessControl of the GenICam standard (SFNC).
 *
 * A client selects a file and an operation, and executes it. Write takes FileAccessLength
 * bytes from the buffer to FileAccessOffset, and Read the other way round. There are three:
 *
 *   FirmwareUpdate   write only: a signed package. FirmwareInstall installs it.
 *   FirmwareStatus   read only: the versions and how the last update ended (JSON)
 *   ColorTable       write only: a .cube file for the 3D table of the FPGA (color_table.h).
 *                    Close reads it, and fails if there is something wrong with it.
 *
 * The first two need the update service on the board; without it they cannot be opened. All of this
 * is for the GVCP thread only, so an operation does not hold up the stream.
 */
#ifndef FILE_ACCESS_H
#define FILE_ACCESS_H

#include <stdint.h>

#define FILE_BUFFER_SIZE    0x10000u
#define FILE_STATUS_SIZE    0x4000u             /* the longest answer of the service */
#define FILE_PACKAGE_MAX    (64u << 20)         /* as MAX_PACKAGE of bundle.py */
#define FILE_COLOR_TABLE_MAX (16u << 20)        /* 65 nodes per axis need 8 MB */

enum file_selector { FILE_FIRMWARE_UPDATE = 0, FILE_FIRMWARE_STATUS = 1, FILE_COLOR_TABLE = 2 };
enum file_operation { FILE_OPEN = 0, FILE_CLOSE = 1, FILE_READ = 2, FILE_WRITE = 3 };
enum file_open_mode { FILE_MODE_READ = 0, FILE_MODE_WRITE = 1 };
enum file_status { FILE_SUCCESS = 0, FILE_FAILURE = 1 };

struct frame_source;

struct file_access {
    struct frame_source *src;                   /* takes the color table */
    const char *socket_path;                    /* of the update service */
    char        package_path[128];              /* where a package is put together */
    uint32_t    selector, operation, open_mode, offset, length;
    uint32_t    status, result;                 /* of the last operation */

    int         package_fd;                     /* -1: not open */
    uint32_t    package_size;
    enum { PACKAGE_NONE, PACKAGE_WRITTEN, PACKAGE_REQUESTED } package;

    char       *table;                          /* NULL: not open */
    uint32_t    table_size;
    int         table_taken;                    /* the source has one */

    int         answer_open;
    uint32_t    answer_size;
    char        answer[FILE_STATUS_SIZE];

    uint8_t     buffer[FILE_BUFFER_SIZE];
};

void     file_access_init(struct file_access *f, const char *socket_path);
/* The registers REG_FILE_* and REG_FIRMWARE_INSTALL of camera.h. Return a GEV_STATUS_*. */
uint16_t file_access_read(const struct file_access *f, uint32_t addr, uint32_t *v);
uint16_t file_access_write(struct file_access *f, uint32_t addr, uint32_t v);

#endif /* FILE_ACCESS_H */
