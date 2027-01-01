# Gate camera

Live view of the gate for the family, on any phone in the house, plus recordings of who came by.
We have no doorbell: when someone honks or shouts, open the page and look.

- **Watch:** `http://portao.lan` on the home Wi-Fi (a name set on the router for 192.168.0.35). It opens on the live picture; the login lasts 30 days.
- **Alerts:** the [ntfy](https://ntfy.sh) app says when a person, car or motorcycle is at the gate; tapping it opens the live picture. Text only, no pictures leave the house.
- **Recordings:** motion for 7 days; people, cars and motorcycles for 30 days.

[Frigate](https://frigate.video) runs on an Orange Pi 5, with its AI chip finding people and its video chip
decoding. A small nginx in front sends the start page to the live camera. Nothing is reachable from the internet.

| File | What it is |
| --- | --- |
| `compose.yml` | the two containers |
| `config.yml` | camera, alert area, motion masks, how long recordings stay |
| `front.conf` | start page goes to the live picture |
| `notify/` | tells the phones that somebody is at the gate |
| `eval/` | real day and night recordings that any change to `config.yml` or `gate-notify.py` must pass before `deploy.sh` accepts it |
| `recover/` | brings everything back after a power cut, every minute, and warns the phone |
| `watch/` | a second machine warns the phone when the Orange Pi itself is dead |
| `deploy.sh` | copies the files to the Orange Pi and restarts |

The camera login goes in `/mnt/work/frigate/stack/.env` on the Orange Pi, never here.
Docker there must not start before the disk: `RequiresMountsFor=/mnt/work` in a drop-in of `docker.service`.

**Phone warnings** use [ntfy](https://ntfy.sh). The topic name is the only protection, so it stays out of here:
`NTFY_TOPIC=...` in `/etc/gate-recover.conf` (power cuts) and `/etc/gate-notify.conf` (visitors) on the Orange Pi, and the bare name in `~/uptime-gate/topic` on the
second machine (`watch/install.sh`), both mode 600. Test the recovery with `recover/tests/recover-test.sh`.

The recordings used by `eval/` show the family and the street, so they stay in `/mnt/work/frigate/eval` on the Orange Pi.
If the camera is moved, redraw `gate_area` and the masks in `config.yml`.

The earlier version of this repository, a recorder built on [Motion](https://motion-project.github.io), is in the git history.
