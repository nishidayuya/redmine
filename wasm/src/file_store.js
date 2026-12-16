// Keeps the files of Redmine (attachments, under /files in WASI) in the Origin
// Private File System (OPFS) of the browser, so that they survive reloading
// redmine.html.
//
// Ruby sees /files as an in-memory directory of @bjorn3/browser_wasi_shim.
// loadFiles fills it from OPFS on boot, and syncFiles writes the changes back
// after each request.

import { Directory, File } from "@bjorn3/browser_wasi_shim";

const OPFS_DIRECTORY_NAME = "redmine-files";

// The contents of each file as last written to OPFS. Redmine writes each
// attachment once, under a new name, and the shim replaces the data array of a
// file when it grows, so a file whose data array is still the one recorded
// here is unchanged.
const syncedData = new WeakMap();

const opfsRoot = async () => {
  const root = await navigator.storage.getDirectory();
  return root.getDirectoryHandle(OPFS_DIRECTORY_NAME, { create: true });
};

const readDirectory = async (handle) => {
  const contents = new Map();
  for await (const [name, child] of handle.entries()) {
    if (child.kind === "directory") {
      contents.set(name, await readDirectory(child));
    } else {
      const file = new File(await (await child.getFile()).arrayBuffer());
      syncedData.set(file, file.data);
      contents.set(name, file);
    }
  }
  return new Directory(contents);
};

// Whether OPFS is available. It is not in some private modes of browsers, such
// as that of Safari, where the files are then kept in memory only.
let opfsAvailable = true;

// Returns the contents for the /files directory of WASI, read from OPFS.
export const loadFiles = async () => {
  try {
    return (await readDirectory(await opfsRoot())).contents;
  } catch (e) {
    console.warn("OPFS is not available: attachments are kept in memory only.", e);
    opfsAvailable = false;
    return new Map();
  }
};

// Safari has no createWritable, but every browser has createSyncAccessHandle
// in a dedicated worker, where this runs.
const writeFile = async (fileHandle, data) => {
  const access = await fileHandle.createSyncAccessHandle();
  try {
    access.truncate(0);
    access.write(data, { at: 0 });
    access.flush();
  } finally {
    access.close();
  }
};

const writeDirectory = async (contents, handle) => {
  let changed = 0;
  const removedNames = [];
  for await (const [name, child] of handle.entries()) {
    const entry = contents.get(name);
    const kind = entry instanceof Directory ? "directory" : "file";
    if (entry === undefined || child.kind !== kind) removedNames.push(name);
  }
  for (const name of removedNames) {
    await handle.removeEntry(name, { recursive: true });
    changed++;
  }
  for (const [name, entry] of contents) {
    if (entry instanceof Directory) {
      changed += await writeDirectory(entry.contents, await handle.getDirectoryHandle(name, { create: true }));
    } else if (syncedData.get(entry) !== entry.data) {
      await writeFile(await handle.getFileHandle(name, { create: true }), entry.data);
      syncedData.set(entry, entry.data);
      changed++;
    }
  }
  return changed;
};

// Writes the changes of the /files directory of WASI to OPFS, and returns the
// number of files and directories written or removed.
export const syncFiles = async (contents) => (opfsAvailable ? writeDirectory(contents, await opfsRoot()) : 0);
