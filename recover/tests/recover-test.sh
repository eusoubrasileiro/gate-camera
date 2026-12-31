#!/usr/bin/env bash
# Runs gate-recover.sh against stubbed system commands. No root, no network. Usage: ./recover-test.sh
set -uo pipefail
here=$(dirname "$(readlink -f "$0")"); fail=0
new() {
  T=$(mktemp -d); mkdir -p "$T/bin" "$T/uuid"; touch "$T/uuid/A" "$T/uuid/B" "$T/calls" "$T/sent"
  printf 'UUID=A /mnt/a ext4 defaults 0 2\nUUID=B /mnt/b ext4 defaults 0 2\n' >"$T/fstab"; echo "NTFY_TOPIC=t" >"$T/conf"
  echo "9999 0" >"$T/uptime"; echo 200 >"$T/page"; echo 5 >"$T/fps"; echo rw >"$T/opts"; echo b1 >"$T/boot"
  touch "$T/m_a" "$T/m_b" "$T/net" "$T/docker" "$T/smbd"
  cat >"$T/bin/stub" <<'S'
#!/usr/bin/env bash
c=${0##*/}
case $c in
  systemctl|docker) echo "$c $*" >>"$T/calls"
    [ "$1" != is-active ] || [ -e "$T/${!#}" ] ;;
  mountpoint) [ -e "$T/m_${2##*/}" ] ;;
  findmnt) u=A; [ "${!#}" = /mnt/b ] && u=B; echo "$(readlink -f "$T/uuid/$u") $(cat "$T/opts"),noatime" ;;
  pgrep) [ -e "$T/fsck" ] ;;
  curl) case "$*" in
      *health*) cat "$T/page" ;;
      *stats*) [ "$(cat "$T/page")" = 200 ] && echo "{\"cameras\":{\"gate\":{\"camera_fps\":$(cat "$T/fps")}}}" ;;
      *) if [ -e "$T/net" ]; then
           while [ "$1" != --data-binary ]; do shift; done
           if [ -e "$T/refuse" ]; then rm "$T/refuse"; echo 400; else echo "$2" >>"$T/sent"; echo 200; fi
         else echo 000; exit 6; fi ;;
    esac ;;
esac
S
  cat >"$T/bin/dd" <<'S'
#!/usr/bin/env bash
[ ! -e "$T/dead" ] || exit 1
[ ! -e "$T/frozen" ] || exec -a "$T/ddreal/dd" bash -c 'trap "" TERM; while sleep 1; do :; done'
S
  chmod +x "$T/bin/stub" "$T/bin/dd"
  for c in systemctl docker mountpoint findmnt pgrep curl logger sync; do ln -s stub "$T/bin/$c"; done
  export T; go 1; : >"$T/calls"; : >"$T/sent"
}
go() { for _ in $(seq "$1"); do
  env PATH="$T/bin:$PATH" CONF="$T/conf" STATE="$T/state" RUN="$T/run" STACK="$T" CAMERA_DISK=/mnt/a SHARE_DISK=/mnt/b \
    FSTAB="$T/fstab" UPTIME_FILE="$T/uptime" BY_UUID="$T/uuid" BOOT_ID="$T/boot" PROBE_SECONDS=1 bash "$here/../gate-recover.sh" 2>>"$T/err"; done; }
boot() { rm -rf "$T/run"; echo "$(($1 * 60)) 0" >"$T/uptime"; echo "b$RANDOM$RANDOM" >"$T/boot"; }
n() { grep -c -- "$1" "$2"; }
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; fail=1; fi; }

new; go 5; is "healthy: does nothing" "$(cat "$T/calls" "$T/sent" | grep -vc is-active)" 0
new; rm "$T/uuid/A"; go 2; is "disk gone 2 runs: waits" "$(n reboot "$T/calls")" 0
go 1; is "3 runs: restarts the Pi" "$(n reboot "$T/calls")" 1; is "and tells" "$(n Reiniciando "$T/sent")" 1
boot 5; go 4; is "2nd restart waits for 10 min of uptime" "$(n reboot "$T/calls")" 1
boot 10; go 3; is "then restarts" "$(n reboot "$T/calls")" 2
boot 4; go 9; is "3rd waits" "$(n reboot "$T/calls")" 2; is "but asks for help at once, one time" "$(n tomada "$T/sent")" 1
boot 30; go 3; is "3rd restart after 30 min" "$(n reboot "$T/calls")" 3
touch "$T/uuid/A"; boot 2; go 2; is "back: tells once" "$(n "voltou a funcionar" "$T/sent")" 1
is "count kept while unproven" "$(cat "$T/state/restarts")" 3
echo "1800 0" >"$T/uptime"; go 1; is "count cleared after 30 good minutes" "$(cat "$T/state/restarts")" 0
new; for _ in 1 2 3 4 5 6; do rm -f "$T/uuid/A"; boot 5; go 3; touch "$T/uuid/A"; go 2; done; is "flapping box: no restart loop" "$(n reboot "$T/calls")" 1
new; touch "$T/dead"; go 3; is "disk not answering: restarts" "$(n reboot "$T/calls")" 1
new; touch "$T/frozen"; go 3; is "frozen read: still restarts" "$(n reboot "$T/calls")" 1; is "frozen reads do not pile up" "$(pgrep -fc "$T/ddreal/dd")" 2; pkill -KILL -f "$T/ddreal/dd"
new; echo ro >"$T/opts"; go 3; is "read-only disk: restarts" "$(n reboot "$T/calls")" 1
new; : >"$T/fstab"; go 5; is "fstab edited: never restarts" "$(n reboot "$T/calls")" 0
new; rm "$T/uuid/A"; chmod 500 "$T/state" "$T/state/queue"; for _ in 1 2 3; do boot 20; go 4; done
is "SD card read-only: no restart loop" "$(n reboot "$T/calls")" 0; chmod -R 700 "$T/state"
new; rm "$T/uuid/B"; for _ in 1 2 3 4 5; do boot 40; go 4; done
is "only the share's disk gone: 2 restarts, then stops" "$(n reboot "$T/calls")" 2; is "asks for help once" "$(n tomada "$T/sent")" 1
echo 0 >"$T/fps"; go 6; is "and still watches the camera" "$(n "sem imagem" "$T/sent")" 1
new; rm "$T/m_a"; go 1; is "not mounted: mounts" "$(n 'start mnt-a.mount' "$T/calls")" 1; touch "$T/m_a"; go 1; is "short blip: silent" "$(wc -l <"$T/sent")" 0
new; rm "$T/m_a"; for _ in 1 2 3; do boot 40; go 4; done; is "will not mount: 1 restart only" "$(n reboot "$T/calls")" 1; is "says it needs repair" "$(n reparo "$T/sent")" 1
new; rm "$T/m_a"; touch "$T/fsck"; go 9; is "disk check running: never interrupted" "$(n reboot "$T/calls")" 0
new; rm "$T/docker" "$T/smbd"; go 1; is "Docker and share stopped: starts both" "$(n 'start --no-block' "$T/calls")" 2
new; echo 502 >"$T/page"; go 4; is "page down 4 runs: waits" "$(n compose "$T/calls")" 0
go 10; is "starts the containers once" "$(n compose "$T/calls")" 1; is "tells once" "$(n parou "$T/sent")" 1
go 21; is "then restarts Docker" "$(n 'restart docker' "$T/calls")" 2; is "then asks for help" "$(n 'nao voltou sozinha' "$T/sent")" 1
new; echo 0 >"$T/fps"; go 20; is "camera off: tells once" "$(n "sem imagem" "$T/sent")" 1; is "touches nothing" "$(n 'compose\|reboot' "$T/calls")" 0
new; rm "$T/net"; echo 0 >"$T/fps"; go 6; is "no internet: nothing sent" "$(wc -l <"$T/sent")" 0
echo 5 >"$T/fps"; touch "$T/net"; go 1; is "internet back: both messages, in order" "$(head -1 "$T/sent" | grep -c imagem)$(wc -l <"$T/sent")" 12
new; rm "$T/net"; echo 0 >"$T/fps"; go 6; echo 5 >"$T/fps"; touch "$T/net" "$T/refuse"; go 1; is "refused message does not block the next" "$(wc -l <"$T/sent")" 1
exit $fail
