#define _DEFAULT_SOURCE

#include "udp_server.h"

#include <arpa/inet.h>
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static volatile sig_atomic_t running = 1;

static void stop(int signal_number)
{
  (void)signal_number;
  running = 0;
}

static int open_socket(int port)
{
  int fd = socket(AF_INET6, SOCK_DGRAM, 0);
  if (fd < 0) {
    return -1;
  }
  int on = 1, off = 0;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
  setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &off, sizeof(off)); /* IPv4 as well */

  struct sockaddr_in6 address = {
    .sin6_family = AF_INET6,
    .sin6_port = htons((uint16_t)port),
    .sin6_addr = in6addr_any,
  };
  if (bind(fd, (struct sockaddr *)&address, sizeof(address)) < 0) {
    close(fd);
    return -1;
  }
  return fd;
}

int udp_serve(int port, udp_handler handler, void *context)
{
  int fd = open_socket(port);
  if (fd < 0) {
    fprintf(stderr, "Error: cannot use UDP port %d: %s\n", port, strerror(errno));
    return -1;
  }

  /* No SA_RESTART: a signal must end the recvfrom() below. */
  struct sigaction action = { .sa_handler = stop };
  sigaction(SIGINT, &action, NULL);
  sigaction(SIGTERM, &action, NULL);

  printf("Listening on UDP port %d\n", port);
  fflush(stdout);

  while (running) {
    uint8_t request[UDP_MAX_LENGTH], reply[UDP_MAX_LENGTH];
    struct sockaddr_in6 client;
    socklen_t client_length = sizeof(client);
    ssize_t length = recvfrom(fd, request, sizeof(request), 0,
                              (struct sockaddr *)&client, &client_length);
    if (length < 0) {
      if (errno != EINTR) {
        fprintf(stderr, "Error: recvfrom: %s\n", strerror(errno));
      }
      continue;
    }

    char name[INET6_ADDRSTRLEN];
    inet_ntop(AF_INET6, &client.sin6_addr, name, sizeof(name));
    size_t reply_length = handler(request, (size_t)length, reply, name, context);
    if (reply_length > 0) {
      sendto(fd, reply, reply_length, 0, (struct sockaddr *)&client, client_length);
    }
    fflush(stdout);
  }
  close(fd);
  return 0;
}
