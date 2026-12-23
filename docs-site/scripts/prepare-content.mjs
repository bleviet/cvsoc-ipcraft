// Copy the repo's Markdown into the Starlight content folder, so docs/, ip/ and
// the README of each phase stay the only source and still read well in an editor.
//
// Per page (see ../pages.mjs for which file goes where):
// - the first "# Heading" becomes the frontmatter title (Starlight prints it);
// - ```mermaid fences become <pre class="mermaid"> (rendered in the browser);
// - relative links to other pages become site links; links to other repo files go
//   to GitHub, or show only the path if the repo is not there (`repoUrl`);
// - images are copied to public/images/;
// - "Edit page" points at the source file on GitHub.
//
// - "<!-- run: step -->" marks the place of a workbench step
//   (../../workbench/steps): a step card with WORKBENCH=1, otherwise only the
//   place where the 3D board (src/board/) changes to this step;
// - "<!-- board -->" is the 3D board itself, in the text.
//
// The build stops on a link to a file that does not exist, and on a Markdown
// file in docs/, ip/ or a phase that pages.mjs neither lists nor excludes,
// and on a step marker without a step (or the other way round).

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { pages, excluded, repoUrl, repoBranch, pageUrl } from "../pages.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const site = path.resolve(here, "..");
const repo = path.resolve(site, "..");
const out = path.join(site, "src", "content", "docs");
const workbench = process.env.WORKBENCH === "1";
const base = (process.env.DOCS_BASE ?? (workbench ? "/" : "/cvsoc-ipcraft")).replace(/\/$/, "");

const rel = (abs) => path.relative(repo, abs).split(path.sep).join("/");
const problems = [];

// 1. Every Markdown file in docs/, ip/ and the phases must be accounted for.
// What is built, downloaded or hidden does not count.
const skip = /^(\.|build$|node_modules$|zephyr$|modules$|buildroot$)/;
function walk(dir) {
  return fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
    if (skip.test(e.name)) return [];
    const p = path.join(dir, e.name);
    return e.isDirectory() ? walk(p) : [p];
  });
}
const docDirs = fs.readdirSync(repo).filter((d) => /^(docs|ip|\d.*)$/.test(d)).map((d) => path.join(repo, d));
const listed = new Map(pages.map((p) => [p.src, p]));
const isExcluded = (r) => excluded.some((x) => (x.endsWith("/") ? r.startsWith(x) : r === x));
for (const dir of docDirs) {
  for (const f of walk(dir)) {
    if (!f.endsWith(".md")) continue;
    const r = rel(f);
    if (!listed.has(r) && !isExcluded(r)) {
      problems.push(`${r}: not in docs-site/pages.mjs (add it to \`pages\` or \`excluded\`)`);
    }
  }
}
for (const p of pages) {
  if (!fs.existsSync(path.join(repo, p.src))) problems.push(`pages.mjs: ${p.src} does not exist`);
}

// 2. Turn each listed file into a Starlight page.
const escapeHtml = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
const githubUrl = (r, isDir) => `${repoUrl}/${isDir ? "tree" : "blob"}/${repoBranch}/${r}`;

// A link to a file that no page of the site shows.
const repoFile = (r, isDir, label) =>
  repoUrl ? `[${label}](${githubUrl(r, isDir)})` : `<span class="repo-file" title="${escapeHtml(r)}">${label}</span>`;

const images = path.join(site, "public", "images");
fs.rmSync(images, { recursive: true, force: true });
function copyImage(file, target) {
  const abs = path.resolve(path.dirname(file), target);
  if (!fs.existsSync(abs)) {
    problems.push(`${rel(file)}: image ${target} is missing`);
    return target;
  }
  const dest = path.join(images, rel(abs).replace(/^docs\/images\//, ""));
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.copyFileSync(abs, dest);
  return `${base}/images/${path.relative(images, dest).split(path.sep).join("/")}`;
}

function rewriteLink(file, target) {
  if (/^[a-z][a-z0-9+.-]*:/i.test(target) || target.startsWith("#") || target.startsWith("/")) return target;
  const [p, frag] = target.split("#");
  const abs = path.resolve(path.dirname(file), decodeURIComponent(p));
  const r = rel(abs);
  const hash = frag ? `#${frag}` : "";
  const page = listed.get(r);
  if (page) return base + pageUrl(page) + hash;
  if (!fs.existsSync(abs)) {
    problems.push(`${rel(file)}: link to missing file ${target}`);
    return target;
  }
  return { repo: r, isDir: fs.statSync(abs).isDirectory() };
}

// Workbench steps per page: { "<phase>/README.md": step id -> title }.
const stepsDir = path.join(repo, "workbench", "steps");
const steps = new Map();
for (const f of fs.readdirSync(stepsDir).filter((f) => f.endsWith(".json"))) {
  const page = JSON.parse(fs.readFileSync(path.join(stepsDir, f), "utf8"));
  const listedPage = listed.get(page.source);
  if (!listedPage || `${listedPage.section}/${listedPage.slug}` !== page.page || listedPage.phase !== page.phase) {
    problems.push(`workbench/steps/${f}: page, source or phase does not match pages.mjs`);
  }
  steps.set(page.source, new Map(page.steps.map((s) => [s.id, s.title])));
}

function placeSteps(file, text) {
  const known = steps.get(rel(file)) ?? new Map();
  const placed = new Set();
  const result = text.replace(/^<!--\s*run:\s*([\w-]+)\s*-->$/gm, (all, id) => {
    if (!known.has(id)) problems.push(`${rel(file)}: "run: ${id}" has no step in workbench/steps/`);
    placed.add(id);
    const data = `data-step="${id}" data-title="${escapeHtml(known.get(id) ?? "").replace(/"/g, "&quot;")}"`;
    return workbench ? `<div class="wb-step not-content" ${data}></div>` : `<span class="bd-at" ${data}></span>`;
  }).replace(/^<!--\s*board\s*-->$/gm, `<div class="bd-here"></div>`);
  for (const id of known.keys()) {
    if (!placed.has(id)) problems.push(`${rel(file)}: step "${id}" of workbench/steps/ has no "<!-- run: ${id} -->"`);
  }
  return result;
}

// Rewrite links outside code: skip fenced blocks and inline code spans.
function rewriteProse(file, text) {
  const codeSpans = [];
  let t = text.replace(/(`+)[^`\n][\s\S]*?\1/g, (m) => `\u0000${codeSpans.push(m) - 1}\u0000`);
  t = t.replace(/(!?)\[([^\]]*(?:\[[^\]]*\][^\]]*)*)\]\(\s*<?([^)\s>]+)>?(\s+"[^"]*")?\s*\)/g,
    (all, bang, label, target, title = "") => {
      if (bang) return `![${label}](${copyImage(file, target)}${title})`;
      const url = rewriteLink(file, target);
      return typeof url === "string" ? `[${label}](${url}${title})` : repoFile(url.repo, url.isDir, label);
    });
  return t.replace(/\u0000(\d+)\u0000/g, (m, i) => codeSpans[+i]);
}

function convert(file, text) {
  const lines = text.split("\n");
  const result = [];
  let prose = [];
  const flush = () => {
    if (prose.length) result.push(rewriteProse(file, prose.join("\n")));
    prose = [];
  };
  for (let i = 0; i < lines.length; i++) {
    const open = lines[i].match(/^(\s*)(`{3,}|~{3,})\s*([\w+-]*)/);
    if (!open) {
      prose.push(lines[i]);
      continue;
    }
    flush();
    const [, indent, fence, lang] = open;
    const body = [];
    let j = i + 1;
    while (j < lines.length && !lines[j].trimStart().startsWith(fence)) body.push(lines[j++]);
    if (lang === "mermaid") {
      const src = body.map((l) => (l.startsWith(indent) ? l.slice(indent.length) : l)).join("\n");
      result.push(`${indent}<pre class="mermaid not-content">${escapeHtml(src)}</pre>`);
    } else {
      result.push(lines.slice(i, j + 1).join("\n"));
    }
    i = j;
  }
  flush();
  return result.join("\n");
}

// Page titles: drop the Diátaxis prefix (the sidebar already says it) and Markdown.
function cleanTitle(t) {
  return t
    .replace(/^(Explanation|How-to|Tutorial)\s*[:—–-]\s*/i, "")
    .replace(/`/g, "")
    .replace(/\*\*/g, "")
    .trim();
}

fs.rmSync(out, { recursive: true, force: true });
fs.mkdirSync(out, { recursive: true });

for (const page of pages) {
  const file = path.join(repo, page.src);
  if (!fs.existsSync(file)) continue;
  let text = fs.readFileSync(file, "utf8").replace(/\r\n/g, "\n");
  const m = text.match(/^#\s+(.+?)\s*$/m);
  const title = cleanTitle(m ? m[1] : page.label);
  if (m) text = text.replace(m[0], "").replace(/^\s*\n/, "");

  const fm = [
    "---",
    `title: ${JSON.stringify(title)}`,
    `sidebar:\n  label: ${JSON.stringify(page.label)}`,
    `editUrl: ${JSON.stringify(repoUrl ? `${repoUrl}/edit/${repoBranch}/${page.src}` : false)}`,
    "---",
    "",
  ].join("\n");
  const dest = path.join(out, page.section, `${page.slug}.md`);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.writeFileSync(dest, fm + "\n" + convert(file, placeSteps(file, text)));
}

// 3. The landing page is written for the site (it is generated from pages.mjs).
const landing = fs.readFileSync(path.join(site, "src", "landing", "index.mdx"), "utf8");
fs.writeFileSync(path.join(out, "index.mdx"), landing.replaceAll("{{BASE}}", base));

if (problems.length) {
  console.error(problems.join("\n"));
  process.exit(1);
}
console.log(`prepared ${pages.length} pages`);
