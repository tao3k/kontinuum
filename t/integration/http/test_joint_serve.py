#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""End-to-end live HTTP + Metal GPU verification of Server.http-gateway:
  1. /health advertises prefix_lineage_packing, joint_cut_policy, extent_captured_continuations.
  2. Concurrent mixed-family requests activate prefix-lineage packing (`prefix_packed_waves > 0`,
     `prefix_coalesced_rows > 0`) and preserve 100% 0-ULP output parity vs. KONTINUUM_PREFIX_PACK=0.
  3. POST /v1/plan/generate triggers semantic rollback via extent-captured SRFI-226 clause
     continuation (`accepted == True`, `repairs >= 1`, `joint_cuts_kept >= 1`).
  4. DELETE /v1/sessions drains all COW slabs (`live_cow_slabs == 0`).
"""

import concurrent.futures
import json
import os
import signal
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def http_json(url, method="GET", payload=None, timeout=60):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def wait_ready(base_url, proc, timeout_s=30.0):
    t0 = time.monotonic()
    while time.monotonic() - t0 < timeout_s:
        if proc.poll() is not None:
            raise RuntimeError(f"server exited early with code {proc.returncode}")
        try:
            st, body = http_json(f"{base_url}/health", timeout=2)
            if st == 200 and body.get("status") == "ok":
                return body
        except Exception:
            time.sleep(0.15)
    raise TimeoutError(f"server at {base_url} did not become ready within {timeout_s}s")


def start_server(root: Path, port: int, model_dir: str, prefix_pack: int, joint_policy: str):
    srv_bin = root / ".gerbil/service/kontinuum-serve"
    if not srv_bin.exists():
        srv_bin = root / ".gerbil/bin/kontinuum-serve"
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": model_dir,
            "KONTINUUM_QUANT": os.environ.get("KONTINUUM_QUANT", "q4"),
            "KONTINUUM_MAX_BATCH": "16",
            "KONTINUUM_PREFIX_PACK": str(prefix_pack),
            "KONTINUUM_JOINT_POLICY": joint_policy,
            "KONTINUUM_PLAN_SOURCE": str(root / "server/http-gateway/plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(srv_bin), "-:p8,max-heap=2G"],
        cwd=str(root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base = f"http://127.0.0.1:{port}"
    health = wait_ready(base, proc)
    return proc, base, health


def stop_server(proc):
    if proc.poll() is None:
        proc.send_signal(signal.SIGTERM)
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


def run_mixed_family_wave(base_url: str):
    fam_a_prefix = (
        "Family Alpha telemetry:\n" + "slab_refcount=2 block_tokens=16 mode=cow verified=true.\n" * 20
    )
    fam_b_prefix = (
        "Family Beta telemetry:\n" + "slab_refcount=3 block_tokens=16 mode=cow verified=true.\n" * 20
    )
    # Warm & pin both family prefixes via Radix-TTL sessions
    for sid, pref in [("fam-a", fam_a_prefix), ("fam-b", fam_b_prefix)]:
        st, _ = http_json(
            f"{base_url}/v1/completions",
            method="POST",
            payload={
                "prompt": pref,
                "max_tokens": 2,
                "session_id": sid,
                "tool_ttl_ms": 60000,
            },
        )
        assert st == 200

    # Launch 8 interleaved concurrent branches sharing the two pinned prefixes
    jobs = []
    for i in range(4):
        jobs.append((f"a{i}", "fam-a", fam_a_prefix + f"Branch A-{i} summary:"))
        jobs.append((f"b{i}", "fam-b", fam_b_prefix + f"Branch B-{i} summary:"))

    def fire(job):
        tag, sid, prompt = job
        st, body = http_json(
            f"{base_url}/v1/completions",
            method="POST",
            payload={
                "prompt": prompt,
                "max_tokens": 12,
                "session_id": sid,
            },
        )
        assert st == 200
        return tag, body["choices"][0]["text"], body["kontinuum"]["radix_ttl_hit"]

    t0 = time.monotonic()
    outputs = {}
    hits = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        for tag, txt, hit in pool.map(fire, jobs):
            outputs[tag] = txt
            if hit:
                hits += 1
    wall_ms = (time.monotonic() - t0) * 1000.0
    _, metrics = http_json(f"{base_url}/metrics")
    return outputs, hits, wall_ms, metrics


def main():
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-0.5B-Instruct")

    # Arm 1: Prefix-lineage packing ON + joint auto cut policy
    proc_on, base_on, health_on = start_server(root, 18088, model_dir, prefix_pack=1, joint_policy="auto")
    try:
        assert health_on["prefix_lineage_packing"] is True, health_on
        assert health_on["joint_cut_policy"] == "auto", health_on
        assert health_on["extent_captured_continuations"] is True, health_on

        out_on, hits_on, ms_on, met_on = run_mixed_family_wave(base_on)
        assert hits_on == 8, f"expected 8 Radix-TTL hits, got {hits_on}"
        assert met_on["prefix_packed_waves"] > 0, f"expected prefix_packed_waves > 0, got {met_on}"
        assert met_on["prefix_coalesced_rows"] > 0, f"expected prefix_coalesced_rows > 0, got {met_on}"

        # Exercise extent-captured SRFI-226 clause rollback via POST /v1/plan/generate
        st, plan_resp = http_json(
            f"{base_on}/v1/plan/generate",
            method="POST",
            payload={
                "messages": [
                    {
                        "role": "system",
                        "content": "You are a concise assistant. Output exactly two short lines.",
                    },
                    {
                        "role": "user",
                        "content": (
                            "Line 1: State that Kontinuum shares prefix KV blocks.\n"
                            "Line 2: State the capital of France in one short sentence."
                        ),
                    },
                ],
                "max_tokens": 40,
                "plan_contract": {
                    "forbidden_tokens": ["Paris"],
                    "max_repairs": 2,
                    "use_live_facts": False,
                },
            },
        )
        assert st == 200, plan_resp
        pv = plan_resp["kontinuum"]["plan_verification"]
        assert pv["accepted"] is True, pv
        assert pv["repairs_executed"] >= 1, pv

        # Drain pinned sessions & confirm zero COW slab leaks
        st_del, _ = http_json(f"{base_on}/v1/sessions", method="DELETE")
        assert st_del == 200
        time.sleep(0.25)
        _, met_final = http_json(f"{base_on}/metrics")
        assert met_final["joint_cuts_kept"] >= 1, met_final
        assert met_final["live_cow_slabs"] == 0, f"COW slab leak: {met_final}"
    finally:
        stop_server(proc_on)

    # Arm 2: Prefix-lineage packing OFF — verify 100% 0-ULP output parity
    proc_off, base_off, health_off = start_server(root, 18089, model_dir, prefix_pack=0, joint_policy="auto")
    try:
        assert health_off["prefix_lineage_packing"] is False, health_off
        out_off, hits_off, ms_off, met_off = run_mixed_family_wave(base_off)
        assert hits_off == 8, f"expected 8 Radix-TTL hits, got {hits_off}"
        assert met_off["prefix_packed_waves"] == 0, met_off
        assert out_on == out_off, f"0-ULP parity mismatch:\nON={out_on}\nOFF={out_off}"
        http_json(f"{base_off}/v1/sessions", method="DELETE")
        time.sleep(0.25)
        _, met_off_final = http_json(f"{base_off}/metrics")
        assert met_off_final["live_cow_slabs"] == 0, met_off_final
    finally:
        stop_server(proc_off)

    print(
        f"LIVE_SERVER_OK | model={model_dir}"
        f" | pack_on_ms={ms_on:.2f} | pack_off_ms={ms_off:.2f}"
        f" | packed_waves={met_on['prefix_packed_waves']}"
        f" | coalesced_rows={met_on['prefix_coalesced_rows']}"
        f" | 0ulp_parity=True"
        f" | rollback_accepted={pv['accepted']} | repairs={pv['repairs_executed']}"
        f" | ckpt_step={pv['checkpoint_step']} | restore_ms={pv['cost_ms']['restore']:.2f}"
        f" | joint_cuts_kept={met_final['joint_cuts_kept']}"
        f" | live_cow_slabs=0"
    )


if __name__ == "__main__":
    main()
