#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
python3 -m layout_packing.train_ridge --seeds 7,17,29,43,71 --workloads 12 --time-budget-minutes 120 --resume --output-dir out_long "$@"
