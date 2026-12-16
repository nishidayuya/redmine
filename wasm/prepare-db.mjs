// Boots redmine.wasm on Node.js with an empty PGlite database, migrates it,
// loads the default data of Redmine, and saves the database as
// public/wasm/redmine-db.tar.gz, which the browser loads on its first start.
// Then it requests the home page as a smoke test.
//
// Usage: node prepare-db.mjs [path to redmine.wasm]
// Environment: REDMINE_LANG (default "en"), the language of the default data.

import { PGlite } from "@electric-sql/pglite";
import { readFile, writeFile } from "node:fs/promises";
import { initRedmineVM, registerPGlite, rubyRunner, requestHandler } from "./src/vm.js";
import { base64ToBytes } from "./src/base64.js";

const publicURL = new URL("../public/wasm/", import.meta.url);
const wasmPath = process.argv[2] ?? new URL("redmine.wasm", publicURL);
const lang = process.env.REDMINE_LANG ?? "en";

const time = async (label, f) => {
  const start = performance.now();
  const result = await f();
  console.log(`[prepare-db] ${label}: ${((performance.now() - start) / 1000).toFixed(1)} s`);
  return result;
};

const db = await time("Create PGlite", () => PGlite.create());
registerPGlite(db);

const module = await time("Compile redmine.wasm", async () => WebAssembly.compile(await readFile(wasmPath)));
const vm = await time("Boot Redmine", () =>
  initRedmineVM(module, {
    env: { RAILS_RELATIVE_URL_ROOT: "/wasm/app" },
    onOutput: (line) => console.log(line),
  }),
);
const ruby = rubyRunner(vm);

await time("Migrate", () =>
  ruby(`
    ActiveRecord::Tasks::DatabaseTasks.migrate
    # Models used by the migrations keep the columns from before them, as
    # "rake db:migrate" would; the default data is loaded in the same process.
    ActiveRecord::Base.connection.schema_cache.clear!
    ActiveRecord::Base.descendants.each(&:reset_column_information)
    "ok"
  `),
);
await time("Load default data", () =>
  ruby(`
    Redmine::DefaultData::Loader.load(${JSON.stringify(lang)})
    Setting.default_language = ${JSON.stringify(lang)}
    # commonmarker is not built for WebAssembly (see wasm/Gemfile).
    Setting.text_formatting = "textile"
    # There are no external commands, such as those of the repositories.
    Setting.enabled_scm = []
    "ok"
  `),
);

const handle = requestHandler(vm);
const response = await time("GET /", () =>
  handle({
    method: "GET",
    url: "http://localhost/wasm/app/",
    scriptName: "/wasm/app",
    headers: [["accept", "text/html"]],
    body: null,
  }),
);
const html = new TextDecoder().decode(base64ToBytes(response.body));
console.log(`[prepare-db] GET / => ${response.status}`);
console.log(html.match(/<title>.*<\/title>/)?.[0] ?? html.slice(0, 2000));
if (response.status !== 200) process.exit(1);

const dump = await time("Dump the database", () => db.dumpDataDir("gzip"));
const dumpURL = new URL("redmine-db.tar.gz", publicURL);
await writeFile(dumpURL, new Uint8Array(await dump.arrayBuffer()));
console.log(`[prepare-db] Wrote ${dumpURL.pathname} (${dump.size} bytes)`);
await db.close();
