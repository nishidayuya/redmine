#!/bin/sh

# initializeCommand: runs on the host, from the workspace folder, before the
# container is created. The host may be macOS, so this only uses POSIX sh.

set -eu

# devcontainer.json mounts this directory at /dev_container_home, so nothing
# can start without it.
if test -z "${DOT_DEVCONTAINER_HOME:-}"
then
  echo "DOT_DEVCONTAINER_HOME is not set." >&2
  echo "Set it to the directory that holds the files to link into the" >&2
  echo "container home directory. e.g. export DOT_DEVCONTAINER_HOME=\"\$HOME/dev_container_home\"" >&2
  exit 1
fi

# runArgs passes this file to --env-file, so it must exist before the container
# is created.
test -f .devcontainer/.env.additional ||
  touch .devcontainer/.env.additional

exec .devcontainer/run-settings.sh initialize_command
