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
  a `<!-- run: id -->` has no step in `workbench/steps/`.

## Add a page

Add a line to `pages` in `pages.mjs`, then `make -C workbench site`.

## Links to source files

They and "Edit page" lead to the repository on GitHub, `repoUrl` in `pages.mjs`. In a fork, change it.

## Edit with a live preview

Needs Node.js 22.12 or newer.

```bash
cd docs-site
npm install
npm run dev          # http://localhost:4321/cvsoc-ipcraft/
```
