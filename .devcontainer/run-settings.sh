#!/bin/sh

# Runs one kind of script from every directory in .devcontainer/settings.d, in
# directory name order, e.g.
#
#   .devcontainer/run-settings.sh post_start_command
#
# runs settings.d/53-github/post_start_command, then
# settings.d/63-anthropic/post_start_command, and so on, skipping the
# directories that have no such script. Each directory under settings.d is one
# self-contained setting, so that copying a single directory from
# settings.d.example is all it takes to enable it.
#
# It stops at the first script that fails and exits with its status, the way
# "run-parts --exit-on-error" does. Progress goes to stderr, so the scripts'
# own stdout stays clean: firewall.sh reads the hosts and networks to allow from
# the stdout of allow_hosts and allow_networks.
#
# initializeCommand runs this on the host, which may be macOS, and the
# Dockerfile runs it while building the image, so it only uses POSIX sh.

set -eu

if test "$#" -ne 1
then
  echo "usage: $0 SCRIPT_NAME" >&2
  exit 1
fi

script_name="$1"

# settings.d is looked up next to this script rather than from the current
# directory, so that firewall.sh can be run from anywhere and the Dockerfile can
# mount both into a directory of its own.
settings_path="$(dirname "$0")/settings.d"

if ! test -d "${settings_path}"
then
  echo "$0: ${settings_path}: not a directory" >&2
  exit 1
fi

# Directory names follow the rule run-parts applies to file names: anything
# holding a character outside [A-Za-z0-9_-] is ignored, which skips .keep as well
# as editor backups and leftovers such as "53-github.orig". LC_ALL=C keeps both
# that character range and the execution order from depending on the host
# locale.
LC_ALL=C
export LC_ALL

for setting_path in "${settings_path}"/*
do
  # The glob stays literal when the directory is empty.
  test -d "${setting_path}" || continue

  case "${setting_path##*/}" in
    *[!A-Za-z0-9_-]*)
      continue
      ;;
  esac

  path="${setting_path}/${script_name}"
  test -f "${path}" || continue
  if ! test -x "${path}"
  then
    echo "run-settings: ${path} is not executable. Skipping." >&2
    continue
  fi

  echo "run-settings: executing ${path}" >&2

  # "|| code=$?" keeps set -e from firing here, so that the failure can be
  # reported before exiting.
  code=0
  "${path}" || code="$?"

  if test "${code}" -ne 0
  then
    echo "run-settings: ${path} exited with return code ${code}" >&2
    exit "${code}"
  fi
done
