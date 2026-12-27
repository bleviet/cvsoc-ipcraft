// What the board looks like at each step of the tutorials: which cables it needs,
// which program runs, which parts matter. A step without an entry of its own
// is an error: scripts/check-scenes.mjs checks that every step has one.

import type { Cable } from "./model";
import type { ProgramName } from "./programs";

export type Scene = {
  /** One or two sentences under the picture. */
  text: string;
  cables: Cable[];
  /** The FPGA has a design (LED CONF_DONE). */
  configured?: boolean;
  /** What the LEDs show; without it they are off. */
  program?: ProgramName;
  /** Linux loads the FPGA from the card, so the MSEL switches count. */
  linux?: boolean;
  /** Parts with a label. */
  look?: string[];
  /** Turn to the lower side of the board. */
  below?: boolean;
  /** Look from this direction: 180 is from the side of GPIO 0, where the lens of the camera is. */
  turn?: number;
  /** Data moves over this connection. */
  busy?: "jtag" | "ethernet" | "uart";
  /** Nothing happens on the board, the step runs on the computer. */
  computer?: boolean;
};
type Scenes = Record<string, Scene>;

const USB: Cable[] = ["power", "usb"];
const NET: Cable[] = ["power", "card", "ethernet"];

const offline = (text: string, cables: Cable[] = [], more: Partial<Scene> = {}): Scene => ({ text, cables, computer: true, ...more });
const build = offline("The computer works now, the board is not needed yet. Quartus writes the design for the Cyclone V SoC.", [], { look: ["soc"] });
const setup = offline("Your DE10-Nano. Turn it with the mouse, and point at a part to see its name.");
const usb: Scene = { text: "Connect the 5 V supply, and the computer to the USB port on the left, USB Blaster II.", cables: USB, look: ["power", "usb"] };
const programmed: Scene = {
  text: "The design goes over the USB Blaster into the FPGA. Then the LED CONF_DONE lights up.",
  cables: USB, configured: true, busy: "jtag", look: ["conf-done", "soc"],
};

/** Program the FPGA: what it shows afterwards. */
const design = (program: ProgramName, text: string): Scene => ({ ...programmed, busy: undefined, program, text, look: ["leds", "conf-done"] });
const waiting: Scene = { ...programmed, busy: undefined, text: "The FPGA has its design (CONF_DONE is on). The LEDs stay off: the processor in it has no program yet.", look: ["conf-done", "leds"] };
const running = (program: ProgramName, text: string, look = ["leds"], cables = USB): Scene => ({ text, cables, configured: true, program, look });

const fpga = (program: ProgramName, text: string): Scenes => ({ setup, build, usb, program: design(program, text), observe: running(program, text), "core-test": offline("The simulation of the core runs on the computer. The board keeps its design.", USB, { configured: true, program }) });
const cpu = (program: ProgramName, text: string, look?: string[]): Scenes => ({
  setup, build, hardware: build, usb, program: waiting,
  app: offline("The compiler makes the program for the processor in the FPGA.", [], { look: ["soc"] }),
  download: running(program, text, look), observe: running(program, text, look),
});
const debug = (processor: string): Scenes => ({
  ...cpu("debug", ""),
  server: running("debug", `The GDB server stops and starts the ${processor} over the USB cable. The LEDs move on while the program runs.`, ["usb", "leds"]),
  gdb: running("debug", "Stop the program and the LEDs stay as they are. KEY1 starts the patterns again, and is a good place for a breakpoint.", ["keys", "leds"]),
});

const image = offline("The computer builds Linux. It goes to the microSD card, whose slot is on the lower side of the board.", [], { look: ["card"], below: true });
const card: Scene = { text: "The microSD card goes into the slot on the lower side of the board.", cables: ["card"], look: ["card"], below: true };
const rbf = offline("The design is converted into the format that Linux loads into the FPGA.", [], { look: ["soc"] });
const boot = (program: ProgramName | undefined, text: string, cables: Cable[] = [...NET, "uart"]): Scene =>
  ({ text: `Before you switch on: SW10 must be 1 ON, 2 OFF, 3 ON, 4 OFF, 5 ON (MSEL 01010). ${text}`, cables, configured: true, linux: true, program, busy: "uart", look: ["msel", "conf-done", "uart"] });
const linux = (program: ProgramName | undefined, text: string, look = ["ethernet", "leds"], cables = NET, busy: Scene["busy"] = "ethernet"): Scene =>
  ({ text, cables, configured: true, linux: true, program, busy, look });
const simulated = (text: string) => offline(text, []);

const CAMERA: Cable[] = [...NET, "camera", "hdmi"];

const PAGES: Record<string, Scenes> = {
  "00-led-blinking": fpga("blink", "All eight LEDs blink once per second. No processor is involved, only the FPGA."),
  "01-led-running": fpga("runner", "One light runs over the LEDs, from LED0 on the right to LED7."),
  "04-nios2-led": cpu("patterns", "A bar grows and shrinks, then the LEDs alternate. The Nios II processor sets each pattern."),
  "04b-niosv-led": {
    ...cpu("patterns", "A bar grows and shrinks, then the LEDs alternate. The Nios V processor sets each pattern."),
    terminal: running("a5", "Your commands reach the processor over the USB cable. After led.control 0xA5 the LEDs show 1010 0101.", ["usb", "leds"]),
  },
  "05-hps-led": cpu("patterns", "The same patterns, now from an ARM core of the HPS. It reaches the LEDs over a bridge to the FPGA."),
  "06-nios2-interrupts": cpu("buttons", "Press KEY0: the light moves by one. Press KEY1: the LEDs count its presses in binary.", ["keys", "leds"]),
  "06b-niosv-interrupts": cpu("buttons", "Press KEY0: the light moves by one. Press KEY1: the LEDs count its presses in binary.", ["keys", "leds"]),
  "07-hps-interrupts": cpu("buttons", "Press KEY0: the light moves by one. Press KEY1: the LEDs count its presses in binary.", ["keys", "leds"]),
  "08-nios2-debug": debug("Nios II"),
  "08b-niosv-debug": debug("Nios V"),
  "09-hps-debug": debug("ARM core"),
  "10-linux-led": {
    setup, rbf, linux: image, card,
    boot: boot(undefined, "Linux starts from the card and loads the FPGA: CONF_DONE lights up.", ["power", "card", "uart"]),
    "on-board": linux("a5", "fpga_led 0xA5 sets the LEDs to 1010 0101. You type it in the serial console.", ["uart", "leds"], ["power", "card", "uart"], "uart"),
    mock: simulated("Without the board: the program prints what it would write to the LEDs."),
  },
  "11-ethernet-hps-led": {
    setup, rbf, linux: image, card, test: simulated("Client and server talk to each other on the computer."),
    boot: boot(undefined, "Then connect the network cable."),
    find: linux(undefined, "The computer looks for the board on the network.", ["ethernet"]),
    set: linux("a5", "One packet with two bytes, and the LEDs show 0xA5."),
    get: linux("a5", "The board answers with its LEDs: 0xA5."),
    animate: linux("chase", "The computer sends a new pattern ten times per second."),
    dashboard: linux("a5", "Each click in the browser becomes a packet to the board."),
    "set-pb": linux("a5", "The same as before, now with a message in the protobuf format."),
    "get-pb": linux("a5", "The board answers with its LEDs, in the protobuf format."),
    proto: simulated("The computer generates code from the description of the messages."),
    ssh: linux("a5", "Your key goes to the board over the network.", ["ethernet"]),
    deploy: linux("a5", "The new server replaces the old one on the card of the board.", ["ethernet"]),
    "deploy-pb": linux("a5", "The new server replaces the old one on the card of the board.", ["ethernet"]),
  },
  "12-zephyr-led": {
    ...cpu("zephyr", ""),
    build: offline("The compiler makes Zephyr with the program for one of the ARM cores.", [], { look: ["soc"] }),
    card: linux(undefined, "U-Boot on the card sets up the DDR3, and Linux loads the FPGA.", ["msel", "conf-done"], ["power", "card"], undefined),
    usb: { ...usb, cables: ["power", "card", "usb"], configured: true },
    flash: running("zephyr", "Zephyr replaces Linux in the memory. A light runs over the LEDs.", ["leds", "hps-key"], ["power", "card", "usb"]),
    observe: running("zephyr", "Press HPS_KEY, between the switches and the network port: each press shows the next of four patterns.", ["hps-key", "leds"], ["power", "card", "usb"]),
    debug: running("zephyr", "GDB stops Zephyr over the USB cable. The button starts an interrupt, a thread and a message.", ["hps-key", "usb"], ["power", "card", "usb"]),
  },
  "13-secure-boot": {
    setup, keys: simulated("The keys stay on the computer. This phase writes nothing to the board."),
    encrypt: offline("An encrypted design can only be loaded by an FPGA that has the key.", [], { look: ["soc"] }),
    sign: offline("U-Boot would check this signature before it starts Linux from the card.", [], { look: ["card"], below: true }),
  },
  "14-ddr3-hps-test": {
    ...cpu("memory", "A light runs over LED0 to LED5, LED6 and LED7 count the tests. All LEDs on: the memory is good. The board needs about 85 s, this simulation is faster.", ["leds", "ddr3"]),
    card: { ...card, text: "U-Boot on this card sets up the DDR3 memory. The program does not change the card." },
  },
  "15-ddr3-fpga-hps": {
    ...cpu("shared", "ARM core and FPGA write to the same memory and check what the other one wrote. All LEDs on: everything was right.", ["leds", "ddr3"]),
    "core-test": simulated("The simulation of the core runs on the computer."),
  },
  "16-field-update": {
    setup, rbf, linux: image, card, test: simulated("The updates are tried on the computer first."),
    bundles: simulated("Each update has a design for the FPGA, a program and a signature."),
    boot: boot("version1", "Version 1 lights the lower four LEDs."),
    status: linux("version1", "Version 1.0.0 is running: the LEDs show 0x0F."),
    push: linux("a5", "Version 2 has arrived over the network: the LEDs show 0xA5."),
    "push-corrupt": linux("a5", "The checksum is wrong. The board refuses the update and keeps version 2."),
    "push-foreign": linux("a5", "Somebody else has signed this update. The board refuses it and keeps version 2."),
    "push-old": linux("a5", "Version 1 has the right signature, but is older. The board keeps version 2."),
    "push-bad-rbf": linux("a5", "The FPGA does not accept the design. The board goes back to version 2."),
    "push-crash": linux("a5", "The new program ends at once. The board goes back to version 2."),
  },
  "17-opcua-hps-led": {
    setup, rbf, linux: image, card, test: simulated("Server and client talk to each other on the computer."),
    compare: simulated("The computer counts the bytes of each protocol."),
    sim: simulated("The server runs on the computer, with simulated LEDs."),
    browse: simulated("The client lists what the simulated server offers."),
    write: offline("The simulated LEDs change to 0xA5. The board would show this.", [], { program: "a5", look: ["leds"] }),
    read: offline("The client reads the simulated LEDs.", [], { program: "a5", look: ["leds"] }),
    call: offline("The method inverts the simulated LEDs: 0xA5 becomes 0x5A.", [], { program: "inverted", look: ["leds"] }),
    subscribe: offline("The server reports each change by itself.", [], { program: "inverted", look: ["leds"] }),
    boot: boot(undefined, "The OPC UA server starts with Linux."),
    "browse-board": linux(undefined, "Now the server on the board answers.", ["ethernet"]),
    "write-board": linux("a5", "The client writes 0xA5, and the LEDs of the board follow."),
  },
  "19-opcua-secure-update": {
    setup, rbf, linux: image, card, test: simulated("Server, client, updates and attacks are tried on the computer first."),
    sim: offline("The simulated board runs version 1: its LEDs show 0x0F.", [], { program: "version1", look: ["leds"] }),
    endpoints: simulated("The server offers three connections, and all are encrypted."),
    browse: simulated("The observer sees everything, but may change nothing."),
    write: offline("The operator is allowed to change the simulated LEDs to 0xA5.", [], { program: "a5", look: ["leds"] }),
    status: simulated("The engineer sees which version is running."),
    update: offline("Version 2 has replaced the server: the simulated LEDs show 0xA5.", [], { program: "a5", look: ["leds"] }),
    "update-foreign": offline("Somebody else has signed this update. Version 2 goes on.", [], { program: "a5", look: ["leds"] }),
    "update-crash": offline("The new server ends at once. Version 2 comes back.", [], { program: "a5", look: ["leds"] }),
    "attack-unencrypted": simulated("Without encryption the server answers only which connections there are."),
    "attack-stranger": simulated("The certificate of this computer comes from somebody else. It does not get as far as the login."),
    "attack-operator-update": simulated("An operator may switch the LEDs, but not send an update."),
    "attack-guess": simulated("After five wrong passwords even the right one does not help for 30 seconds."),
    laptop: simulated("Your computer signs a certificate for the laptop. The board does not need to know about it."),
    revoke: simulated("The laptop is on the list of lost computers. The server reads the list at every connection."),
    boot: boot(undefined, "Linux starts. The OPC UA server waits: the board does not know yet whom to trust."),
    provision: linux("version1", "The board has made its key and knows whom to trust. Version 1 lights the lower four LEDs."),
    "browse-board": linux("version1", "The operator looks around on the board.", ["ethernet"]),
    "update-board": linux("a5", "Version 2 has arrived over the encrypted connection: the LEDs show 0xA5."),
  },
  "18-gige-camera": {
    setup, test: simulated("The camera program is tested on the computer."),
    sim: simulated("A simulated camera sends test pictures."), viewer: simulated("The viewer shows the simulated camera."),
    verify: simulated("Every pixel of the test pictures is compared."), "core-test": simulated("Both cores are simulated with GHDL."),
    build, rbf,
    memory: linux(undefined, "Linux gives up the last 64 MB of the memory. The pictures go there.", ["ddr3", "uart"], [...NET, "uart"], "uart"),
    load: linux(undefined, "Linux loads the camera design into the FPGA, over the network.", ["ethernet", "conf-done"]),
    driver: linux(undefined, "A small driver lets the ARM cores read the pictures through their caches.", ["ethernet", "ddr3"]),
    sensor: { ...linux(undefined, "The camera D5M sits upright on GPIO 0 (JP1), and its lens looks away from the board. The test checks each of its data lines.", ["camera"], [...NET, "camera"]), turn: 160 },
    camera: { ...linux(undefined, "The FPGA writes each picture into the memory and shows it on HDMI, the ARM core sends it over the network.", ["camera", "hdmi", "ethernet"], CAMERA), turn: -165 },
    "verify-board": linux(undefined, "Test pictures from the FPGA arrive over the network. Every pixel is compared.", ["ethernet", "ddr3"], CAMERA),
    "viewer-board": { ...linux(undefined, "The live picture is on the computer and on the monitor at the HDMI port.", ["camera", "hdmi", "ethernet"], CAMERA), turn: -165 },
  },
  /** docs/reference_the_board.md, the program of phase 06 */
  "the-board": {
    setup: {
      text: "Turn the board with the mouse or a finger and point at a part to see its name. The buttons and switches can be operated: KEY0 moves the light, KEY1 counts.",
      cables: USB, configured: true, program: "buttons",
    },
  },
  "install-the-tools": {
    setup, image: simulated("Docker builds an image with Quartus."), tools: simulated("Docker builds an image with the compilers."),
    verify: simulated("IPCraft checks the generated files of the cores."), usb,
    jtag: { ...usb, text: "The computer asks who is on the JTAG chain: the ARM cores and the FPGA answer, both in the Cyclone V SoC.", busy: "jtag", look: ["usb", "soc"] },
  },
};

/** The scene for a page such as "tutorials/00-led-blinking" and one of its steps. */
export function sceneFor(page: string, step?: string): Scene | undefined {
  const scenes = PAGES[page.split("/").pop() ?? ""];
  return scenes && (step ? scenes[step] : scenes.setup);
}
