# Redmine on WebAssembly

This directory builds Redmine to run entirely in a web browser: Ruby runs on
[ruby.wasm](https://github.com/ruby/ruby.wasm), and the database is
[PGlite](https://pglite.dev), PostgreSQL compiled to WebAssembly. There is no
server-side process; any static file server can serve it.

Open `public/wasm/redmine.html` through a web server after building, for
example with WEBrick, run in the root directory of Redmine:

```sh
gem install webrick
ruby -run -e httpd public -b 127.0.0.1 -p 8000
```

and open http://localhost:8000/wasm/redmine.html. Service workers do not work
on `file://` URLs, nor over plain HTTP on hosts other than `localhost`. Only
`public/wasm` needs to be served, from any path.

Sign in as `admin` with the password `admin`; Redmine then asks to change it.

The first start downloads about 80 MB (`redmine.wasm.gz`, PGlite and the initial
database), and every start, reloading `redmine.html`, takes about 10 seconds
on a desktop computer with the server above (about 25 seconds with Python's
`http.server`, in the same environment).

## How it works

- `public/wasm/redmine.html` starts a Web Worker (`src/worker.js`). The worker
  opens the PGlite database kept in IndexedDB, loads `redmine.wasm.gz`
  (ruby.wasm with the gems and the application packed in, compressed), and boots Redmine with
  `config/wasm/boot.rb`, in the `wasm` Rails environment
  (`config/environments/wasm.rb`).
- A service worker (`src/sw.js`) receives the requests for
  `public/wasm/app/...` and passes them through `redmine.html` to the worker,
  which calls the Rails application (`config/wasm/handler.rb`). Redmine runs
  with `SCRIPT_NAME` and `RAILS_RELATIVE_URL_ROOT` set to the `app` directory,
  and the page shows it in an iframe. The service worker serves the assets
  (`app/assets/...`) from `public/wasm/assets` without Redmine.
  - Redmine runs in the page rather than in the service worker, because
    browsers stop idle service workers after about 30 seconds, and booting
    Redmine again takes long.
  - Browsers ignore `Set-Cookie` in responses made by a service worker, so
    `redmine.html` keeps the cookies in `localStorage`.
- Active Record talks to PGlite through the `pglite` adapter of
  [wasmify-rails](https://github.com/palkan/wasmify-rails), with the changes in
  `config/wasm/pglite.rb`.
- Attachments are kept in the Origin Private File System of the browser
  (`src/file_store.js`): Redmine writes them to `/files`, an in-memory
  directory of WASI, which the worker fills from OPFS on boot and writes back
  to OPFS after each request. Where OPFS is not available, as in private
  browsing of Safari, they are kept in memory only, until the page is reloaded.
- On the first start, the database is loaded from `redmine-db.tar.gz`: a
  PGlite database migrated and with the default data loaded, which
  `prepare-db.mjs` makes by running the same `redmine.wasm` on Node.js.

## Building

Requirements: Ruby (the version of the Dev Container), Node.js,
[wasi-vfs](https://github.com/kateinoigakukun/wasi-vfs) and Rust with its
`wasm32-wasip1` target (`rustup target add wasm32-wasip1`) on the `PATH`. The
`ruby` step downloads the WASI SDK and other tools from GitHub, Ruby from
cache.ruby-lang.org, and libiconv from ftp.gnu.org: allow these hosts in the
firewall of the Dev Container.

```sh
ruby wasm/build.rb
```

runs every step; give step names to run some of them:

| Step     | Output                              | Notes                                            |
|----------|-------------------------------------|--------------------------------------------------|
| `ruby`   | `tmp/wasm/ruby.wasm`                | Takes about 30 minutes the first time.           |
| `assets` | `public/assets`                     | `bin/rails assets:precompile`                    |
| `pack`   | `public/wasm/redmine.wasm.gz`, `assets` | Packs `app`, `config`, `db`, `lib`, `public`. |
| `js`     | `public/wasm/*.js`, PGlite files    | Bundles `src` with esbuild.                      |
| `db`     | `public/wasm/redmine-db.tar.gz`     | `REDMINE_LANG` sets the language of the data.    |

The `ruby` step uses `wasm/Gemfile`, which takes the gems of Redmine's Gemfile,
installs those with native extensions from source so that ruby.wasm can build
them for WebAssembly, and leaves out the gems that cannot work in a browser.
`wasm/build_ruby.rb` builds Nokogiri, with libxml2, libxslt and GNU libiconv,
for WebAssembly; `wasm/wasi_compat.h` and `wasm/config.site` fill the gaps of
WASI for them. It also builds commonmarker, written in Rust, into a static
library with cargo, since rb_sys builds only shared libraries;
`wasm/pthread_key_stubs.c` provides what the standard library of Rust needs
from the libc.

`ruby wasm/build.rb pack db` is enough after changing the Ruby code of
Redmine; `ruby wasm/build.rb js` after changing `wasm/src`.

## Checking

```sh
cd wasm
npx playwright install firefox webkit
npm run test:browser -- firefox
BROWSER_PATH=/usr/bin/chromium npm run test:browser -- chromium
```

`test/browser.mjs` serves nothing itself: serve `public` as above first. It
boots `redmine.html` with a fresh profile, signs in, creates a project and an
issue with an attachment, reloads, and checks them. Chromium, Firefox and
WebKit pass; WebKit of Playwright has no OPFS, so the attachment does not
survive the reload there.

## Publishing

The "Redmine on WebAssembly" workflow (`.github/workflows/wasm-pages.yml`)
builds everything and publishes `public/wasm` on GitHub Pages. It runs only by
hand, and needs GitHub Pages enabled with GitHub Actions as its source and the
branch allowed to deploy to the `github-pages` environment.

## Limitations

- Each browser keeps its own Redmine, with its own data. Clearing the site data
  of the browser resets it.
- There is no network and there are no external commands: no email (it is
  disabled), no repositories, no LDAP, no thumbnails or PNG export with
  ImageMagick.
