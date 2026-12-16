// Checks Redmine on WebAssembly in a browser with Playwright: boots
// public/wasm/redmine.html with a fresh profile, signs in, creates a project
// and an issue with an attachment, reloads the page, and downloads the
// attachment again.
//
// Usage: npm run test:browser -- <chromium|firefox|webkit> [URL of redmine.html]
//
// Install the browsers first with "npx playwright install", or set
// BROWSER_PATH to the executable of an installed one, such as /usr/bin/chromium.

import { chromium, firefox, webkit } from "playwright";

const browserTypes = { chromium, firefox, webkit };
const browserName = process.argv[2] ?? "chromium";
const url = process.argv[3] ?? "http://127.0.0.1:8765/wasm/redmine.html";
const PNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==";

const step = async (label, f) => {
  const start = performance.now();
  const result = await f();
  console.log(`[${browserName}] ${label}: ${((performance.now() - start) / 1000).toFixed(1)} s${result === undefined ? "" : ` ${result}`}`);
  return result;
};

const waitForRedmine = (page) =>
  page.waitForFunction(
    () => document.body.classList.contains("ready") && document.getElementById("redmine").contentDocument?.readyState === "complete" && document.getElementById("redmine").contentWindow.location.pathname.includes("/app/"),
    null,
    { timeout: 180_000, polling: 500 },
  );

// Runs requests from inside the iframe, as Redmine's own pages would.
const inRedmine = (page, f, arg) =>
  page.evaluate(
    async ([source, arg]) => {
      const w = document.getElementById("redmine").contentWindow;
      const tokenOf = async (path) => (await (await w.fetch(path)).text()).match(/name="csrf-token" content="([^"]+)"/)[1];
      const post = async (path, params) => {
        const response = await w.fetch(path, { method: "POST", body: new URLSearchParams(params) });
        if (!response.ok) throw new Error(`POST ${path}: ${response.status}`);
        return new URL(response.url).pathname;
      };
      return new Function("w", "tokenOf", "post", "arg", `return (${source})(w, tokenOf, post, arg)`)(w, tokenOf, post, arg);
    },
    [f.toString(), arg],
  );

const browser = await browserTypes[browserName].launch({ executablePath: process.env.BROWSER_PATH });
const page = await browser.newPage();
page.on("pageerror", (e) => console.log(`[${browserName}] page error: ${e.message}`));
const logError = (message) => {
  if (message.type() === "error") console.log(`[${browserName}] console error: ${message.text()}`);
};
page.on("console", logError);
page.on("worker", (worker) => worker.on("console", logError));
let failed = false;
try {
  await step("boot (first start)", async () => {
    await page.goto(url);
    await waitForRedmine(page);
  });

  await step("sign in and create an issue", () =>
    inRedmine(page, async (w, tokenOf, post) => {
      await post("/wasm/app/login", { authenticity_token: await tokenOf("/wasm/app/login"), username: "admin", password: "admin" });
      await post("/wasm/app/my/password", { authenticity_token: await tokenOf("/wasm/app/my/password"), password: "admin", new_password: "redmine-wasm", new_password_confirmation: "redmine-wasm" });
      await post("/wasm/app/projects", { authenticity_token: await tokenOf("/wasm/app/projects/new"), "project[name]": "WebAssembly demo", "project[identifier]": "webassembly-demo", "project[enabled_module_names][]": "issue_tracking", "project[tracker_ids][]": "1" });
      return post("/wasm/app/projects/webassembly-demo/issues", { authenticity_token: await tokenOf("/wasm/app/projects/webassembly-demo/issues/new"), "issue[tracker_id]": "1", "issue[subject]": "Test", "issue[description]": "**bold** ~~del~~ <script>alert(1)</script>\n\n| a |\n|---|\n| 1 |" });
    }),
  );

  await step("attach a file", () =>
    inRedmine(
      page,
      async (w, tokenOf, post, png) => {
        const token = await tokenOf("/wasm/app/issues/1");
        const bytes = Uint8Array.from(atob(png), (c) => c.charCodeAt(0));
        const upload = await w.fetch("/wasm/app/uploads.js?attachment_id=1&filename=dot.png&content_type=image%2Fpng", { method: "POST", headers: { "Content-Type": "application/octet-stream", "X-CSRF-Token": token, "X-Requested-With": "XMLHttpRequest", Accept: "text/javascript" }, body: bytes });
        const uploadToken = (await upload.text()).match(/\d+\.[0-9a-f]{32,}/)[0];
        return post("/wasm/app/issues/1", { authenticity_token: token, _method: "patch", "issue[notes]": "attached", "attachments[1][token]": uploadToken, "attachments[1][filename]": "dot.png" });
      },
      PNG,
    ),
  );

  await step("reload", async () => {
    await page.reload();
    await waitForRedmine(page);
  });

  const result = await step("check the issue and the attachment", () =>
    inRedmine(
      page,
      async (w, tokenOf, post, png) => {
        const html = await (await w.fetch("/wasm/app/issues/1")).text();
        const doc = new DOMParser().parseFromString(html, "text/html");
        const description = doc.querySelector(".description .wiki")?.innerHTML.trim();
        const signedIn = !!doc.querySelector("#loggedas, a.my-account");
        const download = await w.fetch("/wasm/app/attachments/download/1/dot.png");
        const bytes = new Uint8Array(await download.arrayBuffer());
        const expected = Uint8Array.from(atob(png), (c) => c.charCodeAt(0));
        const identical = bytes.length === expected.length && bytes.every((b, i) => b === expected[i]);
        const list = async (handle, prefix = "") => {
          let names = [];
          for await (const [name, child] of handle.entries()) {
            names = names.concat(child.kind === "directory" ? await list(child, `${prefix}${name}/`) : [`${prefix}${name}`]);
          }
          return names;
        };
        // null where OPFS is not available, and the attachments are kept in
        // memory only (see src/file_store.js).
        const files = await navigator.storage
          .getDirectory()
          .then((root) => root.getDirectoryHandle("redmine-files", { create: true }))
          .then((handle) => list(handle), () => null);
        return JSON.stringify({ signedIn, description, download: download.status, identical, files });
      },
      PNG,
    ),
  );
  const { signedIn, description, download, identical, files } = JSON.parse(result);
  // The default text formatting is Markdown, rendered by commonmarker.
  const rendered = ["<strong>bold</strong>", "<del>del</del>", "<td>1</td>", "&lt;script&gt;"].every((html) => description?.includes(html));
  if (files === null) console.log(`[${browserName}] OPFS is not available: the attachment is not expected to survive the reload`);
  failed = !(signedIn && rendered && (files === null || (download === 200 && identical)));
  if (failed) {
    console.log(await page.evaluate(() => document.getElementById("output").textContent.split("\n").slice(-40).join("\n")));
  }
} catch (e) {
  console.log(`[${browserName}] failed: ${e.message}`);
  failed = true;
} finally {
  await browser.close();
}
console.log(`[${browserName}] ${failed ? "FAILED" : "OK"}`);
process.exit(failed ? 1 : 0);
