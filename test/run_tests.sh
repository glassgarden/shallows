#!/usr/bin/env bash
# Offline checks for shallows (no norns needed).
# usage: test/run_tests.sh [path/to/norns-checkout] [tag]
# needs: lua + luac (5.3+), git; optional: sclang/scsynth, uv (for numpy/soundfile/pillow)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PROJ="$(dirname "$HERE")"
NORNS="${1:-$PROJ/../../norns}"
TAG="${2:-v2.9.4}"
OUT="$(mktemp -d -t shallows-test-XXXX)"
echo "== output: $OUT"

echo "== lua syntax"
luac -p "$PROJ/shallows.lua" "$PROJ/lib/shallows_engine.lua"

echo "== norns core $TAG"
mkdir -p "$OUT/core"
git -C "$NORNS" archive "$TAG" lua | tar -x -C "$OUT/core"

echo "== lua harness (params, actions, enc/key, animation clock, monitor mute/restore)"
lua "$HERE/harness.lua" "$OUT/core" "$PROJ" 2>&1 | grep -v "clobber\|maintainer\|collision\|^!!!" || true

if command -v uv >/dev/null; then
  echo "== screen preview"
  lua "$HERE/frame.lua" "$OUT/core" "$PROJ" "$OUT"
  uv run -q --no-project --with pillow python -I "$HERE/raster.py" "$OUT" play bypass
  echo "   $OUT/play.png  $OUT/bypass.png"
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
  (cd "$OUT" && timeout 120 sclang -l "$OUT/lang.yaml" "$HERE/render.scd" "$OUT" > "$OUT/render.log" 2>&1) || true
  grep -i "error\|RENDER DONE" "$OUT/render.log" || { echo "render failed, see $OUT/render.log"; exit 1; }
  if command -v uv >/dev/null; then
    uv run -q --no-project --with numpy --with soundfile python -I "$HERE/analyze.py" "$OUT/out.wav"
  fi
fi
echo "== done"
