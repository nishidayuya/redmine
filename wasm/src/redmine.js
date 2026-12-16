// Script of public/wasm/redmine.html: starts the Web Worker that runs Redmine,
// registers the service worker, and shows Redmine in an iframe.
//
// It also keeps the cookies of Redmine: browsers ignore Set-Cookie in the
// responses that a service worker makes up, so the cookies are kept here, in
// localStorage, and added to each request.

const baseURL = new URL("./", location.href);
const appURL = new URL("app/", baseURL);
const COOKIE_KEY = "redmine-wasm-cookies";

const statusElement = document.getElementById("status");
const outputElement = document.getElementById("output");
const frame = document.getElementById("redmine");
const showStatus = (message) => {
  statusElement.textContent = message;
};

// Cookies

const loadCookies = () => {
  try {
    return JSON.parse(localStorage.getItem(COOKIE_KEY)) || {};
  } catch {
    return {};
  }
};
const cookies = loadCookies();

const cookieHeader = () => {
  const now = Date.now();
  return Object.entries(cookies)
    .filter(([, c]) => !c.expires || c.expires > now)
    .map(([name, c]) => `${name}=${c.value}`)
    .join("; ");
};

const storeCookie = (setCookie) => {
  const [pair, ...attributes] = setCookie.split(";");
  const index = pair.indexOf("=");
  if (index < 0) return;
  const name = pair.slice(0, index).trim();
  const value = pair.slice(index + 1).trim();
  let expires = null;
  for (const attribute of attributes) {
    const [key, val = ""] = attribute.split("=");
    switch (key.trim().toLowerCase()) {
      case "expires":
        expires ??= Date.parse(val);
        break;
      case "max-age":
        expires = Date.now() + Number(val) * 1000;
        break;
    }
  }
  if (expires !== null && expires <= Date.now()) {
    delete cookies[name];
  } else {
    cookies[name] = { value, expires };
  }
};

const saveCookies = (response) => {
  const setCookies = response.headers.filter(([name]) => name.toLowerCase() === "set-cookie");
  if (setCookies.length === 0) return;
  setCookies.forEach(([, value]) => storeCookie(value));
  localStorage.setItem(COOKIE_KEY, JSON.stringify(cookies));
};

// The worker that runs Redmine

const worker = new Worker(new URL("redmine.worker.js", baseURL), { type: "module" });
const pending = new Map();
let nextId = 0;

const ready = new Promise((resolve, reject) => {
  worker.addEventListener("message", (event) => {
    const data = event.data;
    switch (data.type) {
      case "progress":
        showStatus(data.message);
        break;
      case "output":
        outputElement.textContent += `${data.line}\n`;
        break;
      case "ready":
        resolve();
        break;
      case "error":
        showStatus(`Failed to start Redmine: ${data.message}`);
        reject(new Error(data.message));
        break;
      case "response": {
        const resolveResponse = pending.get(data.id);
        pending.delete(data.id);
        resolveResponse?.(data.response);
        break;
      }
    }
  });
});

const sendToRedmine = (request) =>
  new Promise((resolve) => {
    const id = nextId++;
    pending.set(id, resolve);
    request.headers = request.headers.filter(([name]) => name.toLowerCase() !== "cookie");
    const cookie = cookieHeader();
    if (cookie) request.headers.push(["cookie", cookie]);
    worker.postMessage({ type: "request", id, request });
  }).then((response) => {
    saveCookies(response);
    return response;
  });

// The service worker

navigator.serviceWorker.addEventListener("message", async (event) => {
  if (event.data?.type !== "request") return;

  const response = await sendToRedmine(event.data.request);
  event.ports[0].postMessage(response);
});

const registerServiceWorker = async () => {
  if (!("serviceWorker" in navigator)) {
    throw new Error("This browser does not support service workers.");
  }
  await navigator.serviceWorker.register(new URL("redmine.sw.js", baseURL), {
    scope: baseURL.pathname,
    type: "module",
  });
  await navigator.serviceWorker.ready;
  if (!navigator.serviceWorker.controller) {
    await new Promise((resolve) =>
      navigator.serviceWorker.addEventListener("controllerchange", resolve, { once: true }),
    );
  }
};

// Keep the path of the page shown in the iframe in the hash of the address,
// so that reloading redmine.html shows the same page.

const pathFromHash = () => decodeURIComponent(location.hash.slice(1)).replace(/^\/+/, "");

frame.addEventListener("load", () => {
  const frameURL = new URL(frame.contentWindow.location.href);
  if (!frameURL.href.startsWith(appURL.href)) return;

  history.replaceState(null, "", `#${frameURL.href.slice(appURL.href.length)}`);
  document.title = frame.contentDocument.title;
});

const start = async () => {
  showStatus("Registering the service worker...");
  await registerServiceWorker();
  await ready;
  document.body.classList.add("ready");
  frame.src = new URL(pathFromHash(), appURL).href;
};

start().catch((e) => {
  console.error(e);
  showStatus(`Failed to start Redmine: ${e.message}`);
});
