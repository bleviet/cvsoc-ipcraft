/*
 * file_access.c — see file_access.h.
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "camera.h"
#include "file_access.h"
#include "source.h"
#include "update_service.h"
#include "util.h"

void file_access_init(struct file_access *f, const char *socket_path)
{
    memset(f, 0, sizeof(*f));
    f->socket_path = socket_path;
    f->package_fd = -1;
    /* Beside the socket: a folder in the RAM of the board that only root can write to */
    snprintf(f->package_path, sizeof(f->package_path), "%s.package", socket_path);
    unlink(f->package_path);                    /* of the camd before the update */
}

static int fetch_answer(struct file_access *f)
{
    int n = update_service_status(f->socket_path, f->answer, sizeof(f->answer));

    f->answer_size = n > 0 ? (uint32_t)n : 0;
    return n > 0;
}

/* ── Operations: return 1 if they worked, and set `result` ────────────────── */

static int package_operation(struct file_access *f)
{
    ssize_t n;

    switch (f->operation) {
    case FILE_OPEN:
        if (f->open_mode != FILE_MODE_WRITE)
            return 0;
        if (f->package_fd >= 0)                 /* a client that went away */
            close(f->package_fd);
        f->package_fd = -1;
        f->package = PACKAGE_NONE;
        f->package_size = 0;
        if (!fetch_answer(f))                   /* nobody could install it */
            return 0;
        f->package_fd = open(f->package_path,
                             O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
        return f->package_fd >= 0;
    case FILE_WRITE:
        /* No gaps: a part that got lost is noticed here. */
        if (f->package_fd < 0 || f->length > FILE_BUFFER_SIZE || f->offset > f->package_size ||
            f->length > FILE_PACKAGE_MAX - f->offset)
            return 0;
        n = pwrite(f->package_fd, f->buffer, f->length, (off_t)f->offset);
        if (n < 0)
            return 0;
        f->result = (uint32_t)n;
        if (f->offset + f->result > f->package_size)
            f->package_size = f->offset + f->result;
        return f->result == f->length;
    case FILE_CLOSE:                            /* may be repeated, if its ack got lost */
        if (f->package_fd < 0)
            return 1;
        n = close(f->package_fd);
        f->package_fd = -1;
        if (n == 0 && f->package_size)
            f->package = PACKAGE_WRITTEN;
        return n == 0;
    }
    return 0;
}

static int answer_operation(struct file_access *f)
{
    switch (f->operation) {
    case FILE_OPEN:
        f->answer_open = f->open_mode == FILE_MODE_READ && fetch_answer(f);
        return f->answer_open;
    case FILE_READ:
        if (!f->answer_open || f->length > FILE_BUFFER_SIZE)
            return 0;
        if (f->offset < f->answer_size) {
            f->result = f->answer_size - f->offset;
            if (f->result > f->length)
                f->result = f->length;
            memcpy(f->buffer, f->answer + f->offset, f->result);
        }
        return 1;                               /* result 0: the end of the file */
    case FILE_CLOSE:
        f->answer_open = 0;
        return 1;
    }
    return 0;
}

static int color_table_operation(struct file_access *f)
{
    static struct color_table table;
    const char *error;
    char *more;
    int rc;

    switch (f->operation) {
    case FILE_OPEN:
        free(f->table);
        f->table = NULL;
        f->table_size = 0;
        if (f->open_mode != FILE_MODE_WRITE || !f->src || !f->src->set_color_table)
            return 0;
        f->table = malloc(1);
        return f->table != NULL;
    case FILE_WRITE:                            /* in order; a part may come twice */
        if (!f->table || f->length > FILE_BUFFER_SIZE || f->offset > f->table_size ||
            f->length > FILE_COLOR_TABLE_MAX - f->offset)
            return 0;
        if (f->offset + f->length > f->table_size) {
            more = realloc(f->table, f->offset + f->length);
            if (!more)
                return 0;
            f->table = more;
            f->table_size = f->offset + f->length;
        }
        memcpy(f->table + f->offset, f->buffer, f->length);
        f->result = f->length;
        return 1;
    case FILE_CLOSE:
        if (!f->table)
            return 1;
        rc = color_table_parse(f->table, f->table_size, &table, &error);
        free(f->table);
        f->table = NULL;
        if (rc < 0) {
            fprintf(stderr, "camd: color table: %s\n", error);
            return 0;
        }
        f->src->set_color_table(f->src, &table);
        f->table_taken = 1;
        return 1;
    }
    return 0;
}

static void execute(struct file_access *f)
{
    int worked = 0;

    f->result = 0;
    switch (f->selector) {
    case FILE_FIRMWARE_UPDATE: worked = package_operation(f); break;
    case FILE_FIRMWARE_STATUS: worked = answer_operation(f); break;
    case FILE_COLOR_TABLE:     worked = color_table_operation(f); break;
    }
    f->status = worked ? FILE_SUCCESS : FILE_FAILURE;
}

static uint16_t install(struct file_access *f)
{
    if (f->package == PACKAGE_REQUESTED)        /* the client did not get our ack */
        return GEV_STATUS_SUCCESS;
    if (f->package != PACKAGE_WRITTEN || update_service_install(f->socket_path, f->package_path, NULL))
        return GEV_STATUS_ERROR;
    f->package = PACKAGE_REQUESTED;
    return GEV_STATUS_SUCCESS;
}

/* ── Registers ────────────────────────────────────────────────────────────── */

uint16_t file_access_read(const struct file_access *f, uint32_t addr, uint32_t *v)
{
    if (addr >= REG_FILE_BUFFER && addr < REG_FILE_BUFFER + FILE_BUFFER_SIZE) {
        *v = get_be32(&f->buffer[addr - REG_FILE_BUFFER]);
        return GEV_STATUS_SUCCESS;
    }
    switch (addr) {
    case REG_FILE_SELECTOR:    *v = f->selector; break;
    case REG_FILE_OPERATION:   *v = f->operation; break;
    case REG_FILE_OPEN_MODE:   *v = f->open_mode; break;
    case REG_FILE_OFFSET:      *v = f->offset; break;
    case REG_FILE_LENGTH:      *v = f->length; break;
    case REG_FILE_STATUS:      *v = f->status; break;
    case REG_FILE_RESULT:      *v = f->result; break;
    case REG_FILE_SIZE:
        *v = f->selector == FILE_FIRMWARE_UPDATE ? f->package_size :
             f->selector == FILE_COLOR_TABLE ? f->table_size : f->answer_size;
        break;
    case REG_FILE_EXECUTE:
    case REG_FIRMWARE_INSTALL: *v = 0; break;
    default:                   return GEV_STATUS_INVALID_ADDRESS;
    }
    return GEV_STATUS_SUCCESS;
}

static uint16_t set_up_to(uint32_t *to, uint32_t v, uint32_t max)
{
    if (v > max)
        return GEV_STATUS_INVALID_PARAMETER;
    *to = v;
    return GEV_STATUS_SUCCESS;
}

uint16_t file_access_write(struct file_access *f, uint32_t addr, uint32_t v)
{
    if (addr >= REG_FILE_BUFFER && addr < REG_FILE_BUFFER + FILE_BUFFER_SIZE) {
        put_be32(&f->buffer[addr - REG_FILE_BUFFER], v);
        return GEV_STATUS_SUCCESS;
    }
    switch (addr) {
    case REG_FILE_SELECTOR:  return set_up_to(&f->selector, v, FILE_COLOR_TABLE);
    case REG_FILE_OPERATION: return set_up_to(&f->operation, v, FILE_WRITE);
    case REG_FILE_OPEN_MODE: return set_up_to(&f->open_mode, v, FILE_MODE_WRITE);
    case REG_FILE_OFFSET:    return set_up_to(&f->offset, v, FILE_PACKAGE_MAX);
    case REG_FILE_LENGTH:    return set_up_to(&f->length, v, FILE_BUFFER_SIZE);
    case REG_FILE_EXECUTE:
        if (v == 1)
            execute(f);
        return GEV_STATUS_SUCCESS;
    case REG_FIRMWARE_INSTALL:
        return v == 1 ? install(f) : GEV_STATUS_SUCCESS;
    case REG_FILE_STATUS:
    case REG_FILE_RESULT:
    case REG_FILE_SIZE:      return GEV_STATUS_WRITE_PROTECT;
    }
    return GEV_STATUS_INVALID_ADDRESS;
}
