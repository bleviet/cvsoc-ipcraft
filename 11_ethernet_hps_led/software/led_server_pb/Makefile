PROGRAM  = led_server_pb
SOURCES  = led_server_pb.c led_command.pb.c \
           nanopb/pb_common.c nanopb/pb_decode.c nanopb/pb_encode.c
CORES    = led_controller
PROGRAM_CPPFLAGS = -Inanopb

include $(or $(REPO_ROOT),../../..)/common/software/linux/program.mk
