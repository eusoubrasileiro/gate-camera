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
NAMES = {"person": "Pessoa", "car": "Carro", "motorcycle": "Moto"}


class Gate:
    def __init__(self):
        self.done = None  # alert id -> a person was already in it. None until the first answer
        self.first = {}  # alert id -> when it was first read here
        self.last = float("-inf")  # when the last notice went out
        self.last_person = False

    def pick(self, alerts, now):
        """The alert to tell about now, or None. Alerts from before the start are never told."""
        seen = {a["id"]: "person" in labels(a) for a in alerts}
        if self.done is None:
            self.done = seen
            return None
        self.done = {i: p for i, p in self.done.items() if i in seen}
        self.first = {i: self.first.get(i, now) for i in seen}
        for alert in sorted(alerts, key=lambda a: a["start_time"]):
            person = seen[alert["id"]]
            if not labels(alert) or self.done.get(alert["id"], None) in (True, person):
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
        self.done[alert["id"]] = self.last_person = "person" in labels(alert)
        self.last = now


def labels(alert):
    # Frigate writes "person-verified" for a recognised person.
    found = {o.split("-")[0] for o in alert["data"].get("objects", [])}
    return [name for name in NAMES if name in found]


def notice(alert, topic, now):
    what = " e ".join(NAMES[name] for name in labels(alert)).capitalize()
    person = "person" in labels(alert)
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


def fetch(now):
    url = f"{FRIGATE}/api/review?severity=alert&limit=20&after={now - 3600:.0f}"
    with urllib.request.urlopen(url, timeout=8) as answer:
        return json.load(answer)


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
                print("sent:", ", ".join(labels(alert)), alert["id"], f"{time.time() - alert['start_time']:.1f}s after it started")
            problem = None
        except (OSError, ValueError, KeyError) as error:  # Frigate or the internet is away: try again
            if str(error) != problem:
                problem = str(error)
                print("waiting:", problem, file=sys.stderr)
        sys.stdout.flush()
        time.sleep(float(os.environ.get("EVERY", 2)))


if __name__ == "__main__":
    main()
