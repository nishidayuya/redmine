#!/bin/bash

set -eu

# Builds the firewall rules from the allow_hosts and allow_networks scripts in
# .devcontainer/settings.d and applies them. post_start_command.sh runs this on
# every start; run it again by hand to apply a change to settings.d.

echo "Generating firewall rules..."

# Use a temporary file for iptables-restore
RULES_FILE=$(mktemp)
TMP_ENTRIES=$(mktemp)
TMP_NETWORKS=$(mktemp)
trap 'rm -f "$RULES_FILE" "$TMP_ENTRIES" "$TMP_NETWORKS"' EXIT

cat <<EOF > "$RULES_FILE"
*filter
:INPUT ACCEPT [0:0]
:FORWARD ACCEPT [0:0]
:OUTPUT ACCEPT [0:0]

# Flush existing rules in standard chains
-F INPUT
-F OUTPUT
-X

# Allow loopback
-A INPUT -i lo -j ACCEPT
-A OUTPUT -o lo -j ACCEPT

# Allow established and related connections
-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
-A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# Allow DNS (port 53 UDP/TCP)
-A OUTPUT -p udp --dport 53 -j ACCEPT
-A OUTPUT -p tcp --dport 53 -j ACCEPT

# Allow Google Public DNS (8.8.8.8, 8.8.4.4) for 53, 443, 853
-A OUTPUT -p udp -d 8.8.8.8 --dport 53 -j ACCEPT
-A OUTPUT -p tcp -d 8.8.8.8 --dport 53 -j ACCEPT
-A OUTPUT -p tcp -d 8.8.8.8 --dport 443 -j ACCEPT
-A OUTPUT -p tcp -d 8.8.8.8 --dport 853 -j ACCEPT

-A OUTPUT -p udp -d 8.8.4.4 --dport 53 -j ACCEPT
-A OUTPUT -p tcp -d 8.8.4.4 --dport 53 -j ACCEPT
-A OUTPUT -p tcp -d 8.8.4.4 --dport 443 -j ACCEPT
-A OUTPUT -p tcp -d 8.8.4.4 --dport 853 -j ACCEPT
EOF

# Process all entries printed by settings.d/*/allow_hosts
"$(dirname "$0")/run-settings.sh" allow_hosts > "$TMP_ENTRIES"

# Use awk to handle IP/CIDR entries efficiently
awk '
  /^[0-9.]+(\/[0-9]+)?$/ {
    printf("-A OUTPUT -p tcp -d %s --dport 80 -j ACCEPT\n", $1)
    printf("-A OUTPUT -p tcp -d %s --dport 443 -j ACCEPT\n", $1)
  }
' "$TMP_ENTRIES" >> "$RULES_FILE"

# Now handle domains
grep -vE '^[0-9.]+(\/[0-9]+)?$' "$TMP_ENTRIES" | while read -r domain; do
  [ -z "$domain" ] && continue
  IPS=$(getent ahosts "$domain" | awk '{print $1}' | sort -u | grep -E '^[0-9.]+$')
  for ip in $IPS; do
    printf -- "-A OUTPUT -p tcp -d %s --dport 80 -j ACCEPT\n" "$ip" >> "$RULES_FILE"
    printf -- "-A OUTPUT -p tcp -d %s --dport 443 -j ACCEPT\n" "$ip" >> "$RULES_FILE"
    if [ "$domain" = "github.com" ]; then
      printf -- "-A OUTPUT -p tcp -d %s --dport 22 -j ACCEPT\n" "$ip" >> "$RULES_FILE"
    fi
  done
done

# Process all entries printed by settings.d/*/allow_networks
#
# These are whole networks rather than hosts, and they are granted every port
# and every protocol instead of the 80/443 pair above. That is what reaching a
# local service takes: a database on 5432, a dev server on 3000 or a model
# server on 11434 would all stay out of reach otherwise. ICMP comes along with
# it, so ping works within those networks too.
"$(dirname "$0")/run-settings.sh" allow_networks > "$TMP_NETWORKS"

# A typo here would silently cost a rule, and the "connection refused" that
# follows looks like a firewall bug rather than a bad entry, so anything that is
# not an IPv4 address or CIDR block stops the script. Domain names are rejected
# on purpose: a network has to be a fixed range, not something resolved once at
# startup. Comments and blank lines are skipped, so an entry can explain itself.
awk '
  /^[[:space:]]*(#|$)/ {
    next
  }
  !/^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/ {
    printf("allow_networks: not an IPv4 address or CIDR block: %s\n", $0) > "/dev/stderr"
    exit 1
  }
  {
    printf("-A OUTPUT -d %s -j ACCEPT\n", $1)
  }
' "$TMP_NETWORKS" >> "$RULES_FILE"

# Reject all other output immediately
# Use tcp-reset for TCP to get immediate Connection Refused
# Use icmp-port-unreachable for others
cat <<EOF >> "$RULES_FILE"
-A OUTPUT -p tcp -j REJECT --reject-with tcp-reset
-A OUTPUT -j REJECT --reject-with icmp-port-unreachable
COMMIT
EOF

# Only this step needs root, so the script itself can be run as the remote user
# by post_start_command.sh.
echo "Applying firewall rules using iptables-restore..."
sudo iptables-restore -w < "$RULES_FILE"

echo "Firewall rules applied."
