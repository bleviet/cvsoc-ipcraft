// Every step of the workbench must have a scene for the 3D board, and every part
// that a scene names must exist. Runs before each build.
import fs from "node:fs";
import { sceneFor } from "../src/board/scenes.ts";

const here = new URL(".", import.meta.url);
const model = fs.readFileSync(new URL("../src/board/model.ts", here), "utf8");
const parts = new Set([...model.matchAll(/\{ id: "([\w-]+)"/g)].map((m) => m[1]));
const problems = [];
const steps = new URL("../../workbench/steps/", here);
for (const file of fs.readdirSync(steps).filter((f) => f.endsWith(".json"))) {
  const page = JSON.parse(fs.readFileSync(new URL(file, steps), "utf8"));
  for (const { id } of page.steps) {
    const scene = sceneFor(page.page, id);
    if (!scene?.text) problems.push(`src/board/scenes.ts: no scene for step "${id}" of ${page.page}`);
    for (const part of scene?.look ?? [])
      if (!parts.has(part)) problems.push(`src/board/scenes.ts: ${page.page}, ${id}: there is no part "${part}"`);
  }
}
if (problems.length) {
  console.error(problems.join("\n"));
  process.exit(1);
}
