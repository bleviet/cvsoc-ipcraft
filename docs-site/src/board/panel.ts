// The board beside the text: shows what the DE10-Nano looks like at the step
// that is on the screen. The LEDs come from a simulated program (programs.ts),
// or, in the workbench, from the real board (../../../workbench/board_link.py).
//
// Places in the page, written by scripts/prepare-content.mjs:
//   [data-step]    a step of the tutorial; the panel follows them
//   .bd-here       the reference page: the board in the text, with everything

import type { Cable, Key } from "./model";
import { PROGRAMS, type Program } from "./programs";
import { sceneFor, type Scene } from "./scenes";
import type { Viewer } from "./viewer";

type Live = {
  state: "off" | "starting" | "on" | "paused" | "error";
  message?: string;
  buttons: boolean;
  configured?: boolean;
  leds?: number;
  keys?: boolean[];
  switches?: boolean[];
};
type StepState = { id: string; title: string; status: string; command?: string };

const pageId = location.pathname.replace(/^.*?(?=(?:tutorials|reference|howto|explanation)\/)/, "").replace(/\/(index\.html)?$/, "");
/** ON is 0: MSEL[4:0] = 01010, the ARM cores load the FPGA. */
const LINUX_MSEL = [true, false, true, false, true, false];
const KEY_NAMES: [Key, string][] = [["KEY1", "KEY1"], ["KEY0", "KEY0"], ["KEY2", "HPS_KEY"]];

function el<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Record<string, string> = {}, ...children: (Node | string)[]) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  node.append(...children);
  return node;
}
const button = (label: string, name = "bd-button") => el("button", { type: "button", class: name }, label);
const remember = {
  get: (key: string) => { try { return localStorage.getItem(key); } catch { return null; } },
  set: (key: string, value: string) => { try { localStorage.setItem(key, value); } catch { /* private mode */ } },
};

class Panel {
  viewer?: Viewer;
  scene: Scene;
  step?: string;
  steps = new Map<string, StepState>();
  program?: Program;
  playing = !matchMedia("(prefers-reduced-motion: reduce)").matches;
  switches = [false, false, false, false];
  msel = [...LINUX_MSEL];
  held = new Set<Key>();
  live: Live = { state: "off", buttons: false };
  events?: EventSource;
  time = 0;
  shownLeds = -1;

  canvas = el("canvas", { class: "bd-canvas", tabindex: "-1" });
  stage = el("div", { class: "bd-stage" }, this.canvas);
  mode = el("span", { class: "bd-mode" });
  title = el("p", { class: "bd-step" });
  text = el("p", { class: "bd-text", "aria-live": "polite" });
  note = el("p", { class: "bd-note", role: "status" });
  leds = el("span", { class: "bd-leds", role: "img" }, ...Array.from({ length: 8 }, () => el("i")));
  value = el("code", { class: "bd-value" });
  play = button("Pause");
  flip = button("Turn");
  size = button("Enlarge");
  close = button("×");
  keys = new Map<Key, HTMLButtonElement>();
  toggles = new Map<string, HTMLInputElement>();
  connect = button("Connect to your board", "bd-button bd-connect");
  keyRow = el("div", { class: "bd-keys", role: "group", "aria-label": "Buttons of the board" });
  root: HTMLElement;

  constructor(private inPage: HTMLElement | null, private workbench: boolean) {
    this.scene = sceneFor(pageId) ?? { text: "", cables: [] };
    for (const [key, name] of KEY_NAMES) {
      const b = button(name, "bd-key");
      this.keys.set(key, b);
      this.keyRow.append(b);
      const down = () => this.key(key, true), up = () => this.key(key, false);
      b.addEventListener("pointerdown", (e) => (b.setPointerCapture(e.pointerId), down()));
      for (const end of ["pointerup", "pointercancel", "blur"]) b.addEventListener(end, up);
      b.addEventListener("keydown", (e) => [" ", "Enter"].includes(e.key) && (e.preventDefault(), e.repeat || down()));
      b.addEventListener("keyup", (e) => [" ", "Enter"].includes(e.key) && up());
    }
    const box = (name: string, label: string) => {
      const input = el("input", { type: "checkbox", role: "switch" });
      input.addEventListener("change", () => this.toggle(name));
      this.toggles.set(name, input);
      return el("label", {}, input, label);
    };
    const switches = el("details", { class: "bd-switches" }, el("summary", {}, "Switches"),
      el("fieldset", {}, el("legend", {}, "Slide switches, on is up"), ...[3, 2, 1, 0].map((n) => box(`SW${n}`, `SW${n}`)),
        el("p", {}, "The designs of these tutorials do not read them.")),
      el("fieldset", {}, el("legend", {}, "SW10, on means 0"), ...[0, 1, 2, 3, 4].map((n) => box(`MSEL${n}`, `${n + 1}`)),
        el("p", {}, "MSEL0 to MSEL4: they say how the FPGA gets its design. Linux needs 1, 3 and 5 on. Programming over USB works with every setting.")));

    this.root = el("section", { class: "bd not-content", "aria-label": "The board at this step" },
      el("div", { class: "bd-head" }, el("strong", {}, "Board"), this.mode, el("span", { class: "bd-space" }), this.flip, this.size, this.close),
      this.stage,
      el("div", { class: "bd-body" },
        el("div", { class: "bd-row" }, this.leds, this.value, this.play),
        this.title, this.text, this.keyRow, switches, this.note, ...(workbench ? [this.connect] : [])));

    this.close.setAttribute("aria-label", "Close the board");
    this.play.addEventListener("click", () => this.setPlaying(!this.playing));
    this.flip.addEventListener("click", () => this.viewer?.flip());
    this.size.addEventListener("click", () => this.enlarge(!this.root.classList.contains("bd-large")));
    this.connect.addEventListener("click", () => this.setLive(["off", "error"].includes(this.live.state)));
    document.addEventListener("keydown", (e) => e.key === "Escape" && this.root.classList.contains("bd-large") && this.enlarge(false));
    this.setPlaying(this.playing);
  }

  /** Load three.js and build the model, the first time that the board is visible. */
  async open() {
    if (this.viewer || this.root.classList.contains("bd-failed")) return;
    this.root.classList.add("bd-loading");
    try {
      const { Viewer } = await import("./viewer");
      this.viewer = new Viewer(this.stage, this.canvas, { key: (k, down) => this.key(k, down), toggle: (name) => this.toggle(name) });
      this.viewer.onTick = (ms) => this.tick(ms);
    } catch {
      // No WebGL: the text, the LEDs and the buttons still work.
      this.root.classList.add("bd-failed");
      this.stage.replaceChildren(el("p", {}, "This browser cannot show 3D graphics."));
      let last = performance.now();
      setInterval(() => (this.tick(performance.now() - last), (last = performance.now())), 50);
    }
    this.root.classList.remove("bd-loading");
    this.show(this.step, true);
  }

  shutdown() {
    if (this.events) this.setLive(false);
    this.viewer?.dispose();
    this.viewer = undefined;
    // A canvas that has lost its context cannot be used again.
    const fresh = this.canvas.cloneNode() as HTMLCanvasElement;
    this.canvas.replaceWith(fresh);
    this.canvas = fresh;
  }

  // ── The step on the screen ───────────────────────────────────────────────

  show(step: string | undefined, again = false) {
    if (step === this.step && !again) return;
    const before = this.scene;
    this.step = step;
    this.scene = sceneFor(pageId, step) ?? this.scene;
    if (before.program !== this.scene.program || !this.program || again) this.start();
    this.refresh(true);
  }

  start() {
    this.program = this.scene.program && PROGRAMS[this.scene.program]();
    this.held.clear();
  }

  get isLive() {
    return this.live.state === "on";
  }
  /** Linux can only load the FPGA with the right setting of SW10. */
  get wrongMsel() {
    return Boolean(this.scene.linux) && this.msel.slice(0, 5).some((on, i) => on !== LINUX_MSEL[i]);
  }
  get configured() {
    return this.isLive ? Boolean(this.live.configured) : Boolean(this.scene.configured) && !this.wrongMsel;
  }

  refresh(move = false) {
    const { scene, viewer, live, isLive } = this;
    const state = this.step ? this.steps.get(this.step) : undefined;
    const title = state?.title ?? document.querySelector<HTMLElement>(`[data-step="${this.step}"]`)?.dataset.title ?? "";
    this.title.textContent = title;
    this.title.hidden = !title;
    const text = this.wrongMsel && !isLive
      ? "With this setting of SW10 Linux cannot load the FPGA: CONF_DONE and the LEDs stay off. Set the levers 1, 3 and 5 to ON, 2 and 4 to OFF."
      : scene.text;
    if (this.text.textContent !== text) this.text.textContent = text;

    this.root.dataset.live = live.state;
    this.mode.textContent = isLive ? "Live" : "Simulation";
    this.mode.title = isLive ? "The LEDs and buttons of your board, read over the USB cable" : "What you will see, calculated in the browser";
    this.connect.textContent = ["off", "error"].includes(live.state) ? "Connect to your board" : "Disconnect";
    const dark = isLive && !live.configured ? " The FPGA has no design yet." : "";
    this.note.textContent = {
      off: "",
      starting: "Connecting to your board. This sometimes takes half a minute.",
      on: live.buttons
        ? `These are the LEDs of your board. The buttons here press its buttons.${dark}`
        : `These are the LEDs of your board.${dark}${scene.program && PROGRAMS[scene.program]().keys ? " Press the buttons on the board itself: this design has no virtual ones." : ""}`,
      paused: `Simulation, because the USB cable is in use: ${live.message}`,
      error: live.message ?? "",
    }[live.state];
    this.note.hidden = !this.note.textContent;

    const keys = isLive ? (live.buttons ? { KEY0: "", KEY1: "" } : {}) : (!this.wrongMsel && this.program?.keys) || {};
    this.keyRow.hidden = !Object.keys(keys).length;
    for (const [key, b] of this.keys) {
      b.hidden = !(key in keys);
      b.title = (keys as Record<string, string>)[key] ? `${b.textContent} ${(keys as Record<string, string>)[key]}` : "";
    }
    this.play.hidden = isLive || !scene.program || this.wrongMsel;
    for (const [name, input] of this.toggles) {
      const n = Number(name.at(-1));
      input.checked = name.startsWith("SW") ? this.switches[n] : this.msel[n];
      input.disabled = isLive && name.startsWith("SW");
    }

    if (!viewer) return this.drawLeds();
    const { model } = viewer;
    const cables = new Set<Cable>(scene.cables);
    if (isLive) cables.add("power").add("usb");
    viewer.plug([...cables]);
    if (move) viewer.show(scene.look ?? [], scene.below, scene.turn);
    this.switches.forEach((up, n) => model.setSwitch(n, up));
    this.msel.forEach((on, n) => model.setLever(n, on));
    model.setIndicator("power", cables.has("power"));
    model.setIndicator("configured", this.configured && cables.has("power"));
    for (const key of ["KEY0", "KEY1", "KEY2"] as const) model.setKey(key, this.held.has(key) || Boolean(isLive && live.keys?.[Number(key[3])]));
    this.drawLeds();
    viewer.touch(true);
  }

  drawLeds() {
    const leds = this.isLive ? this.live.leds ?? 0 : this.configured || this.scene.computer ? this.program?.leds ?? 0 : 0;
    if (leds === this.shownLeds) return;
    this.shownLeds = leds;
    [...this.leds.children].forEach((dot, i) => dot.toggleAttribute("data-on", Boolean((leds >> (7 - i)) & 1)));
    this.value.textContent = `0x${leds.toString(16).toUpperCase().padStart(2, "0")}`;
    this.leds.setAttribute("aria-label", `LED7 to LED0: ${leds.toString(2).padStart(8, "0")}`);
    this.viewer?.model.setLeds(leds);
    this.viewer?.touch();
  }

  tick(ms: number) {
    if (!this.isLive && this.playing) this.program?.step(ms);
    this.drawLeds();
    const busy = this.scene.busy ?? (this.steps.get(this.step ?? "")?.status === "running" && this.scene.cables.includes("usb") ? "jtag" : undefined);
    if (!this.viewer || !this.playing) return;
    const phase = Math.floor((this.time += ms) / 90);
    for (const name of ["jtag", "uart"] as const)
      for (const which of [0, 1]) this.viewer.model.setIndicator(name, busy === name && (phase * 7 + which * 3) % 5 < 2, which);
    if (busy === "jtag" || busy === "uart") this.viewer.touch();
  }

  // ── Buttons and switches ─────────────────────────────────────────────────

  key(key: Key, down: boolean) {
    if (down === this.held.has(key)) return;
    this.held[down ? "add" : "delete"](key);
    this.keys.get(key)?.toggleAttribute("data-down", down);
    if (this.isLive) {
      const mask = Number(this.held.has("KEY0")) + 2 * Number(this.held.has("KEY1"));
      if (this.live.buttons && (key === "KEY0" || key === "KEY1")) this.post("/api/board/press", { mask });
    } else if (down && !this.wrongMsel) {
      this.program?.press?.(key);
      if (key === "KEY3" || key === "KEY4") this.start(); // reset: the program starts again
    }
    this.viewer?.model.setKey(key, down);
    this.drawLeds();
    this.viewer?.touch(true);
  }

  toggle(name: string) {
    const n = Number(name.at(-1));
    if (name.startsWith("SW")) {
      if (this.isLive) return; // they show the real ones
      this.switches[n] = !this.switches[n];
    } else {
      this.msel[n] = !this.msel[n];
      if (this.scene.linux) this.start();
    }
    this.refresh();
  }

  setPlaying(on: boolean) {
    this.playing = on;
    this.play.textContent = on ? "Pause" : "Play";
  }

  enlarge(on: boolean) {
    this.root.classList.toggle("bd-large", on);
    this.size.textContent = on ? "Reduce" : "Enlarge";
    if (on) this.size.focus();
  }

  // ── The real board (workbench only) ──────────────────────────────────────

  async post(path: string, body: object) {
    try {
      const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      const answer = await response.json().catch(() => ({}));
      if (!response.ok || answer.error)
        throw new Error(answer.error && response.status !== 404 ? answer.error : "This workbench cannot do that yet: stop it and start it again.");
    } catch (e) {
      this.note.textContent = e instanceof TypeError ? "The workbench is not running." : (e as Error).message;
      this.note.hidden = false;
      return false;
    }
    return true;
  }

  async setLive(on: boolean) {
    if (!on) {
      this.events?.close();
      this.events = undefined;
      this.receive({ state: "off", buttons: false });
      return void this.post("/api/board", { on: false });
    }
    this.receive({ state: "starting", buttons: false });
    if (!(await this.post("/api/board", { on: true }))) return this.receive({ state: "error", buttons: false, message: this.note.textContent ?? "" });
    this.events?.close();
    this.events = new EventSource("/api/board/events");
    this.events.onmessage = (e) => this.receive(JSON.parse(e.data));
    this.events.onerror = () => {
      this.events?.close();
      this.events = undefined;
      if (this.live.state !== "error") this.receive({ state: "error", buttons: false, message: "The connection to the workbench has ended." });
    };
  }

  receive(live: Live) {
    const was = this.live;
    this.live = live;
    if (live.switches) this.switches = live.switches;
    if (["off", "error"].includes(live.state)) {
      this.events?.close();
      this.events = undefined;
    }
    // While a program runs only the LEDs change, up to 20 times per second.
    const same = was.state === live.state && was.buttons === live.buttons && was.configured === live.configured
      && String(was.keys) === String(live.keys) && String(was.switches) === String(live.switches);
    if (same) this.drawLeds();
    else this.refresh();
  }
}

/** The step that the reader is at: the last one above the middle of the window. */
function stepOnScreen(places: HTMLElement[]) {
  const line = innerHeight * 0.6;
  let found: HTMLElement | undefined;
  for (const place of places) if (place.getBoundingClientRect().top < line) found = place;
  if (scrollY + innerHeight >= document.documentElement.scrollHeight - 4) found = places.at(-1);
  return found?.dataset.step;
}

export function startBoard() {
  const workbench = Boolean(document.querySelector('meta[name="workbench"]'));
  const here = document.querySelector<HTMLElement>(".bd-here");
  const places = [...document.querySelectorAll<HTMLElement>("[data-step]")];
  if (!here && !(places.length && sceneFor(pageId))) return;
  const panel = new Panel(here, workbench);
  (window as { board?: Panel }).board = panel; // for the console and scripts/render-board.mjs

  document.addEventListener("wb-state", (e) => {
    for (const s of (e as CustomEvent<{ pages: Record<string, { steps: StepState[] }> }>).detail.pages[pageId]?.steps ?? []) panel.steps.set(s.id, s);
    if (!panel.title.textContent) panel.refresh();
  });

  if (here) {
    here.append(panel.root);
    panel.close.remove();
    const camera = button("Show the camera"), { text, cables } = panel.scene;
    panel.flip.before(camera);
    camera.addEventListener("click", () => {
      const on = !panel.scene.cables.includes("camera");
      camera.textContent = on ? "Remove the camera" : "Show the camera";
      Object.assign(panel.scene, on
        ? { text: "The camera board TRDB-D5M of phase 18 sits upright on GPIO 0 (JP1). Its lens looks away from the board.", cables: [...cables, "camera"], look: ["camera"], turn: 160 }
        : { text, cables, look: [], turn: 0 });
      panel.refresh(true);
    });
    panel.root.classList.add("bd-inline");
    new IntersectionObserver((entries, self) => entries.some((e) => e.isIntersecting) && (self.disconnect(), panel.open()), { rootMargin: "300px" }).observe(here);
    return;
  }

  // Beside the text on wide windows, otherwise behind a button.
  const opener = el("button", { type: "button", class: "bd-open not-content" }, "Show the board");
  document.body.append(opener, panel.root);
  const wide = matchMedia("(min-width: 72rem)");
  const column = document.querySelector<HTMLElement>(".right-sidebar-container");
  if (column) new ResizeObserver(() => panel.root.style.setProperty("--bd-column", `${column.clientWidth}px`)).observe(column);
  const follow = () => panel.show(stepOnScreen(places));
  const show = (open: boolean) => {
    panel.root.hidden = !open;
    opener.hidden = open;
    document.documentElement.classList.toggle("bd-beside", open);
    if (open) panel.open().then(follow);
    else panel.enlarge(false), panel.shutdown();
  };
  panel.close.addEventListener("click", () => {
    if (wide.matches) remember.set("board", "closed");
    show(false);
    opener.focus();
  });
  opener.addEventListener("click", () => {
    if (wide.matches) remember.set("board", "open");
    show(true);
    panel.size.focus();
  });
  let waiting = false;
  addEventListener("scroll", () => {
    if (waiting || panel.root.hidden) return;
    waiting = true;
    setTimeout(() => ((waiting = false), follow()), 150);
  }, { passive: true });
  show(wide.matches && remember.get("board") !== "closed");
}
