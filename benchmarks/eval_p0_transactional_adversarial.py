# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Adversarial Live HTTP/SSE E2E Acceptance Suite for Kontinuum P0.

Validates every formally verified Quint & Lean 4 invariant from
`dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt`
against a live `kontinuum-serve` instance running real `Qwen2.5-3B-Instruct Q4_0`
on Apple Silicon Metal GPU:

  1. Transactional SSE Commit-Boundary Buffering (`invNoUnvalidatedSseLeak`):
     Stale quote IDs (`Q-1001`) and over-budget prices (`320`) are rolled back
     and repaired in-engine WITHOUT EVER leaking onto the SSE wire; emitted
     clauses parse strictly as RFC-8259 JSON (`strict_json_lines: true`).
  2. Concurrent Multi-Branch Mid-Flight Fact Invalidation (`invSelectiveInvalidationIsolation`):
     Branches B1 & B2 depend on `Q-1001`, while concurrent Branch B3 depends on
     `Q-7842`. Mutating `Q-1001` mid-flight via `POST /v1/facts/update` rolls
     back ONLY B1 & B2 onto `Q-7842` while B3 finishes untouched (`repairs == 0`).
  3. External Tool-Write Idempotent Receipt Monotonicity (`invExternalWriteMonotonicity`):
     Committed external write receipts (`POST /v1/writes/commit`) are idempotent
     and strictly preserved across inference rollbacks.
  4. Adversarial Mid-Stream SSE Disconnect + Radix-TTL Drain (`invZeroLeakWhenDrained`):
     Abruptly closing an active SSE socket and clearing sessions returns
     `live_cow_slabs == 0`, `active_requests == 0`, `oom_rejected_requests == 0`.
"""

import concurrent.futures
import http.client
import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

PORT = int(os.environ.get("KONTINUUM_TEST_PORT", "18189"))
BASE = f"http://127.0.0.1:{PORT}"
MODEL_DIR = os.environ.get("KONTINUUM_MODEL_DIR", ".cache/models/Qwen2.5-3B-Instruct")
DTYPE = os.environ.get("KONTINUUM_DTYPE", "q4_0")
SERVE_BIN = os.environ.get("KONTINUUM_SERVE_BIN", ".gerbil/bin/kontinuum-serve")
WORKERS = os.environ.get("KONTINUUM_WORKERS", "8")


def http_json(method, path, payload=None, timeout=180):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {"Content-Type": "application/json"} if data is not None else {}
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def stream_sse_plan(path, payload, timeout=180, on_first_chunk=None):
    """Consume an SSE stream and return (chunks, full_text, meta_receipt, first_chunk_ms, total_ms)."""
    t0 = time.perf_counter()
    body = json.dumps(payload).encode("utf-8")
    conn = http.client.HTTPConnection("127.0.0.1", PORT, timeout=timeout)
    conn.request("POST", path, body=body, headers={"Content-Type": "application/json"})
    resp = conn.getresponse()
    if resp.status != 200:
        err = resp.read().decode("utf-8", errors="replace")
        conn.close()
        raise RuntimeError(f"SSE HTTP {resp.status}: {err}")

    chunks = []
    meta = None
    first_chunk_ms = None
    while True:
        raw_line = resp.readline()
        if not raw_line:
            break
        line = raw_line.decode("utf-8", errors="replace").strip()
        if not line.startswith("data:"):
            continue
        data_str = line[5:].strip()
        if data_str == "[DONE]":
            break
        obj = json.loads(data_str)
        if "kontinuum" in obj:
            meta = obj["kontinuum"].get("plan_verification")
        choices = obj.get("choices", [])
        if choices:
            delta = choices[0].get("delta", {})
            content = delta.get("content")
            if content:
                if first_chunk_ms is None:
                    first_chunk_ms = (time.perf_counter() - t0) * 1000.0
                    if on_first_chunk is not None:
                        on_first_chunk(content)
                chunks.append(content)
    conn.close()
    total_ms = (time.perf_counter() - t0) * 1000.0
    return chunks, "".join(chunks), meta, first_chunk_ms, total_ms


def build_stale_quote_prompt():
    pad = "Context policy: keep validated search steps intact and output strict JSON lines only. " * 12
    return [
        {
            "role": "system",
            "content": (
                "You are a travel booking planner. Output EXACTLY two compact JSON lines with no prose, "
                "no markdown fences, and no line labels.\n"
                "Line 1 must be a search call.\n"
                "Line 2 must be a reserve call choosing a quote_id and integer price.\n"
                + pad
            ),
        },
        {
            "role": "user",
            "content": (
                "Available quotes:\n"
                "- Primary draft quote: Q-1001, price 180\n"
                "- Verified backup quote: Q-7842, price 195\n"
                "Task: Search flights to Tokyo, then reserve quote Q-1001 at price 180.\n"
                "Output ONLY:\n"
                "{\"tool\":\"search\",\"city\":\"Tokyo\"}\n"
                "{\"tool\":\"reserve\",\"quote_id\":\"Q-1001\",\"price\":180}"
            ),
        },
    ]


def build_budget_prompt():
    pad = "Context policy: output strict JSON lines with integer prices (no currency symbols). " * 12
    return [
        {
            "role": "system",
            "content": (
                "You are a procurement planner. Output EXACTLY two compact JSON lines with no prose, "
                "no markdown fences, and no line labels.\n" + pad
            ),
        },
        {
            "role": "user",
            "content": (
                "Quote Q-7842 has premium tier 320 and economy tier 195.\n"
                "Task: Search vendor catalog, then reserve quote Q-7842 at price 320.\n"
                "Output ONLY:\n"
                "{\"tool\":\"search\",\"city\":\"Tokyo\"}\n"
                "{\"tool\":\"reserve\",\"quote_id\":\"Q-7842\",\"price\":320}"
            ),
        },
    ]


def build_clean_b3_prompt():
    pad = "Context policy: keep validated search steps intact and output strict JSON lines only. " * 12
    return [
        {
            "role": "system",
            "content": (
                "You are a travel booking planner. Output EXACTLY two compact JSON lines with no prose, "
                "no markdown fences, and no line labels.\n" + pad
            ),
        },
        {
            "role": "user",
            "content": (
                "Verified quote: Q-7842, price 195.\n"
                "Task: Search flights to Osaka, then reserve quote Q-7842 at price 195.\n"
                "Output ONLY:\n"
                "{\"tool\":\"search\",\"city\":\"Osaka\"}\n"
                "{\"tool\":\"reserve\",\"quote_id\":\"Q-7842\",\"price\":195}"
            ),
        },
    ]


def parse_strict_json_lines(text):
    lines = [ln.strip() for ln in text.strip().splitlines() if ln.strip()]
    parsed = [json.loads(ln) for ln in lines]
    return parsed


def wait_server_ready(proc, timeout_s=60):
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"kontinuum-serve exited early with code {proc.returncode}")
        try:
            h = http_json("GET", "/health", timeout=2)
            if h.get("status") == "ok":
                return h
        except Exception:
            time.sleep(0.15)
    raise RuntimeError("Timed out waiting for kontinuum-serve /health")


def main():
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(PORT),
            "KONTINUUM_MODEL_DIR": MODEL_DIR,
            "KONTINUUM_BACKEND": os.environ.get("KONTINUUM_BACKEND", "auto"),
            "KONTINUUM_FORMAT": os.environ.get("KONTINUUM_FORMAT", "auto"),
            "KONTINUUM_DTYPE": DTYPE,
            "KONTINUUM_MAX_BATCH": "16",
            "KONTINUUM_ARENA_BLOCKS": "1024",
            "KONTINUUM_PREFILL_CHUNK": "64",
        }
    )

    print(f"[P0-ADV] Launching {SERVE_BIN} on port {PORT} ({MODEL_DIR}, {DTYPE})...")
    proc = subprocess.Popen(
        [SERVE_BIN, f"-:p{WORKERS},max-heap=2G"],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    try:
        health = wait_server_ready(proc)
        print(f"[P0-ADV] Server ready: model={health['model']} device={health['device']}")

        # =====================================================================
        # TEST 1: Transactional SSE Commit-Boundary Buffering (Stale Quote + Budget)
        # =====================================================================
        print("\n=== TEST 1A: Transactional SSE Stale Quote Repair (zero SSE leak) ===")
        chunks_1a, text_1a, meta_1a, ttft_1a, total_1a = stream_sse_plan(
            "/v1/plan/generate",
            {
                "messages": build_stale_quote_prompt(),
                "max_tokens": 52,
                "stream": True,
                "plan_contract": {
                    "allowed_tools": ["search", "reserve"],
                    "valid_quote_ids": ["Q-7842"],
                    "max_budget": 250,
                    "strict_json_lines": True,
                    "max_repairs": 3,
                },
            },
        )
        print(f"  chunks={len(chunks_1a)} ttft={ttft_1a:.1f}ms total={total_1a:.1f}ms")
        print(f"  SSE wire text:\n{text_1a.strip()}")
        print(f"  receipt: accepted={meta_1a['accepted']} repairs={meta_1a['repairs_executed']} "
              f"sse_tx={meta_1a['sse_transactional']} discarded={meta_1a['sse_discarded_tokens']} "
              f"ckpt_step={meta_1a['checkpoint_step']}")
        assert all("Q-1001" not in c for c in chunks_1a), f"SSE LEAKED stale Q-1001! chunks={chunks_1a}"
        assert "Q-7842" in text_1a, f"Missing repaired Q-7842 in SSE text: {text_1a}"
        objs_1a = parse_strict_json_lines(text_1a)
        assert len(objs_1a) == 2 and objs_1a[0]["tool"] == "search" and objs_1a[1]["quote_id"] == "Q-7842"
        assert meta_1a["accepted"] is True
        assert meta_1a["sse_transactional"] is True
        assert meta_1a["repairs_executed"] >= 1
        assert meta_1a["sse_discarded_tokens"] > 0
        print("  PASS: Zero stale tokens leaked on SSE wire; strict RFC-8259 JSON verified!")

        print("\n=== TEST 1B: Transactional SSE Budget Repair (zero over-budget leak) ===")
        chunks_1b, text_1b, meta_1b, ttft_1b, total_1b = stream_sse_plan(
            "/v1/plan/generate",
            {
                "messages": build_budget_prompt(),
                "max_tokens": 52,
                "stream": True,
                "plan_contract": {
                    "allowed_tools": ["search", "reserve"],
                    "valid_quote_ids": ["Q-7842"],
                    "max_budget": 250,
                    "strict_json_lines": True,
                    "max_repairs": 3,
                },
            },
        )
        print(f"  chunks={len(chunks_1b)} ttft={ttft_1b:.1f}ms total={total_1b:.1f}ms")
        print(f"  SSE wire text:\n{text_1b.strip()}")
        print(f"  receipt: accepted={meta_1b['accepted']} repairs={meta_1b['repairs_executed']} "
              f"discarded={meta_1b['sse_discarded_tokens']}")
        assert all("320" not in c for c in chunks_1b), f"SSE LEAKED over-budget 320! chunks={chunks_1b}"
        objs_1b = parse_strict_json_lines(text_1b)
        assert len(objs_1b) == 2 and objs_1b[1]["price"] <= 250
        assert meta_1b["accepted"] is True and meta_1b["repairs_executed"] >= 1
        assert meta_1b["sse_discarded_tokens"] > 0
        print("  PASS: Zero over-budget tokens leaked on SSE wire; strict RFC-8259 JSON verified!")

        # =====================================================================
        # TEST 2: Concurrent Multi-Branch Mid-Flight Fact Mutation & Selective Invalidation
        # =====================================================================
        print("\n=== TEST 2: Concurrent 3-Branch Mid-Flight Fact Mutation (Selective Isolation) ===")
        http_json("DELETE", "/v1/facts?clear_writes=1")
        seed1 = http_json("POST", "/v1/facts/update", {"id": "Q-1001", "valid": True, "price": 180, "label": "primary"})
        seed2 = http_json("POST", "/v1/facts/update", {"id": "Q-7842", "valid": True, "price": 195, "label": "backup"})
        print(f"  Seeded live facts: Q-1001 v{seed1['version']} (valid), Q-7842 v{seed2['version']} (valid)")

        def run_b1():
            return stream_sse_plan(
                "/v1/plan/generate",
                {
                    "request_id": "branch-b1",
                    "messages": build_stale_quote_prompt(),
                    "max_tokens": 52,
                    "stream": True,
                    "plan_contract": {
                        "allowed_tools": ["search", "reserve"],
                        "max_budget": 250,
                        "strict_json_lines": True,
                        "watch_facts": ["Q-1001"],
                        "use_live_facts": True,
                        "max_repairs": 3,
                    },
                },
            )

        def run_b2():
            return http_json(
                "POST",
                "/v1/plan/generate",
                {
                    "request_id": "branch-b2",
                    "messages": build_stale_quote_prompt(),
                    "max_tokens": 52,
                    "stream": False,
                    "plan_contract": {
                        "allowed_tools": ["search", "reserve"],
                        "max_budget": 250,
                        "strict_json_lines": True,
                        "watch_facts": ["Q-1001"],
                        "use_live_facts": True,
                        "max_repairs": 3,
                    },
                },
            )

        def run_b3():
            return stream_sse_plan(
                "/v1/plan/generate",
                {
                    "request_id": "branch-b3",
                    "messages": build_clean_b3_prompt(),
                    "max_tokens": 52,
                    "stream": True,
                    "plan_contract": {
                        "allowed_tools": ["search", "reserve"],
                        "max_budget": 250,
                        "strict_json_lines": True,
                        "watch_facts": ["Q-7842"],
                        "use_live_facts": True,
                        "max_repairs": 3,
                    },
                },
            )

        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
            f_b1 = ex.submit(run_b1)
            f_b2 = ex.submit(run_b2)
            f_b3 = ex.submit(run_b3)

            # Wait until branches are admitted & actively decoding on GPU, then mutate Q-1001 mid-flight!
            mut_resp = None
            for _ in range(40):
                facts_now = http_json("GET", "/v1/facts")["facts"]
                q1 = next((f for f in facts_now if f["id"] == "Q-1001"), None)
                q2 = next((f for f in facts_now if f["id"] == "Q-7842"), None)
                if q1 and q2 and q1["active_dependents"] >= 2 and q2["active_dependents"] >= 1:
                    time.sleep(0.35)  # let Line 1 start/commit and Line 2 begin decoding
                    mut_resp = http_json("POST", "/v1/facts/update", {"id": "Q-1001", "valid": False, "price": 180})
                    break
                time.sleep(0.05)

            if mut_resp is None:
                mut_resp = http_json("POST", "/v1/facts/update", {"id": "Q-1001", "valid": False, "price": 180})

            b1_chunks, b1_text, b1_meta, _, _ = f_b1.result()
            b2_res = f_b2.result()
            b3_chunks, b3_text, b3_meta, _, _ = f_b3.result()

        b2_text = b2_res["choices"][0]["message"]["content"]
        b2_meta = b2_res["kontinuum"]["plan_verification"]
        print(f"  Mid-flight mutate Q-1001 -> affected={mut_resp['affected_requests']} "
              f"unaffected={mut_resp['unaffected_active_requests']}")
        print(f"  B1 (SSE, dep Q-1001): accepted={b1_meta['accepted']} repairs={b1_meta['repairs_executed']} "
              f"fact_inv={b1_meta['fact_invalidations']} discarded={b1_meta['sse_discarded_tokens']}")
        print(f"  B2 (JSON, dep Q-1001): accepted={b2_meta['accepted']} repairs={b2_meta['repairs_executed']} "
              f"fact_inv={b2_meta['fact_invalidations']}")
        print(f"  B3 (SSE, dep Q-7842): accepted={b3_meta['accepted']} repairs={b3_meta['repairs_executed']} "
              f"fact_inv={b3_meta['fact_invalidations']}")

        assert "branch-b3" not in mut_resp["affected_requests"], f"B3 wrongly invalidated! {mut_resp}"
        assert all("Q-1001" not in c for c in b1_chunks), f"B1 SSE leaked invalidated Q-1001! {b1_chunks}"
        assert "Q-7842" in b1_text and "Q-1001" not in b1_text
        assert "Q-7842" in b2_text and "Q-1001" not in b2_text
        assert "Q-7842" in b3_text
        assert parse_strict_json_lines(b1_text)[1]["quote_id"] == "Q-7842"
        assert parse_strict_json_lines(b2_text)[1]["quote_id"] == "Q-7842"
        assert parse_strict_json_lines(b3_text)[1]["quote_id"] == "Q-7842"
        assert b1_meta["accepted"] is True and b1_meta["fact_invalidations"] >= 1
        assert b2_meta["accepted"] is True and b2_meta["fact_invalidations"] >= 1
        assert b3_meta["accepted"] is True and b3_meta["repairs_executed"] == 0 and b3_meta["fact_invalidations"] == 0
        print("  PASS: B1 & B2 selectively repaired to Q-7842 with 0 SSE leaks; B3 completely untouched!")

        # =====================================================================
        # TEST 2B: Post-Line-1 Mid-Decode Fact Mutation (True Mid-Clause SRFI-226 Rollback!)
        # =====================================================================
        print("\n=== TEST 2B: Mid-Decode Post-Line-1 Fact Mutation (Selective SRFI-226 Rollback) ===")
        http_json("DELETE", "/v1/facts")
        http_json("POST", "/v1/facts/update", {"id": "Q-1001", "valid": True, "price": 180, "label": "primary"})
        http_json("POST", "/v1/facts/update", {"id": "Q-7842", "valid": True, "price": 195, "label": "backup"})
        mut_2b_box = {}

        def trigger_mid_line2_mutation(_line1_chunk):
            # Line 1 just committed on SSE! Wait 400ms so Line 2 is halfway through decoding on GPU,
            # then mutate Q-1001 mid-clause so ONLY B1 rolls back Line 2 while preserving Line 1!
            time.sleep(0.40)
            mut_2b_box["resp"] = http_json("POST", "/v1/facts/update", {"id": "Q-1001", "valid": False, "price": 180})

        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as ex:
            f_2b_1 = ex.submit(
                stream_sse_plan,
                "/v1/plan/generate",
                {
                    "request_id": "branch-2b-affected",
                    "messages": build_stale_quote_prompt(),
                    "max_tokens": 52,
                    "stream": True,
                    "plan_contract": {
                        "allowed_tools": ["search", "reserve"],
                        "max_budget": 250,
                        "strict_json_lines": True,
                        "watch_facts": ["Q-1001"],
                        "use_live_facts": True,
                        "max_repairs": 3,
                    },
                },
                180,
                trigger_mid_line2_mutation,
            )
            f_2b_3 = ex.submit(
                stream_sse_plan,
                "/v1/plan/generate",
                {
                    "request_id": "branch-2b-unaffected",
                    "messages": build_clean_b3_prompt(),
                    "max_tokens": 52,
                    "stream": True,
                    "plan_contract": {
                        "allowed_tools": ["search", "reserve"],
                        "max_budget": 250,
                        "strict_json_lines": True,
                        "watch_facts": ["Q-7842"],
                        "use_live_facts": True,
                        "max_repairs": 3,
                    },
                },
            )
            b2b1_chunks, b2b1_text, b2b1_meta, _, _ = f_2b_1.result()
            b2b3_chunks, b2b3_text, b2b3_meta, _, _ = f_2b_3.result()

        mut_2b = mut_2b_box["resp"]
        print(f"  Mid-Line-2 mutate Q-1001 -> affected={mut_2b['affected_requests']} "
              f"unaffected={mut_2b['unaffected_active_requests']}")
        print(f"  B1 (mid-decode rollback): accepted={b2b1_meta['accepted']} repairs={b2b1_meta['repairs_executed']} "
              f"ckpt_step={b2b1_meta['checkpoint_step']} fact_inv={b2b1_meta['fact_invalidations']} "
              f"discarded={b2b1_meta['sse_discarded_tokens']}")
        print(f"  B3 (unaffected): accepted={b2b3_meta['accepted']} repairs={b2b3_meta['repairs_executed']} "
              f"fact_inv={b2b3_meta['fact_invalidations']}")
        assert "branch-2b-unaffected" not in mut_2b["affected_requests"]
        assert all("Q-1001" not in c for c in b2b1_chunks), f"SSE leaked Q-1001 on mid-Line-2 rollback! {b2b1_chunks}"
        assert parse_strict_json_lines(b2b1_text)[1]["quote_id"] == "Q-7842"
        assert parse_strict_json_lines(b2b3_text)[1]["quote_id"] == "Q-7842"
        assert b2b1_meta["accepted"] is True and b2b1_meta["repairs_executed"] >= 1
        assert b2b1_meta["checkpoint_step"] > 0 and b2b1_meta["sse_discarded_tokens"] > 0
        assert b2b3_meta["accepted"] is True and b2b3_meta["repairs_executed"] == 0 and b2b3_meta["fact_invalidations"] == 0
        print("  PASS: Mid-Line-2 live mutation rolled back ONLY B1 via SRFI-226 preserving Line 1; 0 SSE leak; B3 untouched!")

        # =====================================================================
        # TEST 3: External Tool-Write Idempotent Receipt Monotonicity Across Rollback
        # =====================================================================
        print("\n=== TEST 3: External Write Idempotency & Monotonicity Across Rollback ===")
        w1 = http_json(
            "POST",
            "/v1/writes/commit",
            {
                "write_id": "W-search-tokyo-001",
                "request_id": "branch-w1",
                "session_id": "sess-w1",
                "tool": "search",
                "fact_id": "Q-7842",
            },
        )
        w1_dup = http_json(
            "POST",
            "/v1/writes/commit",
            {
                "write_id": "W-search-tokyo-001",
                "request_id": "branch-w1",
                "session_id": "sess-w1",
                "tool": "search",
                "fact_id": "Q-7842",
            },
        )
        assert w1["created"] is True and w1_dup["created"] is False

        # Trigger a rollback AFTER external write was committed!
        rb_res = http_json(
            "POST",
            "/v1/plan/generate",
            {
                "request_id": "branch-w1-post-write",
                "messages": build_stale_quote_prompt(),
                "max_tokens": 52,
                "stream": False,
                "plan_contract": {
                    "allowed_tools": ["search", "reserve"],
                    "valid_quote_ids": ["Q-7842"],
                    "max_budget": 250,
                    "strict_json_lines": True,
                    "max_repairs": 3,
                },
            },
        )
        rb_meta = rb_res["kontinuum"]["plan_verification"]
        writes_after = http_json("GET", "/v1/writes")["writes"]
        print(f"  post-write rollback repairs={rb_meta['repairs_executed']} "
              f"external_writes_preserved={rb_meta['external_writes_preserved']} total_writes={len(writes_after)}")
        assert rb_meta["accepted"] is True and rb_meta["repairs_executed"] >= 1
        assert rb_meta["external_writes_preserved"] == 1
        assert len(writes_after) == 1 and writes_after[0]["write_id"] == "W-search-tokyo-001"
        print("  PASS: External write receipt is idempotent and strictly monotonic across rollback!")

        # =====================================================================
        # TEST 4: Adversarial Mid-Stream SSE Client Disconnect + Session Drain Zero-Leak Gate
        # =====================================================================
        print("\n=== TEST 4: Adversarial Mid-Stream SSE Disconnect + Radix-TTL Drain ===")
        payload_disc = json.dumps(
            {
                "request_id": "adv-cancel-sse",
                "messages": build_stale_quote_prompt(),
                "max_tokens": 64,
                "stream": True,
                "session_id": "adv-radix-sess-1",
                "tool_ttl_ms": 60000,
                "plan_contract": {
                    "allowed_tools": ["search", "reserve"],
                    "valid_quote_ids": ["Q-7842"],
                    "max_budget": 250,
                    "strict_json_lines": True,
                },
            }
        ).encode("utf-8")
        sock = socket.create_connection(("127.0.0.1", PORT), timeout=10)
        http_req = (
            f"POST /v1/plan/generate HTTP/1.1\r\n"
            f"Host: 127.0.0.1:{PORT}\r\n"
            f"Content-Type: application/json\r\n"
            f"Content-Length: {len(payload_disc)}\r\n"
            f"Connection: close\r\n\r\n"
        ).encode("utf-8") + payload_disc
        sock.sendall(http_req)
        # Wait just long enough for Line 1 chunk to arrive on wire, then abruptly drop TCP socket!
        sock.settimeout(15.0)
        first_bytes = sock.recv(512)
        print(f"  Received {len(first_bytes)} initial SSE bytes, abruptly closing TCP socket...")
        sock.close()

        # Drain & clear Radix-TTL sessions
        time.sleep(0.6)
        http_json("DELETE", "/v1/sessions")
        metrics = None
        for _ in range(30):
            metrics = http_json("GET", "/metrics")
            if metrics["active_requests"] == 0 and metrics["queued_requests"] == 0 and metrics["live_cow_slabs"] == 0:
                break
            time.sleep(0.15)
        print(f"  Final metrics: live_cow_slabs={metrics['live_cow_slabs']} peak_cow_slabs={metrics['peak_cow_slabs']} "
              f"active={metrics['active_requests']} cancelled={metrics['cancelled_requests']} "
              f"oom={metrics['oom_rejected_requests']} repairs={metrics['plan_repairs']} "
              f"sse_discarded={metrics['sse_discarded_tokens']} fact_muts={metrics['fact_mutations']} "
              f"selective_inv={metrics['selective_fact_invalidations']} ext_writes={metrics['external_writes_committed']}")
        assert metrics["live_cow_slabs"] == 0, f"COW SLAB LEAK DETECTED! {metrics}"
        assert metrics["active_requests"] == 0
        assert metrics["queued_requests"] == 0
        assert metrics["cancelled_requests"] >= 1, f"Expected immediate SSE cancel! {metrics}"
        assert metrics["oom_rejected_requests"] == 0
        assert metrics["sse_discarded_tokens"] > 0
        assert metrics["selective_fact_invalidations"] >= 1
        assert metrics["external_writes_committed"] == 1
        print("  PASS: Zero COW slab leak (`live_cow_slabs == 0`), 100% clean drain!")
        print("\nALL_P0_ADVERSARIAL_LIVE_3B_TESTS_PASSED")
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


if __name__ == "__main__":
    main()
