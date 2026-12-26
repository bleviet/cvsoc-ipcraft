// SPDX-License-Identifier: GPL-2.0
/*
 * cam_buffers.c: the frame buffers of the camera, mapped through the cache.
 *
 * The FPGA writes the images into memory that Linux does not use (mem=960M).
 * /dev/mem maps such memory uncached: every read waits for the DDR3, and copying the
 * images into network packets takes most of both cores. This driver maps it
 * cached, for reading only.
 *
 * The FPGA writes past the caches. So before a program reads new data, it must say so
 * with CAM_BUFFERS_NEW_DATA. As nobody writes through the mapping, no line is ever
 * dirty, and forgetting lines cannot lose or overwrite anything.
 *
 *   insmod cam_buffers.ko [base=0x3C000000] [size=0x4000000]
 */

#include <linux/fs.h>
#include <linux/io.h>
#include <linux/ioport.h>
#include <linux/miscdevice.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/uaccess.h>

#include <asm/cacheflush.h>
#include <asm/outercache.h>

#include "cam_buffers.h"

static unsigned int base = 0x3C000000;
module_param(base, uint, 0444);
MODULE_PARM_DESC(base, "Physical address of the frame buffers");

static unsigned int size = 0x4000000;
module_param(size, uint, 0444);
MODULE_PARM_DESC(size, "Bytes");

static void *kernel_map;		/* the first-level cache works with virtual addresses */

static int cam_buffers_mmap(struct file *file, struct vm_area_struct *vma)
{
	unsigned long length = vma->vm_end - vma->vm_start;

	if (vma->vm_flags & VM_WRITE)
		return -EPERM;
	if (vma->vm_pgoff > size >> PAGE_SHIFT ||
	    length > size - (vma->vm_pgoff << PAGE_SHIFT))
		return -EINVAL;
	vm_flags_clear(vma, VM_MAYWRITE);
	return remap_pfn_range(vma, vma->vm_start, (base >> PAGE_SHIFT) + vma->vm_pgoff,
			       length, vma->vm_page_prot);
}

static long cam_buffers_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
{
	struct cam_buffers_range r;

	if (cmd != CAM_BUFFERS_NEW_DATA)
		return -ENOTTY;
	if (copy_from_user(&r, (void __user *)arg, sizeof(r)))
		return -EFAULT;
	if (r.offset > size || r.length > size - r.offset)
		return -EINVAL;
	if (r.length == 0)
		return 0;
	/* The outer cache first: the inner one could otherwise read old data from it. */
	outer_inv_range(base + r.offset, base + r.offset + r.length);
	__cpuc_flush_dcache_area(kernel_map + r.offset, r.length);
	return 0;
}

static const struct file_operations cam_buffers_fops = {
	.owner = THIS_MODULE,
	.mmap = cam_buffers_mmap,
	.unlocked_ioctl = cam_buffers_ioctl,
};

static struct miscdevice cam_buffers_device = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = "cam_buffers",
	.fops = &cam_buffers_fops,
	.mode = 0600,
};

static int __init cam_buffers_init(void)
{
	int ret;

	if (!PAGE_ALIGNED(base) || !PAGE_ALIGNED(size) || !size)
		return -EINVAL;
	if (region_intersects(base, size, IORESOURCE_SYSTEM_RAM, IORES_DESC_NONE) !=
	    REGION_DISJOINT) {
		pr_err("cam_buffers: Linux uses this memory, boot with mem=960M\n");
		return -EBUSY;
	}
	kernel_map = memremap(base, size, MEMREMAP_WB);
	if (!kernel_map)
		return -ENOMEM;
	ret = misc_register(&cam_buffers_device);
	if (ret)
		memunmap(kernel_map);
	return ret;
}

static void __exit cam_buffers_exit(void)
{
	misc_deregister(&cam_buffers_device);
	memunmap(kernel_map);
}

module_init(cam_buffers_init);
module_exit(cam_buffers_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Cached mapping of the camera's frame buffers");
