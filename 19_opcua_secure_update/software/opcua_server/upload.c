/*
 * upload.c — see upload.h.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

#include "upload.h"

static void end(struct upload *u, bool complete)
{
    if (mbedtls_sha256_finish(&u->sha256, u->hash))
        complete = false;
    if (close(u->fd))
        complete = false;
    u->fd = -1;
    u->owner = NULL;
    u->complete = complete;
    if (!complete) {
        unlink(u->path);
        u->size = 0;
    }
}

static bool is_open_for(const struct upload *u, const void *owner, uint32_t handle)
{
    return u->fd >= 0 && u->owner == owner && u->handle == handle;
}

void upload_init(struct upload *u, const char *path)
{
    memset(u, 0, sizeof(*u));
    u->path = path;
    u->fd = -1;
    mbedtls_sha256_init(&u->sha256);
}

enum upload_result upload_open(struct upload *u, const void *owner, uint32_t *handle)
{
    if (u->fd >= 0)
        return UPLOAD_IN_USE;
    u->complete = false;
    u->size = 0;
    /* A new file each time: the update service may still be reading the one before. */
    if (unlink(u->path) && errno != ENOENT)
        return UPLOAD_FAILED;
    if (mbedtls_sha256_starts(&u->sha256, 0))
        return UPLOAD_FAILED;
    u->fd = open(u->path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (u->fd < 0)
        return UPLOAD_FAILED;
    u->owner = owner;
    *handle = ++u->handle;
    return UPLOAD_OK;
}

enum upload_result upload_write(struct upload *u, const void *owner, uint32_t handle,
                                const void *data, size_t len)
{
    const char *rest = data;
    size_t left = len;

    if (!is_open_for(u, owner, handle))
        return UPLOAD_NOT_YOURS;
    if (len > UPLOAD_MAX - u->size) {
        end(u, false);
        return UPLOAD_TOO_LARGE;
    }
    while (left) {
        ssize_t n = write(u->fd, rest, left);
        if (n < 0 && errno == EINTR)
            continue;
        if (n <= 0) {
            end(u, false);
            return UPLOAD_FAILED;
        }
        rest += n;
        left -= (size_t)n;
    }
    if (mbedtls_sha256_update(&u->sha256, data, len)) {
        end(u, false);
        return UPLOAD_FAILED;
    }
    u->size += len;
    return UPLOAD_OK;
}

enum upload_result upload_close(struct upload *u, const void *owner, uint32_t handle)
{
    if (!is_open_for(u, owner, handle))
        return UPLOAD_NOT_YOURS;
    end(u, true);
    return u->complete ? UPLOAD_OK : UPLOAD_FAILED;
}

void upload_abandon(struct upload *u, const void *owner)
{
    if (u->fd >= 0 && u->owner == owner)
        end(u, false);
}

bool upload_is(const struct upload *u, const unsigned char *hash, size_t len)
{
    return u->complete && len == UPLOAD_HASH && !memcmp(hash, u->hash, UPLOAD_HASH);
}
