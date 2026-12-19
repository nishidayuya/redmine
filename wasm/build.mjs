// Bundles the JavaScript of Redmine on WebAssembly into public/wasm, and
// copies the files of PGlite next to it.
//
// Usage: node build.mjs

import { build } from "esbuild";
import { copyFile, mkdir } from "node:fs/promises";

const outdir = new URL("../public/wasm/", import.meta.url);
const pgliteDir = new URL("node_modules/@electric-sql/pglite/dist/", import.meta.url);

await mkdir(outdir, { recursive: true });

await build({
  entryPoints: {
    "redmine": "src/redmine.js",
    "redmine.worker": "src/worker.js",
    "redmine.sw": "src/sw.js",
  },
  outdir: outdir.pathname,
  bundle: true,
  format: "esm",
  platform: "browser",
  target: "es2022",
  minify: true,
  sourcemap: true,
  // PGlite loads the .wasm and .data files with `new URL("...", import.meta.url)`
  // (they are copied below), and imports Node.js modules only on Node.js.
  external: ["*.wasm", "*.data", "node:*"],
  logLevel: "info",
});

for (const name of ["pglite.wasm", "pglite.data", "initdb.wasm"]) {
  await copyFile(new URL(name, pgliteDir), new URL(name, outdir));
}
