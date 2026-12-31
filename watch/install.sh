#!/usr/bin/env bash
# Turns on the outside watcher, on a second machine that stays on. Usage: watch/install.sh [ssh host]
# The Pi cannot tell anybody that it is dead. Needs ~/amiticia/infra and ~/uptime-gate/topic there.
set -euo pipefail
cd "$(dirname "$0")"
host=${1:-predator}
ssh "$host" 'test -s ~/uptime-gate/topic && test -x ~/amiticia/infra/hosts/watchdog/check.sh && mkdir -p ~/.config/systemd/user' ||
  { echo "On $host: ~/uptime-gate/topic or ~/amiticia/infra is missing" >&2; exit 1; }
scp -q targets.txt "$host:uptime-gate/targets.txt"
scp -q gate-watch.service gate-watch.timer "$host:.config/systemd/user/"
ssh "$host" 'systemctl --user daemon-reload && systemctl --user enable -q --now gate-watch.timer && loginctl show-user "$USER" -p Linger'
