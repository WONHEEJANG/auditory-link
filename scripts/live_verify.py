#!/usr/bin/env python3
"""Auditory Link live (macOS) verification helper (v0.4/v0.5 QA).

Talks to the running menu-bar app's 127.0.0.1 HTTP API using the per-install
token in ~/Library/Application Support/AuditoryLink/endpoint.json.

Subcommands:
  info
  caps
  session [--full]
  play [--ms 8000]                 (writes /tmp/al_sine.wav, runs afplay in background)
  measure [--ms 1000] [--play]     (optionally starts playback, waits, then measures)
  spec <range_id>                  (POST /v1/spectrogram, saves /tmp/al_spec.png)
  audio <range_id> [--ms 2000]     (POST /v1/audio once; prints status/details)
  audio-wait <range_id> [--ms 2000] [--timeout 70]
                                   (polls /v1/audio until 200 after approval is clicked)
  stop
"""
import argparse
import base64
import hashlib
import json
import math
import os
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request
import wave

HOME = os.environ.get("AUDITORY_LINK_HOME") or os.path.expanduser(
    "~/Library/Application Support/AuditoryLink"
)
ENDPOINT = os.path.join(HOME, "endpoint.json")


def load_endpoint():
    with open(ENDPOINT, "rb") as f:
        ep = json.load(f)
    mode = os.stat(ENDPOINT).st_mode & 0o777
    return ep, mode


def call(method, path, body=None, recipient="claude-desktop", timeout=30):
    ep, _ = load_endpoint()
    url = "http://127.0.0.1:%d%s" % (ep["port"], path)
    data = None if body is None else json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", "Bearer " + ep["token"])
    req.add_header("X-AuditoryLink-Recipient", recipient)
    req.add_header("X-AuditoryLink-Request-Id", "live-verify-%d" % int(time.time() * 1000))
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        try:
            return e.code, json.loads(raw)
        except Exception:
            return e.code, {"raw": raw}


def write_sine(path, ms=8000, freq=441.0, sr=48000):
    n = int(sr * ms / 1000)
    frames = bytearray()
    w = 2 * math.pi * freq / sr
    for i in range(n):
        l = int(round(32767 * math.sin(w * i)))
        r = int(round(16384 * math.sin(w * i)))
        frames += struct.pack("<hh", l, r)
    with wave.open(path, "wb") as f:
        f.setnchannels(2)
        f.setsampwidth(2)
        f.setframerate(sr)
        f.writeframes(bytes(frames))


def cmd_info(_a):
    ep, mode = load_endpoint()
    print(json.dumps({
        "endpoint": ENDPOINT,
        "mode": oct(mode),
        "schema": ep.get("schema"),
        "version": ep.get("version"),
        "host": ep.get("host"),
        "port": ep.get("port"),
        "pid": ep.get("pid"),
        "createdAt": ep.get("createdAt"),
        "token_present": bool(ep.get("token")),
        "consentKey_present": ep.get("consentKey") is not None,
    }, ensure_ascii=False, indent=1))


def cmd_caps(a):
    status, obj = call("GET", "/v1/capabilities", recipient=a.recipient)
    cap = obj.get("capture", {})
    src = cap.get("source") or {}
    sa = obj.get("session_adapter", {})
    out = {
        "http": status,
        "version": obj.get("version"),
        "state": obj.get("state"),
        "capture.active": cap.get("active"),
        "source.kind": src.get("kind"),
        "source.name": src.get("name"),
        "source.sample_rate_hz": src.get("sample_rate_hz"),
        "source.source_sample_rate_hz": src.get("source_sample_rate_hz"),
        "source.resampled": src.get("resampled"),
        "source.channels": src.get("channels"),
        "session": obj.get("session"),
        "buffer.available_ms": (obj.get("buffer") or {}).get("available_ms"),
        "audio.policy": (obj.get("audio") or {}).get("policy"),
        "audio.available": (obj.get("audio") or {}).get("available"),
        "audio.approval_cooldown_seconds": (obj.get("audio") or {}).get("approval_cooldown_seconds"),
        "audio.approval_cooldown": (obj.get("audio") or {}).get("approval_cooldown"),
        "client": obj.get("client"),
        "pending_approval": obj.get("pending_approval"),
        "session_adapter.daw": sa.get("daw"),
        "session_adapter.live": sa.get("live"),
        "session_adapter.active_adapter": (sa.get("active_adapter") or {}).get("id") if isinstance(sa.get("active_adapter"), dict) else sa.get("active_adapter"),
        "session_adapter.adapters": [
            {"id": x.get("id"), "state": x.get("state"), "source": x.get("source"),
             "message": x.get("message"), "project_path": x.get("project_path")}
            for x in sa.get("adapters", [])
        ],
    }
    print(json.dumps(out, ensure_ascii=False, indent=1))


def cmd_session(a):
    body = {"detail": "full" if a.full else "summary"}
    status, obj = call("POST", "/v1/session", body, recipient=a.recipient)
    res = {
        "http": status,
        "version": obj.get("version"),
        "detail": obj.get("detail"),
        "session_id": obj.get("session_id"),
        "snapshot_id": obj.get("snapshot_id"),
        "transport": obj.get("transport"),
        "capture_state": obj.get("capture_state"),
        "buffer": obj.get("buffer"),
        "track_count": obj.get("track_count"),
        "daw_track_count": obj.get("daw_track_count"),
        "notes": obj.get("notes"),
    }
    daw = obj.get("daw")
    if isinstance(daw, dict):
        res["daw"] = {k: daw.get(k) for k in (
            "adapter", "daw_name", "daw_version", "source", "live", "project_name",
            "project_path", "format", "track_count", "tempo_bpm", "time_signature",
            "sample_rate_hz", "tempo_map", "playhead", "selection", "loop",
            "warnings",
        ) if k in daw}
        if "markers" in daw:
            res["daw"]["marker_count"] = len(daw.get("markers") or [])
            res["daw"]["markers"] = daw.get("markers")
        if "master" in daw and isinstance(daw.get("master"), dict):
            m = daw["master"]
            res["daw"]["master"] = {k: m.get(k) for k in ("name", "volume_db", "pan") if k in m}
            res["daw"]["master"]["plugin_count"] = len(m.get("plugins", []) or [])
        res["daw"]["media"] = daw.get("media")
        res["daw"]["bundled_midi"] = daw.get("bundled_midi")
    if isinstance(obj.get("tracks"), list):
        tl = []
        for t in obj["tracks"]:
            if isinstance(t, dict):
                tl.append({k: t.get(k) for k in ("id", "index", "name", "alias", "type", "muted",
                                                 "soloed", "armed", "volume_db", "pan", "plugin_count",
                                                 "clip_count", "midi_note_count", "send_count")
                           if k in t or k in ("plugin_count", "clip_count", "midi_note_count", "send_count")})
        res["tracks"] = tl
    print(json.dumps(res, ensure_ascii=False, indent=1))


def start_play(ms):
    path = "/tmp/al_sine.wav"
    write_sine(path, ms=ms)
    return subprocess.Popen(["afplay", path])


def cmd_play(a):
    p = start_play(a.ms)
    print(json.dumps({"afplay_pid": p.pid, "wav": "/tmp/al_sine.wav", "ms": a.ms}))


def cmd_measure(a):
    proc = None
    if a.play:
        proc = start_play(a.ms_play)
        time.sleep(1.3)
    s_status, sess = call("GET", "/v1/session", recipient=a.recipient)
    sid = sess.get("session_id")
    status, obj = call("POST", "/v1/measure", {"session_id": sid, "duration_ms": a.ms}, recipient=a.recipient)
    out = {
        "session": s_status, "session_id": sid,
        "transport_before": sess.get("transport"),
        "buffer_before": sess.get("buffer"),
        "http": status,
    }
    if status == 200:
        out.update({
            "range_id": obj.get("range_id"), "pass_id": obj.get("pass_id"),
            "snapshot_id": obj.get("snapshot_id"), "duration_ms": obj.get("duration_ms"),
            "window_ms": obj.get("window_ms"), "time_base": obj.get("time_base"),
            "windows": [{"peak_dbfs": w.get("peak_dbfs"), "rms_dbfs": w.get("rms_dbfs"),
                         "silent": w.get("silent"), "offset_ms": w.get("offset_ms")}
                        for w in obj.get("windows", [])],
        })
    else:
        out["error"] = obj
    if proc:
        out["afplay_poll"] = proc.poll()
    print(json.dumps(out, ensure_ascii=False, indent=1))


def cmd_spec(a):
    status, obj = call("POST", "/v1/spectrogram", {"session_id": a.session, "range_id": a.range_id}, recipient=a.recipient)
    if status != 200:
        print(json.dumps({"http": status, "error": obj}, ensure_ascii=False, indent=1))
        return
    png = base64.b64decode(obj.pop("image_base64", "") or "")
    outp = "/tmp/al_spec.png"
    with open(outp, "wb") as f:
        f.write(png)
    obj.update({"http": status, "saved": outp, "saved_bytes": len(png),
                "png_signature_ok": png[:8] == b"\x89PNG\r\n\x1a\n",
                "sha256": hashlib.sha256(png).hexdigest()[:16]})
    print(json.dumps(obj, ensure_ascii=False, indent=1))


def _audio_once(session, range_id, ms, recipient):
    return call("POST", "/v1/audio", {"session_id": session, "range_id": range_id, "duration_ms": ms}, recipient=recipient)


def _summarize_audio(status, obj):
    if status == 200:
        wav = base64.b64decode(obj.pop("audio_base64", "") or "")
        outp = "/tmp/al_out.wav"
        with open(outp, "wb") as f:
            f.write(wav)
        sha_ok = hashlib.sha256(wav).hexdigest() == obj.get("sha256")
        return dict(http=200, saved=outp, saved_bytes=len(wav), wav_bytes=obj.get("wav_bytes"),
                    frames=obj.get("frames"), duration_ms=obj.get("duration_ms"),
                    approval_id=obj.get("approval_id"), recipient=obj.get("recipient"),
                    format=obj.get("format"), sha256=obj.get("sha256"),
                    sha256_match=sha_ok, riff=wav[:4].decode("latin1", "replace"),
                    wave=wav[8:12].decode("latin1", "replace"))
    return {"http": status, "error": obj}


def cmd_audio(a):
    status, obj = _audio_once(a.session, a.range_id, a.ms, a.recipient)
    print(json.dumps(_summarize_audio(status, obj), ensure_ascii=False, indent=1))


def cmd_audio_wait(a):
    t0 = time.time()
    last = None
    while time.time() - t0 < a.timeout:
        status, obj = _audio_once(a.session, a.range_id, a.ms, a.recipient)
        if status == 200:
            print(json.dumps(_summarize_audio(status, obj), ensure_ascii=False, indent=1))
            return
        det = obj.get("details") or {}
        reason = det.get("reason") or (obj.get("error") or {}).get("code")
        if last != reason:
            print("[%.1fs] http=%s reason=%s" % (time.time() - t0, status, reason), flush=True)
            last = reason
        if reason == "approval_cooldown":
            print(json.dumps({"http": status, "error": obj}, ensure_ascii=False, indent=1))
            return
        time.sleep(1.5)
    print(json.dumps({"timeout": True, "last_reason": last}, ensure_ascii=False))


def cmd_stop(a):
    print(json.dumps(call("POST", "/v1/stop", {}, recipient=a.recipient)[1], ensure_ascii=False, indent=1))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--recipient", default="claude-desktop")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info").set_defaults(fn=cmd_info)
    sub.add_parser("caps").set_defaults(fn=cmd_caps)
    s = sub.add_parser("session"); s.add_argument("--full", action="store_true"); s.set_defaults(fn=cmd_session)
    s = sub.add_parser("play"); s.add_argument("--ms", type=int, default=8000); s.set_defaults(fn=cmd_play)
    s = sub.add_parser("measure"); s.add_argument("--ms", type=int, default=1000); s.add_argument("--play", action="store_true"); s.add_argument("--ms-play", type=int, default=8000); s.set_defaults(fn=cmd_measure)
    s = sub.add_parser("spec"); s.add_argument("range_id"); s.add_argument("--session", default="s1"); s.set_defaults(fn=cmd_spec)
    s = sub.add_parser("audio"); s.add_argument("range_id"); s.add_argument("--ms", type=int, default=2000); s.add_argument("--session", default="s1"); s.set_defaults(fn=cmd_audio)
    s = sub.add_parser("audio-wait"); s.add_argument("range_id"); s.add_argument("--ms", type=int, default=2000); s.add_argument("--timeout", type=int, default=70); s.add_argument("--session", default="s1"); s.set_defaults(fn=cmd_audio_wait)
    sub.add_parser("stop").set_defaults(fn=cmd_stop)
    a = p.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
