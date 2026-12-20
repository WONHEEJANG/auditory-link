#!/usr/bin/env bash
# QA-07 latency benchmark on a macOS runner without real audio devices:
#   1. generate a 16 s 48 kHz stereo WAV (1 kHz, L = 0.9, R = 0.45)
#   2. launch the real AuditoryLink binary in headless + synthetic-WAV mode
#   3. run 100 x measure_range(8000 ms) over the loopback HTTP API and report p50/p95/p99
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP_BIN="$BIN_DIR/AuditoryLink"
TMP="$(mktemp -d)"
echo "==> bench workdir: $TMP"
echo "==> app bin: $APP_BIN"

python3 - "$TMP/bench.wav" <<'PY'
import math, struct, sys, wave
path = sys.argv[1]
sr, secs = 48000, 16
with wave.open(path, "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(sr)
    frames = bytearray()
    for i in range(sr * secs):
        v = math.sin(2 * math.pi * 1000.0 * i / sr)
        l = max(-32768, min(32767, int(round(v * 0.9 * 32767))))
        r = max(-32768, min(32767, int(round(v * 0.45 * 32767))))
        frames += struct.pack("<hh", l, r)
    w.writeframes(bytes(frames))
print("wrote", path, len(frames), "bytes of PCM")
PY

export AUDITORY_LINK_HOME="$TMP/home"
export AUDITORY_LINK_TEST_WAV="$TMP/bench.wav"
export AUDITORY_LINK_HEADLESS=1
export AUDITORY_LINK_TEST_MODE=1

"$APP_BIN" &
APP_PID=$!
trap 'kill $APP_PID 2>/dev/null || true; wait $APP_PID 2>/dev/null || true' EXIT

ENDPOINT="$AUDITORY_LINK_HOME/endpoint.json"
for _ in $(seq 1 150); do
  if [ -f "$ENDPOINT" ]; then break; fi
  sleep 0.1
done
if [ ! -f "$ENDPOINT" ]; then
  echo "endpoint.json was not written by headless app"
  exit 1
fi

python3 scripts/bench_measure.py "$ENDPOINT" 100 8000 500
echo "==> benchmark PASSED"
