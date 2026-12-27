# Makefile for camd, the cvsoc GigE Vision camera daemon (18_gige_camera).
#
#   make                                  — host build into build/host/
#   make CC=arm-linux-gnueabihf-gcc OUT=build/arm LDFLAGS=-static
#                                         — static ARM build for the DE10-Nano

CC      ?= gcc
CFLAGS  ?= -O2 -Wall -Wextra -std=c99
LDFLAGS ?=
OUT     ?= build/host

IP      = ../../../ip
CORES   = cam_frame_writer hdmi_preview temporal_denoise sensor_correction image_enhance
CAM_IP  = $(CORES:%=$(IP)/%/sw)
UPDATE  = ../../../common/software/firmware_update
CPPFLAGS += $(addprefix -I,$(CAM_IP) ../cam_buffers $(UPDATE))
# Another version than that in camd.c, for an update package
CPPFLAGS += $(if $(CAMD_VERSION),'-DCAMD_VERSION="$(CAMD_VERSION)"')

SRCS = adv7513.c ae.c camd.c camera.c color_table.c columns.c file_access.c gvcp.c gvsp.c i2c_bitbang.c \
       mt9p001.c pipeline.c source_fpga.c source_sim.c tone.c vignetting.c white.c xml_blob.c $(UPDATE)/update_service.c
HDRS = ../cam_buffers/cam_buffers.h adv7513.h $(wildcard $(addsuffix /*.h,$(CAM_IP))) \
       $(wildcard *.h) $(UPDATE)/update_service.h
XML  = genicam/cvsoc_camera.xml
XML_CORES = $(foreach c,$(CORES),$(IP)/$(c)/sw/$(c)_genicam.xml)

.PHONY: all check clean

all: $(OUT)/camd

# The description of the camera with the registers of the FPGA cores at their marks
$(OUT)/camd_genicam.xml: $(XML) $(XML_CORES)
	@mkdir -p $(OUT)
	sed $(foreach c,$(CORES),-e '/<!-- registers of $(c) -->/r $(IP)/$(c)/sw/$(c)_genicam.xml') $(XML) > $@

$(OUT)/camd: $(SRCS) $(HDRS) $(OUT)/camd_genicam.xml
	$(CC) $(CPPFLAGS) $(CFLAGS) -Wa,-I$(OUT) -pthread -o $@ $(SRCS) $(LDFLAGS) -lm

# Host unit tests: MT9P001 timing model, auto exposure, column correction, look of the image (vignetting,
# tone mapping, white balance zones, color table), device model.
check: $(OUT)/test_mt9p001 $(OUT)/test_ae $(OUT)/test_columns $(OUT)/test_look $(OUT)/test_camera
	$(OUT)/test_mt9p001
	$(OUT)/test_ae
	$(OUT)/test_columns
	$(OUT)/test_look
	$(OUT)/test_camera

$(OUT)/test_mt9p001: test_mt9p001.c mt9p001.c i2c_bitbang.c columns.h mt9p001.h i2c_bitbang.h util.h
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -o $@ test_mt9p001.c mt9p001.c i2c_bitbang.c $(LDFLAGS) -lm

$(OUT)/test_ae: test_ae.c ae.c ae.h
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -o $@ test_ae.c ae.c $(LDFLAGS) -lm

$(OUT)/test_columns: test_columns.c columns.c columns.h
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -o $@ test_columns.c columns.c $(LDFLAGS) -lm

LOOK = color_table.c tone.c vignetting.c white.c

$(OUT)/test_look: test_look.c $(LOOK) $(LOOK:.c=.h) mesh.h
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -o $@ test_look.c $(LOOK) $(LDFLAGS) -lm

$(OUT)/test_camera: test_camera.c camera.c ae.c color_table.c file_access.c $(UPDATE)/update_service.c \
                    $(wildcard *.h) $(UPDATE)/update_service.h
	@mkdir -p $(OUT)
	$(CC) $(CFLAGS) -I$(UPDATE) -pthread -o $@ test_camera.c camera.c ae.c color_table.c file_access.c $(UPDATE)/update_service.c $(LDFLAGS) -lm

clean:
	rm -rf build
