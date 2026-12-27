# program.mk - build a Linux program that uses the cores in the FPGA.
#
# Its Makefile sets PROGRAM, SOURCES and CORES, if needed PROGRAM_CPPFLAGS for more
# include folders and macros and LDLIBS for libraries, and includes this file. The same
# Makefile is used on the PC (`make`: CC=gcc), in the tools container
# (CC=arm-linux-gnueabihf-gcc) and by Buildroot, which passes REPO_ROOT because
# it builds a copy of the sources.

REPO_ROOT ?= ../../..
LINUX_LIB  = $(REPO_ROOT)/common/software/linux
OUT       ?= .

CC     ?= gcc
CFLAGS ?= -O2
# override: Buildroot gives both on the command line, which += alone cannot extend.
override CFLAGS += -Wall -Wextra
override CPPFLAGS += -I. -I$(LINUX_LIB) $(foreach c,$(CORES),-I$(REPO_ROOT)/ip/$(c)/sw) \
                     $(PROGRAM_CPPFLAGS)

LIBRARY = $(LINUX_LIB)/fpga_bridge.c $(LINUX_LIB)/udp_server.c

.DEFAULT_GOAL := all
.PHONY: all clean
all: $(OUT)/$(PROGRAM)

$(OUT)/$(PROGRAM): $(SOURCES) $(LIBRARY) $(wildcard *.h $(LINUX_LIB)/*.h $(REPO_ROOT)/ip/*/sw/*.h)
	mkdir -p $(OUT)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(LDFLAGS) -o $@ $(SOURCES) $(LIBRARY) $(LDLIBS)
