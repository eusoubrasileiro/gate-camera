#!/usr/bin/env bash
# Copies the files to the Orange Pi and restarts the gate camera. Usage: ./deploy.sh [ssh host]
set -euo pipefail
cd "$(dirname "$0")"
host=${1:-orangepi5} dir=/mnt/work/frigate
ssh "$host" "mountpoint -q /mnt/work && mkdir -p $dir/stack $dir/config $dir/media && test -f $dir/stack/.env" ||
  { echo "On $host: /mnt/work must be mounted and $dir/stack/.env must exist (see .env.example)" >&2; exit 1; }
scp -q compose.yml front.conf "$host:$dir/stack/"
scp -q config.yml "$host:$dir/config/config.yml"
scp -q recover/gate-recover.{sh,service,timer} notify/gate-notify.{py,service} "$host:/tmp/"
ssh "$host" 'set -e
  sudo install -m 755 /tmp/gate-recover.sh /usr/local/sbin/gate-recover
  sudo install -m 644 /tmp/gate-recover.service /tmp/gate-recover.timer /tmp/gate-notify.service /etc/systemd/system/
  sudo install -m 755 /tmp/gate-notify.py /usr/local/bin/gate-notify
  rm /tmp/gate-recover.{sh,service,timer} /tmp/gate-notify.{py,service}
  sudo test -f /etc/gate-recover.conf || echo "No /etc/gate-recover.conf: warnings about power cuts are off" >&2
  sudo systemctl daemon-reload && sudo systemctl enable -q --now gate-recover.timer
  if sudo test -f /etc/gate-notify.conf; then sudo systemctl enable -q gate-notify && sudo systemctl restart gate-notify
  else echo "No /etc/gate-notify.conf: visitor notices are off" >&2; fi'
ssh "$host" "cd $dir/stack && sudo docker compose up -d && sudo docker compose restart"
