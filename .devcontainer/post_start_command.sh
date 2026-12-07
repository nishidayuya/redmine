#!/bin/sh

# postStartCommand: runs inside the container, as the remote user, from the
# workspace folder, every time the container starts.

set -eu

# The firewall comes first: it is what the rest of the steps, and everything
# after them, run behind.
.devcontainer/firewall.sh
.devcontainer/link-dev-container-home.sh

exec .devcontainer/run-settings.sh post_start_command
