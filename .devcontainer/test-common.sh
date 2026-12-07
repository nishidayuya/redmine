#!/bin/bash

# Checks that run inside the dev container. Both .devcontainer/test-devpod.sh
# and .devcontainer/test-devcontainer.sh run this same script, so that the two
# CLIs are held to the same standard.

set -eux

# The Dockerfile appends a loader for settings.d/*/dot.bashrc and
# ~/.bashrc.local.d, and for settings.d/*/dot.zshrc and ~/.zshrc.local.d, to
# each rc file. Check that an interactive shell sources the settings.d one
# first, then the local drop-ins in alphabetical order, that a setting removed
# from settings.d is no longer sourced, and that the shell still starts cleanly
# once the local directory is gone.
#
# Only the last line of the output is compared, because an interactive shell is
# free to print a banner or a warning of its own before it gets to the echo.
check_rc_d() {
  local shell="$1"
  local dir="$HOME/.${shell}rc.local.d"
  local setting_path
  local marker='echo "rc_d=[${dot_devcontainer_rc_d:-}]"'

  setting_path="$(dirname "$0")/settings.d/99-dot-devcontainer-test-rc"

  mkdir -p "$setting_path"
  echo 'dot_devcontainer_rc_d="${dot_devcontainer_rc_d:-}s"' > "$setting_path/dot.${shell}rc"

  mkdir -p "$dir"
  echo 'dot_devcontainer_rc_d="${dot_devcontainer_rc_d:-}b"' > "$dir/20-b"
  echo 'dot_devcontainer_rc_d="${dot_devcontainer_rc_d:-}a"' > "$dir/10-a"
  test "$("$shell" -i -c "$marker" 2>/dev/null | tail -n 1)" = "rc_d=[sab]"

  rm -r "$setting_path"
  test "$("$shell" -i -c "$marker" 2>/dev/null | tail -n 1)" = "rc_d=[ab]"

  rm -r "$dir"
  test "$("$shell" -i -c "$marker" 2>/dev/null | tail -n 1)" = "rc_d=[]"
}

check_rc_d bash
check_rc_d zsh

# Ruby, Node.js, Rust and a Git built from source are not part of the image by
# default. CI copies every directory of settings.d.example into settings.d, and
# the run_at_docker_build scripts of 43-ruby, 45-nodejs, 47-rust and 17-git-scm
# install them while the image is built. "mise where" only looks up an installed
# version and fails when there is none, so it proves that the Dockerfile ran
# those scripts, without installing anything here.
mise where ruby
ruby --version
# gem has to reach RubyGems through the firewall
gem install rake

mise where node
node --version
# npm itself has to work through the firewall
npm install -g es6-map

mise where rust
rustc --version
cargo --version
# cargo has to reach the crates.io registry through the firewall
rust_test_dir="$(mktemp -d)"
cargo init --vcs none --name dot_devcontainer_rust_test "$rust_test_dir"
cd "$rust_test_dir"
cargo add anyhow
cargo build
cd -

# Chromium is installed by 85-chromium/run_at_docker_build in the same way
chromium --version
chromedriver --version

# AWS CLI is installed by 87-aws-cli/run_at_docker_build. Dummy credentials get
# a request signed and sent, and STS answers it with InvalidClientTokenId, which
# proves that the endpoint is reachable through the firewall. Without the
# allowed ranges the request fails with a connection error instead.
mise where aws-cli
aws --version
aws_sts_stderr="$(
  AWS_ACCESS_KEY_ID=dummy AWS_SECRET_ACCESS_KEY=dummy \
    aws sts get-caller-identity --region us-east-1 2>&1 >/dev/null || true
)"
echo "$aws_sts_stderr"
echo "$aws_sts_stderr" | grep -q InvalidClientTokenId

mise where git
# The mise shims directory comes first in PATH, so plain "git" must resolve to
# the mise-managed build instead of /usr/bin/git. hash -r drops any path this
# shell already remembered for git.
hash -r
git --version
test "$(git --exec-path)" = "$(mise where git)/libexec/git-core"
# git-subtree is one of the contrib commands the asdf-git plugin installs by
# default, so its presence proves the contrib build step ran too.
test -x "$(git --exec-path)/git-subtree"

devcontainer --version
devpod version

# Verify connectivity to AI API endpoints (Firewall test)
# Even with dummy keys, these should connect (getting 401/403/404 instead of timeout/refusal)
check_connectivity() {
  local url=$1
  echo "Testing connectivity to $url..."
  if curl -I -sS --max-time 10 --retry 3 --retry-all-errors "$url" > /dev/null; then
    echo "Connectivity to $url: OK"
  else
    local exit_code=$?
    echo "Connectivity to $url: FAILED (curl exit code: $exit_code)"
    return 1
  fi
}

check_connectivity "https://antigravity.google/"
check_connectivity "https://api.anthropic.com/"
check_connectivity "https://api.openai.com/"
check_connectivity "https://chatgpt.com/codex/install.sh"
# The tools above were installed while the image was built, which the firewall
# does not cover, so check that the hosts they are downloaded from are still
# reachable for installing another version.
check_connectivity "https://nodejs.org/dist/"
check_connectivity "https://static.rust-lang.org/"
check_connectivity "https://mirrors.edge.kernel.org/pub/software/scm/git/"

# The networks printed by .devcontainer/settings.d/*/allow_networks are allowed
# on every port, not just 80 and 443 the way an allow_hosts entry is. Check that a connection to
# one of them really gets out, rather than only that the rules are listed.
#
# The destination is the far end of a veth pair in its own network namespace,
# which is off-box as far as routing is concerned and therefore leaves through
# the OUTPUT chain, exactly like a connection to the host or to another machine
# on the LAN. One of this container's own addresses would prove nothing: Linux
# routes those through lo, which the firewall allows unconditionally.
#
# 172.31.255.0/30 sits in 172.16.0.0/12 and is small and high enough not to
# collide with the Docker bridges.
#
# Completing the TCP handshake is all that is being asked, so the listener does
# no more than accept and close. It is the mise-managed Ruby because that is
# what 43-ruby installs, and CI enables it: the image carries no python3, and a
# listener that never starts refuses the connection exactly the way the firewall
# would, which would make this check pass for the wrong reason. Root runs the
# real binary rather than the shim on PATH, which would send mise looking at
# root's own configuration.
check_local_network() {
  local netns=dot_devcontainer_test
  local address=172.31.255.2
  local port=18080
  local ruby
  local i

  ruby="$(mise which ruby)"

  sudo ip netns add "$netns"
  sudo ip link add dot-dc-host type veth peer name dot-dc-peer
  sudo ip link set dot-dc-peer netns "$netns"
  sudo ip addr add 172.31.255.1/30 dev dot-dc-host
  sudo ip link set dot-dc-host up
  sudo ip -n "$netns" addr add "$address/30" dev dot-dc-peer
  sudo ip -n "$netns" link set dot-dc-peer up

  sudo ip netns exec "$netns" "$ruby" -rsocket -e \
    'server = TCPServer.new(ARGV[0], Integer(ARGV[1])); loop { server.accept.close }' \
    "$address" "$port" &

  # The rejection the firewall would answer with is immediate, so the retries
  # only cover the listener still starting up.
  for i in $(seq 30); do
    if ruby -rsocket -e 'TCPSocket.new(ARGV[0], Integer(ARGV[1])).close' \
      "$address" "$port"
    then
      break
    fi
    sleep 1
  done
  ruby -rsocket -e 'TCPSocket.new(ARGV[0], Integer(ARGV[1])).close' \
    "$address" "$port"

  # Deleting the namespace takes the veth pair with it, but only once the
  # listener holding it is gone.
  sudo ip netns pids "$netns" | sudo xargs --no-run-if-empty kill
  sudo ip netns delete "$netns"
}

check_local_network

# devcontainer.json maps host.docker.internal to the host-gateway, which Docker
# Engine on Linux does not provide by itself. The name has to point at the
# default gateway, the host's end of the bridge, for it to reach the host.
test "$(getent ahostsv4 host.docker.internal | awk 'NR == 1 { print $1 }')" = \
  "$(ip -4 route show default | awk '{ print $3 }')"

# Detect Antigravity connection
# Antigravity CLI authenticates via browser-based Google sign-in and stores
# its credentials under ~/.gemini. "agy models" requires a valid login, so we
# use it to probe whether the CLI is authenticated.
agy_authed=false
if agy models >/dev/null 2>&1
then
  agy_authed=true
fi

agy --version
if test "$agy_authed" = "true"
then
  agy --print "Hello, World!"
else
  agy --print --print-timeout 30s "Hello, World!" || echo "Antigravity prompt failed as expected without credentials"
fi

# Detect Claude connection
claude_authed=false
case "${ANTHROPIC_API_KEY:-}" in
  ""|dummy)
    ;;
  *)
    claude_authed=false
    ;;
esac
if test -f "$HOME/.claude/.credentials.json" && ! grep -q "dummy" "$HOME/.claude/.credentials.json"
then
  claude_authed=true
fi

claude --version
if test "$claude_authed" = true
then
  claude --no-session-persistence --print "Hello, World!"
else
  claude --no-session-persistence --print "Hello, World!" || echo "Claude prompt failed as expected with dummy credentials"
fi

# Codex CLI is installed by 65-codex/run_at_docker_build outside ~/.codex. CI
# puts a .codex directory in DOT_DEVCONTAINER_HOME, which
# link-dev-container-home.sh links in place of ~/.codex, so this also proves
# that the symlink leaves the installed release alone.
test -L "$HOME/.codex"
codex --version

# Check GitHub CLI connection
gh version
GH_TOKEN=dummy gh api https://github.com/nishidayuya/dot-devcontainer

# Check GitLab CLI connection
glab version
# The token is cleared here rather than set to a dummy value, unlike the gh
# check above: GitLab answers a request carrying an invalid token with 401 even
# for a public project, while an anonymous one succeeds. What this asserts is
# that gitlab.com is reachable through the firewall, not that credentials work.
GITLAB_TOKEN= glab api projects/gitlab-org%2Fgitlab
