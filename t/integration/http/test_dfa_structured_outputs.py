#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live Metal Integration Suite for Foundation A (RFC 0002):
Byte-Level DFA / JSON Schema / JSON Object / Regex Constrained Decoding
via standard OpenAI `response_format` on `/v1/completions` and
`/v1/chat/completions` (ZERO new `/v1/*` routes).

Verifies:
  1. `/health` advertises `structured_outputs_dfa=true` and malformed
     `response_format` returns clean HTTP 400 Bad Request.
  2. Strict nested `json_schema` (enum, integer, boolean, array, nested object)
     guarantees 100% schema-valid JSON + canonical schema DFA cache reuse.
  3. Free-form `json_object` guarantees 100% RFC 8259 valid JSON object output.
  4. `regex` constrained decoding matches exact pattern, maintains 0-ULP
     batch-invariance (`B=1` vs `B=4` mixed batch), and enforces Axis-5
     `ContinuationMergeKey` schema isolation (same prompt, different schemas).
  5. Streaming SSE with `response_format` matches non-streaming bit-for-bit
     with zero KV slab leaks (`live_cow_slabs=0`, `dram_live_slabs=0`).
"""

import concurrent.futures
import json
import os
import re
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
SERVE_BIN = (
    os.path.join(ROOT, ".gerbil", "service", "kontinuum-serve")
    if sys.platform == "darwin"
    else os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve")
)

MODEL_DIR = os.environ.get(
    "KONTINUUM_MODEL_DIR",
    os.path.join(ROOT, ".cache", "models", "Qwen2.5-3B-Instruct"),
)
QUANT = os.environ.get("KONTINUUM_QUANT", "q4")


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def http_json(port: int, path: str, payload=None, method=None, timeout=120):
    url = f"http://127.0.0.1:{port}{path}"
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method or ("POST" if data is not None else "GET"),
        headers={"Content-Type": "application/json"} if data is not None else {},
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            body = json.loads(raw)
        except Exception:
            body = {"raw": raw}
        return e.code, body


def http_sse(port: int, path: str, payload: dict, timeout=120) -> str:
    url = f"http://127.0.0.1:{port}{path}"
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url, data=data, method="POST", headers={"Content-Type": "application/json"}
    )
    chunks = []
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        assert resp.status == 200, f"SSE status {resp.status}"
        for raw in resp:
            line = raw.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            body = line[5:].strip()
            if body == "[DONE]":
                break
            ev = json.loads(body)
            choices = ev.get("choices") or []
            if choices:
                delta = choices[0].get("delta") or {}
                if "content" in delta and delta["content"]:
                    chunks.append(delta["content"])
                elif "text" in choices[0] and choices[0]["text"]:
                    chunks.append(choices[0]["text"])
    return "".join(chunks)


def wait_ready(port: int, proc: subprocess.Popen, timeout=90):
    t0 = time.time()
    while time.time() - t0 < timeout:
        if proc.poll() is not None:
            raise RuntimeError(f"Server exited early with code {proc.returncode}")
        try:
            st, body = http_json(port, "/health", timeout=3)
            if st == 200 and body.get("status") == "ok":
                return body
        except Exception:
            pass
        time.sleep(0.25)
    raise TimeoutError("Server did not become ready in time")


def extract_text(body: dict, is_chat: bool) -> str:
    c0 = body["choices"][0]
    return c0["message"]["content"] if is_chat else c0["text"]


def main():
    port = free_port()
    env = os.environ.copy()
    env.update(
        {
            "KONTINUUM_PORT": str(port),
            "KONTINUUM_MODEL_DIR": MODEL_DIR,
            "KONTINUUM_QUANT": QUANT,
            "KONTINUUM_MAX_BATCH": "8",
            "KONTINUUM_ARENA_BLOCKS": "512",
            "KONTINUUM_RESULT_CACHE_TTL_MS": "30000",
        }
    )
    log_path = f"/tmp/kont_dfa_test_{port}.log"
    log_f = open(log_path, "wb")
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p8,max-heap=4G"],
        env=env,
        stdout=log_f,
        stderr=subprocess.STDOUT,
    )
    try:
        health = wait_ready(port, proc)

        # --- Sub-test 1: Health capability & HTTP 400 validation ---
        assert health.get("structured_outputs_dfa") is True, f"bad health: {health}"
        for bad_rf in [
            {"type": "regex", "pattern": "[unclosed"},
            {"type": "bogus_mode"},
            {"type": "json_schema"},
        ]:
            code, err_body = http_json(
                port,
                "/v1/completions",
                {"prompt": "hello", "max_tokens": 8, "response_format": bad_rf},
            )
            assert code == 400, f"expected 400 for {bad_rf}, got {code}: {err_body}"
            assert err_body.get("error") == "invalid_response_format", err_body
        print("[sub-test 1] health_and_400_validation_ok | structured_outputs_dfa=True")

        # --- Sub-test 2: Strict nested JSON Schema + canonical DFA cache hit ---
        order_schema = {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["approve", "reject", "escalate"]},
                "amount": {"type": "integer"},
                "approved": {"type": "boolean"},
                "tags": {"type": "array", "items": {"type": "string"}},
                "meta": {
                    "type": "object",
                    "properties": {"reason": {"type": "string"}},
                    "required": ["reason"],
                },
            },
            "required": ["action", "amount", "approved", "tags", "meta"],
        }
        st1, r1 = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": [
                    {
                        "role": "user",
                        "content": "Review purchase order for $450 office chairs from verified vendor. Explain your decision.",
                    }
                ],
                "max_tokens": 96,
                "temperature": 0.0,
                "response_format": {
                    "type": "json_schema",
                    "json_schema": {"name": "order_decision", "strict": True, "schema": order_schema},
                },
            },
        )
        assert st1 == 200, f"sub-test 2 req1 failed: {st1} {r1}"
        txt1 = extract_text(r1, is_chat=True)
        obj1 = json.loads(txt1)
        assert isinstance(obj1, dict), obj1
        assert obj1["action"] in {"approve", "reject", "escalate"}, obj1
        assert isinstance(obj1["amount"], int) and not isinstance(obj1["amount"], bool), obj1
        assert isinstance(obj1["approved"], bool), obj1
        assert isinstance(obj1["tags"], list) and all(isinstance(x, str) for x in obj1["tags"]), obj1
        assert isinstance(obj1["meta"], dict) and isinstance(obj1["meta"]["reason"], str), obj1
        so1 = r1.get("kontinuum", {}).get("structured_output", {})
        assert so1.get("type") == "json-schema", so1
        assert so1.get("dfa_states", 0) > 0, so1
        if r1["choices"][0]["finish_reason"] == "stop":
            assert so1.get("dfa_accepted") is True, so1

        _, m_after_1 = http_json(port, "/metrics")
        compiled_1 = m_after_1["dfa_schemas_compiled"]
        hits_1 = m_after_1["dfa_cache_hits"]
        assert compiled_1 == 1 and hits_1 == 0, (compiled_1, hits_1)

        # Permute keys in the exact same schema -> must hit canonical DFA cache!
        permuted_schema = {
            "required": ["action", "amount", "approved", "tags", "meta"],
            "properties": {
                "meta": {
                    "required": ["reason"],
                    "properties": {"reason": {"type": "string"}},
                    "type": "object",
                },
                "tags": {"items": {"type": "string"}, "type": "array"},
                "approved": {"type": "boolean"},
                "amount": {"type": "integer"},
                "action": {"enum": ["approve", "reject", "escalate"], "type": "string"},
            },
            "type": "object",
        }
        st2, r2 = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": [
                    {
                        "role": "user",
                        "content": "Review purchase order for $99999 unverified wire transfer.",
                    }
                ],
                "max_tokens": 96,
                "temperature": 0.0,
                "response_format": {
                    "type": "json_schema",
                    "json_schema": {"name": "order_decision_v2", "strict": True, "schema": permuted_schema},
                },
            },
        )
        assert st2 == 200, f"sub-test 2 req2 failed: {st2} {r2}"
        obj2 = json.loads(extract_text(r2, is_chat=True))
        assert obj2["action"] in {"approve", "reject", "escalate"}, obj2
        assert isinstance(obj2["amount"], int) and not isinstance(obj2["amount"], bool), obj2
        _, m_after_2 = http_json(port, "/metrics")
        assert m_after_2["dfa_schemas_compiled"] == compiled_1, m_after_2
        assert m_after_2["dfa_cache_hits"] == hits_1 + 1, m_after_2
        print(
            f"[sub-test 2] json_schema_nested_ok | dfa_states={so1['dfa_states']} "
            f"action1={obj1['action']} action2={obj2['action']} cache_hit=1"
        )

        # --- Sub-test 3: Free-form `json_object` ---
        st3, r3 = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": [
                    {"role": "user", "content": "Give city name and country for Kyoto in JSON."}
                ],
                "max_tokens": 64,
                "temperature": 0.0,
                "response_format": {"type": "json_object"},
            },
        )
        assert st3 == 200, f"sub-test 3 failed: {st3} {r3}"
        txt3 = extract_text(r3, is_chat=True)
        obj3 = json.loads(txt3)
        assert isinstance(obj3, dict) and len(obj3) >= 1, obj3
        print(f"[sub-test 3] json_object_ok | keys={list(obj3.keys())}")

        # --- Sub-test 4: Regex exact match + 0-ULP batch invariance + Axis-5 MergeKey isolation ---
        rx_pat = r"ORDER-[0-9]{4}-(APPROVE|REJECT)"
        rx_prompt = "Ticket #7712 decision code: "
        st4_solo, r4_solo = http_json(
            port,
            "/v1/completions",
            {
                "prompt": rx_prompt,
                "max_tokens": 24,
                "temperature": 0.0,
                "response_format": {"type": "regex", "pattern": rx_pat},
            },
        )
        assert st4_solo == 200, r4_solo
        txt4_solo = extract_text(r4_solo, is_chat=False)
        assert re.fullmatch(rx_pat, txt4_solo), f"regex mismatch: {txt4_solo!r}"

        # Same prompt with DIFFERENT regex schema -> must NOT falsely hit result-cache!
        rx_pat_b = r"CASE-[A-Z]{3}-[0-9]{2}"
        st4_diff, r4_diff = http_json(
            port,
            "/v1/completions",
            {
                "prompt": rx_prompt,
                "max_tokens": 24,
                "temperature": 0.0,
                "response_format": {"type": "regex", "pattern": rx_pat_b},
            },
        )
        assert st4_diff == 200, r4_diff
        txt4_diff = extract_text(r4_diff, is_chat=False)
        assert re.fullmatch(rx_pat_b, txt4_diff), f"Axis-5 isolation failed: {txt4_diff!r}"
        assert txt4_diff != txt4_solo

        # Mixed B=4 concurrent batch: 0-ULP parity with B=1 standalone!
        rx_prompt_batch = "Ticket #8821 decision code: "
        st4_b1, r4_b1 = http_json(
            port,
            "/v1/completions",
            {
                "prompt": rx_prompt_batch,
                "max_tokens": 24,
                "temperature": 0.0,
                "seed": 11,
                "response_format": {"type": "regex", "pattern": rx_pat},
            },
        )
        assert st4_b1 == 200
        txt4_b1 = extract_text(r4_b1, is_chat=False)
        assert re.fullmatch(rx_pat, txt4_b1), txt4_b1

        def fire(payload):
            return http_json(port, "/v1/completions", payload)

        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
            futs = [
                ex.submit(
                    fire,
                    {
                        "prompt": rx_prompt_batch,
                        "max_tokens": 24,
                        "temperature": 0.0,
                        "seed": 12,  # different seed (temp=0 => identical greedy, avoids result-cache!)
                        "response_format": {"type": "regex", "pattern": rx_pat},
                    },
                ),
                ex.submit(
                    fire,
                    {
                        "prompt": "Ticket #9934 decision code: ",
                        "max_tokens": 24,
                        "temperature": 0.0,
                        "response_format": {"type": "regex", "pattern": rx_pat_b},
                    },
                ),
                ex.submit(
                    fire,
                    {
                        "prompt": "Count to five: 1, 2,",
                        "max_tokens": 16,
                        "temperature": 0.0,
                    },
                ),
                ex.submit(
                    fire,
                    {
                        "prompt": "JSON status:",
                        "max_tokens": 32,
                        "temperature": 0.0,
                        "response_format": {
                            "type": "json_schema",
                            "json_schema": {
                                "name": "ping",
                                "schema": {
                                    "type": "object",
                                    "properties": {"ok": {"type": "boolean"}},
                                    "required": ["ok"],
                                },
                            },
                        },
                    },
                ),
            ]
            results = [f.result() for f in futs]
        for sc, bd in results:
            assert sc == 200, (sc, bd)
        txt4_b4 = extract_text(results[0][1], is_chat=False)
        assert txt4_b4 == txt4_b1, f"0-ULP batch parity mismatch: {txt4_b4!r} != {txt4_b1!r}"
        assert re.fullmatch(rx_pat_b, extract_text(results[1][1], is_chat=False))
        ping_obj = json.loads(extract_text(results[3][1], is_chat=False))
        assert isinstance(ping_obj.get("ok"), bool), ping_obj
        print(
            f"[sub-test 4] regex_0ulp_and_axis5_ok | solo={txt4_solo!r} diff={txt4_diff!r} "
            f"b1==b4={txt4_b1!r}"
        )

        # --- Sub-test 5: Streaming SSE + JSON Schema parity & zero slab leaks ---
        sse_schema = {
            "type": "object",
            "properties": {
                "city": {"type": "string"},
                "population_millions": {"type": "integer"},
            },
            "required": ["city", "population_millions"],
        }
        sse_payload = {
            "messages": [{"role": "user", "content": "Return Tokyo population in millions."}],
            "max_tokens": 48,
            "temperature": 0.0,
            "response_format": {
                "type": "json_schema",
                "json_schema": {"name": "city_pop", "strict": True, "schema": sse_schema},
            },
        }
        st5_ns, r5_ns = http_json(port, "/v1/chat/completions", sse_payload)
        assert st5_ns == 200, r5_ns
        txt5_ns = extract_text(r5_ns, is_chat=True)
        obj5_ns = json.loads(txt5_ns)
        assert isinstance(obj5_ns["city"], str) and isinstance(obj5_ns["population_millions"], int)

        sse_payload_stream = dict(sse_payload, stream=True)
        txt5_sse = http_sse(port, "/v1/chat/completions", sse_payload_stream)
        assert txt5_sse == txt5_ns, f"SSE mismatch: {txt5_sse!r} != {txt5_ns!r}"
        assert json.loads(txt5_sse) == obj5_ns

        # --- Sub-test 6: Composed Byte-DFA ∩ semantic `ban_substr` bitset intersection ---
        # Banning 'A' via `ban_substr` forces the `(APPROVE|REJECT)` DFA branch onto `-REJECT`
        # via `kont_bitset_intersect(step_bs, dfa_bs, ban_bs)`.
        st6, r6 = http_json(
            port,
            "/v1/completions",
            {
                "prompt": "Ticket #7712 decision code: ",
                "max_tokens": 24,
                "temperature": 0.0,
                "ban_substr": "A",
                "response_format": {"type": "regex", "pattern": rx_pat},
            },
        )
        assert st6 == 200, r6
        txt6 = extract_text(r6, is_chat=False)
        assert re.fullmatch(rx_pat, txt6), f"composed DFA∩ban mismatch: {txt6!r}"
        assert "A" not in txt6 and txt6.endswith("-REJECT"), f"ban_substr not enforced: {txt6!r}"

        _, m_end = http_json(port, "/metrics")
        assert m_end["live_cow_slabs"] == 0, m_end
        assert m_end["dram_live_slabs"] == 0, m_end
        assert m_end["dfa_schemas_compiled"] >= 5, m_end
        assert m_end["dfa_cache_hits"] >= 4, m_end
        assert m_end["dfa_masked_steps"] > 50, m_end
        print(
            f"[sub-test 5] sse_json_schema_parity_ok | parity=True | "
            f"compiled={m_end['dfa_schemas_compiled']} cache_hits={m_end['dfa_cache_hits']} "
            f"masked_steps={m_end['dfa_masked_steps']} hbm=0 dram=0"
        )
        print(
            f"[sub-test 6] dfa_intersect_ban_ok | unconstrained_dfa={txt4_solo!r} "
            f"dfa_ban_approve={txt6!r} | hbm=0 dram=0"
        )
        print("DFA_STRUCTURED_OUTPUTS_OK")
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except Exception:
            proc.kill()
        log_f.close()


if __name__ == "__main__":
    main()
