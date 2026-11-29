#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live M2 Pro Metal test for:
  1. Depth-2 Contract-Guided Mid-Tree Rollback & Adaptive Re-Branching:
     Depth-0 branches execute under a live `plan_contract` (`forbidden_tokens: ["Paris"]`),
     triggering extent-captured `:std/control` clause rollback + COW restore + repair,
     surviving the beam gate, and expanding into Depth-1 COW-inherited refinements.
  2. High-Concurrency Multi-Client Tree Search Scaling (4 concurrent HTTP clients x
     Depth-2 beam search = 32 concurrent active branches sharing identical root prefix
     under `KONTINUUM_MAX_BATCH=32`, `KONTINUUM_ARENA_BLOCKS=2048`):
     Empirically validates guarded `kont_radix_release` under real multi-client overlap,
     multi-sequence coalesced suffix prefill, hierarchical multi-depth FlashGQA packing,
     0-ULP parity, and `live_cow_slabs == 0`.
"""

import concurrent.futures
import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path


def http_json(url: str, method: str = "GET", payload=None, timeout: float = 240.0):
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, json.loads(resp.read().decode("utf-8"))


def start_server(root: Path, port: int, model_dir: str, prefix_pack: int, max_batch: int = 32):
    bin_path = (
        root / ".gerbil" / "service" / "kontinuum-serve"
        if sys.platform == "darwin"
        else root / ".gerbil" / "bin" / "kontinuum-serve"
    )
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": model_dir,
            "KONTINUUM_QUANT": os.environ.get("KONTINUUM_QUANT", "q4"),
            "KONTINUUM_MAX_BATCH": str(max_batch),
            "KONTINUUM_ARENA_BLOCKS": "2048",
            "KONTINUUM_PREFIX_PACK": str(prefix_pack),
            "KONTINUUM_JOINT_POLICY": "auto",
            "KONTINUUM_PLAN_SOURCE": str(root / "server" / "http-gateway" / "plan-semantics.ss"),
        }
    )
    proc = subprocess.Popen(
        [str(bin_path), "-:p8,max-heap=4G"],
        cwd=str(root),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    base = f"http://127.0.0.1:{port}"
    deadline = time.time() + 120.0
    while time.time() < deadline:
        if proc.poll() is not None:
            out = proc.stdout.read() if proc.stdout else ""
            raise RuntimeError(f"server exited early ({proc.returncode}):\n{out}")
        try:
            st, body = http_json(f"{base}/health", timeout=2.0)
            if st == 200 and body.get("status") == "ok":
                return proc, base, body
        except Exception:
            time.sleep(0.25)
    proc.terminate()
    raise TimeoutError("kontinuum-serve failed to become healthy")


def stop_server(proc: subprocess.Popen):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()


def make_contract_tree_payload() -> dict:
    return {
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
        "tool_ttl_ms": 30000,
        "rounds": [
            {
                "beam_width": 2,
                "max_tokens": 36,
                "plan_contract": {
                    "forbidden_tokens": ["Paris"],
                    "max_repairs": 2,
                },
                "branches": [
                    {"id": "c0", "suffix": "Draft 0:\n", "max_tokens": 36},
                    {"id": "c1", "suffix": "Draft 1:\n", "max_tokens": 36},
                    {"id": "c2", "suffix": "Draft 2:\n", "max_tokens": 36},
                    {"id": "c3", "suffix": "Draft 3:\n", "max_tokens": 36},
                ],
            },
            {
                "beam_width": 1,
                "max_tokens": 12,
                "branches": [
                    {"id": "v0", "suffix": "\nVerify A: ", "max_tokens": 12},
                    {"id": "v1", "suffix": "\nVerify B: ", "max_tokens": 12},
                    {"id": "v2", "suffix": "\nVerify C: ", "max_tokens": 12},
                    {"id": "v3", "suffix": "\nVerify D: ", "max_tokens": 12},
                ],
            },
        ],
    }


def make_shared_client_payload(client_idx: int) -> dict:
    shared_prefix = (
        "<|im_start|>system\n"
        + (
            "You are the Kontinuum high-concurrency multi-tenant continuation scheduler. "
            "Multiple concurrent tree clients share this immutable COW Radix-TTL prefix "
            "while hierarchical FlashGQA packing coalesces sibling frontier waves at 0-ULP. "
        )
        * 8
        + "<|im_end|>\n<|im_start|>user\n"
        + "Synthesize concise parallel plans and refine top candidates.\n"
        + "<|im_end|>\n<|im_start|>assistant\n"
    )
    return {
        "prefix": shared_prefix,
        "tool_ttl_ms": 30000,
        "rounds": [
            {
                "beam_width": 2,
                "max_tokens": 10,
                "branches": [
                    {"id": f"c{client_idx}_p0", "suffix": f"Client {client_idx} Plan A: ", "max_tokens": 10},
                    {"id": f"c{client_idx}_p1", "suffix": f"Client {client_idx} Plan B: ", "max_tokens": 10},
                    {"id": f"c{client_idx}_p2", "suffix": f"Client {client_idx} Plan C: ", "max_tokens": 10},
                    {"id": f"c{client_idx}_p3", "suffix": f"Client {client_idx} Plan D: ", "max_tokens": 10},
                ],
            },
            {
                "beam_width": 1,
                "max_tokens": 10,
                "branches": [
                    {"id": "r0", "suffix": "\nStep 0: ", "max_tokens": 10},
                    {"id": "r1", "suffix": "\nStep 1: ", "max_tokens": 10},
                    {"id": "r2", "suffix": "\nStep 2: ", "max_tokens": 10},
                    {"id": "r3", "suffix": "\nStep 3: ", "max_tokens": 10},
                ],
            },
        ],
    }


def run_concurrent_clients(base_url: str, n_clients: int = 4):
    t0 = time.monotonic()

    def fire(ci: int):
        st, body = http_json(
            f"{base_url}/v1/tree/search", "POST", make_shared_client_payload(ci), timeout=240.0
        )
        assert st == 200, f"client {ci} failed: {st}"
        return ci, body

    results = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=n_clients) as pool:
        for ci, body in pool.map(fire, range(n_clients)):
            results[ci] = body
    wall_ms = (time.monotonic() - t0) * 1000.0
    _, metrics = http_json(f"{base_url}/metrics")
    return results, wall_ms, metrics


def http_sse(url: str, payload: dict, timeout: float = 180.0):
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url, data=data, headers={"Content-Type": "application/json"}, method="POST"
    )
    events = []
    saw_done = False
    cur_event = None
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        assert resp.status == 200, f"SSE status {resp.status}"
        for raw_line in resp:
            line = raw_line.decode("utf-8").rstrip("\r\n")
            if line.startswith("event: "):
                cur_event = line[7:].strip()
            elif line.startswith("data: "):
                body = line[6:].strip()
                if body == "[DONE]":
                    saw_done = True
                else:
                    events.append((cur_event or "message", json.loads(body)))
    return events, saw_done


def main():
    root = Path(__file__).resolve().parents[3]
    model_dir = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")

    # Arm A: Packing ON (max_batch=32)
    proc_on, base_on, health_on = start_server(root, 18951, model_dir, prefix_pack=1, max_batch=32)
    try:
        assert health_on.get("cross_tenant_cow_dedup") is True, health_on
        assert health_on.get("tree_streaming_sse") is True, health_on

        # 1. Depth-2 Contract-Guided Mid-Tree Rollback & Adaptive Re-Branching
        st_c, res_c = http_json(f"{base_on}/v1/tree/search", "POST", make_contract_tree_payload())
        assert st_c == 200, f"contract tree failed: {st_c}"
        sm_c = res_c["search_metrics"]
        r0_c, r1_c = res_c["rounds"][0], res_c["rounds"][1]

        assert sm_c["plan_repairs"] >= 1, f"expected live mid-tree repairs >= 1: {sm_c}"
        assert sm_c["branches_repaired_and_survived"] >= 1, sm_c
        assert sm_c["joint_cuts_kept"] >= 1, sm_c
        assert r1_c["pin_radix_hits"] == 2, f"expected 2/2 repaired frontier COW hits: {r1_c}"
        assert r1_c["branch_radix_hits"] == 8, f"expected 8/8 depth-1 COW hits: {r1_c}"
        for b in r0_c["branches"]:
            if b["accepted"]:
                assert "Paris" not in b["text"], f"forbidden token leaked into accepted branch: {b}"
                assert "plan_verification" in b, f"missing plan_verification receipt: {b}"
        assert sm_c["live_cow_slabs"] == 0, f"contract tree slab leak: {sm_c}"

        # 2. High-Concurrency 4-Client x Depth-2 Tree Search (32 concurrent leaves!)
        _, m_before_scale = http_json(f"{base_on}/metrics")
        res_scale_on, scale_on_ms, m_on = run_concurrent_clients(base_on, n_clients=4)

        # 3. Streaming SSE Depth-2 Tree Search (`stream: true`)
        sse_payload = make_shared_client_payload(0)
        sse_payload["stream"] = True
        sse_events, saw_done = http_sse(f"{base_on}/v1/tree/search", sse_payload)
        _, m_after_sse = http_json(f"{base_on}/metrics")
    finally:
        stop_server(proc_on)

    # Arm B: Packing OFF (max_batch=32) for 0-ULP parity across all 4 concurrent clients
    proc_off, base_off, _ = start_server(root, 18952, model_dir, prefix_pack=0, max_batch=32)
    try:
        res_scale_off, scale_off_ms, m_off = run_concurrent_clients(base_off, n_clients=4)
    finally:
        stop_server(proc_off)

    # Verify 0-ULP bit-exact parity across ALL 4 clients x 12 branches = 48 trajectories
    total_cow_toks = 0
    total_d0_pin_hits = 0
    total_d0_hits = 0
    total_d1_pin_hits = 0
    total_d1_hits = 0
    total_gen_toks = 0
    for ci in range(4):
        bo = res_scale_on[ci]
        bf = res_scale_off[ci]
        sm = bo["search_metrics"]
        r0, r1 = bo["rounds"][0], bo["rounds"][1]
        assert r0["branch_radix_hits"] == 4, (ci, r0)
        assert r1["pin_radix_hits"] == 2, (ci, r1)
        assert r1["branch_radix_hits"] == 8, (ci, r1)
        total_d0_pin_hits += r0["pin_radix_hits"]
        total_d0_hits += r0["branch_radix_hits"]
        total_d1_pin_hits += r1["pin_radix_hits"]
        total_d1_hits += r1["branch_radix_hits"]
        total_cow_toks += sm["total_cow_cached_tokens"]
        for d in range(2):
            on_map = {b["id"]: b["text"] for b in bo["rounds"][d]["branches"]}
            off_map = {b["id"]: b["text"] for b in bf["rounds"][d]["branches"]}
            assert on_map == off_map, f"0-ULP mismatch client {ci} depth {d}:\nON={on_map}\nOFF={off_map}"
            for b in bo["rounds"][d]["branches"]:
                total_gen_toks += b["completion_tokens"]

    # Verify cross-tenant single-flight COW root deduplication
    ct_hits_delta = m_on["cross_tenant_cow_hits"] - m_before_scale["cross_tenant_cow_hits"]
    sf_defers_delta = m_on["single_flight_defers"] - m_before_scale["single_flight_defers"]
    pf_ms_delta = m_on["prefill_ms"] - m_before_scale["prefill_ms"]
    dec_ms_delta = m_on["decode_ms"] - m_before_scale["decode_ms"]
    pf_waves_delta = m_on["prefill_waves"] - m_before_scale["prefill_waves"]
    dec_waves_delta = m_on["decode_waves"] - m_before_scale["decode_waves"]
    assert total_d0_pin_hits >= 3, f"expected >= 3/4 cross-tenant root pin hits, got {total_d0_pin_hits}"
    assert ct_hits_delta >= 3, f"expected >= 3 cross_tenant_cow_hits, got {ct_hits_delta}"

    # Verify SSE streaming frames & 0-ULP parity with client 0
    round_evs = [ev for ev in sse_events if ev[0] == "round"]
    winner_evs = [ev for ev in sse_events if ev[0] == "winner"]
    assert saw_done and len(round_evs) == 2 and len(winner_evs) == 1, (saw_done, len(round_evs), len(winner_evs))
    assert round_evs[0][1]["depth"] == 0 and round_evs[1][1]["depth"] == 1
    assert winner_evs[0][1]["winner"]["text"] == res_scale_on[0]["winner"]["text"], "SSE winner 0-ULP mismatch"
    assert m_after_sse["live_cow_slabs"] == 0, f"SSE slab leak: {m_after_sse}"

    assert m_on["live_cow_slabs"] == 0, f"multi-client slab leak ON: {m_on}"
    assert m_off["live_cow_slabs"] == 0, f"multi-client slab leak OFF: {m_off}"
    tok_per_sec = total_gen_toks / (scale_on_ms / 1000.0)

    print(
        f"LIVE_CONTRACT_TREE_OK | repairs={sm_c['plan_repairs']} "
        f"| repaired_survived={sm_c['branches_repaired_and_survived']} "
        f"| cuts_kept={sm_c['joint_cuts_kept']} "
        f"| d1_pin_hits={r1_c['pin_radix_hits']}/2 | d1_hits={r1_c['branch_radix_hits']}/8 "
        f"| wall_ms={sm_c['wall_ms']:.2f} | winner={res_c['winner']['id']} "
        f"| live_cow_slabs={sm_c['live_cow_slabs']}"
    )
    print(
        f"LIVE_32BRANCH_DEDUP_OK | clients=4 | active_leaves=32 | trajectories=48 "
        f"| d0_pin_hits={total_d0_pin_hits}/4 | cross_tenant_hits={ct_hits_delta} "
        f"| single_flight_defers={sf_defers_delta} "
        f"| d0_hits={total_d0_hits}/16 | d1_pin_hits={total_d1_pin_hits}/8 | d1_hits={total_d1_hits}/32 "
        f"| cow_cached_toks={total_cow_toks} | gen_toks={total_gen_toks} "
        f"| pack_on_ms={scale_on_ms:.2f} | pack_off_ms={scale_off_ms:.2f} "
        f"| prefill_ms={pf_ms_delta:.1f}({pf_waves_delta}w) | decode_ms={dec_ms_delta:.1f}({dec_waves_delta}w) "
        f"| peak_slabs={m_on['peak_cow_slabs']} | agg_tok_s={tok_per_sec:.1f} "
        f"| packed_waves={m_on['prefix_packed_waves']} | coalesced_rows={m_on['prefix_coalesced_rows']} "
        f"| sse_rounds={len(round_evs)} | 0ulp_parity=True | live_cow_slabs={m_on['live_cow_slabs']}"
    )


if __name__ == "__main__":
    main()
