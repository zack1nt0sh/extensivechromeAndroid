#!/usr/bin/env python3
"""Report the latest Chrome *stable* version for Android.

Source of truth: Google's VersionHistory API (the same data as
chromiumdash). Chrome stable for Android ships every ~1-2 weeks with security
fixes, so this is what we track.

  scripts/check_upstream.py            # prints latest version
  scripts/check_upstream.py --compare  # exit 10 if newer than config/chromium_version
  scripts/check_upstream.py --write    # update config/chromium_version

Also writes `latest=<ver>` and `newer=<true|false>` to $GITHUB_OUTPUT in CI.
"""
import argparse
import json
import os
import pathlib
import sys
import urllib.request

API = ("https://versionhistory.googleapis.com/v1/chrome/platforms/android/"
       "channels/{channel}/versions?pageSize=5")
ROOT = pathlib.Path(__file__).resolve().parent.parent
PIN = ROOT / "config" / "chromium_version"


def vtuple(v: str):
    return tuple(int(x) for x in v.split("."))


def latest(channel: str) -> str:
    with urllib.request.urlopen(API.format(channel=channel), timeout=30) as r:
        data = json.load(r)
    versions = [v["version"] for v in data.get("versions", [])]
    if not versions:
        sys.exit(f"no versions returned for channel {channel}")
    return max(versions, key=vtuple)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--channel", default="stable")
    ap.add_argument("--compare", action="store_true")
    ap.add_argument("--write", action="store_true")
    a = ap.parse_args()

    new = latest(a.channel)
    cur = PIN.read_text().strip()
    newer = vtuple(new) > vtuple(cur)
    print(f"pinned={cur} latest_{a.channel}={new} newer={str(newer).lower()}")

    if gh := os.environ.get("GITHUB_OUTPUT"):
        with open(gh, "a") as f:
            f.write(f"latest={new}\nnewer={str(newer).lower()}\ncurrent={cur}\n")
    if a.write and newer:
        PIN.write_text(new + "\n")
    if a.compare and newer:
        return 10
    return 0


if __name__ == "__main__":
    sys.exit(main())
