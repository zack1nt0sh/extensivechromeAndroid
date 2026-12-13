#!/usr/bin/env bash
# Free as much disk as possible on a GitHub-hosted Ubuntu runner.
# Chromium for Android needs roughly 60-70 GB (sources + out/), while the
# runner image ships with ~15 GB free on /. Deleting preinstalled toolchains
# we never use (Chromium brings its own clang, JDK, Android SDK and Python)
# frees ~40 GB more. Everything is built on / directly; if the runner also
# has a scratch disk at /mnt, fetch.sh puts out/ there.
set -uo pipefail

echo "::group::Before"; df -h / /mnt 2>/dev/null; echo "::endgroup::"

sudo swapoff -a 2>/dev/null
sudo rm -f /swapfile /mnt/swapfile

big_dirs=(
  /usr/share/dotnet /usr/local/lib/android /opt/ghc /usr/local/.ghcup
  /opt/hostedtoolcache /usr/local/share/boost /usr/share/swift
  /usr/local/julia* /usr/local/share/powershell /usr/local/share/chromium
  /usr/local/lib/node_modules /opt/az /opt/microsoft /opt/google
  /usr/share/miniconda /usr/local/aws-cli /usr/local/aws-sam-cli
  /usr/share/az_* /opt/pipx /opt/mssql-tools /usr/lib/google-cloud-sdk
  /usr/local/share/vcpkg /usr/share/kotlinc /usr/local/bin/minikube
  /opt/actionarchivecache
)
for d in "${big_dirs[@]}"; do sudo rm -rf "$d" & done
(docker system prune -af >/dev/null 2>&1 || true) &
wait

# A modest swap file helps the ThinLTO link of libchrome.so on 16 GB runners.
avail_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
swap_gb=8
(( avail_gb < 60 )) && swap_gb=4
sudo fallocate -l "${swap_gb}G" /swapfile && sudo chmod 600 /swapfile \
  && sudo mkswap /swapfile >/dev/null && sudo swapon /swapfile

echo "::group::After"; df -h / /mnt 2>/dev/null; free -h; nproc; echo "::endgroup::"
