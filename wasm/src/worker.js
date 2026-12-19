// Web Worker that runs Redmine: it opens the PGlite database kept in
// IndexedDB, boots Redmine on ruby.wasm, and answers the requests that
// redmine.js forwards from the service worker.
//
// Messages in: {type: "request", id, request}.
// Messages out: {type: "progress", message}, {type: "output", line},
// {type: "ready"}, {type: "error", message}, {type: "response", id, response}.

import { PGlite } from "@electric-sql/pglite";
import { initRedmineVM, registerPGlite, requestHandler } from "./vm.js";
import { loadFiles, syncFiles } from "./file_store.js";

const DATABASE_NAME = "redmine";
const baseURL = new URL("./", self.location.href);
// Redmine runs under app/ (see sw.js).
const relativeURLRoot = new URL("app", baseURL).pathname;

const post = (message) => self.postMessage(message);
const progress = (message) => post({ type: "progress", message });

const databaseExists = async () => {
  const databases = await indexedDB.databases();
  return databases.some((d) => d.name === `/pglite/${DATABASE_NAME}`);
};

const openDatabase = async () => {
  if (await databaseExists()) {
    progress("Opening the database...");
    return PGlite.create(`idb://${DATABASE_NAME}`, { relaxedDurability: true });
  }

  progress("Loading the initial database...");
  const response = await fetch(new URL("redmine-db.tar.gz", baseURL));
  if (!response.ok) throw new Error(`Failed to load the initial database: ${response.status}`);
  return PGlite.create(`idb://${DATABASE_NAME}`, {
    relaxedDurability: true,
    loadDataDir: await response.blob(),
  });
};

// Fetches redmine.wasm.gz and compiles it while decompressing it. A server may
// have decompressed it already, if it sent it with Content-Encoding: gzip.
const compileRedmine = async () => {
  const response = await fetch(new URL("redmine.wasm.gz", baseURL));
  if (!response.ok) throw new Error(`Failed to load redmine.wasm.gz: ${response.status}`);
  const body = response.headers.get("Content-Encoding")?.includes("gzip")
    ? response.body
    : response.body.pipeThrough(new DecompressionStream("gzip"));
  return WebAssembly.compileStreaming(
    new Response(body, { headers: { "Content-Type": "application/wasm" } }),
  );
};

const boot = async () => {
  const db = await openDatabase();
  registerPGlite(db);

  progress("Loading Redmine (redmine.wasm.gz)...");
  const module = await compileRedmine();

  progress("Loading the files...");
  const files = await loadFiles();

  progress("Booting Redmine...");
  const vm = await initRedmineVM(module, {
    env: { RAILS_RELATIVE_URL_ROOT: relativeURLRoot },
    files,
    onOutput: (line) => {
      console.log(line);
      post({ type: "output", line });
    },
  });
  const handle = requestHandler(vm);
  return async (request) => {
    const response = await handle(request);
    // Keep what the request wrote before answering it. The database is opened
    // with relaxedDurability, so that each query does not wait for IndexedDB,
    // and PGlite#syncToFs does not wait either: wait for its file system.
    await db.fs.syncToFs();
    try {
      await syncFiles(files);
    } catch (e) {
      console.error("Failed to keep the files in OPFS:", e);
    }
    return response;
  };
};

const ready = boot();
ready.then(
  () => post({ type: "ready" }),
  (e) => {
    console.error(e);
    post({ type: "error", message: e.message });
  },
);

const errorResponse = (status, message) => ({
  status,
  headers: [["content-type", "text/plain; charset=utf-8"]],
  body: null,
  text: message,
});

// Redmine handles one request at a time.
let queue = Promise.resolve();

self.addEventListener("message", (event) => {
  const { type, id, request } = event.data;
  if (type !== "request") return;

  queue = queue.then(async () => {
    let response;
    try {
      const handle = await ready;
      response = await handle(request);
    } catch (e) {
      console.error(e);
      response = errorResponse(500, `Redmine on WebAssembly failed: ${e.message}`);
    }
    post({ type: "response", id, response });
  });
});
