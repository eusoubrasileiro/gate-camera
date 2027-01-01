#!/usr/bin/env bash
# Checks config.yml and the notice rules against real day and night recordings before it goes live. Takes about 20 minutes.
# Usage: eval/run.sh [ssh host]          compares with the last accepted result, eval/baseline.json
#        ACCEPT=1 eval/run.sh            also makes this the accepted result, when nothing got worse
# The recordings show the family and the street: they stay on the Orange Pi and never go into this repository.
set -euo pipefail
cd "$(dirname "$0")"
host=${1:-orangepi5} dir=/mnt/work/frigate/eval
mapfile -t names < <(awk '!/^#/ && NF {print $1}' cases.txt)
scp -q ../config.yml ../notify/gate-notify.py replay.py "$host:$dir/"
image=$(awk '$1=="image:" && /frigate/ {print $2}' ../compose.yml)
# shellcheck disable=SC2029  # meant to expand here
ssh "$host" "python3 $dir/replay.py $image ${names[*]}" >last.json
python3 judge.py "$(cat ../config.yml ../notify/gate-notify.py | sha256sum | cut -d' ' -f1)"
