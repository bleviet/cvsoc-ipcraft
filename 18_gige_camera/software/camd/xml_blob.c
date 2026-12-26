/*
 * xml_blob.c — embeds the GenICam description into camd, so it always matches the binary
 * that serves it. The Makefile makes it from genicam/cvsoc_camera.xml and the registers of
 * the FPGA cores, and names the folder (-Wa,-I).
 */
__asm__(
    "    .section .rodata\n"
    "    .global camd_xml_start\n"
    "    .global camd_xml_end\n"
    "    .balign 4\n"
    "camd_xml_start:\n"
    "    .incbin \"camd_genicam.xml\"\n"
    "camd_xml_end:\n"
    "    .previous\n");
