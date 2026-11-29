#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Live Metal Integration Suite for OpenAI `/v1/chat/completions` `tools` &
`tool_choice` Byte-Level DFA Structured Function Calling (ZERO new `/v1/*` routes).

Verifies on live Apple M2 Pro Metal (`Qwen2.5-3B-Instruct Q4_0`):
  1. `/health` advertises `openai_tool_calling_dfa=true`, and invalid `tools` /
     `tool_choice` payloads return clean HTTP 400 (`invalid_tools_spec`).
  2. Forced function calling (`tool_choice={"type":"function","function":{"name":"get_weather"}}`):
     Byte-DFA guarantees `finish_reason="tool_calls"`, `message.content=None`,
     exact tool name `get_weather`, 100% JSON Schema-valid arguments (`city`, `unit`),
     and `dfa_accepted=True`.
  3. Union multi-tool calling (`tool_choice="required"` across 3 distinct tools):
     `anyOf` Byte-DFA selects a declared tool with valid arguments and enforces
     Axis-5 `ContinuationMergeKey` isolation across distinct `tool_choice` values
     on the identical user prompt.
  4. Real 2-turn OpenAI tool-calling loop with `session_id` + `role="tool"`:
     Turn 0 emits a DFA-constrained tool call; client executes locally and submits
     Turn 1 (`assistant.tool_calls` + `role="tool"` result + `tool_choice="none"`),
     achieving `radix_ttl_hit=True` across the entire canonical tools system prompt
     with zero KV slab leaks (`hbm=0`, `dram=0`).
"""

import json
import os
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


def wait_ready(port: int, proc: subprocess.Popen, timeout=90):
    t0 = time.time()
    while time.time() - t0 < timeout:
        if proc.poll() is not None:
            raise RuntimeError(f"Server exited early rc={proc.returncode}")
        try:
            st, body = http_json(port, "/health", timeout=3)
            if st == 200 and body.get("status") == "ok":
                return body
        except Exception:
            pass
        time.sleep(0.25)
    raise TimeoutError("Server did not become ready")


TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "get_weather",
            "description": "Get the current weather for a city.",
            "parameters": {
                "type": "object",
                "properties": {
                    "city": {"type": "string"},
                    "unit": {"type": "string", "enum": ["celsius", "fahrenheit"]},
                },
                "required": ["city", "unit"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "lookup_order",
            "description": "Look up an order status by numeric order_id.",
            "parameters": {
                "type": "object",
                "properties": {
                    "order_id": {"type": "integer"},
                    "include_items": {"type": "boolean"},
                },
                "required": ["order_id", "include_items"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "cancel_ticket",
            "description": "Cancel a support ticket with a reason.",
            "parameters": {
                "type": "object",
                "properties": {
                    "ticket_id": {"type": "string"},
                    "reason": {"type": "string"},
                },
                "required": ["ticket_id", "reason"],
            },
        },
    },
]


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
    log_f = open(f"/tmp/kont_tools_dfa_{port}.log", "wb")
    proc = subprocess.Popen(
        [SERVE_BIN, "-:p8,max-heap=4G"],
        env=env,
        stdout=log_f,
        stderr=subprocess.STDOUT,
    )
    try:
        health = wait_ready(port, proc)

        # --- Sub-test 1: Health & HTTP 400 validation ---
        assert health.get("openai_tool_calling_dfa") is True, health
        for bad_req in [
            {
                "messages": [{"role": "user", "content": "hi"}],
                "tools": TOOLS,
                "tool_choice": {"type": "function", "function": {"name": "undeclared_fn"}},
            },
            {
                "messages": [{"role": "user", "content": "hi"}],
                "tools": TOOLS,
                "tool_choice": "invalid_mode",
            },
            {
                "messages": [{"role": "user", "content": "hi"}],
                "tool_choice": "required",
            },
        ]:
            code, body = http_json(port, "/v1/chat/completions", bad_req)
            assert code == 400 and body.get("error") == "invalid_tools_spec", (code, body)
        print("[sub-test 1] health_and_400_tools_validation_ok | openai_tool_calling_dfa=True")

        # --- Sub-test 2: Forced function calling via single-tool Byte-DFA ---
        st2, r2 = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": [{"role": "user", "content": "What is the weather in Tokyo in celsius?"}],
                "max_tokens": 64,
                "temperature": 0.0,
                "tools": TOOLS,
                "tool_choice": {"type": "function", "function": {"name": "get_weather"}},
            },
        )
        assert st2 == 200, (st2, r2)
        c2 = r2["choices"][0]
        assert c2["finish_reason"] == "tool_calls", c2
        assert c2["message"]["content"] is None, c2
        tc2 = c2["message"]["tool_calls"]
        assert isinstance(tc2, list) and len(tc2) == 1, tc2
        assert tc2[0]["type"] == "function" and tc2[0]["function"]["name"] == "get_weather", tc2
        args2 = json.loads(tc2[0]["function"]["arguments"])
        assert isinstance(args2["city"], str) and args2["unit"] in {"celsius", "fahrenheit"}, args2
        so2 = r2["kontinuum"]["structured_output"]
        assert so2["dfa_states"] > 0 and so2["dfa_accepted"] is True, so2
        print(
            f"[sub-test 2] forced_tool_dfa_ok | fn={tc2[0]['function']['name']} "
            f"args={args2} dfa_states={so2['dfa_states']}"
        )

        # --- Sub-test 3: `tool_choice="required"` union `anyOf` Byte-DFA + Axis-5 isolation ---
        order_msg = [{"role": "user", "content": "Check status of order 4207 including its items."}]
        st3a, r3a = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": order_msg,
                "max_tokens": 64,
                "temperature": 0.0,
                "tools": TOOLS,
                "tool_choice": "required",
            },
        )
        assert st3a == 200, (st3a, r3a)
        c3a = r3a["choices"][0]
        assert c3a["finish_reason"] == "tool_calls", c3a
        fn3a = c3a["message"]["tool_calls"][0]["function"]
        assert fn3a["name"] in {"get_weather", "lookup_order", "cancel_ticket"}, fn3a
        args3a = json.loads(fn3a["arguments"])
        if fn3a["name"] == "lookup_order":
            assert isinstance(args3a["order_id"], int) and isinstance(args3a["include_items"], bool)

        # Identical prompt with different `tool_choice` (forced `cancel_ticket`) -> Axis-5 isolation!
        st3b, r3b = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": order_msg,
                "max_tokens": 64,
                "temperature": 0.0,
                "tools": TOOLS,
                "tool_choice": {"type": "function", "function": {"name": "cancel_ticket"}},
            },
        )
        assert st3b == 200, (st3b, r3b)
        fn3b = r3b["choices"][0]["message"]["tool_calls"][0]["function"]
        assert fn3b["name"] == "cancel_ticket", fn3b
        args3b = json.loads(fn3b["arguments"])
        assert isinstance(args3b["ticket_id"], str) and isinstance(args3b["reason"], str), args3b
        print(
            f"[sub-test 3] required_union_and_axis5_ok | req_fn={fn3a['name']} "
            f"forced_diff_fn={fn3b['name']}"
        )

        # --- Sub-test 4: Real 2-Turn OpenAI Tool-Calling Loop with COW KV Prefix Reuse ---
        sid = "openai-tool-loop-sess"
        user_q = "Check the weather in Osaka in celsius and summarize it for a traveler."
        st4_t0, r4_t0 = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": [{"role": "user", "content": user_q}],
                "max_tokens": 64,
                "temperature": 0.0,
                "tools": TOOLS,
                "tool_choice": {"type": "function", "function": {"name": "get_weather"}},
                "session_id": sid,
                "tool_ttl_ms": 60000,
            },
        )
        assert st4_t0 == 200, (st4_t0, r4_t0)
        t0_msg = r4_t0["choices"][0]["message"]
        t0_tc = t0_msg["tool_calls"][0]
        t0_plen = r4_t0["usage"]["prompt_tokens"]
        assert t0_tc["function"]["name"] == "get_weather", t0_tc

        # Client executes tool locally and sends standard OpenAI Turn 1 (`role="tool"`)!
        tool_result = json.dumps({"city": "Osaka", "temp_c": 21, "condition": "clear skies"})
        st4_t1, r4_t1 = http_json(
            port,
            "/v1/chat/completions",
            {
                "messages": [
                    {"role": "user", "content": user_q},
                    {"role": "assistant", "content": None, "tool_calls": [t0_tc]},
                    {
                        "role": "tool",
                        "tool_call_id": t0_tc["id"],
                        "name": "get_weather",
                        "content": tool_result,
                    },
                ],
                "max_tokens": 48,
                "temperature": 0.0,
                "tools": TOOLS,
                "tool_choice": "none",
                "session_id": sid,
                "tool_ttl_ms": 60000,
            },
        )
        assert st4_t1 == 200, (st4_t1, r4_t1)
        c4_t1 = r4_t1["choices"][0]
        assert c4_t1["finish_reason"] in {"stop", "length"}, c4_t1
        final_ans = c4_t1["message"]["content"]
        assert isinstance(final_ans, str) and len(final_ans) > 5, final_ans
        assert r4_t1["kontinuum"]["radix_ttl_hit"] is True, r4_t1["kontinuum"]
        cached = r4_t1["kontinuum"]["radix_ttl_cached_tokens"]
        assert cached >= t0_plen, f"Expected COW reuse across tools prompt: {cached} < {t0_plen}"

        http_json(port, "/v1/sessions", method="DELETE")
        time.sleep(0.25)
        _, m_end = http_json(port, "/metrics")
        assert m_end["live_cow_slabs"] == 0 and m_end["dram_live_slabs"] == 0, m_end
        print(
            f"[sub-test 4] multiturn_tool_loop_cow_ok | t0_plen={t0_plen} t1_cached={cached} "
            f"ans_preview={final_ans[:60]!r} hbm=0 dram=0"
        )
        print("OPENAI_TOOL_CALLING_DFA_OK")
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=10)
        except Exception:
            proc.kill()
        log_f.close()


if __name__ == "__main__":
    main()
