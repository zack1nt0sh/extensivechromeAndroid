#!/usr/bin/env python3
"""Check that patches/ apply to a Chromium version WITHOUT a full checkout.

Downloads only the files the patches touch (a few hundred KB instead of
~100 GB) at the given tag and runs `git apply --check` on each patch in
series order. Runs in seconds on a GitHub-hosted runner, so new Chrome
stable releases are triaged automatically before the expensive build.

  scripts/verify_patches.py                 # pinned version
  scripts/verify_patches.py 161.0.8217.40   # a candidate version
"""
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
PATCHES = ROOT / "patches"
MIRRORS = [
    "https://raw.githubusercontent.com/chromium/chromium/{ref}/{path}",
]


def series():
    for line in (PATCHES / "series").read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            yield PATCHES / line


def touched(patch: pathlib.Path):
    files = set()
    for m in re.finditer(r"^diff --git a/(\S+) b/(\S+)$", patch.read_text(),
                         re.M):
        files.add(m.group(1))
    return files


def fetch(ref, path, dest: pathlib.Path):
    last = None
    for tmpl in MIRRORS:
        for attempt in range(6):
            try:
                with urllib.request.urlopen(tmpl.format(ref=ref, path=path),
                                            timeout=60) as r:
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_bytes(r.read())
                    return True
            except urllib.error.HTTPError as e:
                last = e
                if e.code == 404:
                    break
                if e.code in (429, 500, 502, 503, 504) and attempt < 5:
                    time.sleep(5 * 2 ** attempt)  # 5s .. 80s
                    continue
                raise
    print(f"  ! {path} not found at {ref} ({last})")
    return False


def main() -> int:
    ref = sys.argv[1] if len(sys.argv) > 1 else (
        ROOT / "config" / "chromium_version").read_text().strip()
    patches = list(series())
    files = set().union(*(touched(p) for p in patches))
    print(f"Verifying {len(patches)} patches ({len(files)} files) against {ref}")
    with tempfile.TemporaryDirectory() as tmp:
        tree = pathlib.Path(tmp)
        for f in sorted(files):
            fetch(ref, f, tree / f)
        subprocess.run(["git", "init", "-q"], cwd=tree, check=True)
        failed = []
        for p in patches:
            r = subprocess.run(["git", "apply", "--check", "-v", str(p)],
                               cwd=tree, capture_output=True, text=True)
            ok = r.returncode == 0
            print(f"  {'OK  ' if ok else 'FAIL'} {p.name}")
            if not ok:
                failed.append(p.name)
                print("     " + r.stderr.strip().replace("\n", "\n     "))
                continue
            subprocess.run(["git", "apply", str(p)], cwd=tree, check=True)
    if failed:
        print(f"{len(failed)} patch(es) need a rebase: see docs/UPDATING.md")
        return 1
    print("All patches apply cleanly.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
