// Boots Redmine on ruby.wasm with PGlite as its database. Shared by the
// browser (worker.js) and Node.js (build.mjs, which prepares the database).

import { RubyVM } from "@ruby/wasm-wasi";
import {
  WASI,
  File,
  OpenFile,
  ConsoleStdout,
  PreopenDirectory,
} from "@bjorn3/browser_wasi_shim";

// PGlite parses values into JavaScript objects by type. Keep every value as
// the text that PostgreSQL returns, the way the pg gem does, and let Active
// Record cast it (see config/wasm/pglite.rb).
const textParsers = new Proxy({}, { get: () => (value) => value });

// Exposes `db` to config/wasm/pglite.rb as globalThis.redminePGlite.
export const registerPGlite = (db) => {
  globalThis.redminePGlite = {
    async query(sql, paramsJson) {
      const params = JSON.parse(paramsJson);
      const result = await db.query(sql, params, {
        rowMode: "array",
        parsers: textParsers,
      });
      return JSON.stringify({
        fields: result.fields.map((f) => [f.name, f.dataTypeID]),
        rows: result.rows,
        affectedRows: result.affectedRows ?? 0,
      });
    },
  };
};

// Instantiates the Ruby VM from a compiled WebAssembly.Module and boots Redmine
// with config/wasm/boot.rb. `onOutput` receives the lines of stdout and stderr.
// `files` is the contents (a Map) of /files, where Redmine keeps attachments
// (see file_store.js).
export const initRedmineVM = async (module, { env = {}, onOutput, files = new Map() } = {}) => {
  const output = (line) => onOutput?.(line);
  const fds = [
    new OpenFile(new File([])),
    ConsoleStdout.lineBuffered(output),
    ConsoleStdout.lineBuffered(output),
    new PreopenDirectory("/", new Map()),
    new PreopenDirectory("/files", files),
  ];
  const wasi = new WASI(
    [],
    Object.entries(env).map(([k, v]) => `${k}=${v}`),
    fds,
    { debug: false },
  );
  const vm = new RubyVM();
  const imports = { wasi_snapshot_preview1: wasi.wasiImport };
  vm.addToImports(imports);
  const instance = await WebAssembly.instantiate(module, imports);
  await vm.setInstance(instance);
  wasi.initialize(instance);
  vm.initialize(["redmine.wasm", "-W0", "-EUTF-8", "-e_=0", "-r/bundle/setup"]);
  await vm.evalAsync(`require "/rails/config/wasm/boot"`);
  return vm;
};

// Returns a function that runs Ruby code given as a string asynchronously, so
// that the code can wait for PGlite, and returns the result as a string.
export const rubyRunner = (vm) => {
  const run = vm.eval(`proc { |code| eval(code.to_s, TOPLEVEL_BINDING).to_s }`);
  return async (code) => (await run.callAsync("call", vm.wrap(code))).toString();
};

// Returns a function that passes a request object to Redmine (see
// config/wasm/handler.rb) and resolves to the response object.
export const requestHandler = (vm) => {
  const handle = vm.eval(`proc { |json| RedmineWasm::Handler.call(json) }`);
  return async (request) => {
    const json = await handle.callAsync("call", vm.wrap(JSON.stringify(request)));
    return JSON.parse(json.toString());
  };
};
