# Documentation site

The Markdown of this repository as a website, with search and a learning path. Built with
[Starlight](https://starlight.astro.build). The [workbench](../workbench/README.md) shows it with
Run buttons: `make -C workbench` builds it, you do not need any command of this page for that.

- **Source:** the README of each phase, `docs/`, `ip/README.md` and the register references of the
  cores. Nothing is written for the site only, except the landing page (`src/landing/index.mdx`).
- **Page list:** `pages.mjs` has the place, label and address of every page and the phases of the
  learning path.
- **Preparation:** `scripts/prepare-content.mjs` copies the Markdown and images and rewrites links.
- **The build stops** if a link or an image is missing, if a Markdown file is not in `pages.mjs`, or if
  a `<!-- run: id -->` has no step in `workbench/steps/`, or if a step has no scene in `src/board/scenes.ts`.
- **3D board:** `src/board/`, drawn with [three.js](https://threejs.org), which a page loads only when it
  shows the board. See [below](#the-3d-board).

## Add a page

Add a line to `pages` in `pages.mjs`, then `make -C workbench site`.

## The 3D board

| File in `src/board/` | |
|---|---|
| `scenes.ts` | what the board shows at each step: text, cables, parts in view, program |
| `programs.ts` | the simulated programs: what the LEDs do and what a button changes |
| `model.ts`, `small-parts.json` | the model, in millimetres, drawn from the dimensions in the board's documents |
| `camera-d5m.ts` | the camera board of phase 18, measured on the photos in its manual |
| `shapes.ts` | materials and shapes that both boards consist of |
| `viewer.ts` | camera, labels, mouse |
| `panel.ts` | the panel beside the text, the simulation, the connection to the real board |

`<!-- board -->` in a Markdown file puts the board into the text. The pictures of it in `docs/images/` are
for GitHub; `scripts/render-board.py` makes them.

## Links to source files

They and "Edit page" lead to the repository on GitHub, `repoUrl` in `pages.mjs`. In a fork, change it.

## Edit with a live preview

Needs Node.js 22.12 or newer.

```bash
cd docs-site
npm install
npm run dev          # http://localhost:4321/cvsoc-ipcraft/
```
