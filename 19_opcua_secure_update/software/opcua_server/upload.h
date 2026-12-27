/*
 * upload.h — receives one file in pieces. Knows nothing about OPC UA.
 *
 * Only one client at a time: a file mixed from two of them would be of no use. What is in the
 * file is checked later, by the update service.
 */
#ifndef UPLOAD_H
#define UPLOAD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <mbedtls/sha256.h>

#define UPLOAD_MAX  (64u << 20)    /* as MAX_PACKAGE in bundle.py */
#define UPLOAD_HASH 32

enum upload_result { UPLOAD_OK, UPLOAD_IN_USE, UPLOAD_NOT_YOURS, UPLOAD_TOO_LARGE, UPLOAD_FAILED };

struct upload {
    const char *path;
    int fd;                        /* -1: not open */
    const void *owner;             /* who has it open */
    uint32_t handle;               /* a new one each time */
    size_t size;
    bool complete;                 /* closed by the one who wrote it, without an error */
    mbedtls_sha256_context sha256;
    unsigned char hash[UPLOAD_HASH];
};

void upload_init(struct upload *u, const char *path);
/* Start a new file; the one from before is gone. */
enum upload_result upload_open(struct upload *u, const void *owner, uint32_t *handle);
enum upload_result upload_write(struct upload *u, const void *owner, uint32_t handle,
                                const void *data, size_t len);
enum upload_result upload_close(struct upload *u, const void *owner, uint32_t handle);
/* The owner has gone without closing the file: it is not complete. */
void upload_abandon(struct upload *u, const void *owner);
/* Is there a complete file with this SHA-256? */
bool upload_is(const struct upload *u, const unsigned char *hash, size_t len);

#endif /* UPLOAD_H */
