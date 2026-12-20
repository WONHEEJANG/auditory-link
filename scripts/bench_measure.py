#!/usr/bin/env python3
"""QA-07 latency benchmark: N x measure_range(8000 ms) against the headless Auditory Link app.

Reads endpoint.json, waits until the synthetic WAV feeder has buffered `duration_ms` of audio,
then measures wall-clock latency of each POST /v1/measure call (HTTP + JSON + 32 windows).
Prints a JSON summary and exits non-zero when any call fails or p95 exceeds the threshold.
"""
import json
import sys
import time
import urllib.request

_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def percentile(sorted_values, p):
    if not sorted_values:
        return 0.0
    k = (len(sorted_values) - 1) * (p / 100.0)
    f = int(k)
    c = min(f + 1, len(sorted_values) - 1)
    return sorted_values[f] + (sorted_values[c] - sorted_values[f]) * (k - f)


def main():
    ep_path = sys.argv[1]
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 100
    duration_ms = int(sys.argv[3]) if len(sys.argv) > 3 else 8000
    threshold = float(sys.argv[4]) if len(sys.argv) > 4 else 500.0

    with open(ep_path) as f:
        ep = json.load(f)
    base = "http://%s:%d" % (ep["host"], ep["port"])

    def call(method, path, body=None):
        hdrs = {
            "Authorization": "Bearer " + ep["token"],
            "X-AuditoryLink-Recipient": "qa07-bench",
            "X-AuditoryLink-Request-Id": "bench-%d" % int(time.time() * 1000),
        }
        data = None
        if body is not None:
            data = json.dumps(body).encode()
            hdrs["Content-Type"] = "application/json"
        req = urllib.request.Request(base + path, data=data, headers=hdrs, method=method)
        with _OPENER.open(req, timeout=20) as resp:
            return resp.status, json.loads(resp.read().decode())

    deadline = time.time() + 30
    session_id = None
    cap = {}
    while time.time() < deadline:
        try:
            status, cap = call("GET", "/v1/capabilities")
            if status == 200 and cap.get("buffer", {}).get("available_ms", 0) >= duration_ms:
                session_id = cap["session"]["session_id"]
                break
        except Exception:
            pass
        time.sleep(0.1)
    if not session_id:
        print(json.dumps({"ok": False, "error": "buffer did not reach %d ms" % duration_ms}))
        sys.exit(1)

    windows_expected = duration_ms // 250
    latencies = []
    errors = 0
    for _ in range(count):
        t0 = time.perf_counter()
        status, body = call("POST", "/v1/measure", {"session_id": session_id, "duration_ms": duration_ms})
        dt = (time.perf_counter() - t0) * 1000.0
        if status != 200 or len(body.get("windows", [])) != windows_expected:
            errors += 1
        else:
            latencies.append(dt)
    latencies.sort()

    p50 = round(percentile(latencies, 50), 2)
    p95 = round(percentile(latencies, 95), 2)
    p99 = round(percentile(latencies, 99), 2)
    result = {
        "ok": errors == 0,
        "iterations": count,
        "duration_ms": duration_ms,
        "windows_per_call": windows_expected,
        "errors": errors,
        "p50_ms": p50,
        "p95_ms": p95,
        "p99_ms": p99,
        "max_ms": round(latencies[-1], 2) if latencies else None,
        "threshold_p95_ms": threshold,
        "passed": errors == 0 and bool(latencies) and percentile(latencies, 95) <= threshold,
    }
    print(json.dumps(result, indent=2))
    sys.exit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
