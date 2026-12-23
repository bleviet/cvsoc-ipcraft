# U-Boot runs this from the FAT partition, compiled to boot.scr.
setenv bootargs "root=/dev/mmcblk0p3 rootwait console=ttyS0,115200n8 uio_pdrv_genirq.of_id=generic-uio"

# More arguments for the kernel can be in the file uEnv.txt on the same partition,
# for example: extra_args=mem=960M
if load mmc 0:2 ${kernel_addr_r} uEnv.txt; then
    env import -t ${kernel_addr_r} ${filesize} extra_args
    setenv bootargs "${bootargs} ${extra_args}"
fi

load mmc 0:2 ${kernel_addr_r} zImage
load mmc 0:2 ${fdt_addr_r} de10_nano.dtb
bootz ${kernel_addr_r} - ${fdt_addr_r}
