#define _DEFAULT_SOURCE
#define _FILE_OFFSET_BITS 64 /* 0xFF200000 does not fit a signed 32-bit offset */

#include "fpga_bridge.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#define BRIDGE_SIZE 0x10000u /* enough for every system of this repository */

uintptr_t fpga_bridge_open(const char *simulation_file)
{
  const char *path = simulation_file ? simulation_file : "/dev/mem";
  int fd = open(path, simulation_file ? O_RDWR | O_CREAT : O_RDWR | O_SYNC, 0600);
  if (fd < 0) {
    fprintf(stderr, "Error: cannot open %s: %s\n", path, strerror(errno));
    return 0;
  }

  void *bridge = MAP_FAILED;
  if (!simulation_file || ftruncate(fd, BRIDGE_SIZE) == 0) {
    bridge = mmap(NULL, BRIDGE_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd,
                  simulation_file ? 0 : (off_t)FPGA_BRIDGE_ADDRESS);
  }
  if (bridge == MAP_FAILED) {
    fprintf(stderr, "Error: cannot map %s: %s\n", path, strerror(errno));
  }
  close(fd); /* the mapping stays */
  return bridge == MAP_FAILED ? 0 : (uintptr_t)bridge;
}

void fpga_bridge_close(uintptr_t bridge)
{
  munmap((void *)bridge, BRIDGE_SIZE);
}
