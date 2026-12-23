// What the programs of the tutorials do with the LEDs and buttons, for the
// simulated board. The values and times are those of the sources that are named
// at each one: if a program changes, change it here, too.

import type { Key } from "./model";

export interface Program {
  /** Bit n is LEDn. */
  leds: number;
  /** Called with the ms since the last call. */
  step(ms: number): void;
  /** A button goes down. */
  press?(key: Key): void;
  /** The buttons that do something, with what they do. */
  keys?: Partial<Record<Key, string>>;
}

/** Shows values one after the other. */
function sequence(values: number[], every: number, loop = true): Program & { at: number } {
  let time = 0;
  return {
    leds: values[0],
    at: 0,
    step(ms) {
      for (time += ms; time >= every; time -= every) this.at = loop ? (this.at + 1) % values.length : Math.min(this.at + 1, values.length - 1);
      this.leds = values[this.at];
    },
  };
}

const steady = (leds: number): Program => ({ leds, step() {} });

const FILL = [0x01, 0x03, 0x07, 0x0f, 0x1f, 0x3f, 0x7f, 0xff, 0x7f, 0x3f, 0x1f, 0x0f, 0x07, 0x03, 0x01, 0x00];
const LIGHT = Array.from({ length: 8 }, (_, i) => 1 << i);
const BREATHE = Array.from({ length: 16 }, (_, i) => (i < 8 ? (2 << i) - 1 : (1 << (15 - i)) - 1));

export const PROGRAMS = {
  /** 00_led_blinking: eight led_blinkers with 1 Hz */
  blink: () => sequence([0xff, 0x00], 500),
  /** 01_led_running: led_runner, two steps per second */
  runner: () => sequence(LIGHT, 500),
  /** 04, 04b and 05: the table in main.c, 200 ms per value */
  patterns: () => sequence([...FILL, 0xaa, 0x55, 0xff, 0x00], 200),

  /** 06, 06b and 07: the interrupt routine in main.c */
  buttons(): Program {
    let count = 0;
    return {
      leds: 0x01,
      step() {},
      keys: { KEY0: "moves the light by one", KEY1: "counts its presses in binary" },
      press(key) {
        if (key === "KEY0") this.leds = ((this.leds << 1) | (this.leds >> 7)) & 0xff;
        if (key === "KEY1") this.leds = ++count & 0xff;
      },
    };
  },

  /** 08, 08b and 09: the table with 300 ms, KEY1 starts it again */
  debug(): Program {
    const run = sequence([...FILL, 0xaa, 0x55, 0xff, 0x00], 300);
    return Object.assign(run, {
      keys: { KEY0: "only counts as an interrupt", KEY1: "starts the patterns again" },
      press(key: Key) {
        if (key === "KEY1") run.at = 0;
      },
    });
  },

  /** 12_zephyr_led: four patterns, 120 ms per step, HPS_KEY selects the next */
  zephyr(): Program {
    const patterns = [LIGHT, BREATHE, [0xff, 0x00], [0xaa, 0x55]];
    let number = 0, run = sequence(patterns[0], 120);
    return {
      leds: run.leds,
      step(ms) {
        run.step(ms);
        this.leds = run.leds;
      },
      keys: { KEY2: "shows the next pattern" },
      press(key) {
        if (key !== "KEY2") return;
        number = (number + 1) % patterns.length;
        run = sequence(patterns[number], 120);
        this.leds = run.leds;
      },
    };
  },

  /** 14_ddr3_hps_test: a light per 4 MB on LED0–5, the number of the test on
   *  LED6–7, all on at the end. The board needs 85 s; here it is faster. */
  memory: () => sequence([...[0, 1, 2].flatMap((test) => Array.from({ length: 24 }, (_, i) => (1 << i % 6) | (test << 6))), 0xff], 110, false),
  /** 15_ddr3_fpga_hps: one more LED per part of the test */
  shared: () => sequence([0x01, 0x03, 0x07, 0x0f, 0xff], 700, false),

  /** 10, 11, 16 and 17: programs that set a value */
  a5: () => steady(0xa5),
  inverted: () => steady(0x5a),
  version1: () => steady(0x0f),
  /** 11_ethernet_hps_led: send_led_pattern.py --animate */
  chase: () => sequence(LIGHT, 100),
} satisfies Record<string, () => Program>;

export type ProgramName = keyof typeof PROGRAMS;
