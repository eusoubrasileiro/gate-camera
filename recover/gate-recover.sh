#!/usr/bin/env bash
# Brings the gate camera back by itself after a power cut. Runs every minute as root on the
# Orange Pi (gate-recover.timer), from the SD card, because the disks are what can be missing.
#
#   disk there but not mounted   -> mount it, start Docker and the file share
#   disk gone or not answering   -> restart the Pi: the USB box only comes back with a restart
#   page not answering           -> start the containers again, then Docker itself
#   camera without a picture     -> only tell: nothing here can fix it
#
# Restarts wait longer each time (3, 10, then 30 min after start-up) and the count is forgotten only
# after 30 good minutes, so a failing disk box never puts the Pi in a restart loop. For the file
# share's disk alone, or a disk that needs repair, it gives up and keeps the camera running.
# Counting is by run and by uptime, never by the clock: the Pi has no clock battery.
# Phone messages go through ntfy, and wait in a queue while there is no internet.
set -uo pipefail

CONF=${CONF:-/etc/gate-recover.conf}            # NTFY_TOPIC=...  (mode 600)
STATE=${STATE:-/var/lib/gate-recover}           # survives a restart
RUN=${RUN:-/run/gate-recover}                   # cleared by a restart
STACK=${STACK:-/mnt/work/frigate/stack}
CAMERA_DISK=${CAMERA_DISK:-/mnt/work}
SHARE_DISK=${SHARE_DISK:-/mnt/store}
FSTAB=${FSTAB:-/etc/fstab}
UPTIME_FILE=${UPTIME_FILE:-/proc/uptime}
BY_UUID=${BY_UUID:-/dev/disk/by-uuid}
BOOT_ID=${BOOT_ID:-/proc/sys/kernel/random/boot_id}
NTFY_URL=${NTFY_URL:-https://ntfy.sh}
DISK_RUNS=3      # bad runs in a row before a restart
APP_RUNS=5       # bad runs in a row before the containers are touched (Frigate needs ~1 min to start)
APP_RETRY=15     # runs between two attempts on the containers
STABLE=30        # good minutes since start-up before the restart count is forgotten
PROBE_SECONDS=${PROBE_SECONDS:-20}
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"

mkdir -p "$RUN"; mkdir -p "$STATE/queue" 2>/dev/null
exec 9>"$RUN/lock"; flock -n 9 || exit 0

get() { cat "$1" 2>/dev/null || echo "${2:-0}"; }
put() { printf '%s\n' "$2" >"$1.tmp" && mv "$1.tmp" "$1"; }
bump() { local n=$(($(get "$RUN/$1") + 1)); put "$RUN/$1" "$n"; echo "$n"; }
uptime_min() { local s; read -r s _ <"$UPTIME_FILE"; echo $((${s%%.*} / 60)); }

send() {  # PRIORITY TAG TEXT -> prints the HTTP code, 000 when offline
  curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "Title: Portao" -H "Priority: $1" -H "Tags: $2" \
    --data-binary "$3" "$NTFY_URL/$NTFY_TOPIC" 2>/dev/null || true
}
# Queued first, so a message is never lost to a missing connection.
say() {
  logger -t gate-recover -- "$3" 2>/dev/null || true
  local n; n=$(($(get "$STATE/seq") + 1))
  { put "$STATE/seq" "$n" && put "$STATE/queue/$(printf %08d "$n")" "$1"$'\n'"$2"$'\n'"$3"; } 2>/dev/null && return
  [ -z "${NTFY_TOPIC:-}" ] || send "$@" >/dev/null   # SD card full or read-only
}
flush() {
  local f p tag text
  [ -n "${NTFY_TOPIC:-}" ] || return 0
  for f in "$STATE"/queue/*; do
    [ -f "$f" ] || continue
    case $f in *.tmp) rm -f "$f"; continue ;; esac
    { read -r p; read -r tag; read -r text; } <"$f"
    case $(send "$p" "$tag" "$text") in
      2??) rm -f "$f" ;;
      400|413) logger -t gate-recover "message refused, dropped: $f"; rm -f "$f" ;;
      *) return 0 ;;
    esac
  done
}
finish() { flush; exit 0; }

# --- disks -------------------------------------------------------------------------------------
# Reads past the cache: a dead disk box can leave the folder looking normal. A frozen read cannot
# be killed, so it is left behind (without our lock) instead of waited for.
answers() {
  local mark=$RUN/probe${1//\//-} p
  p=$(get "$mark.pid" "")
  [ -n "$p" ] && tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline" | grep -qF "$mark" && return 1
  rm -f "$mark.ok"
  # shellcheck disable=SC2016  # expanded by the inner shell
  setsid bash -c 'echo $$ >"$2.pid"; dd if="$1" of=/dev/null bs=4096 count=1 iflag=direct && : >"$2.ok"' _ "$2" "$mark" \
    </dev/null >/dev/null 2>&1 9>&- &
  for _ in $(seq $((PROBE_SECONDS * 20))); do
    [ -e "$mark.ok" ] && return 0
    kill -0 $! 2>/dev/null || { [ -e "$mark.ok" ]; return; }
    sleep 0.05
  done
  return 1
}
disk_state() {  # MOUNT -> ok, unmounted or gone
  local mp=$1 uuid dev opts
  uuid=$(awk -v m="$mp" '$2==m && $1 ~ /^UUID=/ {sub("UUID=","",$1); print $1}' "$FSTAB")
  [ -n "$uuid" ] || { logger -t gate-recover "$mp has no UUID line in fstab: not checked"; echo ok; return; }
  dev=$BY_UUID/$uuid
  if [ ! -e "$dev" ] || ! answers "$mp" "$dev"; then echo gone; return; fi
  mountpoint -q "$mp" || { echo unmounted; return; }
  opts=$(findmnt -n -o SOURCE,OPTIONS "$mp" | tail -1)
  # Mounted from a device that dropped and came back under another name, or read-only after errors.
  [ "$(readlink -f "$dev")" = "${opts%% *}" ] || { echo gone; return; }
  case ",${opts##* }," in *,ro,*) echo gone; return ;; esac
  echo ok
}

# restart_pi LIMIT HELP -> restarts when it is time; after LIMIT restarts asks for help, once
restart_pi() {
  local limit=$1 help=$2 tries wait
  # A disk check after a power cut can take long. Never cut it short (unless it froze: 3 h).
  if pgrep -x 'fsck.ext4|e2fsck' >/dev/null && [ "$(bump fsck)" -lt 180 ]; then return 0; fi
  tries=$(get "$STATE/restarts")
  if [ "$tries" -ge 2 ] || [ "$tries" -ge "$limit" ]; then
    [ -e "$STATE/helped" ] || [ -e "$RUN/helped" ] ||
      { say 5 rotating_light "$help"; put "$STATE/helped" 1 2>/dev/null; put "$RUN/helped" 1; }
    [ "$tries" -lt "$limit" ] || return 0
  fi
  case $tries in 0) wait=3 ;; 1) wait=10 ;; *) wait=30 ;; esac
  put "$STATE/restarts" $((tries + 1)) 2>/dev/null && [ "$(get "$STATE/restarts")" = $((tries + 1)) ] || wait=60
  if [ "$(uptime_min)" -lt "$wait" ]; then put "$STATE/restarts" "$tries" 2>/dev/null; return 0; fi
  [ "$tries" -ge 2 ] || say 4 warning "Um disco do Orange Pi parou. Reiniciando sozinho (tentativa $((tries + 1)))."
  flush; sync -f "$STATE"
  systemctl reboot
  exit 0
}

camera_disk=$(disk_state "$CAMERA_DISK")
share_disk=$(disk_state "$SHARE_DISK")
PLUG="O disco do Orange Pi nao voltou depois de reiniciar. Veja se a caixa dos discos esta ligada na tomada e no Orange Pi."
REPAIR="Um disco do Orange Pi liga mas nao abre: precisa de reparo. Peca ao Claude para olhar."

if [ "$camera_disk$share_disk" = okok ]; then
  rm -f "$RUN/disk" "$RUN/fsck"
else
  for mp in "$CAMERA_DISK:$camera_disk" "$SHARE_DISK:$share_disk"; do
    [ "${mp#*:}" = unmounted ] || continue
    unit=$(systemd-escape -p --suffix=mount "${mp%:*}")
    systemctl reset-failed "$unit" 2>/dev/null; timeout 100 systemctl start "$unit"
  done
  if [ "$(bump disk)" -ge "$DISK_RUNS" ]; then
    case $camera_disk:$share_disk in
      gone:*) restart_pi 999999 "$PLUG Vou tentar de novo a cada meia hora." ;;
      *:gone) restart_pi 2 "$PLUG So a pasta compartilhada esta parada." ;;
      *) restart_pi 1 "$REPAIR" ;;
    esac
  fi
  # Without its disk the camera cannot run, so there is nothing more to check.
  [ "$camera_disk" = ok ] || finish
fi

# --- services, page and camera ------------------------------------------------------------------
systemctl is-active -q docker || { systemctl reset-failed docker 2>/dev/null; timeout 60 systemctl start --no-block docker; }
[ "$share_disk" != ok ] || systemctl is-active -q smbd ||
  { systemctl reset-failed smbd 2>/dev/null; timeout 60 systemctl start --no-block smbd; }

page=$(curl -s -m 8 -o /dev/null -w '%{http_code}' http://127.0.0.1/health || true)
fps=$(curl -s -m 8 http://127.0.0.1:5000/api/stats |
  python3 -c 'import json,sys; print(int(json.load(sys.stdin)["cameras"]["gate"]["camera_fps"] > 0))' 2>/dev/null || echo x)

if [ "$page" != 200 ] || [ "$fps" = x ]; then
  n=$(($(bump app) - APP_RUNS))
  if [ "$n" -ge 0 ] && [ $((n % APP_RETRY)) -eq 0 ]; then
    [ "$n" -gt 0 ] || say 4 warning "A pagina do portao parou. Religando sozinho."
    [ "$n" -ne $((2 * APP_RETRY)) ] || say 5 rotating_light "A pagina do portao nao voltou sozinha. Peca ao Claude para olhar."
    flush; put "$RUN/told" 1
    if [ "$n" -gt 0 ]; then timeout 180 systemctl restart docker; fi
    (cd "$STACK" && timeout 240 docker compose up -d --force-recreate) >/dev/null 2>&1 ||
      logger -t gate-recover "docker compose failed"
  fi
  finish
fi
rm -f "$RUN/app"

if [ "$fps" = 0 ]; then
  if [ "$(bump camera)" -eq "$APP_RUNS" ]; then
    put "$RUN/told" 1
    say 4 camera "O portao esta sem imagem: camera ou repetidor Xiaomi sem energia ou sem Wi-Fi."
  fi
  finish
fi
rm -f "$RUN/camera"

# --- the camera works ---------------------------------------------------------------------------
boot=$(get "$BOOT_ID")
if [ "$(get "$STATE/boot" "$boot")" != "$boot" ]; then
  say 3 white_check_mark "O Orange Pi reiniciou (queda de luz?) e o portao voltou a funcionar."
elif [ -e "$RUN/told" ]; then
  say 3 white_check_mark "O portao voltou a funcionar."
fi
rm -f "$RUN/told"
# Written only when something changed: the SD card wears out with writes.
[ "$(get "$STATE/boot" -)" = "$boot" ] || put "$STATE/boot" "$boot"
if [ "$camera_disk$share_disk" = okok ] && [ "$(uptime_min)" -ge "$STABLE" ]; then
  [ "$(get "$STATE/restarts")" = 0 ] || put "$STATE/restarts" 0
  rm -f "$STATE/helped" "$RUN/helped"
fi
finish
