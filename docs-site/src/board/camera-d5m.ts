// The camera board TRDB-D5M in three.js, for phase 18. Measured on the photos in
// its manual, with the 2.54 mm steps of its pins as the scale; the depths are
// estimates. x is to the right and y up as seen from the front, from the middle
// of the lower end of the connector. z is the distance from the middle of the
// circuit board to the front.

import * as THREE from "three";
import { box, boxes, canvas, chip, COLOR, cylinder, M, plastic, texture, type Vec3 } from "./shapes";

const WIDTH = 59.2, LOW = 8.6, HIGH = 85.7, FRONT = 0.8;
const LENS: [number, number] = [0, 69.5];
const SCREWS: [number, number][] = [[-25, 81], [25, 81], [-25, 16.9], [25, 16.9]];
/** Openings of the front plate: x, y of the centre, width, height. */
const REGULATORS = [0, 49.5, 26.4, 11.6], CAPACITOR = [0.1, 33.6, 9.2, 3.9], HEADER = [0, 25.6, 52.8, 6.6];
const pin = (i: number) => (i - 9.5) * 2.54;

function drawFront(back = false) {
  const S = 20;
  const { node, ctx } = canvas(WIDTH * S, (HIGH - LOW) * S);
  const X = (x: number) => (x + WIDTH / 2) * S, Y = (y: number) => (HIGH - y) * S;
  ctx.fillStyle = "#0d4f86";
  ctx.fillRect(0, 0, node.width, node.height);

  // The data lines run around the parts, from the sensor to the connector.
  ctx.strokeStyle = "#0a3f6e";
  ctx.lineWidth = 0.2 * S;
  for (const side of [-1, 1])
    for (let i = 0; i < 9; i++) {
      const x = side * (13 + i * 0.42 + 2), y = 72 - i * 0.3;
      ctx.beginPath();
      ctx.moveTo(X(side * 9), Y(y + 6));
      ctx.lineTo(X(x), Y(y));
      ctx.lineTo(X(x), Y(34 - i * 0.4));
      ctx.lineTo(X(side * (8 + i * 1.1)), Y(29.5));
      ctx.stroke();
    }

  const disc = (x: number, y: number, r: number, color: string) => {
    ctx.fillStyle = color;
    ctx.beginPath();
    ctx.arc(X(x), Y(y), r * S, 0, Math.PI * 2);
    ctx.fill();
  };
  for (const [x, y] of SCREWS) disc(x, y, 3.2, "#c9a04e"), disc(x, y + (y > 50 ? -6.2 : -4.8), 0.9, "#8c7a45");
  for (let i = 0; i < 20; i++)
    for (const y of [24.4, 27]) disc(pin(i), y, 0.85, "#c9a04e"), disc(pin(i), y, 0.45, "#7f8a90");
  if (back) return texture(node);

  ctx.fillStyle = ctx.strokeStyle = "#eef3f7";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  const text = (t: string, x: number, y: number, size: number, turn = 0, style = "600") => {
    ctx.save();
    ctx.translate(X(x), Y(y));
    ctx.rotate(-turn);
    ctx.font = `${style} ${size * 1.3 * S}px "Arial Narrow", Arial, sans-serif`;
    ctx.fillText(t, 0, 0);
    ctx.restore();
  };
  text("TRDB-D5M", 0, 40.2, 3.4, 0, "italic 700");
  text("40", -26, 11.2, 1.4), text("2", 25.6, 11.2, 1.4);
  text("REG2", -14.6, 48.9, 1.1), text("REG1", -0.6, 48.9, 1.1);
  // Names of the pins, from pin 39/40 on the left to pin 1/2 on the right
  const odd = "NC NC NC NC NC VCC33 SCLK FVAL STROBE NC XCLKIN NC D1 D3 NC D5 D7 D9 NC PIXCLK".split(" ");
  const even = "NC NC NC NC NC GND NC SDATA LVAL TRIGGER RESETn NC D0 D2 GND D4 D6 D8 D10 D11".split(" ");
  ctx.textAlign = "right";
  odd.forEach((name, i) => text(name, pin(i), 22.6, 0.95, Math.PI / 2));
  ctx.textAlign = "left";
  even.forEach((name, i) => text(name, pin(i), 28.8, 0.95, Math.PI / 2));
  ctx.lineWidth = 0.15 * S;
  const frame = (x: number, y: number, w: number, h: number) => ctx.strokeRect(X(x - w / 2), Y(y + h / 2), w * S, h * S);
  for (const x of [-3.7, 9.7]) frame(x, 50.5, 4.8, 2.6), frame(x, 47.4, 4.8, 2.6);
  frame(0.1, 33.6, 5, 2.6);
  return texture(node);
}

/** A clear plate with polished edges, as an outline that stands at depth z. */
function plate(parent: THREE.Object3D, y0: number, y1: number, z: number, depth: number, openings: THREE.Path[] = []) {
  const w = 30, r = 1.4, s = new THREE.Shape();
  s.moveTo(-w + r, y0).lineTo(w - r, y0).absarc(w - r, y0 + r, r, -Math.PI / 2, 0, false);
  s.lineTo(w, y1 - r).absarc(w - r, y1 - r, r, 0, Math.PI / 2, false);
  s.lineTo(-w + r, y1).absarc(-w + r, y1 - r, r, Math.PI / 2, Math.PI, false);
  s.lineTo(-w, y0 + r).absarc(-w + r, y0 + r, r, Math.PI, Math.PI * 1.5, false);
  s.holes.push(...openings);
  const shape = new THREE.ExtrudeGeometry(s, { depth, bevelEnabled: false, curveSegments: 10 });
  const mesh = new THREE.Mesh(shape, [
    new THREE.MeshPhysicalMaterial({ color: 0xf4faff, roughness: 0.06, transparent: true, opacity: 0.1, depthWrite: false }),
    new THREE.MeshPhysicalMaterial({ color: 0xe8f4ff, roughness: 0.2, transparent: true, opacity: 0.38, depthWrite: false, side: THREE.DoubleSide }),
  ]);
  mesh.position.z = z;
  const edges = new THREE.LineSegments(new THREE.EdgesGeometry(shape, 40), new THREE.LineBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.55 }));
  edges.position.z = z;
  parent.add(mesh, edges);
}

const opening = ([x, y, w, h]: number[]) =>
  new THREE.Path().moveTo(x - w / 2, y - h / 2).lineTo(x - w / 2, y + h / 2).lineTo(x + w / 2, y + h / 2).lineTo(x + w / 2, y - h / 2).closePath() as THREE.Path;
const round = (x: number, y: number, r: number) => new THREE.Path().absarc(x, y, r, 0, Math.PI * 2, true);

export function buildCameraD5M() {
  const group = new THREE.Group();
  const [lx, ly] = LENS;

  // Circuit board
  const edge = plastic(0x0b3a60, 0.6), side = (back: boolean) => new THREE.MeshStandardMaterial({ map: drawFront(back), roughness: 0.45 });
  box(group, [edge, edge, edge, edge, side(false), side(true)], [WIDTH, HIGH - LOW, 2 * FRONT], [0, (HIGH + LOW) / 2, -FRONT]);

  // Connector for the GPIO header, soldered to both sides of the board's edge
  box(group, M.black, [51.4, LOW, 5.08], [0, LOW / 2, -2.54]);
  const pins: { at: Vec3; size: Vec3 }[] = [];
  for (let i = 0; i < 20; i++) for (const s of [-1, 1]) pins.push({ at: [pin(i), 10.4, s * 1.1], size: [0.7, 4, 0.5] });
  boxes(group, M.silver, pins);

  // Sensor holder with the lens
  box(group, M.black, [20.8, 20.8, 6.4], [lx, ly, FRONT]);
  for (const s of [-1, 1]) {
    cylinder(group, M.black, 2.9, 3, [lx + s * 10.6, ly, FRONT + 4.2]);
    cylinder(group, M.dark, 0.9, 0.1, [lx + s * 11.2, ly, FRONT + 5.72]);
  }
  cylinder(group, M.steel, 7.1, 2.4, [lx, ly, FRONT + 7.2], "z", 48);
  cylinder(group, M.black, 7.5, 5.4, [lx, ly, FRONT + 11], "z", 48);
  const ribs = Array.from({ length: 60 }, (_, i) => (i * Math.PI) / 30);
  boxes(group, M.chip, ribs.map((a) => ({ at: [lx + Math.cos(a) * 7.5, ly + Math.sin(a) * 7.5, FRONT + 11] as Vec3, size: [0.4, 0.4, 5] as Vec3, turn: a })));
  cylinder(group, M.grey, 6.9, 0.1, [lx, ly, FRONT + 13.72], "z", 48);
  cylinder(group, M.dark, 2.1, 0.1, [lx, ly, FRONT + 13.78], "z", 32);
  cylinder(group, new THREE.MeshPhysicalMaterial({ color: 0x27348f, roughness: 0.05, clearcoat: 1 }), 1.3, 0.1, [lx, ly, FRONT + 13.84], "z", 32);

  // Two regulators with their capacitors, and C5
  const parts: { at: Vec3; size: Vec3; color: number }[] = [];
  const part = (x: number, y: number, w: number, h: number, color: number, height = 1) => {
    parts.push({ at: [x, y, FRONT + height / 2], size: [w * 0.56, h, height], color });
    for (const s of [-1, 1]) parts.push({ at: [x + s * w * 0.39, y, FRONT + height / 2], size: [w * 0.22, h * 1.02, height * 1.02], color: COLOR.silver });
  };
  for (const x of [-9, 4.3]) {
    chip(group, ["1963A", "3.3 V"], [4.9, 3.9, 1.5], [x, 48.7, FRONT], { sides: "ns", count: 4, reach: 1.1 });
    part(x + 5.3, 50.5, 3.6, 1.8, COLOR.cap, 1.4), part(x + 5.3, 47.4, 3.6, 1.8, COLOR.cap, 1.4);
    for (const dx of [-1.2, 1.7, 5.1]) part(x + dx, 53.6, 1.9, 1, dx > 5 ? COLOR.cap : COLOR.resistor, 0.6);
  }
  part(0.1, 33.6, 3.6, 1.8, COLOR.cap, 1.4);
  boxes(group, new THREE.MeshStandardMaterial({ roughness: 0.5 }), parts);

  // Clear plates on both sides, held by four screws
  const ears = new THREE.Path().moveTo(lx - 10.6, ly - 10.6).lineTo(lx - 10.6, ly - 3.2).absarc(lx - 10.8, ly, 3.2, -Math.PI / 2, Math.PI / 2, true) as THREE.Path;
  ears.lineTo(lx - 10.6, ly + 10.6).lineTo(lx + 10.6, ly + 10.6).lineTo(lx + 10.6, ly + 3.2).absarc(lx + 10.8, ly, 3.2, Math.PI / 2, -Math.PI / 2, true);
  ears.lineTo(lx + 10.6, ly - 10.6).closePath();
  plate(group, 13.3, 86.1, FRONT, 5, [ears, opening(REGULATORS), opening(CAPACITOR), opening(HEADER), ...SCREWS.map(([x, y]) => round(x, y, 1.6))]);
  plate(group, 0, 86.1, -5.4, 2, SCREWS.map(([x, y]) => round(x, y, 1.6)));
  for (const [x, y] of SCREWS) {
    cylinder(group, M.gold, 2.4, 2.6, [x, y, -2.1], "z", 20);
    cylinder(group, M.silver, 1.5, 12, [x, y, 0.4]);
    for (const [z, h] of [[FRONT + 6, 2], [-6.2, 1.6]]) cylinder(group, M.silver, 2.6, h, [x, y, z], "z", 20);
    for (const turn of [0, Math.PI / 2]) box(group, M.dark, [2.6, 0.5, 0.1], [x, y, FRONT + 6.98]).rotation.z = turn;
  }
  return group;
}
