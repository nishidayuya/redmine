# Only the run_at_docker_build scripts of settings.d are taken into the image
# build. COPY --from and RUN --mount from a stage are cached by content, so
# editing any other file in settings.d, such as an allow_hosts, leaves the cache
# of the run_at_docker_build step below intact.
FROM mcr.microsoft.com/devcontainers/base:debian-13 AS run-at-docker-build
COPY settings.d/ /settings.d/
RUN find /settings.d -mindepth 1 ! -type d ! -path '/settings.d/*/run_at_docker_build' -delete

FROM mcr.microsoft.com/devcontainers/base:debian-13

# Several RUN instructions below pipe a downloaded installer script or GPG key
# into another command. The default "/bin/sh -c" only reports the exit status of
# the last command of a pipeline, so a failed download would go unnoticed.
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Install git, gh, glab, and other dependencies
# libssl-dev through libgdbm-dev are the libraries that settings.d.example/
# 43-ruby builds Ruby against.
RUN apt-get update && export DEBIAN_FRONTEND=noninteractive \
    && apt-get -y install --no-install-recommends \
    git \
    gh \
    glab \
    openssh-client \
    iptables \
    curl \
    ca-certificates \
    gpg \
    gnupg \
    build-essential \
    libssl-dev \
    libyaml-dev \
    libreadline6-dev \
    zlib1g-dev \
    libncurses5-dev \
    libffi-dev \
    libgdbm6 \
    libgdbm-dev \
    dbus \
    kmod \
    wget \
    && rm -rf /var/lib/apt/lists/*

# Install mise
# The repository serves both amd64 and arm64, so the architecture is taken from
# dpkg instead of being named: hard-coding amd64 leaves "apt-get install mise"
# without a candidate on an arm64 host, such as an Apple Silicon Mac.
RUN arch="$(dpkg --print-architecture)" \
    && install -dm 755 /etc/apt/keyrings \
    && curl -fsSL --retry 3 --retry-all-errors https://mise.jdx.dev/gpg-key.pub | gpg --dearmor -o /etc/apt/keyrings/mise-archive-keyring.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/mise-archive-keyring.gpg arch=${arch}] https://mise.jdx.dev/deb stable main" | tee /etc/apt/sources.list.d/mise.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends mise \
    && rm -rf /var/lib/apt/lists/*

USER vscode
ENV MISE_DATA_DIR=/home/vscode/.local/share/mise
ENV MISE_CONFIG_DIR=/home/vscode/.config/mise
# ~/.devcontainers/bin is where settings.d.example/75-devcontainer-cli installs
# the Dev Container CLI.
ENV PATH="/home/vscode/.local/bin:/home/vscode/.devcontainers/bin:/home/vscode/.local/share/mise/shims:${PATH}"

# Ruby, Node.js, Rust and a Git built from source are not installed by default.
# Copy 43-ruby, 45-nodejs, 47-rust or 17-git-scm from settings.d.example to
# settings.d to have the run_at_docker_build step at the end of this file
# install them.

# Setup shell for mise
# The single quotes are deliberate: mise has to be activated when the shell
# starts, not when the image is built.
# hadolint ignore=SC2016
RUN echo 'eval "$(mise activate bash)"' >> ~/.bashrc \
    && echo 'eval "$(mise activate zsh)"' >> ~/.zshrc

# Load settings.d/*/dot.bashrc and ~/.bashrc.local.d, and settings.d/*/dot.zshrc
# and ~/.zshrc.local.d
# These keep per-project and per-user shell settings out of the rc file itself,
# so that they can be added without editing anything the image ships.
# DOT_DEVCONTAINER_SETTINGS_PATH is set by devcontainer.json to the workspace's
# .devcontainer/settings.d, so an edit to a dot.bashrc takes effect in the next
# shell. ~/.bashrc.local.d and ~/.zshrc.local.d are symlinked in from
# /dev_container_home (see link-dev-container-home.sh), and come last so that a
# user's own settings can override the project's.
#
# The settings.d directories are filtered by the same name rule that
# run-settings.sh applies, so that a copy such as "53-github.orig" is skipped.
#
# The blocks are appended last, so that they run after the mise activation above
# and can therefore override it. The globs expand in collation order, which is
# how the files are sourced alphabetically, and they also expand to nothing
# useful when nothing matches: bash leaves the pattern as it is and the -f test
# rejects it, while zsh's (N) qualifier drops it. A missing directory is not an
# error either.
#
# The whole thing is one heredoc so that the two blocks read the way they end up
# in the rc files. It needs BuildKit, which every builder this image is built
# with uses: the classic "DOCKER_BUILDKIT=0" builder drops heredoc bodies.
RUN <<'DOCKERFILE_RUN'
cat >> ~/.bashrc <<'BASHRC'

# Source .devcontainer/settings.d/*/dot.bashrc and then every file in
# ~/.bashrc.local.d, each in alphabetical order.
if [ -n "${DOT_DEVCONTAINER_SETTINGS_PATH:-}" ]; then
  for __rc in "$DOT_DEVCONTAINER_SETTINGS_PATH"/*/dot.bashrc; do
    __name="${__rc%/*}"
    case "${__name##*/}" in
      *[!A-Za-z0-9_-]*) continue ;;
    esac
    [ -f "$__rc" ] && . "$__rc"
  done
fi
for __rc in ~/.bashrc.local.d/*; do
  [ -f "$__rc" ] && . "$__rc"
done
unset __rc __name
BASHRC

cat >> ~/.zshrc <<'ZSHRC'

# Source .devcontainer/settings.d/*/dot.zshrc and then every file in
# ~/.zshrc.local.d, each in alphabetical order.
if [ -n "${DOT_DEVCONTAINER_SETTINGS_PATH:-}" ]; then
  for __rc in "$DOT_DEVCONTAINER_SETTINGS_PATH"/*/dot.zshrc(N); do
    __name="${__rc%/*}"
    case "${__name##*/}" in
      *[!A-Za-z0-9_-]*) continue ;;
    esac
    [ -f "$__rc" ] && . "$__rc"
  done
fi
for __rc in ~/.zshrc.local.d/*(N); do
  [ -f "$__rc" ] && . "$__rc"
done
unset __rc __name
ZSHRC
DOCKERFILE_RUN

# Run settings.d/*/run_at_docker_build as the remote user, in directory name
# order. It comes last so that a change to those scripts rebuilds as little as
# possible. Both are mounted rather than copied, so nothing is left behind in
# the image, and run-settings.sh finds settings.d next to itself.
RUN --mount=type=bind,from=run-at-docker-build,source=/settings.d,target=/tmp/dot-devcontainer/settings.d \
    --mount=type=bind,source=run-settings.sh,target=/tmp/dot-devcontainer/run-settings.sh \
    /tmp/dot-devcontainer/run-settings.sh run_at_docker_build

# Everything above comes from dot-devcontainer v6.1.0
# (https://github.com/nishidayuya/dot-devcontainer) and is kept as it is, so that
# it can be updated by re-running its installer. Everything below is specific to
# the development of Redmine itself.

# The Ruby version comes from RUBY_VERSION in .devcontainer/.env, which
# docker-compose.yml passes as a build argument. See .devcontainer/.env.example.
ARG RUBY_VERSION
ARG NODE_VERSION=24

# - libpq-dev, postgresql-client: the "pg" gem and pg_isready / psql against
#   the "postgres" service. default-libmysqlclient-dev and default-mysql-client
#   are for switching config/database.yml over to the "mysql" service.
# - subversion: Git is installed above already; together they are the SCMs
#   that Redmine offers in this Dev Container.
# - bzr (Breezy), cvs, mercurial: the other SCMs Redmine supports, so that
#   their tests run instead of skipping themselves.
# - locales: the en_US.ISO-8859-1 locale generated below.
# - imagemagick, ghostscript, gsfonts: attachment thumbnails and the Gantt PNG
#   export.
# - pandoc: Redmine::Markdownizer, which previews .docx and friends as
#   Markdown. Without it those attachment tests skip themselves.
# - chromium, chromium-driver: the system tests and Playwright MCP.
#   dot-devcontainer leaves them to settings.d.example/85-chromium, which is up
#   to each workspace.
# - fonts-liberation: Chromium renders the system tests with it.
# hadolint ignore=DL3008
RUN sudo apt-get update \
    && sudo env -- DEBIAN_FRONTEND=noninteractive \
    apt-get -y install --no-install-recommends \
    bzr \
    chromium \
    chromium-driver \
    cvs \
    default-libmysqlclient-dev \
    default-mysql-client \
    fonts-liberation \
    ghostscript \
    gsfonts \
    imagemagick \
    locales \
    mercurial \
    iproute2 \
    libpq-dev \
    pandoc \
    pkg-config \
    postgresql-client \
    subversion \
    && sudo rm -rf /var/lib/apt/lists/*

# The Bazaar tests with non-ASCII paths run in this locale, the same way as
# .github/workflows/tests.yml runs test/unit/repository_bazaar_test.rb with
# LANG=en_US.ISO8859-1.
RUN echo "en_US ISO-8859-1" | sudo tee -a /etc/locale.gen > /dev/null \
    && sudo locale-gen

# /usr/bin/brz of Breezy 3.3 is a launcher written in Rust, which panics when
# an argument is not valid UTF-8, such as the Latin-1 paths of the Bazaar tests
# above (https://www.redmine.org/issues/42024). Redmine runs "bzr", so put a
# "bzr" that starts Breezy through Python, which accepts any bytes, ahead of it
# on PATH.
RUN printf '%s\n' '#!/bin/sh' 'exec /usr/bin/python3 -m breezy "$@"' \
    | sudo tee /usr/local/bin/bzr > /dev/null \
    && sudo chmod 0755 /usr/local/bin/bzr

# ImageMagick 7 dropped the "convert" entry point, but Redmine::Thumbnail still
# calls it. Provide it when only "magick" is installed.
RUN command -v convert > /dev/null \
    || sudo ln -s "$(command -v magick)" /usr/local/bin/convert

# Debian's ImageMagick refuses to read PDFs, which makes the attachment
# thumbnail tests fail. Upstream CI does the same thing, see
# .github/actions/setup-redmine/action.yml.
RUN for dir in /etc/ImageMagick-6 /etc/ImageMagick-7; do \
      test -d "${dir}" || continue; \
      printf '%s\n' \
        '<policymap>' \
        '<policy domain="coder" rights="read | write" pattern="PDF" />' \
        '</policymap>' | sudo tee "${dir}/policy.xml" > /dev/null; \
    done

# Ruby is installed here rather than by settings.d.example/43-ruby, whose
# "ruby@latest" may be newer than what Redmine's Gemfile accepts. This comes
# after the run_at_docker_build step above, so the version from
# .devcontainer/.env stays the global default even when 43-ruby is in
# settings.d.
RUN test -n "${RUBY_VERSION}" \
    && mise use -g "ruby@${RUBY_VERSION}" \
    && ruby --version

# Node.js runs Playwright MCP and stylelint (see .github/workflows/linters.yml,
# which drives it through yarn). Playwright MCP drives the Chromium installed
# above instead of downloading a browser of its own, see /.mcp.json.
RUN mise use -g "node@${NODE_VERSION}" \
    && npm install --global yarn @playwright/mcp \
    && mise reshim \
    && playwright-mcp --version

# Gems are installed into the bind-mounted workspace (see BUNDLE_PATH in
# docker-compose.yml), so make bin/ of the workspace reachable too.
ENV PATH="/workspaces/redmine/bin:${PATH}"

# Spinel (https://github.com/matz/spinel), the ahead-of-time compiler of Ruby,
# and roundhouse (https://github.com/roundhouse-rb/roundhouse), which turns a
# Rails application into plain Ruby that Spinel compiles, for the experiment of
# building Redmine with Spinel.
# - clang: roundhouse recommends it for "spin build", which compiles one large
#   C file about twice as fast as gcc does. It does not replace "cc", so run
#   "CC=clang spin build". It also generates roundhouse's bindings to Prism
#   below, together with libclang-dev.
# - libjemalloc-dev: the spin.toml that roundhouse writes names jemalloc as the
#   allocator, and "spin build" fails without it.
# - libsqlite3-dev, sqlite3: the compiled application links -lsqlite3 by
#   default, and its README seeds the database with the sqlite3 command.
# hadolint ignore=DL3008
RUN sudo apt-get update \
    && sudo env -- DEBIAN_FRONTEND=noninteractive \
    apt-get -y install --no-install-recommends \
    clang \
    libclang-dev \
    libjemalloc-dev \
    libsqlite3-dev \
    sqlite3 \
    && sudo rm -rf /var/lib/apt/lists/*

# Both are built from a commit of their default branches rather than from a
# release: Spinel changes every day, and roundhouse's main is what its CI tests
# against Spinel's master. roundhouse's release of 2026.9.18 is too old for
# Spinel's master, which refuses the RBS it writes. Bump the two commits
# together.
#
# "make deps" fetches the C sources of the prism and rbs gems from
# rubygems.org. "spinel --version" says "unreleased", because the shallow fetch
# brings no tags, followed by the commit.
ARG SPINEL_COMMIT=bdd41929e3387e697435bb271e22d363f0249490
RUN tmp_path="$(mktemp -d)" \
    && git init -q "${tmp_path}" \
    && git -C "${tmp_path}" fetch -q --depth 1 https://github.com/matz/spinel.git "${SPINEL_COMMIT}" \
    && git -C "${tmp_path}" -c advice.detachedHead=false checkout -q FETCH_HEAD \
    && make -C "${tmp_path}" deps \
    && make -C "${tmp_path}" -j"$(nproc)" \
    && sudo make -C "${tmp_path}" install \
    && sudo rm -rf "${tmp_path}" \
    && spinel --version

# roundhouse ships a Linux binary only for its releases, so build it with the
# Rust toolchain that its rust-toolchain.toml names. The toolchain is
# installed into a temporary directory and removed in the same step, so that
# Rust is left out of the image; settings.d.example/47-rust is the way to have
# it.
ARG ROUNDHOUSE_COMMIT=81bf8c53d3ef9f92c1949a2e77357331311513d1
ARG ROUNDHOUSE_RUST_VERSION=1.98.1
RUN tmp_path="$(mktemp -d)" \
    && export CARGO_HOME="${tmp_path}/cargo" RUSTUP_HOME="${tmp_path}/rustup" \
    && curl -fsSL --retry 3 --retry-all-errors https://sh.rustup.rs \
    | sh -s -- -y -q --no-modify-path --profile minimal \
    --default-toolchain "${ROUNDHOUSE_RUST_VERSION}" \
    && "${CARGO_HOME}/bin/cargo" install --locked --root "${tmp_path}/roundhouse" \
    --git https://github.com/roundhouse-rb/roundhouse.git --rev "${ROUNDHOUSE_COMMIT}" \
    --bin roundhouse roundhouse \
    && sudo install -m 755 "${tmp_path}/roundhouse/bin/roundhouse" /usr/local/bin/roundhouse \
    && rm -rf "${tmp_path}" \
    && roundhouse --version
