#!/usr/bin/env bash
# Offline checks for shallows (no norns needed).
# usage: test/run_tests.sh [path/to/norns-checkout] [tag]   (default checkout: ../norns, then ../../norns)
# needs: lua + luac (5.3+), git; optional: sclang/scsynth, uv (for numpy/soundfile/pillow)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PROJ="$(dirname "$HERE")"
if [ -n "${1:-}" ]; then NORNS="$1"
elif [ -d "$PROJ/../norns" ]; then NORNS="$PROJ/../norns"
else NORNS="$PROJ/../../norns"; fi
TAG="${2:-v2.9.4}"
OUT="$(mktemp -d -t shallows-test-XXXX)"
echo "== output: $OUT"

echo "== lua syntax"
luac -p "$PROJ/shallows.lua" "$PROJ/lib/shallows_engine.lua"

echo "== norns core $TAG"
mkdir -p "$OUT/core"
git -C "$NORNS" archive "$TAG" lua | tar -x -C "$OUT/core"

echo "== lua harness (params, actions, enc/key, animation clock, monitor mute/restore)"
lua "$HERE/harness.lua" "$OUT/core" "$PROJ" "$OUT/data/" 2>&1 | grep -v "clobber\|maintainer\|collision\|^!!!" || true

if command -v uv >/dev/null; then
  echo "== screen preview"
  lua "$HERE/frame.lua" "$OUT/core" "$PROJ" "$OUT"
  uv run -q --no-project --with pillow python -I "$HERE/raster.py" "$OUT" play mono bypass gate_closed gate_half gate_open lpg_0 lpg_50 lpg_100
  echo "   $OUT/{play,mono,bypass,gate_closed,gate_half,gate_open,lpg_0,lpg_50,lpg_100}.png"
fi

if command -v sclang >/dev/null; then
  echo "== engine compile + NRT render"
  mkdir -p "$OUT/stub"
  cp "$HERE/CroneEngineStub.sc.stub" "$OUT/stub/CroneEngineStub.sc"
  cat > "$OUT/lang.yaml" <<YAML
includePaths:
  - $OUT/stub
  - $PROJ/lib
excludePaths: []
postInlineWarnings: false
YAML
  # mode/feed/name: wide with both inputs; mono and mono>wide with the left input only (guitar)
  # last run: send A routed to the main out at level 1 -> RMS should double (0.131 -> 0.262)
  for run in "1 both out.wav 0" "0 left mono_left.wav 0" "2 left monowide_left.wav 0" "1 both send_a.wav 1"; do
    set -- $run
    echo "-- field=$1 feed=$2 send_a=$4 -> $3"
    (cd "$OUT" && timeout 120 sclang -l "$OUT/lang.yaml" "$HERE/render.scd" "$OUT" "$1" "$2" "$3" "$4" > "$OUT/render-$3.log" 2>&1) || true
    grep -i "error\|RENDER DONE" "$OUT/render-$3.log" || { echo "render failed, see $OUT/render-$3.log"; exit 1; }
    if command -v uv >/dev/null; then
      uv run -q --no-project --with numpy --with soundfile python -I "$HERE/analyze.py" "$OUT/$3"
    fi
  done
  echo "-- lpg sweep (110 Hz saw at -18 dBFS, wet, no modulation): centroid should rise at every step"
  (cd "$OUT" && timeout 120 sclang -l "$OUT/lang.yaml" "$HERE/lpg_sweep.scd" "$OUT" > "$OUT/render-lpg.log" 2>&1) || true
  grep -q "RENDER DONE" "$OUT/render-lpg.log" || { echo "lpg render failed, see $OUT/render-lpg.log"; exit 1; }
  if command -v uv >/dev/null; then
    uv run -q --no-project --with numpy --with soundfile python -I "$HERE/lpg_analyze.py" "$OUT/lpg.wav"
  fi
fi
echo "== done"
