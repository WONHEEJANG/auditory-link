#!/usr/bin/env bash
# Headless end-to-end self-test on a macOS runner without real audio devices:
#   1. generate a 3 s 48 kHz stereo WAV (L = 1 kHz full scale, R = -6.02 dB)
#   2. launch the real AuditoryLink binary in headless + synthetic-WAV mode
#   3. drive it through the real auditory-link-mcp stdio process (ci_driver.py)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

CONFIG="${1:-release}"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
APP_BIN="$BIN_DIR/AuditoryLink"
MCP_BIN="$BIN_DIR/auditory-link-mcp"
TMP="$(mktemp -d)"
echo "==> selftest workdir: $TMP"
echo "==> app bin: $APP_BIN"
echo "==> mcp bin: $MCP_BIN"

python3 - "$TMP/input.wav" <<'PY'
import math, struct, sys, wave
path = sys.argv[1]
sr, secs = 48000, 3
with wave.open(path, "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(sr)
    frames = bytearray()
    for i in range(sr * secs):
        v = math.sin(2 * math.pi * 1000.0 * i / sr)
        l = max(-32768, min(32767, int(round(v * 1.0 * 32767))))
        r = max(-32768, min(32767, int(round(v * 0.5 * 32767))))
        frames += struct.pack("<hh", l, r)
    w.writeframes(bytes(frames))
print("wrote", path, len(frames), "bytes of PCM")
PY

export AUDITORY_LINK_HOME="$TMP/home"
export AUDITORY_LINK_TEST_WAV="$TMP/input.wav"
export AUDITORY_LINK_HEADLESS=1
export AUDITORY_LINK_TEST_MODE=1
# v0.4: exercise the real REAPER .rpp parser + rich get_session/get_track_detail/get_midi_notes
# through the real MCP stdio process in the headless end-to-end self-test.
export AUDITORY_LINK_DAW_PROJECT="$ROOT/scripts/fixtures/selftest_project.rpp"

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
ls -la "$ENDPOINT"

PORT="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['port'])" "$ENDPOINT")"
echo "==> probing http://127.0.0.1:$PORT/v1/capabilities with curl"
if ! curl -sS -m 5 -i "http://127.0.0.1:$PORT/v1/capabilities"; then
  echo "curl probe failed; app pid=$APP_PID alive=$(ps -p "$APP_PID" -o pid= | wc -l)"
  if command -v sample >/dev/null 2>&1; then
    sample "$APP_PID" 1 1 -file "$TMP/sample.txt" || true
    head -120 "$TMP/sample.txt" || true
  fi
  exit 1
fi
echo
python3 scripts/ci_driver.py "$ENDPOINT" "$MCP_BIN"
echo "==> self-test PASSED"
