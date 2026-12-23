// The shapes and materials that the models of the boards consist of
// (model.ts, camera-d5m.ts). Lengths are in mm.

import * as THREE from "three";

export const COLOR = {
  mask: "#0a2f55", maskLight: "#0f426f", gold: 0xd8aa4a, silver: 0xc9ccd1, steel: 0xaab0b8,
  black: 0x17181b, chip: 0x212326, cap: 0xb08c62, resistor: 0x1c1d20, inductor: 0x55585e, white: 0xf2f2ee,
};

export const metal = (color: number, roughness = 0.35) => new THREE.MeshStandardMaterial({ color, metalness: 0.9, roughness });
export const plastic = (color: number, roughness = 0.6) => new THREE.MeshStandardMaterial({ color, metalness: 0, roughness });

export const M = {
  gold: metal(COLOR.gold), silver: metal(COLOR.silver), steel: metal(COLOR.steel, 0.42),
  black: plastic(COLOR.black), chip: plastic(COLOR.chip, 0.75), dark: plastic(0x050506, 0.9), white: plastic(COLOR.white, 0.5),
  grey: plastic(0x3a3d42), button: plastic(0x3a3b40, 0.5),
  cable: plastic(0x26282d, 0.75), network: plastic(0x2a7de1, 0.6), clear: new THREE.MeshPhysicalMaterial({ color: 0xffffff, roughness: 0.1, transparent: true, opacity: 0.4 }),
};

export type Vec3 = [number, number, number];
export const UNIT = new THREE.BoxGeometry(1, 1, 1);

/** A box of w × d × h that stands on height z. */
export function box(parent: THREE.Object3D, material: THREE.Material | THREE.Material[], [w, d, h]: Vec3, [x, y, z]: Vec3) {
  const mesh = new THREE.Mesh(UNIT, material);
  mesh.scale.set(w, d, h);
  mesh.position.set(x, y, z + h / 2);
  mesh.castShadow = mesh.receiveShadow = true;
  parent.add(mesh);
  return mesh;
}

/** A cylinder along the given axis, centred at the position. */
export function cylinder(parent: THREE.Object3D, material: THREE.Material, r: number, length: number, at: Vec3, axis: "x" | "y" | "z" = "z", segments = 24) {
  const mesh = new THREE.Mesh(new THREE.CylinderGeometry(r, r, length, segments), material);
  if (axis === "x") mesh.rotation.z = Math.PI / 2;
  if (axis === "z") mesh.rotation.x = Math.PI / 2;
  mesh.position.set(...at);
  mesh.castShadow = true;
  parent.add(mesh);
  return mesh;
}

/** Many equal boxes in one draw call. Each: x, y, z of the centre, w, d, h, angle. */
export function boxes(parent: THREE.Object3D, material: THREE.Material, items: { at: Vec3; size: Vec3; turn?: number; color?: number }[]) {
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

export function canvas(w: number, h: number) {
  const node = document.createElement("canvas");
  node.width = w;
  node.height = h;
  const ctx = node.getContext("2d")!;
  return { node, ctx };
}

export function texture(node: HTMLCanvasElement) {
  const t = new THREE.CanvasTexture(node);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = 8;
  return t;
}

/** A chip with text on it, and with legs on the sides that are named. */
export function chip(parent: THREE.Object3D, lines: string[], [w, d, h]: Vec3, [x, y, z]: Vec3, legs: { sides: string; count: number; reach?: number } | null = null, color = "#26282b", ink = "#b9bcc0") {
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
