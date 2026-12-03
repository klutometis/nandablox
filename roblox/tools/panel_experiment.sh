#!/bin/bash
# The panel experiment, headless (tools/panel_experiment.luau): the full sweep
# in parallel shards, then the merge into experiments/panel/.
#   tools/panel_experiment.sh                 # 8 shards, the default sweep
#   JOBS=4 tools/panel_experiment.sh --seeds 1,2,3 --minutes 5
# Extra arguments go to every shard and to the merge (--n, --k, --rho, --seeds,
# --warm, --minutes, --e, --eBlind, --counterfeits, --out).
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
rokit="${ROKIT:-$HOME/.rokit/bin/rokit}"
shim="$(dirname "$rokit")/lune"
if ! [ -x "$shim" ]; then "$rokit" install; fi
jobs="${JOBS:-8}"
out="experiments/panel"
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
  if [ "${args[$i]}" = "--out" ]; then out="${args[$((i + 1))]}"; fi
done
rm -rf "$out/parts"
mkdir -p "$out/parts"
pids=()
for ((s = 1; s <= jobs; s++)); do
  "$shim" run tools/panel_experiment.luau run --shard "$s/$jobs" "$@" --out "$out/parts" &
  pids+=($!)
done
for p in "${pids[@]}"; do wait "$p"; done
"$shim" run tools/panel_experiment.luau merge "$@" --out "$out"
