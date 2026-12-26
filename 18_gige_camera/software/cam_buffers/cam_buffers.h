/* cam_buffers.h: the interface of /dev/cam_buffers, see cam_buffers.c. */
#ifndef CAM_BUFFERS_H
#define CAM_BUFFERS_H

#include <linux/ioctl.h>
#include <linux/types.h>

struct cam_buffers_range {
	__u32 offset, length;		/* bytes from the start of the region */
};

/* Forget what the caches hold of this range: the FPGA has written it. */
#define CAM_BUFFERS_NEW_DATA	_IOW('c', 1, struct cam_buffers_range)

#endif /* CAM_BUFFERS_H */
