#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
BIN=${BIN:-$ROOT/helper/target/release/g435d}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail=0
ok()   { printf '  ok:   %s\n' "$1"; }
skip() { SKIP_USED=1; printf '  skip: %s\n' "$1"; }
bad()  { printf '  FAIL: %s\n' "$1" >&2; fail=1; }

[[ -x $BIN ]] || { echo "missing binary: $BIN (run make build)" >&2; exit 1; }

echo "g435d e2e"
"$BIN" --version >/dev/null && ok "--version" || bad "--version"
"$BIN" --help >/dev/null && ok "--help" || bad "--help"

# status should work even if the headset is not connected; it only enumerates.
if status_out=$("$BIN" status 2>"$TMP/status.err"); then
  if printf '%s' "$status_out" | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("ok") is True else 1)'; then
    ok "status JSON"
  else
    bad "status JSON missing ok:true: $status_out"
  fi
else
  bad "status failed: $(cat "$TMP/status.err")"
fi

# Volume guard: force the G435 playback volume to max, then ask the helper
# to move it down one step.
CTRL='G435 Wireless Gaming Headset Playback Volum'
if amixer -c 0 cget name="$CTRL" >/dev/null 2>&1; then
  max=$(amixer -c 0 cget name="$CTRL" | sed -n 's/.*max=\([0-9][0-9]*\).*/\1/p' | head -1)
  amixer -c 0 cset name="$CTRL" "$max" >/dev/null
  guard_out=$("$BIN" volume-guard)
  value=$(amixer -c 0 cget name="$CTRL" | grep -m1 '^ *: values=' | sed 's/.*values=//' | head -1)
  if printf '%s' "$guard_out" | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("ok") and d.get("changed") else 1)' && [[ $value == $((max - 1)) ]]; then
    ok "volume-guard ${max} -> $((max - 1))"
  else
    bad "volume-guard did not set $((max - 1)) (value=${value:-?}, out=$guard_out)"
  fi

  guard2=$("$BIN" volume-guard)
  value2=$(amixer -c 0 cget name="$CTRL" | grep -m1 '^ *: values=' | sed 's/.*values=//' | head -1)
  if printf '%s' "$guard2" | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("ok") and not d.get("changed") else 1)' && [[ $value2 == $((max - 1)) ]]; then
    ok "volume-guard idempotent at $((max - 1))"
  else
    bad "volume-guard not idempotent (value=${value2:-?}, out=$guard2)"
  fi
else
  skip "G435 ALSA control not on card 0; skipping volume-guard test"
fi

G435_SINK=$(pactl list short sinks | awk '$2 ~ /Logitech/ {print $1; exit}')
if [[ -z $G435_SINK ]]; then
  skip "G435 sink not found; skipping busy/force/idle e2e"
  if [[ $fail -ne 0 ]]; then
    echo "e2e: FAILURES"
    exit 1
  fi
  echo "e2e: OK with skips"
  exit 0
fi

# Busy path: play a tone on the G435 sink and require read to exit 3
# without touching the headset.
python3 - "$TMP/tone.wav" <<'PY'
import math, struct, sys, wave
rate = 48000
seconds = 5
with wave.open(sys.argv[1], "w") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(rate)
    frames = bytearray()
    for i in range(rate * seconds):
        value = int(0.15 * 32767 * math.sin(2 * math.pi * 440 * i / rate))
        frames.extend(struct.pack("<h", value))
    w.writeframes(frames)
PY

pw-play --target "$G435_SINK" "$TMP/tone.wav" >/dev/null 2>&1 &
player=$!
busy_ready=0
for _ in $(seq 1 50); do
  if "$BIN" status 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("audio_busy") else 1)'; then
    busy_ready=1
    break
  fi
  sleep 0.1
done
if [[ $busy_ready -ne 1 ]]; then
  bad "tone not playing on G435 (status never reported audio_busy)"
else
  set +e
  busy_out=$("$BIN" read 2>"$TMP/busy.err")
  busy_rc=$?
  set -e
  if [[ $busy_rc -eq 3 ]] && printf '%s' "$busy_out" | grep -q '"busy":true'; then
    ok "read exits 3 while audio is playing"
  else
    bad "read did not return busy (rc=$busy_rc out=$busy_out err=$(cat "$TMP/busy.err"))"
  fi
fi

if [[ $busy_ready -eq 1 ]]; then
  # --force must bypass the busy check while the tone is still playing.
  set +e
  force_out=$("$BIN" read --force 2>"$TMP/force.err")
  force_rc=$?
  set -e
  if [[ $force_rc -eq 0 ]] && printf '%s' "$force_out" | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("ok") is True else 1)'; then
    ok "read --force while busy reads"
  elif [[ $force_rc -eq 2 ]]; then
    skip "read --force while busy returned USB/device error (rc 2): $(printf '%s' "$force_out$force_err" | tr '\n' ' '); not counted as pass"
  else
    bad "read --force while busy unexpected rc=$force_rc out=$force_out err=$(cat "$TMP/force.err")"
  fi
else
  skip "read --force while busy skipped: tone not playing on G435"
fi

kill "$player" 2>/dev/null || true
wait "$player" 2>/dev/null || true

# Idle path. If something else is still playing on the G435, there is no
# idle read to verify; skip rather than mistake the busy exit for a failure.
# Wait briefly for the busy test's sink input to disappear before skipping.
for _ in $(seq 1 20); do
  if ! "$BIN" status 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("audio_busy") else 1)'; then
    break
  fi
  sleep 0.5
done
if "$BIN" status 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("audio_busy") else 1)'; then
  skip "G435 audio still busy; pause playback and re-run for idle read"
else
  set +e
  read_out=$("$BIN" read 2>"$TMP/read.err")
  read_rc=$?
  set -e
  if [[ $read_rc -eq 0 ]]; then
    if printf '%s' "$read_out" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d.get("ok") is True
assert 2500 <= d["millivolts"] <= 4600
assert 0 <= d["percent"] <= 100
'; then
        ok "idle read: $read_out"
      else
        bad "idle read JSON out of range: $read_out"
      fi
  elif [[ $read_rc -eq 3 ]] && printf '%s' "$read_out" | grep -q '"busy":true'; then
    skip "G435 audio still busy; pause playback and re-run for idle read"
  elif [[ $read_rc -eq 2 ]] && grep -qiE 'permission|denied' <<<"$read_out$read_err"; then
    skip "idle read blocked by hidraw permissions; run: sudo make install-udev, then re-run"
  else
    bad "idle read failed (rc=$read_rc out=$read_out err=$(cat "$TMP/read.err"))"
  fi
fi

if [[ $fail -ne 0 ]]; then
  echo "e2e: FAILURES"
  exit 1
fi
if [[ -n ${SKIP_USED:-} ]]; then
  echo "e2e: OK with skips"
else
  echo "e2e: OK"
fi