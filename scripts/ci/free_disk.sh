#!/usr/bin/env bash
# Show disk/memory on the GitHub-hosted runner (after maximize-build-space).
set -euo pipefail
df -h / "${GITHUB_WORKSPACE:-.}" /mnt 2>/dev/null || true
free -h
nproc
