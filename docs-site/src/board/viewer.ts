// Shows the model of the board (model.ts) in a canvas: camera, labels, mouse
// and touch. What the board does comes from panel.ts.

import * as THREE from "three";
import { OrbitControls } from "three/examples/jsm/controls/OrbitControls.js";
import { RoomEnvironment } from "three/examples/jsm/environments/RoomEnvironment.js";
import { buildModel, CENTRE, KEYS, PARTS, type Cable, type Key, type Part } from "./model";

const still = matchMedia("(prefers-reduced-motion: reduce)");
const ease = (t: number) => 1 - (1 - t) ** 3;

export type Handlers = {
  /** A button of the model is held down or let go. */
  key(key: Key, down: boolean): void;
  /** A switch was clicked: SW0 … SW3, MSEL0 … MSEL5. */
  toggle(name: string): void;
};

export class Viewer {
  readonly model = buildModel();
  private renderer: THREE.WebGLRenderer;
  private scene = new THREE.Scene();
  private camera = new THREE.PerspectiveCamera(28, 1, 10, 1500);
  private orbit: OrbitControls;
  private labels = new Map<string, HTMLElement>();
  private tip: HTMLElement;
  private dirty = true;
  private visible = true;
  private last = 0;
  private flight?: { start: number; from: number[]; to: number[] };
  private plugs = new Map<Cable, { at: number; goal: number }>();
  private held?: Key;
  private ray = new THREE.Raycaster();
  private frame = { look: [] as string[], below: false, turn: 0 };
  private stop = new AbortController();
  /** Called before each picture with the ms since the last one. */
  onTick?: (ms: number) => void;

  constructor(private stage: HTMLElement, private canvas: HTMLCanvasElement, private handlers: Handlers) {
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: "low-power" });
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 0.92;
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.PCFShadowMap;
    this.renderer.shadowMap.autoUpdate = false;

    const environment = new THREE.PMREMGenerator(this.renderer);
    this.scene.environment = environment.fromScene(new RoomEnvironment(), 0.04).texture;
    this.scene.environmentIntensity = 0.75;
    environment.dispose();
    for (const [x, y, z, power, shadow] of [[-60, 150, 70, 2.1, 1], [70, -140, -60, 1.6, 0]]) {
      const light = new THREE.DirectionalLight(0xffffff, power);
      light.position.set(x, y, z);
      if (shadow) {
        light.castShadow = true;
        light.shadow.mapSize.set(2048, 2048);
        Object.assign(light.shadow.camera, { left: -75, right: 75, top: 65, bottom: -65, near: 20, far: 320 });
        light.shadow.bias = -0.0006;
        light.shadow.normalBias = 0.15;
      }
      this.scene.add(light);
    }

    // Model: x right, y up, z towards the viewer. Scene: y is up from the table.
    this.model.group.rotation.x = -Math.PI / 2;
    this.model.group.position.set(-CENTRE[0], 0, CENTRE[1]);
    this.scene.add(this.model.group);
    this.scene.updateMatrixWorld(true);
    this.renderer.shadowMap.needsUpdate = true;

    this.orbit = new OrbitControls(this.camera, canvas);
    Object.assign(this.orbit, { minDistance: 45, maxDistance: 420, enablePan: false, enableDamping: false, rotateSpeed: 0.7 });
    this.orbit.addEventListener("change", () => (this.dirty = true));
    this.orbit.addEventListener("start", () => (this.flight = undefined));

    this.tip = document.createElement("div");
    this.tip.className = "bd-tip";
    this.tip.hidden = true;
    stage.append(this.tip);

    this.listen();
    const size = new ResizeObserver(() => this.resize());
    size.observe(stage);
    const seen = new IntersectionObserver(([entry]) => (this.visible = entry.isIntersecting));
    seen.observe(stage);
    this.stop.signal.addEventListener("abort", () => (size.disconnect(), seen.disconnect()));
    this.resize();
    this.fly(this.view(), 0);
    this.renderer.setAnimationLoop((now) => this.tick(now));
  }

  // ── What the board looks like ────────────────────────────────────────────

  /** The model has changed: draw it again. */
  touch(shadows = false) {
    this.dirty = true;
    if (shadows) this.renderer.shadowMap.needsUpdate = true;
  }

  plug(cables: Cable[]) {
    for (const cable of Object.keys(this.model.cables) as Cable[]) {
      const goal = cables.includes(cable) ? 1 : 0;
      const plug = this.plugs.get(cable) ?? { at: 0, goal: 0 };
      plug.goal = goal;
      if (still.matches) plug.at = goal;
      this.plugs.set(cable, plug);
      this.place(cable, plug.at);
    }
  }

  private place(cable: Cable, at: number) {
    const { object, from } = this.model.cables[cable];
    object.visible = at > 0.001;
    object.position.copy(from).multiplyScalar(1 - ease(at));
    this.touch(true);
  }

  /** Labels these parts and turns the board so that they can be seen. */
  show(look: string[], below = false, turn = 0) {
    this.frame = { look, below, turn };
    for (const [id, label] of this.labels) if (!look.includes(id)) (label.remove(), this.labels.delete(id));
    for (const part of PARTS)
      if (look.includes(part.id) && !this.labels.has(part.id)) {
        const label = document.createElement("div");
        label.className = "bd-label";
        label.textContent = part.name;
        this.stage.append(label);
        this.labels.set(part.id, label);
      }
    this.fly(this.view());
  }

  /** Turn to the other side. */
  flip() {
    this.frame.below = !this.frame.below;
    this.fly(this.view(true));
  }

  // ── Camera ───────────────────────────────────────────────────────────────

  /** Target, distance and angles that show the parts of interest. */
  private view(whole = false): number[] {
    const { look, below } = this.frame;
    const parts = whole ? [] : PARTS.filter((p) => look.includes(p.id));
    if (parts.some((p) => p.plugged)) return this.around(parts);
    let [x0, x1, y0, y1] = [-22, 122, -8, 70];
    if (parts.length) {
      x0 = Math.min(...parts.map((p) => p.at[0] - p.size[0] / 2)) - 12;
      x1 = Math.max(...parts.map((p) => p.at[0] + p.size[0] / 2)) + 12;
      y0 = Math.min(...parts.map((p) => p.at[1] - p.size[1] / 2)) - 9;
      y1 = Math.max(...parts.map((p) => p.at[1] + p.size[1] / 2)) + 9;
    }
    // Never so close that one cannot tell where on the board it is
    const width = Math.max(x1 - x0, 62), height = Math.max(y1 - y0, 36);
    const within = (middle: number, size: number, low: number, high: number) =>
      size > high - low ? (low + high) / 2 : Math.min(Math.max(middle, low + size / 2), high - size / 2);
    const x = within((x0 + x1) / 2, width, -16, 116), y = within((y0 + y1) / 2, height, -10, 72);
    const tilt = below ? Math.PI - 0.42 : 0.5;
    const half = Math.tan((this.camera.fov * Math.PI) / 360);
    const distance = Math.max((height * 1.05) / 2 / half, width / 2 / half / this.camera.aspect) + 8;
    return [x - CENTRE[0], 0, CENTRE[1] - y, distance, tilt, below ? Math.PI : 0];
  }

  /** The same for parts that stand up from the board, seen from the side. */
  private around(parts: typeof PARTS): number[] {
    const area = new THREE.Box3();
    for (const { at: [x, y, z], size: [w, d, h] } of [...parts, ...PARTS.filter((p) => p.id === "soc")])
      area.union(new THREE.Box3(new THREE.Vector3(x - w / 2, y - d / 2, z - h), new THREE.Vector3(x + w / 2, y + d / 2, z)));
    area.expandByVector(new THREE.Vector3(8, 4, 5)).applyMatrix4(this.model.group.matrixWorld);
    const target = area.getCenter(new THREE.Vector3()), theta = (this.frame.turn * Math.PI) / 180, phi = 1.12;
    const back = new THREE.Vector3().setFromSphericalCoords(1, phi, theta);
    const right = new THREE.Vector3(0, 1, 0).cross(back).normalize(), up = back.clone().cross(right);
    const v = Math.tan((this.camera.fov * Math.PI) / 360), u = v * this.camera.aspect;
    let distance = 0;
    for (let i = 0; i < 8; i++) {
      const corner = new THREE.Vector3(...(["x", "y", "z"] as const).map((axis, k) => ((i >> k) & 1 ? area.max : area.min)[axis])).sub(target);
      distance = Math.max(distance, corner.dot(back) + Math.max(Math.abs(corner.dot(right)) / u, Math.abs(corner.dot(up)) / v));
    }
    return [...target.toArray(), distance, phi, theta];
  }

  private pose(): number[] {
    const s = new THREE.Spherical().setFromVector3(this.camera.position.clone().sub(this.orbit.target));
    return [...this.orbit.target.toArray(), s.radius, s.phi, s.theta];
  }

  private set([x, y, z, radius, phi, theta]: number[]) {
    this.orbit.target.set(x, y, z);
    this.camera.position.setFromSpherical(new THREE.Spherical(radius, phi, theta)).add(this.orbit.target);
    this.orbit.update();
    this.dirty = true;
  }

  private fly(to: number[], time = 900) {
    if (!time || still.matches) {
      this.flight = undefined;
      return this.set(to);
    }
    const from = this.pose();
    from[5] += Math.round((to[5] - from[5]) / (2 * Math.PI)) * 2 * Math.PI; // the short way round
    this.flight = { start: performance.now(), from, to };
  }

  private resize() {
    const { clientWidth: w, clientHeight: h } = this.stage;
    if (!w || !h) return;
    this.renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    this.fly(this.view(), 0);
  }

  // ── Mouse and touch ──────────────────────────────────────────────────────

  private hit(e: PointerEvent, objects: THREE.Object3D[]) {
    const r = this.canvas.getBoundingClientRect();
    this.ray.setFromCamera(new THREE.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, 1 - ((e.clientY - r.top) / r.height) * 2), this.camera);
    return this.ray.intersectObjects(objects, false)[0];
  }

  private listen() {
    const on = { signal: this.stop.signal };
    // Before OrbitControls sees it: holding a button must not turn the board.
    this.stage.addEventListener("pointerdown", (e) => {
      if (e.target !== this.canvas) return;
      const control = this.hit(e, this.model.controls)?.object.userData.control as string | undefined;
      if (!control || this.camera.position.y < 0) return;
      e.stopPropagation();
      if ((KEYS as readonly string[]).includes(control)) {
        this.held = control as Key;
        this.canvas.setPointerCapture(e.pointerId);
        this.handlers.key(this.held, true);
      } else this.handlers.toggle(control);
    }, { ...on, capture: true });
    for (const name of ["pointerup", "pointercancel"] as const)
      this.canvas.addEventListener(name, () => {
        if (this.held) this.handlers.key(this.held, false);
        this.held = undefined;
      }, on);
    this.canvas.addEventListener("pointermove", (e) => {
      if (e.buttons || e.pointerType === "touch") return void (this.tip.hidden = true);
      const targets = this.model.targets.filter(({ userData: { part } }) => !part.plugged || this.plugs.get(part.plugged)?.goal);
      const part = this.hit(e, targets)?.object.userData.part as Part | undefined;
      this.canvas.style.cursor = this.hit(e, this.model.controls) ? "pointer" : "";
      this.tip.hidden = !part;
      if (!part) return;
      this.tip.replaceChildren(Object.assign(document.createElement("strong"), { textContent: part.name }), part.what);
      const r = this.stage.getBoundingClientRect();
      const x = Math.min(Math.max(e.clientX - r.left, this.tip.offsetWidth / 2 + 4), r.width - this.tip.offsetWidth / 2 - 4);
      this.tip.style.transform = `translate(calc(${x}px - 50%), ${Math.max(e.clientY - r.top - this.tip.offsetHeight - 14, 2)}px)`;
    }, on);
    this.canvas.addEventListener("pointerleave", () => (this.tip.hidden = true), on);
  }

  // ── Drawing ──────────────────────────────────────────────────────────────

  private tick(now: number) {
    const ms = Math.min(now - this.last, 100);
    this.last = now;
    if (!this.visible || document.hidden) return;
    this.onTick?.(ms);
    if (this.flight) {
      const { start, from, to } = this.flight, t = Math.min((performance.now() - start) / 900, 1);
      const k = t < 0.5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2;
      this.set(from.map((v, i) => v + (to[i] - v) * k));
      if (t === 1) this.flight = undefined;
    }
    for (const [cable, plug] of this.plugs)
      if (plug.at !== plug.goal) {
        plug.at += Math.sign(plug.goal - plug.at) * Math.min(ms / 650, Math.abs(plug.goal - plug.at));
        this.place(cable, plug.at);
      }
    if (!this.dirty) return;
    this.dirty = false;
    this.renderer.render(this.scene, this.camera);
    this.placeLabels();
  }

  private placeLabels() {
    const { clientWidth: w, clientHeight: h } = this.stage;
    const under = this.camera.position.y < 0, taken: [number, number, number][] = [];
    for (const [id, label] of this.labels) {
      const part = PARTS.find((p) => p.id === id)!;
      // At the far edge, so that the label does not cover the part.
      const [px, py, pz] = part.at, far = part.below ? 0 : part.size[1] / 2;
      const p = this.model.group.localToWorld(new THREE.Vector3(px, py + far, pz)).project(this.camera);
      const inside = Math.abs(p.x) < 1.05 && Math.abs(p.y) < 1.05;
      label.hidden = !inside || under !== Boolean(part.below);
      if (label.hidden) continue;
      const half = label.offsetWidth / 2;
      const x = Math.min(Math.max(((p.x + 1) / 2) * w, half + 4), w - half - 4);
      let y = Math.min(Math.max(((1 - p.y) / 2) * h - 30, 2), h - 26);
      // Two labels at the same place: the later one moves up.
      while (taken.some(([a, b, c]) => Math.abs(a - x) < half + c + 4 && Math.abs(b - y) < 22) && y > 2) y -= 6;
      taken.push([x, y, half]);
      label.style.transform = `translate(calc(${x}px - 50%), ${y}px)`;
    }
  }

  /** For pictures: draw now, whatever is on the way arrives at once. */
  settle() {
    this.flight = undefined;
    for (const [cable, plug] of this.plugs) this.place(cable, (plug.at = plug.goal));
    this.set(this.view());
  }

  dispose() {
    this.stop.abort();
    this.renderer.setAnimationLoop(null);
    this.orbit.dispose();
    this.model.dispose();
    this.renderer.dispose();
  }
}
