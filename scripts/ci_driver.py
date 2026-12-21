#!/usr/bin/env python3
"""CI driver for the headless Auditory Link self-test.

Reads endpoint.json written by the headless AuditoryLink binary, waits for the synthetic
WAV feeder to buffer audio, then drives the real `auditory-link-mcp` stdio process through
the whole tool flow with plain-stdlib assertions.
"""
import base64
import json
import math
import os
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request


def fail(msg):
    print("SELFTEST FAIL: " + msg, flush=True)
    sys.exit(1)


def check(cond, msg):
    if not cond:
        fail(msg)
    print("  ok: " + msg, flush=True)


# Ignore any system/env proxy config: the server is loopback-only.
_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


endpoint_path = sys.argv[1]
mcp_bin = sys.argv[2]
with open(endpoint_path) as f:
    ep = json.load(f)
base = "http://%s:%d" % (ep["host"], ep["port"])
check(ep.get("version") == "0.13", "endpoint.json version 0.11")
check(len(ep.get("token", "")) >= 40, "endpoint.json carries a per-install token")
check(ep.get("consentKey") is not None, "endpoint.json has test-mode consent key")


def http(method, path, body=None, headers=None, auth=True):
    hdrs = {
        "X-AuditoryLink-Recipient": "ci-selftest",
        "X-AuditoryLink-Request-Id": "ci-%d" % int(time.time() * 1000),
    }
    if auth:
        hdrs["Authorization"] = "Bearer " + ep["token"]
    if headers:
        hdrs.update(headers)
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        hdrs["Content-Type"] = "application/json"
    req = urllib.request.Request(base + path, data=data, headers=hdrs, method=method)
    try:
        with _OPENER.open(req, timeout=20) as resp:
            return resp.status, json.loads(resp.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode())


# --- auth guard -----------------------------------------------------------
status, body = http("GET", "/v1/capabilities", auth=False)
check(status == 401 and body["error"]["code"] == "UNAUTHORIZED", "HTTP without token -> 401 UNAUTHORIZED")

# --- wait for synthetic playback to buffer ---------------------------------
cap = {}
deadline = time.time() + 25
while time.time() < deadline:
    status, cap = http("GET", "/v1/capabilities")
    if status == 200 and cap.get("buffer", {}).get("available_ms", 0) >= 1000:
        break
    time.sleep(0.1)
check(status == 200 and cap.get("state") == "capturing", "headless app state=capturing")
check(cap.get("buffer", {}).get("available_ms", 0) >= 1000,
      "synthetic WAV buffered >= 1000 ms (got %s ms)" % cap.get("buffer", {}).get("available_ms"))
check(cap.get("capture", {}).get("source", {}).get("kind") == "test_wav", "source kind test_wav")

# --- spawn the real MCP stdio server --------------------------------------
env = dict(os.environ)
env["AUDITORY_LINK_ENDPOINT"] = endpoint_path
env["AUDITORY_LINK_RECIPIENT"] = "ci-selftest"
proc = subprocess.Popen([mcp_bin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                        env=env, text=True, bufsize=1)

_id = 0


def rpc(method, params=None):
    global _id
    _id += 1
    msg = {"jsonrpc": "2.0", "id": _id, "method": method}
    if params is not None:
        msg["params"] = params
    proc.stdin.write(json.dumps(msg) + "\n")
    proc.stdin.flush()
    line = proc.stdout.readline()
    if not line:
        proc.terminate()
        fail("no response for %s (stderr: %s)" % (method, proc.stderr.read()))
    return json.loads(line)


def notify(method, params=None):
    msg = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        msg["params"] = params
    proc.stdin.write(json.dumps(msg) + "\n")
    proc.stdin.flush()


def tool(name, args=None):
    r = rpc("tools/call", {"name": name, "arguments": args or {}})
    res = r.get("result", {})
    content = res.get("content", [])
    payload = {}
    for c in content:
        if c.get("type") == "text":
            try:
                payload = json.loads(c.get("text", "{}"))
            except Exception:
                payload = {}
            break
    return res, payload


# initialize / ping / tools/list
init = rpc("initialize", {"protocolVersion": "2025-06-18", "clientInfo": {"name": "ci-driver", "version": "1.0"}, "capabilities": {}})
check(init["result"]["protocolVersion"] == "2025-06-18", "MCP initialize negotiates protocol 2025-06-18")
check(init["result"]["serverInfo"]["name"] == "auditory-link", "MCP serverInfo.name auditory-link")
notify("notifications/initialized")
ping = rpc("ping")
check("result" in ping, "MCP ping answered after notification")
tools_list = rpc("tools/list")
tool_names = sorted(t["name"] for t in tools_list["result"]["tools"])
expected_tools = sorted(["get_capabilities", "get_session", "get_track_detail", "get_midi_notes", "measure_range", "analyze_range", "compare_ranges", "get_audio", "get_spectrogram", "stop_and_clear"])
check(tool_names == expected_tools, "tools/list has 10 tools: %s" % tool_names)

# get_capabilities
res, capm = tool("get_capabilities")
check(res.get("isError") is False and capm.get("version") == "0.13", "get_capabilities ok, version 0.11")
check(capm.get("state") == "capturing", "get_capabilities state capturing")
check(capm["audio"]["policy"] == "approval_required" and capm["audio"]["max_duration_ms"] == 8000,
      "audio policy approval_required, max 8000 ms")
check(capm["measurement"]["max_windows"] == 120 and capm["measurement"]["window_ms"] == 250, "measurement 250 ms x 120")
check(capm["spectrogram"]["width"] == 1024 and capm["spectrogram"]["height"] == 256, "spectrogram 1024x256")
check(capm.get("analysis", {}).get("supported") is True and capm["analysis"].get("tool") == "analyze_range" and capm["analysis"].get("requires_approval") is False,
      "analysis capabilities: analyze_range supported, no approval")
check(len(capm["analysis"].get("bands", [])) == 8 and capm["analysis"].get("loudness_standard") == "ITU-R BS.1770-4",
      "analysis capabilities: 8 bands, BS.1770-4 loudness")
check(capm["analysis"].get("target_genre_arg") == "target_genre" and len(capm["analysis"].get("target_genres", [])) == 7
      and "rnb" in capm["analysis"]["target_genres"] and "target_comparison" in capm["analysis"].get("metrics", [])
      and "actionable_hints" in capm["analysis"].get("metrics", []),
      "analysis capabilities: 7 genre targets + target_comparison + actionable_hints metrics")
ccmp = capm.get("comparison", {})
check(ccmp.get("target_genre_arg") == "target_genre" and len(ccmp.get("target_genres", [])) == 7
      and "target_convergence" in ccmp.get("metrics", []),
      "comparison capabilities: target_genre + target_convergence metric")
check(len(capm["analysis"].get("target_profiles", [])) == 7 and capm["analysis"]["target_profiles"][0].get("id") == "pop"
      and "shares_pct" in capm["analysis"]["target_profiles"][0],
      "analysis capabilities: target_profiles list (pop first, shares_pct)")
sa = capm["session_adapter"]
check(sa["daw_session_supported"] is True and sa["daw"] == "reaper" and sa["active_adapter"] == "reaper",
      "DAW session adapter connected: reaper (.rpp project)")
check(sa["connected_adapter"]["id"] == "reaper" and sa["connected_adapter"]["source"] == "project_file",
      "connected adapter reaper via project_file")
check("midi_notes" in sa["supported_data"] and "plugin_parameters" in sa["supported_data"],
      "supported_data advertises MIDI notes, plugin parameters")
check(len(sa["adapters"]) == 4 and any(a["id"] == "reaper" and a["connected"] for a in sa["adapters"]),
      "adapters status lists reaper connected among 4 adapters")

# get_session (summary)
res, sess = tool("get_session")
sid = sess.get("session_id", "")
check(res.get("isError") is False and sid.startswith("s"), "get_session returns session_id %s" % sid)
check(sess.get("detail") == "summary", "get_session default detail summary")
daw = sess.get("daw") or {}
check(daw.get("adapter") == "reaper" and daw.get("daw_name") == "REAPER", "daw adapter reaper / REAPER")
check(daw.get("project_name") == "Selftest Song" and daw.get("format") == "rpp",
      "project name/format parsed from .rpp")
check(abs(daw.get("tempo_bpm", 0) - 128.0) < 0.001, "tempo 128 bpm")
check(daw.get("time_signature") == {"numerator": 4, "denominator": 4}, "time signature 4/4")
check(daw.get("sample_rate_hz") == 48000, "sample rate 48000")
check(abs(daw["playhead"]["seconds"] - 6.5) < 0.001, "playhead 6.5 s (CURSOR)")
check(daw["selection"]["start_seconds"] == 4 and daw["selection"]["end_seconds"] == 12, "time selection 4..12 s")
check(daw["loop"]["enabled"] is True and daw["loop"]["start_seconds"] == 4, "loop enabled with range")
check(len(daw["markers"]) == 2 and sorted(m["kind"] for m in daw["markers"]) == ["marker", "region"],
      "markers + region parsed")
check(daw["master"]["volume_db"] == -6.02 and len(daw["master"]["plugins"]) == 1,
      "master bus volume -6.02 dB and plugin chain parsed")
check(daw["master"]["plugins"][0]["name"] == "Master Limiter", "master plugin name parsed")
tracks = sess["tracks"]
check(sess["track_count"] == 2 and tracks[0]["name"] == "Lead" and tracks[0]["alias"] == "Audio 1",
      "track 1 Lead / alias Audio 1")
check(tracks[0]["soloed"] is True and tracks[0]["armed"] is True and tracks[0]["volume_db"] == -6.02 and tracks[0]["pan"] == -0.2,
      "track 1 soloed/armed/volume/pan")
check(tracks[0]["plugin_names"] == ["ReaComp"] and tracks[0]["clip_count"] == 1, "track 1 plugin/clip summary")
check(tracks[1]["name"] == "Synth" and tracks[1]["type"] == "instrument" and tracks[1]["midi_note_count"] == 3,
      "track 2 Synth instrument with 3 MIDI notes")
check("snapshot_id" in sess and "observed_at" in sess and "transport" in sess, "session has snapshot/observed_at/transport")

# get_session full, filtered to one track
res, full = tool("get_session", {"detail": "full", "track_ids": [tracks[0]["id"]]})
check(res.get("isError") is False and full["track_count"] == 1 and full["tracks"][0]["name"] == "Lead",
      "get_session detail=full + track_ids filter")
t0 = full["tracks"][0]
p0 = t0["plugins"][0]
check(len(t0["plugins"]) == 1 and p0["name"] == "ReaComp" and p0["manufacturer"] == "Cockos" and p0["format"] == "VST3",
      "full track plugins: ReaComp / Cockos / VST3")
check(p0["parameters"][0]["name"] == "Threshold" and p0["parameters"][0]["max"] == 100,
      "plugin PARMENV parameter Threshold parsed")
check(len(t0["sends"]) == 1 and t0["sends"][0]["destination"] == "Synth" and t0["sends"][0]["pre_fader"] is False
      and abs(t0["sends"][0]["level_db"] - (-6.02)) <= 0.05, "AUXRECV mapped as send to Synth -6.02 dB post-fader")
check(len(t0["clips"]) == 1 and t0["clips"][0]["name"] == "Lead Vocal.wav" and t0["clips"][0]["type"] == "audio"
      and t0["clips"][0]["source_file"] == "Audio/Lead Vocal.wav", "audio clip parsed with source file")
check(len(t0["automation"]) >= 2, "track + plugin parameter automation lanes present")
res, bad_detail = tool("get_session", {"detail": "weird"})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "get_session invalid detail -> BAD_REQUEST")

# get_track_detail (track 2 Synth, include notes)
res, td = tool("get_track_detail", {"track_index": 2, "include_notes": True, "note_limit": 10})
check(res.get("isError") is False and td["track"]["name"] == "Synth", "get_track_detail track_index 2 = Synth")
st = td["track"]
check(len(st["plugins"]) == 1 and st["plugins"][0]["name"] == "Lite Synth" and st["plugins"][0]["format"] == "JS"
      and st["plugins"][0]["manufacturer"] == "Cockos", "JS plugin parsed")
check(len(st["plugins"][0]["parameters"]) == 2 and st["plugins"][0]["parameters"][0]["value"] == 0.5,
      "JS slider parameters parsed")
check(st["notes_returned"] == 3 and st["notes_columns"] == ["pitch", "velocity", "startBeat", "durationBeats", "channel"],
      "get_track_detail include_notes returns 3 notes")
res, td_bad = tool("get_track_detail", {})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "get_track_detail missing identifier -> BAD_REQUEST")
res, td_missing = tool("get_track_detail", {"track_index": 99})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "NOT_FOUND",
      "get_track_detail missing track -> NOT_FOUND")

# get_midi_notes
expected_start = 2.0 * 128.0 / 60.0
res, mn = tool("get_midi_notes", {"track_index": 2})
check(res.get("isError") is False and mn["total_notes"] == 3 and mn["returned"] == 3 and mn["has_more"] is False,
      "get_midi_notes returns all 3 notes")
check(mn["columns"] == ["pitch", "velocity", "startBeat", "durationBeats", "channel"], "MIDI note columns")
notes = mn["notes"]
check([n[0] for n in notes] == [60, 64, 67], "note pitches 60/64/67")
check(notes[0][1] == 100 and notes[0][4] == 1 and notes[1][4] == 2 and notes[1][1] == 127 and notes[2][1] == 51,
      "note velocities and channels (E/e events, ch1/ch2)")
check(abs(notes[0][2] - expected_start) < 0.001 and abs(notes[0][3] - 1.0) < 0.001,
      "note 0 startBeat %.4f duration 1.0" % notes[0][2])
check(abs(notes[1][2] - (expected_start + 1.5)) < 0.001 and abs(notes[2][2] - (expected_start + 2.5)) < 0.001
      and abs(notes[2][3] - 0.5) < 0.001, "delta-tick timing: note 1 at +1.5 beats, note 2 at +2.5 beats dur 0.5")
res, p1 = tool("get_midi_notes", {"track_index": 2, "limit": 2})
check(res.get("isError") is False and p1["returned"] == 2 and p1["has_more"] is True and p1["next_offset"] == 2,
      "get_midi_notes paging limit=2 has_more/next_offset")
res, p2 = tool("get_midi_notes", {"track_index": 2, "offset": 2, "limit": 2})
check(res.get("isError") is False and p2["returned"] == 1 and p2["has_more"] is False, "get_midi_notes second page")
res, filt = tool("get_midi_notes", {"track_index": 2, "start_beat": 5.5})
check(res.get("isError") is False and filt["matched_notes"] == 2 and [n[0] for n in filt["notes"]] == [64, 67],
      "get_midi_notes start_beat filter -> notes 64,67")
res, mn_noid = tool("get_midi_notes", {})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "get_midi_notes missing identifier -> BAD_REQUEST")

# measure_range (1000 ms -> 4 windows)
res, meas = tool("measure_range", {"session_id": sid, "duration_ms": 1000})
check(res.get("isError") is False, "measure_range ok")
check(meas.get("time_base") == "range_start" and meas.get("sample_rate_hz") == 48000, "measure time_base range_start, 48 kHz")
windows = meas.get("windows", [])
check(len(windows) == 4 and [w["start_ms"] for w in windows] == [0, 250, 500, 750], "4 windows at 0/250/500/750 ms")
p0 = windows[0]["peak_dbfs"]
r0 = windows[0]["rms_dbfs"]
check(abs(p0[0] - 0.0) <= 0.2 and abs(p0[1] - (-6.02)) <= 0.2,
      "QA-03 peaks: L %.2f dBFS, R %.2f dBFS" % (p0[0], p0[1]))
check(abs(r0[0] - (-3.01)) <= 0.2 and abs(r0[1] - (-9.03)) <= 0.2,
      "QA-03 RMS: L %.2f dBFS, R %.2f dBFS" % (r0[0], r0[1]))
range_id = meas.get("range_id", "")
pass_id = meas.get("pass_id", "")
check(range_id.startswith("r") and pass_id.startswith("p"), "range_id %s / pass_id %s" % (range_id, pass_id))

# analyze_range (v0.6 mix diagnostics — no approval needed)
res, an = tool("analyze_range", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is False, "analyze_range ok")
check(an.get("version") == "0.13" and an.get("range_id") == range_id and an.get("requires_approval") is False,
      "analyze_range version 0.11 / range_id / requires_approval false")
al = an["levels"]
check(abs(al["peak_dbfs"]["L"] - 0.0) <= 0.2 and abs(al["peak_dbfs"]["R"] - (-6.02)) <= 0.2,
      "analyze levels peak L %.2f / R %.2f dBFS" % (al["peak_dbfs"]["L"], al["peak_dbfs"]["R"]))
check(abs(al["rms_dbfs"]["overall"] - (-5.05)) <= 0.2 and abs(al["crest_factor_db"] - 5.05) <= 0.2,
      "analyze levels overall RMS %.2f dBFS, crest %.2f dB" % (al["rms_dbfs"]["overall"], al["crest_factor_db"]))
check(al["headroom_db"] <= 0.1 and al["clipped_samples"] == 0, "analyze headroom %.2f dB, clipped_samples %s" % (al["headroom_db"], al["clipped_samples"]))
ast = an["stereo"]
check(abs(ast["phase_correlation"] - 1.0) <= 0.01 and abs(ast["mono_sum_loss_db"] - (-0.46)) <= 0.1,
      "analyze stereo correlation %.3f, mono loss %.2f dB" % (ast["phase_correlation"], ast["mono_sum_loss_db"]))
check(abs(ast["stereo_balance_db"] - 6.02) <= 0.2 and ast["side_mid_ratio_db"] is not None,
      "analyze stereo balance %.2f dB, side/mid %.2f dB" % (ast["stereo_balance_db"], ast["side_mid_ratio_db"]))
alu = an["loudness"]
check(alu["standard"] == "ITU-R BS.1770-4" and abs(alu["integrated_lufs"] - (-2.04)) <= 0.3,
      "analyze loudness BS.1770-4 integrated %.2f LUFS" % alu["integrated_lufs"])
check(alu["gating_blocks"] >= 1 and alu["used_blocks"] >= 1, "analyze loudness gating blocks %s used %s" % (alu["gating_blocks"], alu["used_blocks"]))
asp = an["spectrum"]
check(asp["dominant_band"] == "mid" and abs(asp["centroid_hz"] - 1000.0) <= 60.0,
      "analyze spectrum dominant %s, centroid %.1f Hz" % (asp["dominant_band"], asp["centroid_hz"]))
mid_band = [b for b in asp["bands"] if b["id"] == "mid"][0]
check(len(asp["bands"]) == 8 and mid_band["share_pct"] > 90.0, "analyze spectrum 8 bands, mid share %.2f%%" % mid_band["share_pct"])
adyn = an["dynamics"]
check(adyn["window_count"] == 4 and adyn["silent_windows"] == 0, "analyze dynamics 4 windows, 0 silent")
atb = an.get("tone_balance", {})
check(isinstance(atb.get("mid_share_pct"), (int, float)) and atb["mid_share_pct"] > 90.0 and isinstance(atb.get("tilt_db"), (int, float)),
      "analyze tone_balance mid share %.2f%%, tilt %.2f dB" % (atb.get("mid_share_pct", -1), atb.get("tilt_db", 0.0)))
check(isinstance(adyn.get("loudness_range_hint_lu"), (int, float)), "analyze dynamics loudness_range_hint_lu present")
check("low_headroom" in an["flags"], "analyze flags include low_headroom: %s" % an["flags"])
check(isinstance(an.get("summary"), str) and "LUFS" in an["summary"], "analyze summary present")
res, an_bad = tool("analyze_range", {"session_id": sid})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "analyze_range missing range_id -> BAD_REQUEST")
check("target_comparison" not in an, "analyze_range without target_genre has no target_comparison")

# v0.9: target_genre → reference-free genre target comparison (alias R&B → rnb)
res, tan = tool("analyze_range", {"session_id": sid, "range_id": range_id, "target_genre": "R&B"})
check(res.get("isError") is False, "analyze_range target_genre ok")
tt = tan.get("target_comparison", {})
check(tt.get("genre") == "rnb" and tt.get("matched") is False and tt.get("deviation_count", 0) > 0,
      "target_comparison rnb: genre/matched/deviation_count %s" % tt.get("deviation_count"))
tm = tt.get("metrics", {})
check(tm.get("mid_share_pct", {}).get("status") == "above" and tm.get("low_share_pct", {}).get("status") == "below",
      "target_comparison metrics: mid above / low below")
mid_dev = [d for d in tt.get("deviations", []) if d.get("metric") == "mid_share_pct"]
check(len(mid_dev) == 1 and mid_dev[0].get("direction") == "above" and mid_dev[0].get("text", "").startswith("mid +")
      and "above rnb target" in mid_dev[0].get("text", ""),
      "target deviation text: %s" % (mid_dev[0].get("text") if mid_dev else None))
check("mid_share_pct_above_target" in tt.get("flags", []) and "target(rnb):" in tan.get("summary", ""),
      "target_comparison flags + summary")
ah = tt.get("actionable_hints", [])
check(isinstance(ah, list) and len(ah) >= 3 and any("mid(500–2000 Hz) share" in h and "초과" in h for h in ah),
      "target_comparison actionable_hints: mid excess hint (%d hints)" % len(ah))
check(any("low_headroom" in h or "clipping_detected" in h for h in ah) and any("stereo_imbalance" in h for h in ah),
      "target_comparison actionable_hints: flag hints cite headroom/clipping/balance")
check(any("compare_ranges(target_genre: \"R&B\")" in h for h in ah),
      "target_comparison actionable_hints: follow-up compare_ranges hint")
res, tan_bad = tool("analyze_range", {"session_id": sid, "range_id": range_id, "target_genre": "polka"})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "analyze_range unknown target_genre -> BAD_REQUEST")

# compare_ranges (v0.7 A/B comparison — same range as A and B => zero delta, no approval)
res, cmp = tool("compare_ranges", {"session_id": sid, "range_id_a": range_id, "range_id_b": range_id})
check(res.get("isError") is False, "compare_ranges ok")
check(cmp.get("version") == "0.13" and cmp.get("requires_approval") is False and cmp.get("range_a", {}).get("range_id") == range_id,
      "compare_ranges version 0.11 / requires_approval false / range_a")
check(cmp.get("range_b", {}).get("range_id") == range_id, "compare_ranges range_b echoed")
cl = cmp.get("loudness", {}).get("integrated_lufs", {})
check(abs(cl.get("a", 0) - (-2.04)) <= 0.3 and abs(cl.get("delta", 9)) <= 0.01,
      "compare loudness A %.2f LUFS, delta %.3f" % (cl.get("a", 0), cl.get("delta", 9)))
cp = cmp.get("levels", {}).get("peak_dbfs_max", {})
check(abs(cp.get("delta", 9)) <= 0.01, "compare levels peak delta %.3f" % cp.get("delta", 9))
cs = cmp.get("stereo", {}).get("phase_correlation", {})
check(abs(cs.get("delta", 9)) <= 0.001, "compare stereo correlation delta %.4f" % cs.get("delta", 9))
cb = cmp.get("spectrum", {}).get("bands", [])
check(len(cb) == 8 and cb[3].get("id") == "mid" and "delta" in cb[3].get("share_pct", {}),
      "compare spectrum 8 bands with delta")
check("summary" in cmp and cmp.get("flags", {}).get("added") == [] and cmp.get("flags", {}).get("removed") == [],
      "compare summary + empty flag delta")
check(cmp.get("comparison_flags") == [] and cmp.get("loudness_guard", {}).get("mismatch") is False,
      "compare same-range: comparison_flags [] and loudness_guard mismatch false")
ctb = cmp.get("tone_balance", {})
check(isinstance(ctb.get("low_share_pct"), dict) and "delta" in ctb["low_share_pct"]
      and isinstance(ctb.get("air_share_pct"), dict), "compare tone_balance macro shares with delta")
check("mix_flags: none" in cmp.get("summary", ""), "compare summary includes mix_flags none")
check("target_convergence" not in cmp, "compare_ranges without target_genre has no target_convergence")
# v0.10: compare_ranges + target_genre -> target_convergence (A -> B toward a genre target)
res, cmpt = tool("compare_ranges", {"session_id": sid, "range_id_a": range_id, "range_id_b": range_id, "target_genre": "R&B"})
check(res.get("isError") is False, "compare_ranges target_genre ok")
cv = cmpt.get("target_convergence", {})
check(cv.get("genre") == "rnb" and cv.get("display_name") == "R&B", "target_convergence genre rnb / display R&B")
check(isinstance(cv.get("distance_a"), (int, float)) and isinstance(cv.get("distance_b"), (int, float))
      and abs(cv.get("delta_distance", 9)) <= 0.0001 and cv.get("converged") is False,
      "target_convergence same-range: distance %.3f, delta 0, converged false" % cv.get("distance_a", -1))
check(cv.get("improved_metrics") == [] and cv.get("regressed_metrics") == [] and cv.get("b_within_target") is False,
      "target_convergence same-range: no improved/regressed metrics, B not within target")
check("target(rnb) convergence:" in cv.get("summary", "") and "target(rnb) convergence:" in cmpt.get("summary", ""),
      "target_convergence summary + compare summary suffix")
res, cmpt_bad = tool("compare_ranges", {"session_id": sid, "range_id_a": range_id, "range_id_b": range_id, "target_genre": "polka"})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "compare_ranges unknown target_genre -> BAD_REQUEST")
res, cmp_bad = tool("compare_ranges", {"session_id": sid, "range_id_a": range_id})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "compare_ranges missing range_id_b -> BAD_REQUEST")

# v0.12: spectral_issues / mono_compatibility / third_octave_bands / top-level actionable_hints
si = an.get("spectral_issues", {})
mc = an.get("mono_compatibility", {})
check(len(asp.get("third_octave_bands", [])) == 30 and asp.get("third_octave_band_count") == 30,
      "analyze spectrum: 30 third-octave bands")
tb1k = [b for b in asp.get("third_octave_bands", []) if b.get("center_hz") == 1000.0]
check(len(tb1k) == 1 and tb1k[0].get("share_pct", 0) > 90.0,
      "third-octave 1 kHz band holds > 90%% of the sine energy (%.2f%%)" % (tb1k[0].get("share_pct", -1) if tb1k else -1))
check(isinstance(si.get("issues"), list) and si.get("detected") is True and "resonance" in si.get("codes", []),
      "analyze spectral_issues: 1 kHz sine resonance detected (%s)" % si.get("codes"))
check(mc.get("rating") == "good" and len(mc.get("band_losses", [])) == 8 and mc.get("fold_down_loss_db") is not None,
      "analyze mono_compatibility: rating good, 8 band losses, fold-down %.2f dB" % (mc.get("fold_down_loss_db") or 0))
check(isinstance(an.get("actionable_hints"), list) and any("resonance" in h for h in an["actionable_hints"]),
      "analyze actionable_hints include spectral resonance hint")

# v0.12: reference audio comparison — LUFS-matched against a real local WAV (MCP + default reference via HTTP)
import wave
ref_dir = os.path.dirname(os.path.dirname(endpoint_path))
ref_path = os.path.join(ref_dir, "reference.wav")
sr = 48000
with wave.open(ref_path, "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(sr)
    buf = bytearray()
    for i in range(sr):
        v = math.sin(2 * math.pi * 1000.0 * i / sr) * 0.5
        s = int(round(max(-1.0, min(1.0, v)) * 32767))
        buf += struct.pack("<hh", s, s)
    w.writeframes(bytes(buf))
res, ran = tool("analyze_range", {"session_id": sid, "range_id": range_id, "reference_path": ref_path})
check(res.get("isError") is False, "analyze_range with reference_path ok: %s" % (ran.get("error"),))
rcomp = ran.get("reference_comparison", {})
check(rcomp.get("source") == "argument" and rcomp.get("reference", {}).get("file_name") == "reference.wav",
      "reference_comparison: argument source, file_name reference.wav")
lm = rcomp.get("loudness_matching", {})
check(abs(lm.get("delta_lufs", 0) - 3.98) <= 0.4 and abs(lm.get("gain_to_match_ref_db", 0) - (-3.98)) <= 0.4,
      "loudness_matching: mix %.2f vs ref %.2f LUFS, gain to match %.2f dB" % (lm.get("mix_lufs", 0), lm.get("ref_lufs", 0), lm.get("gain_to_match_ref_db", 0)))
check(len(rcomp.get("bands_8", [])) == 8 and rcomp.get("third_octave", {}).get("band_count") == 30
      and abs(rcomp.get("bands_8_distance_rms_db", 99)) <= 1.0,
      "LUFS-matched 8-band delta near 0 for the same 1 kHz spectrum (RMS %.3f dB)" % rcomp.get("bands_8_distance_rms_db", -1))
mid8 = [b for b in rcomp.get("bands_8", []) if b.get("id") == "mid"][0]
check(abs(mid8.get("delta_db", 9)) <= 0.8 and abs(mid8.get("mix_rel_lufs_db", 99) - mid8.get("ref_rel_lufs_db", 0)) <= 0.8,
      "LUFS-matched mid band delta %.2f dB (mono-sum difference)" % mid8.get("delta_db", 9))
check(len(rcomp.get("third_octave", {}).get("largest_deltas", [])) >= 1 and isinstance(rcomp.get("dynamics", {}).get("crest_factor_db", {}).get("delta"), (int, float))
      and isinstance(rcomp.get("stereo", {}).get("phase_correlation", {}).get("delta"), (int, float)),
      "reference_comparison: 1/3-octave largest deltas + dynamics/stereo deltas")
check("ref \"reference.wav\"" in ran.get("summary", ""), "analyze summary includes reference comparison")
res, ran_bad = tool("analyze_range", {"session_id": sid, "range_id": range_id, "reference_path": "/nonexistent/ref.wav"})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "NOT_FOUND",
      "analyze_range missing reference file -> NOT_FOUND")
res, ran_txt = tool("analyze_range", {"session_id": sid, "range_id": range_id, "reference_path": ref_path, "reference_start_sec": 0.5, "reference_end_sec": 0.25})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "analyze_range invalid reference range -> BAD_REQUEST")
status, setref = http("POST", "/v1/reference", {"path": ref_path})
check(status == 200 and setref.get("set") is True and setref.get("active_default", {}).get("file_name") == "reference.wav",
      "POST /v1/reference sets the default reference")
res, cap_ref = tool("get_capabilities")
check(cap_ref.get("reference", {}).get("default_reference", {}).get("file_name") == "reference.wav"
      and cap_ref.get("reference", {}).get("arg") == "reference_path"
      and "reference_comparison" in cap_ref.get("analysis", {}).get("metrics", [])
      and "spectral_issues" in cap_ref.get("analysis", {}).get("metrics", [])
      and "mono_compatibility" in cap_ref.get("analysis", {}).get("metrics", [])
      and "reference_convergence" in cap_ref.get("comparison", {}).get("metrics", []),
      "capabilities: reference block + default reference + new metrics")
res, can2 = tool("analyze_range", {"session_id": sid, "range_id": range_id})
check(can2.get("reference_comparison", {}).get("source") == "default",
      "analyze_range without reference_path uses the default reference")
res, cr = tool("compare_ranges", {"session_id": sid, "range_id_a": range_id, "range_id_b": range_id})
rconv = cr.get("reference_convergence", {})
check(res.get("isError") is False and rconv.get("converged") is False and rconv.get("distance_a_db") == rconv.get("distance_b_db")
      and "reference_comparison" in cr,
      "compare_ranges with default reference: reference_comparison + reference_convergence same-range not converged")
status, clr = http("POST", "/v1/reference", {"clear": True})
check(status == 200 and clr.get("cleared") is True, "POST /v1/reference clear removes default reference")
res, can3 = tool("analyze_range", {"session_id": sid, "range_id": range_id})
check("reference_comparison" not in can3, "after clear: analyze_range has no reference_comparison")

# v0.13: section-aware targets + mix history timeline + report
res, asec = tool("analyze_range", {"session_id": sid, "range_id": range_id, "target_genre": "pop", "section_type": "Chorus"})
sat = asec.get("section_adjusted_target", {})
check(res.get("isError") is False and asec.get("section_type") == "chorus"
      and sat.get("applied") is True and sat.get("energy_profile") == "full"
      and asec.get("target_comparison", {}).get("section_adjusted_target", {}).get("section_type") == "chorus",
      "analyze_range section_type=Chorus -> section_adjusted_target full energy")
res, aint = tool("analyze_range", {"session_id": sid, "range_id": range_id, "target_genre": "pop", "section_type": "Intro"})
sat_i = aint.get("section_adjusted_target", {})
check(res.get("isError") is False and sat_i.get("applied") is True and sat_i.get("energy_profile") == "low"
      and sat_i.get("adjusted_lufs_min", 99) < sat_i.get("base_lufs_min", -99),
      "analyze_range section_type=Intro widens LUFS lower bound (%.1f -> %.1f)" % (sat_i.get("base_lufs_min", 0), sat_i.get("adjusted_lufs_min", 0)))
res, abad = tool("analyze_range", {"session_id": sid, "range_id": range_id, "section_type": "banana"})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "BAD_REQUEST",
      "analyze_range unknown section_type -> BAD_REQUEST")
res, hsnap = tool("analyze_range", {"session_id": sid, "range_id": range_id, "target_genre": "pop", "section_type": "verse",
                                   "compare_to_history": True, "save_snapshot": True})
check(res.get("isError") is False and isinstance(hsnap.get("saved_snapshot"), dict) and hsnap.get("history_count") == 1
      and hsnap.get("vs_previous_snapshot", {}).get("has_previous") is False,
      "analyze_range save_snapshot + compare_to_history -> Take 1 saved")
status, hlist = http("GET", "/v1/history")
check(status == 200 and hlist.get("count") == 1 and hlist.get("latest", {}).get("integrated_lufs") is not None,
      "GET /v1/history lists 1 snapshot")
status, hsnap2 = http("POST", "/v1/history/snapshot", {"session_id": sid, "range_id": range_id, "label": "Take 2", "target_genre": "pop"})
vs2 = hsnap2.get("vs_previous_snapshot", {})
check(status == 200 and hsnap2.get("count") == 2 and hsnap2.get("snapshot", {}).get("label") == "Take 2"
      and vs2.get("has_previous") is True and isinstance(vs2.get("summary"), str),
      "POST /v1/history/snapshot -> count 2 with vs_previous_snapshot")
res, hcmp = tool("compare_ranges", {"session_id": sid, "range_id_a": range_id, "range_id_b": range_id, "compare_to_history": True})
check(res.get("isError") is False and hcmp.get("vs_previous_snapshot", {}).get("has_previous") is True,
      "compare_ranges compare_to_history -> vs_previous_snapshot")
status, rep = http("GET", "/v1/report")
md = rep.get("report_markdown", "")
check(status == 200 and rep.get("format") == "markdown" and "## 1. 현재 믹스 상태" in md
      and "## 5. 믹스 히스토리 추이" in md and "Take 1" in md and "Take 2" in md and rep.get("snapshot_count") == 2,
      "GET /v1/report -> Markdown with all sections + history")
res, cap13 = tool("get_capabilities")
check(cap13.get("history", {}).get("supported") is True and cap13.get("report", {}).get("supported") is True
      and "chorus" in cap13.get("analysis", {}).get("section_types", [])
      and len(rpc("tools/list").get("result", {}).get("tools", [])) == 10,
      "capabilities: history/report/section_types; MCP tools stay 10")
status, hdel = http("DELETE", "/v1/history")
check(status == 200 and hdel.get("deleted") == 2 and hdel.get("count") == 0,
      "DELETE /v1/history clears timeline")

# get_audio -> APPROVAL_PENDING
res, pend = tool("get_audio", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is True, "get_audio without approval is an error result")
sc = res.get("structuredContent", {})
check(sc.get("error_code") == "APPROVAL_PENDING", "error code APPROVAL_PENDING (not BUSY)")
approval_id = sc.get("details", {}).get("approval_id", "")
check(approval_id == "ap1", "approval_id ap1 issued")

# user approves once (via the test-mode consent route, same handler as the UI)
status, cons = http("POST", "/v1/consent/respond", {"approval_id": approval_id, "decision": "allow"},
                    headers={"X-AuditoryLink-Consent-Key": ep["consentKey"]})
check(status == 200 and cons.get("resolved") == "allowed", "consent allow -> resolved allowed")

# get_audio retry -> audio content
res, meta = tool("get_audio", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is False, "get_audio after approval ok")
content = res.get("content", [])
check(len(content) == 2 and content[1].get("type") == "audio" and content[1].get("mimeType") == "audio/wav",
      "MCP content has audio item mimeType audio/wav")
check(meta.get("sample_rate_hz") == 48000 and meta.get("channels") == ["L", "R"] and meta.get("bit_depth") == 16,
      "metadata: 48 kHz / L,R / 16-bit")
check(meta.get("frames") == 48000 and meta.get("duration_ms") == 1000, "metadata: 48000 frames / 1000 ms")
wav = base64.b64decode(content[1]["data"])
check(len(wav) == meta.get("wav_bytes") == 44 + 48000 * 4, "WAV size 44 + 48000*4 = %d bytes" % (44 + 48000 * 4))
check(wav[0:4] == b"RIFF" and wav[8:12] == b"WAVE", "WAV RIFF/WAVE header")

pos = 12
fmt = None
pcm = None
while pos + 8 <= len(wav):
    cid = wav[pos:pos + 4]
    size = struct.unpack_from("<I", wav, pos + 4)[0]
    body = wav[pos + 8:pos + 8 + size]
    if cid == b"fmt ":
        fmt = struct.unpack_from("<HHIIHH", body, 0)
    elif cid == b"data":
        pcm = body
    pos += 8 + size + (size % 2)
check(fmt == (1, 2, 48000, 192000, 4, 16), "WAV fmt chunk: PCM, 2ch, 48000 Hz, 192000 B/s, 4 align, 16 bit")
check(pcm is not None and len(pcm) == 48000 * 4, "WAV data chunk 192000 bytes")
peak_l = 0
peak_r = 0
n = 0
for lv, rv in struct.iter_unpack("<hh", pcm):
    al = abs(lv)
    ar = abs(rv)
    if al > peak_l:
        peak_l = al
    if ar > peak_r:
        peak_r = ar
    n += 1
check(n == 48000, "decoded 48000 stereo frames")
db_diff = 20 * math.log10(peak_r / peak_l)
check(abs(db_diff - (-6.02)) <= 0.2, "QA-04 WAV right channel is %.2f dB below left" % db_diff)

# single use: asking again prompts again
res, pend2 = tool("get_audio", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "APPROVAL_PENDING",
      "second get_audio needs a new approval (single use)")
status, cons2 = http("POST", "/v1/consent/respond", {"approval_id": res["structuredContent"]["details"]["approval_id"], "decision": "deny"},
                     headers={"X-AuditoryLink-Consent-Key": ep["consentKey"]})
check(status == 200 and cons2.get("resolved") == "denied", "consent deny -> resolved denied")
res, denied = tool("get_audio", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "POLICY_DENIED",
      "denied request -> POLICY_DENIED")

# get_spectrogram -> image content (no approval needed)
res, smeta = tool("get_spectrogram", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is False, "get_spectrogram ok")
scontent = res.get("content", [])
check(len(scontent) == 2 and scontent[1].get("type") == "image" and scontent[1].get("mimeType") == "image/png",
      "MCP content has image item mimeType image/png")
png = base64.b64decode(scontent[1]["data"])
check(png[0:8] == b"\x89PNG\r\n\x1a\n", "PNG signature")
w_px = struct.unpack_from(">I", png, 16)[0]
h_px = struct.unpack_from(">I", png, 20)[0]
check((w_px, h_px) == (1024, 256), "PNG dimensions 1024x256")
check(smeta.get("width") == 1024 and smeta.get("height") == 256 and smeta.get("mime_type") == "image/png",
      "spectrogram metadata 1024x256 image/png")
print("  info: spectrogram PNG size %d bytes (base64 %d)" % (len(png), len(scontent[1]["data"])))
check(1000 < len(png) < 900000, "spectrogram PNG size reasonable (%d bytes)" % len(png))

# duration limit
res, tl = tool("get_audio", {"session_id": sid, "range_id": range_id, "duration_ms": 9000})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "TOO_LARGE",
      "get_audio 9000 ms -> TOO_LARGE")

# stop_and_clear
res, stop = tool("stop_and_clear")
check(res.get("isError") is False and stop.get("stopped") is True and stop.get("cleared") is True,
      "stop_and_clear stopped and cleared")
res, cap_after = tool("get_capabilities")
check(cap_after.get("state") == "stopped" and cap_after.get("buffer", {}).get("available_ms") == 0,
      "after stop: state stopped, buffer 0")
res, meas_after = tool("measure_range", {"session_id": sid, "duration_ms": 250})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "NO_SIGNAL",
      "measure after stop -> NO_SIGNAL")
res, spec_after = tool("get_spectrogram", {"session_id": sid, "range_id": range_id})
check(res.get("isError") is True and res.get("structuredContent", {}).get("error_code") == "STALE_RANGE",
      "old range after stop -> STALE_RANGE")

try:
    proc.stdin.close()
except Exception:
    pass
proc.terminate()
try:
    proc.wait(timeout=5)
except Exception:
    proc.kill()
print("SELFTEST OK — all assertions passed")
