#!/usr/bin/env python3
"""Runs on the Orange Pi (see run.sh): plays each recording, in real time, through a second Frigate that has
the settings under test, and writes when the phone would get the first notice. The live camera keeps working meanwhile."""
import importlib.util
import json
import os
import pathlib
import re
import subprocess
import sys
import time
import urllib.request

BASE = pathlib.Path("/mnt/work/frigate/eval")
LEAD = 30  # seconds of still picture at the start of each padded recording, while Frigate starts
PAIR = 1  # recordings at once: with 2, the AI chip skipped frames that it does not skip live
NOON, MIDNIGHT = 1798815600, 1798858800  # by the name of the recording: notices have a day and a night rule
API = "http://127.0.0.1:5001/api"


spec = importlib.util.spec_from_file_location("notify", BASE / "gate-notify.py")
notify = importlib.util.module_from_spec(spec)
os.environ["TZ"] = "America/Sao_Paulo"
time.tzset()
spec.loader.exec_module(notify)


def get(path):
    with urllib.request.urlopen(API + path, timeout=5) as answer:
        return json.load(answer)


def settings(names):
    """The real config.yml with recordings in place of the camera."""
    text = (BASE / "config.yml").read_text()
    head, camera = text.split("\ncameras:\n")
    head = re.sub(r"\ngo2rtc:\n(?:[ #].*\n|\n)*", "\n", head + "\n")
    camera = re.sub(r"    live:\n(?:      .*\n)+", "", camera)
    body = camera.split("  gate:\n", 1)[1]
    out = head + "\ncameras:\n"
    for name in names:
        one = body.replace("rtsp://127.0.0.1:8554/gate", f"/clips/{name}.mp4")
        one = one.replace("input_args: preset-rtsp-restream", "input_args: -re")
        out += f"  {name}:\n{one.rstrip()}\n"
    return out


def length(name):
    probe = ["sudo", "docker", "exec", "frigate-eval", "/usr/lib/ffmpeg/6.0/bin/ffprobe", "-v", "error",
             "-show_entries", "format=duration", "-of", "csv=p=0", f"/clips/{name}.mp4"]
    return float(subprocess.run(probe, capture_output=True, text=True, check=True).stdout)


def stop():
    subprocess.run(["sudo", "docker", "rm", "-f", "frigate-eval"], capture_output=True)


def play(names, image, again=True):
    stop()
    config = BASE / "run"
    subprocess.run(["sudo", "rm", "-rf", str(config)], check=True)
    config.mkdir()
    (config / "config.yml").write_text(settings(names))
    subprocess.run(
        ["sudo", "docker", "run", "-d", "--name", "frigate-eval", "--shm-size=256m", "--memory=3g",
         "--security-opt=apparmor=unconfined", "--security-opt=systempaths=unconfined",
         "--device=/dev/dri", "--device=/dev/dma_heap", "--device=/dev/rga", "--device=/dev/mpp_service",
         "-v", "/sys/:/sys/:ro", "-v", f"{config}:/config", "-v", f"{BASE}/padded:/clips:ro",
         "-v", "/mnt/work/frigate/config/model_cache:/config/model_cache:ro",
         "--tmpfs=/tmp/cache:size=300m", "--tmpfs=/media/frigate:size=600m", "-e", "TZ=America/Sao_Paulo",
         "-e", "FRIGATE_CAM_USER=x", "-e", "FRIGATE_CAM_PASSWORD=x", "-p", "127.0.0.1:5001:5000", image],
        check=True, stdout=subprocess.DEVNULL)
    begun, alerts, skipped, limit = {}, {}, 0, time.time() + 90
    end = None
    while time.time() < (end or limit):
        time.sleep(1)
        now = time.time()
        try:
            cameras = get("/stats")["cameras"]
            for name in names:
                if name not in begun and cameras[name]["camera_fps"] > 0:
                    begun[name] = now
                skipped = max(skipped, cameras[name]["skipped_fps"])
            if len(begun) == len(names) and not end:
                end = max(begun[n] + length(n) for n in names)
            for review in notify.fetch(now, API):
                if review["camera"] in begun:
                    name = review["camera"]
                    if not notify.labels(review, NOON if name.startswith("day") else MIDNIGHT):
                        continue
                    alerts.setdefault(name, round(max(0, now - begun[name] - LEAD)))
        except (OSError, ValueError, KeyError):
            continue
    missing = set(names) - set(begun)
    stop()
    if missing and again:
        print("did not play, once more:", missing, file=sys.stderr, flush=True)
        return play(names, image, again=False)
    if missing:
        sys.exit(f"did not play: {missing}")
    return {n: alerts.get(n) for n in names}, skipped


def main():
    names = sys.argv[2:]
    result, worst = {}, 0
    try:
        for i in range(0, len(names), PAIR):
            got, skipped = play(names[i:i + PAIR], sys.argv[1])
            result.update(got)
            worst = max(worst, skipped)
            print(got, "skipped", skipped, file=sys.stderr, flush=True)
    finally:
        stop()
    print(json.dumps({"seconds": result, "skipped_fps": worst}))


main()
