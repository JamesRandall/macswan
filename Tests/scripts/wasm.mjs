#!/usr/bin/env node
// The core as browsers have it, without a browser: every included program
// starts, draws, makes a sound, and does the same again from a saved state.
//
//   scripts/build-wasm.sh && node Tests/scripts/wasm.mjs ../website
//
// WEBSITE is retroplayground.org's folder: its player's core.js and wasi.js are used as they are.
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const website = process.argv[2];
if (!website) {
  console.error("Tests/scripts/wasm.mjs WEBSITE");
  process.exit(2);
}
const { Core } = await import(pathToFileURL(path.resolve(website, "src/player/core.js")));
const root = path.resolve(import.meta.dirname, "../.."), programs = path.join(root, "resources/programs");
const module = new WebAssembly.Module(fs.readFileSync(path.join(root, "build/wasm/swan.wasm")));
let failed = 0;
const check = (what, ok, detail = "") => {
  failed += !ok;
  console.log(`${ok ? "pass" : "FAIL"}  ${what}${detail === "" ? "" : `  (${detail})`}`);
};
const A = 0x100;

for (const file of fs.readdirSync(programs).filter((f) => f.endsWith(".asm"))) {
  const core = await Core.load(module, "swan_");
  for (const f of fs.readdirSync(programs, { recursive: true })) {
    const p = path.join(programs, f);
    if (fs.statSync(p).isFile()) core.files.put(`programs/${f}`, new Uint8Array(fs.readFileSync(p)));
  }
  const s = core.create((e) => core.with(JSON.stringify({ path: `/programs/${file}` }), (d) => core.call("new", d, e)));
  const hz = core.call("hz", s);
  // So long, holding this; what it drew at the end, and everything it played.
  const run = (seconds, held = 0) => {
    const all = crypto.createHash("sha256"), end = Number(core.call("now", s)) + seconds * hz;
    let loudest = 0;
    while (Number(core.call("now", s)) < end) {
      core.call("input", s, held);
      core.call("run", s, BigInt(Math.round(hz / 60)));
      const n = core.call("audio", s, core.sound, 32768), b = core.bytes(core.sound, n * 2).slice();
      all.update(b);
      for (const v of new Int16Array(b.buffer)) loudest = Math.max(loudest, Math.abs(v));
    }
    const a = core.scratch, p = core.call("frame", s, a, a + 4, a + 8), v = core.view;
    const [width, height] = [v.getUint32(a, true), v.getUint32(a + 4, true)], pixels = core.bytes(p, width * height * 4).slice();
    all.update(pixels);
    return { digest: all.digest("hex"), loudest, width, height, colours: new Set(new Uint32Array(pixels.buffer)).size };
  };
  let r = run(6);
  check(`${file} starts, and draws`, r.colours >= (file === "Cygnets.asm" ? 4 : 8), `${r.width} x ${r.height}, ${r.colours} colours`);
  check(`${file} makes a sound`, r.loudest > 1000, r.loudest);
  run(0.2, A);
  const state = core.saveState(s), once = run(2).digest;
  run(1, A);
  core.loadState(s, state);
  check(`${file} plays the same again from a saved state`, run(2).digest === once, `${state.length} bytes`);
  const from = performance.now(), before = Number(core.call("now", s));
  while (performance.now() - from < 1500) core.call("run", s, BigInt(Math.round(hz / 60)));
  const speed = (Number(core.call("now", s)) - before) / hz / ((performance.now() - from) / 1000);
  check(`${file} is fast enough`, speed > 3, `${speed.toFixed(1)} times a real one’s speed`);
  check(`${file}’s core answers commands`, core.command(s, "status").frame > 0);
}
process.exit(failed ? 1 : 0);
