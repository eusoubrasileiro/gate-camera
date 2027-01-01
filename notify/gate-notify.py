#!/usr/bin/env python3
"""Tells the family's phones that somebody is at the gate. Runs on the Orange Pi (gate-notify.service).

Reads Frigate's alerts every 2 seconds and sends text and time through ntfy, never a picture.
Tapping the notice opens the live gate; its button opens the recording. Both need the home Wi-Fi.
"""
import json
import os
import sys
import time
import urllib.request

FRIGATE = os.environ.get("FRIGATE_URL", "http://127.0.0.1:5000")
NTFY = os.environ.get("NTFY_URL", "https://ntfy.sh")
PAGE = os.environ.get("PAGE_URL", "http://portao.lan")
QUIET = 180  # seconds between two notices, unless a person shows up after a car
STALE = 120  # an alert not sent within this time is old news
DAY = range(7, 17)  # hours with full light in every season
NAMES = {"person": "Pessoa", "car": "Carro", "motorcycle": "Moto"}


class Gate:
    def __init__(self):
        self.done = None  # alert id -> a person was already in it. None until the first answer
        self.first = {}  # alert id -> when it was first read here with somebody to tell about
        self.last = float("-inf")  # when the last notice went out
        self.last_person = False

    def pick(self, alerts, now):
        """The alert to tell about now, or None. Alerts from before the start are never told."""
        names = {a["id"]: labels(a, now) for a in alerts}
        seen = {i: "person" in found for i, found in names.items()}
        if self.done is None:
            self.done = seen
            return None
        self.done = {i: p for i, p in self.done.items() if i in seen}
        self.first = {i: self.first.get(i, now) for i in seen if names[i]}
        for alert in sorted(alerts, key=lambda a: a["start_time"]):
            person = seen[alert["id"]]
            if not names[alert["id"]] or self.done.get(alert["id"], None) in (True, person):
                continue
            quiet = now - self.last < QUIET and (self.last_person or not person)
            # Not start_time: it is when the person was first seen, maybe minutes before reaching the gate.
            late = now - min(self.first[alert["id"]], alert.get("end_time") or now) > STALE
            if quiet or (alert["id"] not in self.done and late):
                self.done[alert["id"]] = person
                continue
            return alert
        return None

    def told(self, alert, now):
        self.done[alert["id"]] = self.last_person = "person" in labels(alert, now)
        self.last = now


def labels(alert, now):
    """What is at the gate. By day a person counts only on our side of the street; a vehicle only if it stops."""
    day = time.localtime(now).tm_hour in DAY
    zone = {"person": "our_side" if day else "gate_area", "car": "gate_vehicle", "motorcycle": "gate_vehicle"}
    return [name for name in NAMES if any(o == name and zone[name] in zones for o, zones in alert["seen"])]


def notice(alert, topic, now):
    what = " e ".join(NAMES[name] for name in labels(alert, now)).capitalize()
    person = "person" in labels(alert, now)
    at = time.strftime("%H:%M", time.localtime(now))
    return {
        "topic": topic,
        "title": f"{what} no portão",
        "message": f"Às {at}. Toque para ver ao vivo.",
        "priority": 4 if person else 3,
        "tags": ["bust_in_silhouette" if person else "car"],
        "click": PAGE,
        "actions": [
            {"action": "view", "label": "Ver ao vivo", "url": PAGE},
            {"action": "view", "label": "Ver gravação", "url": f"{PAGE}/review?id={alert['id']}"},
        ],
    }


def fetch(now, api=f"{FRIGATE}/api"):
    """The alerts of the last hour, each with the objects seen in it and the zones they entered. Those come from the
    objects: Frigate does not add to an alert the zones entered after it began."""
    def get(path):
        with urllib.request.urlopen(api + path, timeout=8) as answer:
            return json.load(answer)
    alerts = get(f"/review?severity=alert&limit=20&after={now - 3600:.0f}")
    objects = {e["id"]: (e["label"], e["zones"]) for e in
               get(f"/events?limit=300&include_thumbnails=0&after={now - 7200:.0f}")} if alerts else {}
    return [{**a, "seen": [objects[i] for i in a["data"]["detections"] if i in objects]} for a in alerts]


def send(message):
    request = urllib.request.Request(NTFY, json.dumps(message).encode(), {"Content-Type": "application/json"})
    urllib.request.urlopen(request, timeout=10).close()


def main():
    topic, gate, problem = os.environ["NTFY_TOPIC"], Gate(), None
    while True:
        try:
            now = time.time()
            alert = gate.pick(fetch(now), now)
            if alert:
                send(notice(alert, topic, now))
                gate.told(alert, now)
                print("sent:", ", ".join(labels(alert, now)), alert["id"], f"{time.time() - alert['start_time']:.1f}s after it started")
            problem = None
        except (OSError, ValueError, KeyError) as error:  # Frigate or the internet is away: try again
            if str(error) != problem:
                problem = str(error)
                print("waiting:", problem, file=sys.stderr)
        sys.stdout.flush()
        time.sleep(float(os.environ.get("EVERY", 2)))


if __name__ == "__main__":
    main()
