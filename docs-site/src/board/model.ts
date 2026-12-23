// The DE10-Nano in three.js. Everything is built here from boxes, tubes and
// drawn textures: there is no model file. Positions are in mm, x to the right
// and y up as seen from the top, from the centre of the lower left mounting
// hole. They were measured on the assembly drawing; heights are typical values
// of the parts. z is the height above the upper side of the board.

import * as THREE from "three";
import small from "./small-parts.json";

const LEFT = -3.18, RIGHT = 103.74, LOW = -3.18, HIGH = 65.41, THICK = 1.6;
export const CENTRE: [number, number] = [(LEFT + RIGHT) / 2, (LOW + HIGH) / 2];
const HOLES: [number, number][] = [[0, 0], [100.44, 0], [0, 62.23], [100.44, 62.23]];

export type Cable = "power" | "usb" | "uart" | "ethernet" | "hdmi" | "card" | "camera";
export type Indicator = "power" | "configured" | "jtag" | "uart" | "hps";

/** A part that can be named: where its label points to, and the box around it. */
export type Part = { id: string; name: string; what: string; at: [number, number, number]; size: [number, number, number]; below?: boolean; plugged?: Cable };

export const PARTS: Part[] = [
  { id: "camera", name: "Camera D5M", what: "Sits on GPIO 0", at: [44.18, 79, 34], size: [58, 38, 30], plugged: "camera" },
  { id: "soc", name: "Cyclone V SoC", what: "FPGA and two ARM cores (HPS) in one chip (U1)", at: [51.67, 38.98, 2.2], size: [23, 23, 2.2] },
  { id: "ddr3", name: "DDR3 memory", what: "1 GB, connected to the HPS (U6, U11)", at: [77.7, 40.1, 1.2], size: [14, 24, 1.2] },
  { id: "leds", name: "LED7 … LED0", what: "The eight LEDs of the FPGA", at: [90.4, 5.8, 0.8], size: [13.5, 2.4, 1] },
  { id: "keys", name: "KEY1, KEY0", what: "The two buttons of the FPGA", at: [77.95, 0.6, 3], size: [8.6, 5, 3] },
  { id: "switches", name: "SW3 … SW0", what: "Four slide switches of the FPGA", at: [46.84, 15.4, 4], size: [18.6, 8.6, 5] },
  { id: "hps-key", name: "HPS_KEY", what: "Button of the ARM cores (KEY2)", at: [66.2, 12.3, 3], size: [3.8, 5, 3] },
  { id: "reset", name: "HPS reset", what: "KEY4: cold reset, KEY3: warm reset", at: [59.85, 12.3, 3], size: [8, 5, 3] },
  { id: "hps-led", name: "HPS_LED", what: "LED of the ARM cores", at: [72.1, 5.8, 0.8], size: [2.4, 1.6, 1] },
  { id: "msel", name: "SW10 (MSEL)", what: "How the FPGA gets its design", at: [29.6, 46.5, 3], size: [9.2, 5.6, 3] },
  { id: "power", name: "Power 5 V", what: "The supply of the board (J14)", at: [-1, 53.46, 11], size: [15, 9, 11] },
  { id: "usb", name: "USB Blaster II", what: "Programs the FPGA from the computer (J13)", at: [-1, 18.84, 4], size: [9, 8, 4] },
  { id: "uart", name: "UART (USB)", what: "Serial console of Linux (J4)", at: [101, 39.57, 4], size: [9, 8, 4] },
  { id: "otg", name: "USB OTG", what: "USB port of the ARM cores (J2)", at: [102, 53.98, 3], size: [6, 8, 3] },
  { id: "ethernet", name: "Ethernet", what: "Gigabit network of the ARM cores (J10)", at: [95, 16.76, 13.4], size: [25.4, 16.3, 13.4] },
  { id: "hdmi", name: "HDMI", what: "Picture output of the FPGA (J18)", at: [-2, 36.46, 6], size: [11, 15, 6] },
  { id: "gpio0", name: "GPIO 0 (JP1)", what: "36 pins of the FPGA; the camera goes here", at: [44.05, 62.61, 8], size: [51, 5.1, 8.5] },
  { id: "gpio1", name: "GPIO 1 (JP7)", what: "36 pins of the FPGA", at: [44.3, -0.39, 8], size: [51, 5.1, 8.5] },
  { id: "arduino", name: "Arduino headers", what: "JP2, JP3, JP5 and JP6", at: [34, 55.24, 8.5], size: [26.2, 2.6, 8.5] },
  { id: "adc", name: "Analog inputs", what: "8 channels, 12 bits (J15)", at: [89.93, -0.13, 8], size: [13.2, 5.1, 8.5] },
  { id: "ltc", name: "LTC connector", what: "For boards of Linear Technology (J17)", at: [86.18, 62.11, 8], size: [21.2, 6.3, 8.5] },
  { id: "power-led", name: "3.3 V", what: "On when the board has power (LED9)", at: [0.7, 8.2, 0.8], size: [2.2, 1.6, 1] },
  { id: "conf-done", name: "CONF_DONE", what: "On when the FPGA has a design (LED10)", at: [21.4, 4.4, 0.8], size: [1.4, 2.2, 1] },
  { id: "accelerometer", name: "Motion sensor", what: "Accelerometer of the HPS (U19)", at: [59.8, 18.54, 1], size: [5, 3, 1] },
  { id: "card", name: "microSD card", what: "Holds Linux; the slot is on the lower side (J11)", at: [89.25, 2, -3.2], size: [14, 15, 1.8], below: true },
  { id: "epcs", name: "EPCS flash", what: "Keeps an FPGA design without power (U28)", at: [65.63, 24.37, -4.4], size: [10.4, 10.6, 2.6], below: true },
];

const COLOR = {
  mask: "#0a2f55", maskLight: "#0f426f", gold: 0xd8aa4a, silver: 0xc9ccd1, steel: 0xaab0b8,
  black: 0x17181b, chip: 0x212326, cap: 0xb08c62, resistor: 0x1c1d20, inductor: 0x55585e, white: 0xf2f2ee,
};

const metal = (color: number, roughness = 0.35) => new THREE.MeshStandardMaterial({ color, metalness: 0.9, roughness });
const plastic = (color: number, roughness = 0.6) => new THREE.MeshStandardMaterial({ color, metalness: 0, roughness });

const M = {
  gold: metal(COLOR.gold), silver: metal(COLOR.silver), steel: metal(COLOR.steel, 0.42),
  black: plastic(COLOR.black), chip: plastic(COLOR.chip, 0.75), dark: plastic(0x050506, 0.9), white: plastic(COLOR.white, 0.5),
  grey: plastic(0x3a3d42), button: plastic(0x3a3b40, 0.5),
  cable: plastic(0x26282d, 0.75), network: plastic(0x2a7de1, 0.6), clear: new THREE.MeshPhysicalMaterial({ color: 0xffffff, roughness: 0.1, transparent: true, opacity: 0.4 }),
};

type Vec3 = [number, number, number];
const UNIT = new THREE.BoxGeometry(1, 1, 1);

/** A box of w × d × h that stands on height z. */
function box(parent: THREE.Object3D, material: THREE.Material | THREE.Material[], [w, d, h]: Vec3, [x, y, z]: Vec3) {
  const mesh = new THREE.Mesh(UNIT, material);
  mesh.scale.set(w, d, h);
  mesh.position.set(x, y, z + h / 2);
  mesh.castShadow = mesh.receiveShadow = true;
  parent.add(mesh);
  return mesh;
}

/** A cylinder along the given axis, centred at the position. */
function cylinder(parent: THREE.Object3D, material: THREE.Material, r: number, length: number, at: Vec3, axis: "x" | "y" | "z" = "z", segments = 24) {
  const mesh = new THREE.Mesh(new THREE.CylinderGeometry(r, r, length, segments), material);
  if (axis === "x") mesh.rotation.z = Math.PI / 2;
  if (axis === "z") mesh.rotation.x = Math.PI / 2;
  mesh.position.set(...at);
  mesh.castShadow = true;
  parent.add(mesh);
  return mesh;
}

/** Many equal boxes in one draw call. Each: x, y, z of the centre, w, d, h, angle. */
function boxes(parent: THREE.Object3D, material: THREE.Material, items: { at: Vec3; size: Vec3; turn?: number; color?: number }[]) {
  const mesh = new THREE.InstancedMesh(UNIT, material, items.length);
  const o = new THREE.Object3D();
  const color = new THREE.Color();
  items.forEach((item, i) => {
    o.position.set(...item.at);
    o.rotation.z = item.turn ?? 0;
    o.scale.set(...item.size);
    o.updateMatrix();
    mesh.setMatrixAt(i, o.matrix);
    if (item.color !== undefined) mesh.setColorAt(i, color.set(item.color));
  });
  mesh.castShadow = mesh.receiveShadow = true;
  parent.add(mesh);
  return mesh;
}

function canvas(w: number, h: number) {
  const node = document.createElement("canvas");
  node.width = w;
  node.height = h;
  const ctx = node.getContext("2d")!;
  return { node, ctx };
}

function texture(node: HTMLCanvasElement) {
  const t = new THREE.CanvasTexture(node);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = 8;
  return t;
}

// ── The board itself: outline, copper, silkscreen ──────────────────────────

function outline() {
  const r = 1.2, s = new THREE.Shape();
  s.moveTo(LEFT + r, LOW).lineTo(RIGHT - r, LOW).absarc(RIGHT - r, LOW + r, r, -Math.PI / 2, 0, false);
  s.lineTo(RIGHT, HIGH - r).absarc(RIGHT - r, HIGH - r, r, 0, Math.PI / 2, false);
  s.lineTo(LEFT + r, HIGH).absarc(LEFT + r, HIGH - r, r, Math.PI / 2, Math.PI, false);
  s.lineTo(LEFT, LOW + r).absarc(LEFT + r, LOW + r, r, Math.PI, Math.PI * 1.5, false);
  for (const [x, y] of HOLES) s.holes.push(new THREE.Path().absarc(x, y, 1.6, 0, Math.PI * 2, true));
  return s;
}

type Row = { at: [number, number]; cols: number; rows: number; dx?: number; dy?: number };
/** Rows of plated holes: pin 1, columns, rows, step. */
const HEADERS: Record<string, Row> = {
  jp1: { at: [20.05, 61.34], cols: 20, rows: 2 },
  jp7: { at: [20.04, -1.66], cols: 20, rows: 2 },
  j15: { at: [84.85, -1.4], cols: 5, rows: 2 },
  jp2: { at: [21.44, 55.24], cols: 10, rows: 1 },
  jp3: { at: [48.37, 55.24], cols: 8, rows: 1 },
  jp5: { at: [30.59, 6.98], cols: 8, rows: 1 },
  jp6: { at: [53.45, 6.98], cols: 6, rows: 1 },
  j19: { at: [5.33, 61.08], cols: 5, rows: 2 },
  jp4: { at: [66.15, 29.84], cols: 2, rows: 3 },
};
const pinsOf = ({ at: [x, y], cols, rows, dx = 2.54, dy = 2.54 }: Row) =>
  Array.from({ length: cols * rows }, (_, i): [number, number] => [x + (i % cols) * dx, y + Math.floor(i / cols) * dy]);

/** The printed side of the board. The lower side is drawn mirrored. */
function drawBoard(bottom: boolean) {
  const S = 20; // pixels per mm
  const { node, ctx } = canvas(Math.round((RIGHT - LEFT) * S), Math.round((HIGH - LOW) * S));
  const X = (x: number) => (x - LEFT) * S, Y = (y: number) => (HIGH - y) * S;
  ctx.fillStyle = COLOR.mask;
  ctx.fillRect(0, 0, node.width, node.height);

  // Copper under the solder mask: only decoration, the same on every page load.
  let seed = bottom ? 7 : 3;
  const random = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
  ctx.strokeStyle = COLOR.maskLight;
  ctx.lineCap = "round";
  for (let i = 0; i < 260; i++) {
    let x = LEFT + 4 + random() * 98, y = LOW + 4 + random() * 60;
    const steps = Math.floor(random() * 4) * Math.PI / 4, n = 2 + Math.floor(random() * 5);
    ctx.lineWidth = (0.16 + random() * 0.14) * S;
    for (let k = 0; k < n; k++) {
      ctx.beginPath();
      ctx.moveTo(X(x), Y(y) + k * 0.4 * S);
      const l = 4 + random() * 9, a = steps + Math.PI / 4;
      ctx.lineTo(X(x + Math.cos(steps) * l), Y(y + Math.sin(steps) * l) + k * 0.4 * S);
      ctx.lineTo(X(x + Math.cos(steps) * l + Math.cos(a) * 4), Y(y + Math.sin(steps) * l + Math.sin(a) * 4) + k * 0.4 * S);
      ctx.stroke();
    }
  }
  const disc = (x: number, y: number, r: number, color: string) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(X(x), Y(y), r * S, 0, Math.PI * 2);
    ctx.fill();
  };
  for (let i = 0; i < 420; i++) disc(LEFT + 2 + random() * 103, LOW + 2 + random() * 64, 0.2, "#b99650");
  for (const [x, y] of HOLES) disc(x, y, 3.17, "#d9b05a");
  for (const header of Object.values(HEADERS))
    for (const [x, y] of pinsOf(header)) disc(x, y, 0.8, "#d9b05a"), disc(x, y, 0.45, "#20160a");

  // Silkscreen
  ctx.fillStyle = ctx.strokeStyle = "#f3f5f7";
  const text = (t: string, x: number, y: number, size = 1.35, align: CanvasTextAlign = "center", turn = 0, style = "600") => {
    ctx.save();
    ctx.translate(X(x), Y(y));
    ctx.rotate(-turn);
    if (bottom) ctx.scale(-1, 1);
    ctx.font = `${style} ${size * 1.3 * S}px "Arial Narrow", Arial, sans-serif`;
    ctx.textAlign = align;
    ctx.textBaseline = "middle";
    ctx.fillText(t, 0, 0);
    ctx.restore();
  };
  const frame = (x: number, y: number, w: number, h: number) => {
    ctx.lineWidth = 0.18 * S;
    ctx.strokeRect(X(x - w / 2), Y(y + h / 2), w * S, h * S);
  };
  if (bottom) {
    text("DE10-Nano", 48, 30, 3.4, "center", 0, "italic 700");
    text("microSD", 89.2, 18, 1.5);
    text("EPCS", 65.6, 16.6, 1.3);
    return node;
  }
  frame(44.05, 62.61, 51.4, 5.5), frame(44.3, -0.39, 51.4, 5.5), frame(89.93, -0.13, 13.6, 5.5);
  frame(33, 55.24, 26.6, 3), frame(57.26, 55.24, 20.7, 3), frame(39.48, 6.98, 20.7, 3), frame(59.8, 6.98, 15.6, 3);
  frame(51.67, 38.98, 24.2, 24.2), frame(77.7, 47.49, 14.6, 9.6), frame(77.7, 32.76, 14.6, 9.6), frame(10.41, 62.35, 13.2, 5.6);
  frame(67.42, 32.38, 5, 7.6), frame(29.6, 46.5, 9.8, 6);
  text("DE10-Nano", 20.6, 29.2, 2.1, "center", 0, "italic 700");
  text("JP1   GPIO 0", 28, 58.9, 1.2), text("JP2", 38, 57.7, 1.1), text("JP3", 61, 57.7, 1.1);
  text("GPIO 1   JP7", 28, 3.0, 1.2), text("JP5", 29, 9.2, 1.1), text("J15  ADC", 90, 3.4, 1.1);
  text("J17  LTC", 82, 58.1, 1.1), text("DDR3", 87, 40.2, 1.3, "center", Math.PI / 2);
  text("DC 5V", 8, 47.7, 1.2), text("HDMI TX", 4.6, 45.2, 1.1), text("USB BLASTER II", 6.2, 13.7, 1.0), text("UART", 97, 44.5, 1.1);
  text("USB OTG", 97.3, 57.6, 1.0, "center", 0.5), text("ETHERNET", 78.9, 17, 1.1, "center", Math.PI / 2);
  text("SW10", 23.6, 47.6, 0.95, "center", Math.PI / 2), text("0", 25.7, 49.9, 1), text("1", 25.7, 43, 1);
  [3, 2, 1, 0].forEach((n, i) => text(`SW${n}`, 39.98 + i * 4.573, 10.1, 1.05));
  text("KEY4", 57.8, 15.6, 0.95), text("KEY3", 61.9, 15.6, 0.95), text("KEY2", 66.2, 15.6, 0.95);
  text("KEY1", 75.6, 4, 1.0), text("KEY0", 80.3, 4, 1.0), text("LED [7:0]", 90.4, 7.9, 1.05), text("USER LED", 71.8, 7.8, 0.85);
  text("3.3V", 3.7, 8.2, 0.95), text("CONF_D", 21.2, 6.6, 0.75), text("TX RX", 24.6, 6.6, 0.75);
  text("TXD", 102.4, 31.6, 0.75), text("RXD", 100.5, 31.6, 0.75);
  return node;
}

function buildBoard(group: THREE.Group) {
  const shape = outline();
  for (const bottom of [false, true]) {
    const map = texture(drawBoard(bottom));
    map.repeat.set(1 / (RIGHT - LEFT), 1 / (HIGH - LOW));
    map.offset.set(-LEFT / (RIGHT - LEFT), -LOW / (HIGH - LOW));
    const mesh = new THREE.Mesh(
      new THREE.ShapeGeometry(shape, 24),
      new THREE.MeshStandardMaterial({ map, roughness: 0.42, metalness: 0.1, side: bottom ? THREE.BackSide : THREE.FrontSide }),
    );
    mesh.position.z = bottom ? -THICK : 0;
    mesh.receiveShadow = true;
    group.add(mesh);
  }
  // Only the edge of this body is visible, its faces lie just inside.
  const body = new THREE.Mesh(
    new THREE.ExtrudeGeometry(shape, { depth: THICK - 0.04, bevelEnabled: false, curveSegments: 24 }),
    [new THREE.MeshStandardMaterial({ color: COLOR.mask }), plastic(0x6d7a4a, 0.8)],
  );
  body.position.z = -THICK + 0.02;
  body.castShadow = true;
  group.add(body);
}

// ── Chips and small parts ──────────────────────────────────────────────────

/** A chip with text on it, and with legs on the sides that are named. */
function chip(parent: THREE.Object3D, lines: string[], [w, d, h]: Vec3, [x, y, z]: Vec3, legs: { sides: string; count: number; reach?: number } | null = null, color = "#26282b", ink = "#b9bcc0") {
  const S = Math.min(40, 460 / Math.max(w, d));
  const { node, ctx } = canvas(w * S, d * S);
  ctx.fillStyle = color;
  ctx.fillRect(0, 0, node.width, node.height);
  ctx.fillStyle = ink;
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  const size = Math.min((d * S * 0.62) / Math.max(lines.length, 2), w * S * 0.2);
  lines.forEach((line, i) => {
    ctx.font = `${i ? 500 : 700} ${i ? size * 0.72 : size}px Arial, sans-serif`;
    ctx.fillText(line, node.width / 2, node.height / 2 + (i - (lines.length - 1) / 2) * size * 1.12, node.width * 0.86);
  });
  ctx.beginPath();
  ctx.arc(node.width * 0.08, node.height * 0.92, Math.min(w, d) * S * 0.03, 0, Math.PI * 2);
  ctx.fill();
  const top = new THREE.MeshStandardMaterial({ map: texture(node), roughness: 0.7 });
  const mesh = box(parent, [M.chip, M.chip, M.chip, M.chip, top, M.chip], [w, d, h], [x, y, z]);
  if (z < 0) mesh.rotation.y = Math.PI; // on the lower side the text looks down
  if (!legs) return;
  const { sides, count, reach = 0.9 } = legs, items: { at: Vec3; size: Vec3 }[] = [];
  const foot = z < 0 ? z + h - 0.2 : z + 0.2;
  for (const side of sides) {
    const along = side === "n" || side === "s" ? w : d;
    for (let i = 0; i < count; i++) {
      const t = ((i + 0.5) / count - 0.5) * along * 0.92, thin = (along / count) * 0.45;
      if (side === "n" || side === "s") items.push({ at: [x + t, y + (side === "n" ? 1 : -1) * (d + reach) / 2, foot], size: [thin, reach, 0.35] });
      else items.push({ at: [x + (side === "e" ? 1 : -1) * (w + reach) / 2, y + t, foot], size: [reach, thin, 0.35] });
    }
  }
  boxes(parent, M.silver, items);
}

function buildChips(group: THREE.Group) {
  // The SoC: a carrier, and the lid with its name
  box(group, plastic(0x24483a, 0.7), [23, 23, 0.7], [51.67, 38.98, 0.35]);
  chip(group, ["Cyclone V SoC", "5CSEBA6U23I7", "FPGA + 2 × ARM Cortex-A9"], [21, 21, 1.1], [51.67, 38.98, 1.05], null, "#2f3236", "#d3d6da");
  chip(group, ["DDR3", "512 MB"], [14, 9, 1], [77.7, 47.49, 0.15]);
  chip(group, ["DDR3", "512 MB"], [14, 9, 1], [77.7, 32.76, 0.15]);
  chip(group, ["ADV7513", "HDMI"], [10, 10, 1.4], [19.3, 38.6, 0.1], { sides: "nesw", count: 16, reach: 1.1 });
  chip(group, ["MAX II", "USB-Blaster"], [11, 11, 1.2], [31.35, 15.23, 0.15]);
  chip(group, ["FX2", "USB"], [8, 8, 0.9], [12.2, 8.9, 0.05]);
  chip(group, ["KSZ9031", "Ethernet"], [7, 7, 0.9], [71.99, 20.32, 0.05]);
  chip(group, ["USB3300"], [5, 5, 0.9], [90.3, 53, 0.05]);
  chip(group, ["FT232R"], [5, 5, 0.9], [96.3, 29.7, 0.05]);
  chip(group, ["ADXL345"], [5, 3, 1], [59.8, 18.54, 0.05]);
  chip(group, [""], [4.4, 3.4, 1], [81, 54.3, 0.1], { sides: "ns", count: 8, reach: 0.9 });
  chip(group, [""], [3, 5, 0.9], [31.11, 34.79, 0.05]);
  chip(group, [""], [4.5, 6.6, 1.4], [49.13, 22.85, 0.05]);
  chip(group, [""], [4, 3, 0.8], [14.2, 18.92, 0.05]);
  chip(group, [""], [4, 3, 0.8], [23.73, 26.54, 0.05]);
  chip(group, [""], [3, 3, 0.8], [71, 10.2, 0.05]);
  // Lower side
  chip(group, ["EPCS128", "configuration flash"], [10.3, 7.5, 2.3], [65.63, 24.37, -THICK - 2.5], { sides: "ns", count: 8, reach: 1.4 });
  chip(group, ["LTC2308", "ADC"], [4, 4, 0.8], [24.25, 3.42, -THICK - 0.85]);
}

function buildSmallParts(group: THREE.Group) {
  const bodies: Parameters<typeof boxes>[2] = [], ends: Parameters<typeof boxes>[2] = [];
  const colors = [COLOR.cap, COLOR.resistor, COLOR.inductor, COLOR.chip];
  for (const side of ["top", "bottom"] as const)
    for (const [x, y, l, w, angle, kind] of small[side] as number[][]) {
      const h = kind === 0 ? Math.min(w * 0.9, 1.8) : kind === 1 ? 0.35 : kind === 2 ? 1.6 : 0.9;
      const z = side === "top" ? h / 2 : -THICK - h / 2, turn = (angle * Math.PI) / 180;
      const whole = kind >= 2;
      bodies.push({ at: [x, y, z], size: [whole ? l : l * 0.62, w, h], turn, color: colors[kind] });
      if (!whole) ends.push({ at: [x, y, z], size: [l, w * 0.98, h * 0.96], turn });
    }
  boxes(group, new THREE.MeshStandardMaterial({ roughness: 0.6 }), bodies);
  boxes(group, M.silver, ends);
}

// ── Headers and connectors ─────────────────────────────────────────────────

function buildHeaders(group: THREE.Group) {
  const pins: Parameters<typeof boxes>[2] = [], blocks: Parameters<typeof boxes>[2] = [], sockets: Parameters<typeof boxes>[2] = [];
  for (const name of ["jp1", "jp7", "j15"])
    for (const [x, y] of pinsOf(HEADERS[name])) {
      blocks.push({ at: [x, y, 1.27], size: [2.42, 2.42, 2.54] });
      pins.push({ at: [x, y, 3], size: [0.64, 0.64, 11.4] });
    }
  for (const name of ["jp2", "jp3", "jp5", "jp6"])
    for (const [x, y] of pinsOf(HEADERS[name])) {
      blocks.push({ at: [x, y, 4.25], size: [2.54, 2.5, 8.5] });
      sockets.push({ at: [x, y, 8.5], size: [0.9, 0.9, 0.06] });
    }
  // J17: 2 × 7 pins, 2 mm apart, in a shroud
  const [x, y] = [86.18, 62.11];
  for (const [px, py] of pinsOf({ at: [x - 6, y - 1], cols: 7, rows: 2, dx: 2, dy: 2 })) pins.push({ at: [px, py, 3.4], size: [0.5, 0.5, 5.6] });
  box(group, M.black, [21.2, 6.3, 1.4], [x, y, 0]);
  for (const s of [-1, 1]) {
    box(group, M.black, [21.2, 0.9, 7.4], [x, y + s * 2.7, 1.2]);
    box(group, M.black, [1.4, 6.3, 7.4], [x + s * 9.9, y, 1.2]);
  }
  boxes(group, M.black, blocks);
  boxes(group, M.dark, sockets);
  boxes(group, M.gold, pins);
}

/** A metal shell that is open on one side; dir is -1 for left, 1 for right. */
function shell(parent: THREE.Object3D, [w, d, h]: Vec3, [x, y, z]: Vec3, dir: 1 | -1, wall = 0.5, tongue?: THREE.Material) {
  box(parent, M.steel, [w, d, wall], [x, y, z]);
  box(parent, M.steel, [w, d, wall], [x, y, z + h - wall]);
  for (const s of [-1, 1]) box(parent, M.steel, [w, wall, h], [x, y + (s * (d - wall)) / 2, z]);
  box(parent, M.dark, [w * 0.35, d - wall, h - wall], [x - dir * w * 0.32, y, z + wall / 2]);
  if (tongue) box(parent, tongue, [w * 0.85, d * 0.62, h * 0.18], [x - dir * w * 0.05, y, z + h * 0.42]);
}

function buildConnectors(group: THREE.Group) {
  // J10: Ethernet
  const [ex, ey] = [93.07, 16.76];
  shell(group, [25.4, 16.26, 13.4], [ex, ey, 0], 1, 0.5);
  box(group, M.black, [15, 15.2, 12.4], [ex - 5, ey, 0.5]);
  for (const s of [-1, 1]) {
    box(group, M.black, [9.8, 1.8, 12.4], [ex + 7.3, ey + s * 6.7, 0.5]);
    box(group, plastic(s < 0 ? 0x9bd36a : 0xe8b04a, 0.3), [0.4, 2, 1.2], [ex + 12.4, ey + s * 5.8, 11.4]);
  }
  box(group, M.black, [9.8, 12, 2.4], [ex + 7.3, ey, 10.5]);
  // J14: 5 V
  box(group, M.black, [11.6, 9, 11], [4.6, 53.46, 0]);
  cylinder(group, M.black, 4.4, 3.6, [-2.9, 53.46, 6.2], "x", 32);
  cylinder(group, M.dark, 3.1, 0.1, [-4.72, 53.46, 6.2], "x", 32);
  cylinder(group, M.silver, 1, 0.5, [-4.75, 53.46, 6.2], "x", 16);
  // J18: HDMI, J13 and J4: Mini-USB, J2: Micro-USB
  shell(group, [11, 15, 5.6], [0.9, 36.46, 0.2], -1, 0.45, M.black);
  shell(group, [9, 7.8, 3.9], [0.52, 18.84, 0.1], -1, 0.35, M.black);
  shell(group, [9, 7.8, 3.9], [99.78, 39.57, 0.1], 1, 0.35, M.black);
  shell(group, [5.6, 7.6, 2.7], [101.96, 53.98, 0.1], 1, 0.3, M.black);
  // J11: slot of the microSD card, on the lower side
  box(group, M.steel, [14.4, 14.6, 1.5], [89.25, 5, -THICK - 1.6]);
}

// ── Cables, card and camera ────────────────────────────────────────────────

/** A plug with a cable that leaves the board to the left or right. */
function cable(dir: 1 | -1, [x, y, z]: Vec3, plug: Vec3, material: THREE.Material, r: number, bend: number) {
  const group = new THREE.Group();
  const [l] = plug;
  box(group, M.steel, [5, plug[1] * 0.72, plug[2] * 0.5], [x - dir * 1.5, y, z - plug[2] * 0.25]);
  box(group, material, plug, [x + dir * (l / 2 + 1), y, z - plug[2] / 2]);
  cylinder(group, material, r * 1.5, 7, [x + dir * (l + 4), y, z], "x");
  const curve = new THREE.CatmullRomCurve3([
    [l + 5, 0, 0], [l + 14, 0, 0], [l + 30, bend * 0.35, -z * 0.5 - 1], [l + 52, bend, -z - THICK - 1], [l + 85, bend * 1.7, -z - THICK - 2],
  ].map(([a, b, c]) => new THREE.Vector3(x + dir * a, y + b, z + c)));
  const tube = new THREE.Mesh(new THREE.TubeGeometry(curve, 48, r, 12), material);
  tube.castShadow = true;
  group.add(tube);
  return { object: group, from: new THREE.Vector3(dir * 26, 0, 0) };
}

function buildCables(): Record<Cable, { object: THREE.Group; from: THREE.Vector3 }> {
  const card = new THREE.Group();
  box(card, plastic(0x23262b, 0.5), [11, 15, 0.7], [89.25, -0.5, -THICK - 1.25]);
  const { node, ctx } = canvas(220, 300);
  ctx.fillStyle = "#c8452b";
  ctx.fillRect(0, 0, 220, 300);
  ctx.fillStyle = "#fff";
  ctx.font = "700 44px Arial, sans-serif";
  ctx.textAlign = "center";
  ctx.fillText("microSD", 110, 215);
  const label = new THREE.Mesh(new THREE.PlaneGeometry(10, 13.6), new THREE.MeshStandardMaterial({ map: texture(node), roughness: 0.5 }));
  label.position.set(89.25, -0.7, -THICK - 1.27);
  label.rotation.y = Math.PI;
  card.add(label);

  // The D5M camera board sits on GPIO 0, its lens looks away from the board.
  const camera = new THREE.Group();
  box(camera, M.black, [50.8, 5.1, 8.5], [44.18, 62.61, 5.6]);
  box(camera, plastic(0x1c6b3f, 0.5), [58, 36, 1.6], [44.18, 77.5, 14.1]);
  chip(camera, ["D5M", "5 Mpixel"], [9, 9, 1], [26, 82, 15.7]);
  box(camera, M.black, [16, 16, 6], [50, 80, 15.7]);
  cylinder(camera, M.black, 7, 12, [50, 80, 27], "z", 40);
  cylinder(camera, M.grey, 7.4, 3, [50, 80, 31], "z", 40);
  cylinder(camera, new THREE.MeshPhysicalMaterial({ color: 0x1a2a5c, roughness: 0.05, clearcoat: 1 }), 5.2, 0.4, [50, 80, 33], "z", 40);

  return {
    power: cable(-1, [-4.7, 53.46, 6.2], [13, 9, 9], M.cable, 1.7, 14),
    usb: cable(-1, [-4, 18.84, 2], [15, 9.5, 6.5], M.cable, 1.7, -8),
    hdmi: cable(-1, [-4.8, 36.46, 3], [22, 19, 9.5], M.cable, 3, 2),
    uart: cable(1, [104.3, 39.57, 2], [15, 9.5, 6.5], M.cable, 1.7, 18),
    ethernet: cable(1, [105.6, 16.76, 5.5], [9, 11.6, 8], M.network, 2.6, -6),
    card: { object: card, from: new THREE.Vector3(0, -22, 0) },
    camera: { object: camera, from: new THREE.Vector3(0, 0, 30) },
  };
}

// ── The whole model ────────────────────────────────────────────────────────

type Lamp = { set(level: number): void; level: number };

/** An LED: a body that shines, and a soft glow around it. */
function lamp(group: THREE.Group, glow: THREE.Texture, [x, y]: [number, number], upright: boolean, color: number): Lamp {
  const size: Vec3 = upright ? [0.85, 1.7, 0.75] : [1.7, 0.85, 0.75];
  const material = new THREE.MeshStandardMaterial({ color: 0xe6eae4, roughness: 0.35, emissive: color, emissiveIntensity: 0 });
  box(group, M.gold, [size[0] + (upright ? 0 : 0.5), size[1] + (upright ? 0.5 : 0), 0.2], [x, y, 0]);
  box(group, material, size, [x, y, 0.1]);
  const sprite = new THREE.Sprite(new THREE.SpriteMaterial({ map: glow, color, transparent: true, depthWrite: false, opacity: 0 }));
  sprite.position.set(x, y, 1.6);
  sprite.scale.setScalar(6);
  group.add(sprite);
  const self: Lamp = {
    level: 0,
    set(level) {
      if (level === self.level) return;
      self.level = level;
      material.emissiveIntensity = level * 1.5;
      material.color.set(level > 0.3 ? 0x101010 : 0xe6eae4);
      sprite.material.opacity = level * 0.6;
      sprite.visible = level > 0.01;
    },
  };
  sprite.visible = false;
  return self;
}

export const KEYS = ["KEY0", "KEY1", "KEY2", "KEY3", "KEY4"] as const;
export type Key = (typeof KEYS)[number];
const KEY_AT: Record<Key, [number, number]> = { KEY0: [80.3, 0.6], KEY1: [75.6, 0.6], KEY2: [66.2, 12.3], KEY3: [61.9, 12.3], KEY4: [57.8, 12.3] };

export function buildModel() {
  /** x right, y up, z towards the viewer from above; the viewer turns it. */
  const group = new THREE.Group();
  buildBoard(group);
  buildChips(group);
  buildSmallParts(group);
  buildHeaders(group);
  buildConnectors(group);

  // LEDs
  const { node, ctx } = canvas(128, 128);
  const gradient = ctx.createRadialGradient(64, 64, 0, 64, 64, 64);
  gradient.addColorStop(0, "rgba(255,255,255,1)");
  gradient.addColorStop(0.25, "rgba(255,255,255,0.45)");
  gradient.addColorStop(1, "rgba(255,255,255,0)");
  ctx.fillStyle = gradient;
  ctx.fillRect(0, 0, 128, 128);
  const glow = texture(node);
  const GREEN = 0x1fff2f, BLUE = 0x3a86ff, ORANGE = 0xff8a1f;
  const leds = Array.from({ length: 8 }, (_, i) => lamp(group, glow, [96.15 - i * 1.652, 5.8], true, GREEN));
  const indicators: Record<Indicator, Lamp[]> = {
    power: [lamp(group, glow, [0.7, 8.2], false, BLUE)],
    configured: [lamp(group, glow, [21.4, 4.4], true, GREEN)],
    jtag: [lamp(group, glow, [23.3, 4.4], true, ORANGE), lamp(group, glow, [25.3, 4.4], true, ORANGE)],
    uart: [lamp(group, glow, [102.5, 29.5], true, GREEN), lamp(group, glow, [100.7, 29.5], true, GREEN)],
    hps: [lamp(group, glow, [72.1, 5.8], false, GREEN)],
  };

  // Things the visitor can operate: `control` tells the viewer which one it is.
  const controls: THREE.Object3D[] = [];
  const control = <T extends THREE.Object3D>(object: T, name: string) => {
    object.userData.control = name;
    controls.push(object);
    return object;
  };

  // Buttons
  const caps = {} as Record<Key, THREE.Mesh>;
  for (const key of KEYS) {
    const [x, y] = KEY_AT[key];
    control(box(group, M.black, [3.5, 4.7, 1.5], [x, y, 0]), key);
    control(box(group, M.steel, [3.3, 3.5, 0.3], [x, y, 1.5]), key);
    caps[key] = control(cylinder(group, M.button, 1.35, 1.5, [x, y, 2.4], "z", 32), key);
  }

  // Slide switches SW3 … SW0; SW10 has six levers, MSEL0 … MSEL4 and an unused one
  const sliders: THREE.Mesh[] = [];
  for (let n = 0; n < 4; n++) {
    const x = 53.7 - n * 4.573;
    control(box(group, M.steel, [4, 8, 3.4], [x, 15.36, 0]), `SW${n}`);
    control(box(group, M.dark, [2.2, 5.2, 0.1], [x, 15.36, 3.4]), `SW${n}`);
    sliders.push(control(box(group, M.black, [1.8, 2.3, 3.6], [x, 14.1, 3]), `SW${n}`));
  }
  box(group, M.black, [9.1, 5.4, 2.4], [29.6, 46.5, 0]);
  const levers: THREE.Mesh[] = [];
  for (let n = 0; n < 6; n++) {
    const x = 26.42 + n * 1.27;
    control(box(group, M.grey, [0.8, 3.2, 0.06], [x, 46.5, 2.4]), `MSEL${n}`);
    levers.push(control(box(group, M.white, [0.72, 1.3, 0.9], [x, 45.6, 2.2]), `MSEL${n}`));
  }

  const cables = buildCables();
  for (const { object } of Object.values(cables)) {
    object.visible = false;
    group.add(object);
  }

  // Invisible boxes that find the named part under the pointer
  const targets = PARTS.map((part) => {
    const mesh = new THREE.Mesh(UNIT, new THREE.MeshBasicMaterial({ visible: false }));
    mesh.scale.set(...part.size);
    mesh.position.set(part.at[0], part.at[1], part.at[2] - part.size[2] / 2);
    mesh.userData.part = part;
    group.add(mesh);
    return mesh;
  });

  return {
    group, controls, targets, cables, soc: [51.67, 38.98] as [number, number],
    setLeds: (bits: number, level = 1) => leds.forEach((led, i) => led.set((bits >> i) & 1 ? level : 0)),
    setIndicator: (name: Indicator, on: boolean, which?: number) =>
      indicators[name].forEach((led, i) => (which === undefined || which === i) && led.set(on ? 1 : 0)),
    setKey: (key: Key, down: boolean) => (caps[key].position.z = down ? 1.75 : 2.4),
    setSwitch: (n: number, up: boolean) => (sliders[n].position.y = up ? 16.6 : 14.1),
    /** ON (up) is 0. */
    setLever: (n: number, on: boolean) => (levers[n].position.y = on ? 47.4 : 45.6),
    dispose() {
      group.traverse((o) => {
        if (o instanceof THREE.Mesh || o instanceof THREE.Sprite) {
          if (o.geometry !== UNIT) o.geometry.dispose();
          for (const m of [o.material].flat() as THREE.MeshStandardMaterial[]) m.map?.dispose();
        }
      });
    },
  };
}
export type Model = ReturnType<typeof buildModel>;
