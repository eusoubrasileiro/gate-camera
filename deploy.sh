#!/usr/bin/env bash
# Copies the files to the Orange Pi and restarts the gate camera. Usage: ./deploy.sh [ssh host]
set -euo pipefail
cd "$(dirname "$0")"
host=${1:-orangepi5} dir=/mnt/work/frigate
ssh "$host" "mountpoint -q /mnt/work && mkdir -p $dir/stack $dir/config $dir/media && test -f $dir/stack/.env" ||
  { echo "On $host: /mnt/work must be mounted and $dir/stack/.env must exist (see .env.example)" >&2; exit 1; }
scp -q compose.yml front.conf "$host:$dir/stack/"
scp -q config.yml "$host:$dir/config/config.yml"
ssh "$host" "cd $dir/stack && sudo docker compose up -d && sudo docker compose restart"
