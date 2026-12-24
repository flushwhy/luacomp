#!/usr/bin/env bash
# Install apt packages with retries; drop the runner's optional Microsoft repo
# if it returns 403 during apt-get update.
set -euo pipefail

for attempt in 1 2 3; do
  if sudo apt-get update && \
     sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@"; then
    exit 0
  fi
  echo "apt failed on attempt $attempt; retrying without third-party repos" >&2
  sudo rm -f /etc/apt/sources.list.d/microsoft-prod.list /etc/apt/sources.list.d/microsoft-prod.sources
  sleep 5
done
exit 1
