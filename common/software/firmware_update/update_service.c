/*
 * update_service.c — see update_service.h.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

#include "update_service.h"

/* Shorter than the patience of the program's own clients, who wait meanwhile. */
#define TIMEOUT_US 300000

static int send_request(const char *socket_path, const char *line)
{
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    struct timeval timeout = { .tv_usec = TIMEOUT_US };
    size_t len = strlen(line);
    int fd;

    if (strlen(socket_path) >= sizeof(addr.sun_path))
        return -1;
    strcpy(addr.sun_path, socket_path);
    fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0)
        return -1;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 ||
        send(fd, line, len, MSG_NOSIGNAL) != (ssize_t)len) {
        close(fd);
        return -1;
    }
    return fd;
}

int update_service_status(const char *socket_path, char *answer, size_t size)
{
    int fd = send_request(socket_path, "{\"command\": \"status\"}\n");
    size_t len = 0;
    ssize_t n = 0;

    if (fd < 0)
        return -1;
    while (len < size && (n = recv(fd, answer + len, size - len, 0)) > 0)
        len += (size_t)n;
    close(fd);
    /* The service closes the connection after its answer. */
    return n == 0 && len > 0 ? (int)len : -1;
}

int update_service_install(const char *socket_path, const char *package, const char *sha256)
{
    char line[512];
    int n = snprintf(line, sizeof(line), "{\"command\": \"install\", \"package\": \"%s\", \"sha256\": \"%s\"}\n",
                     package, sha256 ? sha256 : "");
    int fd = n > 0 && n < (int)sizeof(line) ? send_request(socket_path, line) : -1;

    if (fd < 0)
        return -1;
    close(fd);
    return 0;
}
