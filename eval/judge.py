#!/usr/bin/env python3
"""Compares last.json with baseline.json. Exit 1 when a recording that was right, or is new, is now wrong or much slower."""
import json
import os
import pathlib
import sys

SLOWER = 10  # seconds an alert may lose, because replays vary by a few
here = pathlib.Path(__file__).parent


def judge(cases, now, before):
    """-> rows of (name, expected, seconds, right, worse)"""
    rows = []
    for name, expected in cases:
        s, old = now[name], before.get(name, "new")
        right = None if expected == "report" else (s is not None) == (expected == "notify")
        was = old == "new" or (old is not None) == (expected == "notify")  # a new recording must be right at once
        slow = old != "new" and (s or 0) > (old or 0) + SLOWER
        worse = right is not None and was and (not right or slow)
        rows.append((name, expected, s, right, worse))
    return rows


def main():
    cases = [line.split()[:2] for line in (here / "cases.txt").read_text().splitlines() if line and line[0] != "#"]
    last = json.loads((here / "last.json").read_text())
    base = here / "baseline.json"
    before = json.loads(base.read_text())["seconds"] if base.exists() else {}
    rows = judge(cases, last["seconds"], before)
    for name, expected, s, right, worse in rows:
        mark = {None: "-", True: "ok", False: "WRONG"}[right] + ("  BLOCKS" if worse else "")
        old = before.get(name, "new")
        print(f"{name:20} {expected:7} {'alert at %ss' % s if s is not None else 'no alert':14} before: {old!s:5} {mark}")
    print("frames skipped per second, at most:", last["skipped_fps"])
    if any(row[4] for row in rows):
        sys.exit("Do not deploy.")
    if os.environ.get("ACCEPT"):
        base.write_text(json.dumps({"settings_sha256": sys.argv[1], "seconds": last["seconds"]}, indent=1) + "\n")
        print("accepted")


if __name__ == "__main__":
    main()
