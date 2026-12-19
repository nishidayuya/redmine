// Service worker that turns the requests under ./app/ into messages to
// redmine.html, which passes them to Redmine running in its Web Worker.
//
// Redmine runs in the page rather than here, because browsers stop an idle
// service worker after a short while, and booting Redmine again takes long.

import { bytesToBase64, base64ToBytes } from "./base64.js";

const scopeURL = new URL("./", self.location.href);
const appURL = new URL("app/", scopeURL);
// The precompiled assets, copied from public/assets by wasm/build.rb.
const appAssetsURL = new URL("assets/", appURL);
const assetsURL = new URL("assets/", scopeURL);
const shellURL = new URL("redmine.html", scopeURL);

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

const findShell = async () => {
  const windows = await self.clients.matchAll({ type: "window" });
  return windows.find((c) => new URL(c.url).pathname === shellURL.pathname);
};

const serializeRequest = async (request) => {
  const hasBody = !["GET", "HEAD"].includes(request.method);
  return {
    method: request.method,
    url: request.url,
    scriptName: appURL.pathname.replace(/\/$/, ""),
    headers: [...request.headers.entries()],
    body: hasBody ? bytesToBase64(new Uint8Array(await request.arrayBuffer())) : null,
  };
};

const forward = (shell, request) =>
  new Promise((resolve) => {
    const channel = new MessageChannel();
    channel.port1.onmessage = (event) => resolve(event.data);
    shell.postMessage({ type: "request", request }, [channel.port2]);
  });

const toResponse = (response, request) => {
  const headers = new Headers();
  for (const [name, value] of response.headers) {
    if (name.toLowerCase() === "set-cookie") continue;
    headers.append(name, value);
  }
  const location = headers.get("location");
  if (location && response.status >= 300 && response.status < 400) {
    return Response.redirect(new URL(location, request.url), response.status === 301 ? 301 : 302);
  }
  const nullBody = [101, 204, 205, 304].includes(response.status) || request.method === "HEAD";
  let body = null;
  if (!nullBody) {
    body = response.body != null ? base64ToBytes(response.body) : response.text ?? null;
  }
  return new Response(body, { status: response.status, headers });
};

const handle = async (event) => {
  const request = event.request;
  const shell = await findShell();
  if (!shell) {
    if (request.mode === "navigate") {
      const path = request.url.slice(appURL.href.length);
      return Response.redirect(`${shellURL.href}#${path}`, 302);
    }
    return new Response("Open redmine.html to start Redmine.", { status: 503 });
  }
  const response = await forward(shell, await serializeRequest(request));
  return toResponse(response, request);
};

self.addEventListener("fetch", (event) => {
  const url = event.request.url;
  if (url.startsWith(appAssetsURL.href)) {
    event.respondWith(fetch(new URL(url.slice(appAssetsURL.href.length), assetsURL)));
    return;
  }
  if (!url.startsWith(appURL.href)) return;

  event.respondWith(handle(event));
});
