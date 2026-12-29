// Every page of the site, sorted into the four Diátaxis sections.
//
// The Markdown stays where it is in the repo: the README of a phase is its
// tutorial. This list says where each file appears on the site and under which
// label. scripts/prepare-content.mjs copies the files, astro.config.mjs builds the
// sidebar from it, and the landing page its learning path.
//
// A new Markdown file in docs/, ip/ or a phase must be added here or to
// `excluded`, or the build stops. That way no page goes missing by accident.

// Tracks group the phases on the landing page and the tutorials in the sidebar.
export const tracks = [
  { id: "setup", label: "Setup" },
  { id: "vhdl", label: "Cores in VHDL designs" },
  { id: "cpu", label: "Cores with registers" },
  { id: "mem", label: "Memory" },
  { id: "os", label: "Linux, Zephyr & networks" },
  { id: "cam", label: "A complete product" },
];

// The learning path, in the order in which to work through it. `tag` is the short
// badge on the landing page, `cores` are the IPCraft cores that are new.
export const phases = [
  { id: "setup", tag: "⚙", title: "Set up your bench", track: "setup", cores: [],
    summary: "Quartus, the Docker images and the USB cable: check what is there and add what is missing.",
    folders: ["common/docker"] },
  { id: "p00", tag: "00", title: "Blinking LEDs", track: "vhdl", cores: ["reset_generator", "led_blinker"],
    summary: "A first IPCraft core in a VHDL design.",
    folders: ["00_led_blinking"] },
  { id: "p01", tag: "01", title: "A running light", track: "vhdl", cores: ["led_runner"],
    summary: "Parameters make a core reusable.",
    folders: ["01_led_running"] },
  { id: "p04", tag: "04", title: "Nios II", track: "cpu", cores: ["led_controller"],
    summary: "A core with registers, used by a program on a processor in the FPGA.",
    folders: ["04_nios2_led"] },
  { id: "p04b", tag: "04b", title: "Nios V (RISC-V)", track: "cpu", cores: [],
    summary: "The same core with a RISC-V processor and C++.",
    folders: ["04b_niosv_led"] },
  { id: "p05", tag: "05", title: "The ARM processor", track: "cpu", cores: [],
    summary: "The same core with the ARM processor, without an operating system.",
    folders: ["05_hps_led"] },
  { id: "p06", tag: "06", title: "Interrupts: Nios II", track: "cpu", cores: ["button_controller", "virtual_buttons"],
    summary: "A core that interrupts the processor.",
    folders: ["06_nios2_interrupts"] },
  { id: "p06b", tag: "06b", title: "Interrupts: Nios V", track: "cpu", cores: [],
    summary: "The buttons with the RISC-V processor.",
    folders: ["06b_niosv_interrupts"] },
  { id: "p07", tag: "07", title: "Interrupts: ARM", track: "cpu", cores: [],
    summary: "The buttons with the ARM processor and its interrupt controller.",
    folders: ["07_hps_interrupts"] },
  { id: "p08", tag: "08", title: "Debugging: Nios II", track: "cpu", cores: [],
    summary: "Stop a program with GDB, look at variables and registers.",
    folders: ["08_nios2_debug"] },
  { id: "p08b", tag: "08b", title: "Debugging: Nios V", track: "cpu", cores: [],
    summary: "GDB with the RISC-V processor.",
    folders: ["08b_niosv_debug"] },
  { id: "p09", tag: "09", title: "Debugging: ARM", track: "cpu", cores: [],
    summary: "GDB and OpenOCD with the ARM processor.",
    folders: ["09_hps_debug"] },
  { id: "p14", tag: "14", title: "DDR3 memory test", track: "mem", cores: [],
    summary: "A program runs from the DDR3 and tests it.",
    folders: ["14_ddr3_hps_test"] },
  { id: "p15", tag: "15", title: "FPGA and ARM share the DDR3", track: "mem", cores: ["ddr3_test_master"],
    summary: "A core that is a bus master moves data without the processor.",
    folders: ["15_ddr3_fpga_hps"] },
  { id: "p10", tag: "10", title: "Linux", track: "os", cores: [],
    summary: "Buildroot Linux from the SD card; the core from C and Python.",
    folders: ["10_linux_led"] },
  { id: "p11", tag: "11", title: "LEDs over the network", track: "os", cores: [],
    summary: "UDP, protobuf and a web page.",
    folders: ["11_ethernet_hps_led"] },
  { id: "p12", tag: "12", title: "Zephyr", track: "os", cores: [],
    summary: "The real-time operating system on the ARM core.",
    folders: ["12_zephyr_led"] },
  { id: "p13", tag: "13", title: "Secure boot", track: "os", cores: [],
    summary: "An encrypted FPGA design and a signed Linux.",
    folders: ["13_secure_boot"] },
  { id: "p16", tag: "16", title: "Updates over the network", track: "os", cores: [],
    summary: "Two slots, and back to the old version if something goes wrong.",
    folders: ["16_field_update"] },
  { id: "p17", tag: "17", title: "OPC UA", track: "os", cores: [],
    summary: "The protocol of industrial automation.",
    folders: ["17_opcua_hps_led"] },
  { id: "p19", tag: "19", title: "Secure OPC UA", track: "os", cores: [],
    summary: "Certificates, users with roles, and signed updates over an encrypted connection.",
    folders: ["19_opcua_secure_update"] },
  { id: "p18", tag: "18", title: "A GigE Vision camera", track: "cam", cores: ["cam_frame_writer", "hdmi_preview", "temporal_denoise", "sensor_correction", "image_enhance"],
    summary: "Existing VHDL described with IPCraft: a network camera.",
    folders: ["18_gige_camera"] },
];

// Sections in sidebar order. `groups` split long sections into sub-lists.
export const sections = [
  {
    id: "tutorials",
    label: "Tutorials",
    blurb: "Learn by building, step by step.",
    groups: tracks,
  },
  {
    id: "how-to",
    label: "How-to guides",
    blurb: "Recipes for a job you already have.",
    groups: [
      { id: "cores", label: "IP cores" },
      { id: "software", label: "Software" },
    ],
  },
  {
    id: "explanation",
    label: "Explanation",
    blurb: "Why it works the way it does.",
    groups: [
      { id: "general", label: "General" },
      { id: "camera", label: "GigE camera" },
    ],
  },
  {
    id: "reference",
    label: "Reference",
    blurb: "The board, the cores and their registers.",
    groups: [
      { id: "board", label: "Board" },
      { id: "cores", label: "IP cores" },
    ],
  },
];

// src: repo path. slug: path on the site. label: short sidebar text.
// phase: row of the learning path (optional).
export const pages = [
  // ── Tutorials ────────────────────────────────────────────────────────────
  { src: "docs/howto_install_the_tools.md", section: "tutorials", group: "setup", slug: "install-the-tools", label: "Install the tools", phase: "setup" },
  { src: "00_led_blinking/README.md", section: "tutorials", group: "vhdl", slug: "00-led-blinking", label: "00: Blinking LEDs", phase: "p00" },
  { src: "01_led_running/README.md", section: "tutorials", group: "vhdl", slug: "01-led-running", label: "01: A running light", phase: "p01" },
  { src: "04_nios2_led/README.md", section: "tutorials", group: "cpu", slug: "04-nios2-led", label: "04: Nios II", phase: "p04" },
  { src: "04b_niosv_led/README.md", section: "tutorials", group: "cpu", slug: "04b-niosv-led", label: "04b: Nios V (RISC-V)", phase: "p04b" },
  { src: "05_hps_led/README.md", section: "tutorials", group: "cpu", slug: "05-hps-led", label: "05: The ARM processor", phase: "p05" },
  { src: "06_nios2_interrupts/README.md", section: "tutorials", group: "cpu", slug: "06-nios2-interrupts", label: "06: Interrupts: Nios II", phase: "p06" },
  { src: "06b_niosv_interrupts/README.md", section: "tutorials", group: "cpu", slug: "06b-niosv-interrupts", label: "06b: Interrupts: Nios V", phase: "p06b" },
  { src: "07_hps_interrupts/README.md", section: "tutorials", group: "cpu", slug: "07-hps-interrupts", label: "07: Interrupts: ARM", phase: "p07" },
  { src: "08_nios2_debug/README.md", section: "tutorials", group: "cpu", slug: "08-nios2-debug", label: "08: Debugging: Nios II", phase: "p08" },
  { src: "08b_niosv_debug/README.md", section: "tutorials", group: "cpu", slug: "08b-niosv-debug", label: "08b: Debugging: Nios V", phase: "p08b" },
  { src: "09_hps_debug/README.md", section: "tutorials", group: "cpu", slug: "09-hps-debug", label: "09: Debugging: ARM", phase: "p09" },
  { src: "14_ddr3_hps_test/README.md", section: "tutorials", group: "mem", slug: "14-ddr3-hps-test", label: "14: DDR3 memory test", phase: "p14" },
  { src: "15_ddr3_fpga_hps/README.md", section: "tutorials", group: "mem", slug: "15-ddr3-fpga-hps", label: "15: FPGA and ARM share the DDR3", phase: "p15" },
  { src: "10_linux_led/README.md", section: "tutorials", group: "os", slug: "10-linux-led", label: "10: Linux", phase: "p10" },
  { src: "11_ethernet_hps_led/README.md", section: "tutorials", group: "os", slug: "11-ethernet-hps-led", label: "11: LEDs over the network", phase: "p11" },
  { src: "12_zephyr_led/README.md", section: "tutorials", group: "os", slug: "12-zephyr-led", label: "12: Zephyr", phase: "p12" },
  { src: "13_secure_boot/README.md", section: "tutorials", group: "os", slug: "13-secure-boot", label: "13: Secure boot", phase: "p13" },
  { src: "16_field_update/README.md", section: "tutorials", group: "os", slug: "16-field-update", label: "16: Updates over the network", phase: "p16" },
  { src: "17_opcua_hps_led/README.md", section: "tutorials", group: "os", slug: "17-opcua-hps-led", label: "17: OPC UA", phase: "p17" },
  { src: "19_opcua_secure_update/README.md", section: "tutorials", group: "os", slug: "19-opcua-secure-update", label: "19: Secure OPC UA", phase: "p19" },
  { src: "18_gige_camera/README.md", section: "tutorials", group: "cam", slug: "18-gige-camera", label: "18: A GigE Vision camera", phase: "p18" },

  // ── How-to guides ────────────────────────────────────────────────────────
  { src: "docs/howto_add_an_ip_core.md", section: "how-to", group: "cores", slug: "add-an-ip-core", label: "Add an IP core" },
  { src: "docs/howto_change_registers.md", section: "how-to", group: "cores", slug: "change-registers", label: "Change the registers of a core" },
  { src: "docs/howto_debug_in_vscode.md", section: "how-to", group: "software", slug: "debug-in-vscode", label: "Debug in VS Code" },

  // ── Explanation ──────────────────────────────────────────────────────────
  { src: "docs/explanation_with_and_without_ipcraft.md", section: "explanation", group: "general", slug: "with-and-without-ipcraft", label: "With and without IPCraft" },
  { src: "docs/explanation_architecture.md", section: "explanation", group: "general", slug: "architecture", label: "Architecture" },
  { src: "docs/explanation_live_view.md", section: "explanation", group: "general", slug: "live-view", label: "The board in the browser" },
  { src: "docs/explanation_linux_debugging.md", section: "explanation", group: "general", slug: "linux-debugging", label: "How debugging on Linux works" },
  { src: "18_gige_camera/doc/engineering-notebook.md", section: "explanation", group: "camera", slug: "camera-notebook", label: "Engineering notebook", phase: "p18" },
  { src: "18_gige_camera/doc/adr/ADR-001-gvsp-packetization.md", section: "explanation", group: "camera", slug: "adr-001-gvsp-packetization", label: "ADR-001: GVSP packetization", phase: "p18" },
  { src: "18_gige_camera/doc/adr/ADR-008-frame-write-path.md", section: "explanation", group: "camera", slug: "adr-008-frame-write-path", label: "ADR-008: Frame write path", phase: "p18" },
  { src: "18_gige_camera/doc/adr/ADR-009-sensor-i2c.md", section: "explanation", group: "camera", slug: "adr-009-sensor-i2c", label: "ADR-009: Sensor I²C", phase: "p18" },
  { src: "18_gige_camera/doc/adr/ADR-010-noise-reduction.md", section: "explanation", group: "camera", slug: "adr-010-noise-reduction", label: "ADR-010: Noise reduction", phase: "p18" },
  { src: "18_gige_camera/doc/adr/ADR-011-corrections-and-look.md", section: "explanation", group: "camera", slug: "adr-011-corrections-and-look", label: "ADR-011: Corrections and look", phase: "p18" },

  // ── Reference ────────────────────────────────────────────────────────────
  { src: "docs/reference_the_board.md", section: "reference", group: "board", slug: "the-board", label: "The board" },
  { src: "ip/README.md", section: "reference", group: "cores", slug: "ip-library", label: "The IP library" },
  { src: "ip_sv/README.md", section: "reference", group: "cores", slug: "ip-systemverilog", label: "The cores in SystemVerilog" },
  { src: "ip/led_controller/docs/led_controller_registers.md", section: "reference", group: "cores", slug: "led-controller-registers", label: "led_controller", phase: "p04" },
  { src: "ip/button_controller/docs/button_controller_registers.md", section: "reference", group: "cores", slug: "button-controller-registers", label: "button_controller", phase: "p06" },
  { src: "ip/ddr3_test_master/docs/ddr3_test_master_registers.md", section: "reference", group: "cores", slug: "ddr3-test-master-registers", label: "ddr3_test_master", phase: "p15" },
  { src: "ip/cam_frame_writer/docs/cam_frame_writer_registers.md", section: "reference", group: "cores", slug: "cam-frame-writer-registers", label: "cam_frame_writer", phase: "p18" },
  { src: "ip/hdmi_preview/docs/hdmi_preview_registers.md", section: "reference", group: "cores", slug: "hdmi-preview-registers", label: "hdmi_preview", phase: "p18" },
  { src: "ip/temporal_denoise/docs/temporal_denoise_registers.md", section: "reference", group: "cores", slug: "temporal-denoise-registers", label: "temporal_denoise", phase: "p18" },
  { src: "ip/sensor_correction/docs/sensor_correction_registers.md", section: "reference", group: "cores", slug: "sensor-correction-registers", label: "sensor_correction", phase: "p18" },
  { src: "ip/image_enhance/docs/image_enhance_registers.md", section: "reference", group: "cores", slug: "image-enhance-registers", label: "image_enhance", phase: "p18" },
];

// Markdown that is not on the site.
export const excluded = [];

// The repository on GitHub, for "Edit page" and links to source files, for example
// "https://github.com/me/cvsoc-ipcraft". If it is null, such links show the path only.
export const repoUrl = "https://github.com/bleviet/cvsoc-ipcraft";
export const repoBranch = "main";

export const pageUrl = (page) => `/${page.section}/${page.slug}/`;
