# Gate camera

Live view of the gate for the family, on any phone in the house, plus recordings of who came by.
We have no doorbell: when someone honks or shouts, open the page and look.

- **Watch:** `http://192.168.0.35` on the home Wi-Fi. It opens on the live picture; the login lasts 30 days.
- **Alerts:** the Android app [Phylax](https://github.com/sfortis/phylax), with the same address and login.
- **Recordings:** motion for 7 days; people, cars and motorcycles for 30 days.

[Frigate](https://frigate.video) runs on an Orange Pi 5, with its AI chip finding people and its video chip
decoding. A small nginx in front sends the start page to the live camera. Nothing is reachable from the internet.

| File | What it is |
| --- | --- |
| `compose.yml` | the two containers |
| `config.yml` | camera, alert area, motion masks, how long recordings stay |
| `front.conf` | start page goes to the live picture |
| `deploy.sh` | copies the files to the Orange Pi and restarts |

The camera login goes in `/mnt/work/frigate/stack/.env` on the Orange Pi, never here.
Docker there must not start before the disk: `RequiresMountsFor=/mnt/work` in a drop-in of `docker.service`.
If the camera is moved, redraw `gate_area` and the masks in `config.yml`.

The earlier version of this repository, a recorder built on [Motion](https://motion-project.github.io), is in the git history.
