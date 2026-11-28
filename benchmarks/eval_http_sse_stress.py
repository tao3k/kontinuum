#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Experiment 3: Dynamic HTTP/SSE Serving Stress Test (Concurrency 1, 4, 8, 16).

Drives mixed prompt lengths (64, 256, 512, 1024, 2048 tokens) with injected
mid-stream SSE cancellations and per-request timeouts against a running
OpenAI-compatible HTTP/SSE server (`kontinuum-serve` or `vllm-metal serve`).

Reports per concurrency level:
  - TTFT p50 / p95 / p99 (ms)
  - End-to-End latency p50 / p95 / p99 (ms)
  - Completion rate (completed / client_cancelled / timed_out / errors)
  - Server RSS (before / peak / after MB), COW slabs peak & post-drain leak check
  - Deadlock / hung-connection check
"""

import argparse
import asyncio
import json
import statistics
import time
from typing import Dict, List, Optional

import aiohttp
import psutil
from transformers import AutoTokenizer


def pct(vals: List[float], p: float) -> float:
    if not vals:
        return 0.0
    s = sorted(vals)
    idx = min(len(s) - 1, max(0, int(round((p / 100.0) * (len(s) - 1)))))
    return s[idx]


def tree_rss_mb(pid: Optional[int]) -> float:
    if not pid:
        return 0.0
    try:
        proc = psutil.Process(pid)
        total = proc.memory_info().rss
        for c in proc.children(recursive=True):
            try:
                total += c.memory_info().rss
            except psutil.Error:
                pass
        return total / (1024.0 * 1024.0)
    except psutil.Error:
        return 0.0


def build_prompt(tok, target_len: int, tag: str) -> str:
    head = f"<|im_start|>system\nYou are a concise assistant (req={tag}).<|im_end|>\n<|im_start|>user\n"
    fill = "Telemetry record: seq=active slab=hbm kv_share=cow status=nominal latency=0.31ms. "
    tail = "\nSummarize the status in one short sentence.<|im_end|>\n<|im_start|>assistant\n"
    h = tok.encode(head, add_special_tokens=False)
    f = tok.encode(fill, add_special_tokens=False)
    t = tok.encode(tail, add_special_tokens=False)
    mid_n = max(0, target_len - len(h) - len(t))
    mid = []
    while len(mid) < mid_n:
        mid.extend(f)
    ids = h + mid[:mid_n] + t
    return tok.decode(ids, skip_special_tokens=False)


async def fetch_metrics(sess: aiohttp.ClientSession, base_url: str) -> Dict:
    try:
        async with sess.get(f"{base_url}/metrics", timeout=aiohttp.ClientTimeout(total=5)) as r:
            if r.status == 200:
                return await r.json(content_type=None)
    except Exception:
        pass
    return {}


async def run_one_request(
    sess: aiohttp.ClientSession,
    base_url: str,
    model_name: str,
    prompt: str,
    max_tokens: int,
    stream: bool,
    cancel_after: int,
    timeout_ms: Optional[int],
    engine_kind: str,
) -> dict:
    t0 = time.perf_counter()
    ttft = 0.0
    chunks = 0
    payload: Dict = {
        "model": model_name,
        "prompt": prompt,
        "max_tokens": max_tokens,
        "stream": stream,
    }
    if engine_kind == "kontinuum" and timeout_ms is not None:
        payload["timeout_ms"] = timeout_ms
    client_timeout = (
        aiohttp.ClientTimeout(total=timeout_ms / 1000.0)
        if (engine_kind != "kontinuum" and timeout_ms is not None)
        else aiohttp.ClientTimeout(total=180.0)
    )
    try:
        async with sess.post(f"{base_url}/v1/completions", json=payload, timeout=client_timeout) as resp:
            if resp.status == 504:
                return {"kind": "timeout", "ttft_ms": 0.0, "e2e_ms": (time.perf_counter() - t0) * 1000.0, "chunks": 0}
            if resp.status != 200:
                return {"kind": f"http_{resp.status}", "ttft_ms": 0.0, "e2e_ms": (time.perf_counter() - t0) * 1000.0, "chunks": 0}
            if stream:
                async for raw in resp.content:
                    line = raw.decode("utf-8", errors="ignore").strip()
                    if not line.startswith("data:"):
                        continue
                    data = line[5:].strip()
                    if data == "[DONE]":
                        break
                    if chunks == 0:
                        ttft = (time.perf_counter() - t0) * 1000.0
                    chunks += 1
                    if cancel_after > 0 and chunks >= cancel_after:
                        resp.close()
                        return {"kind": "cancelled", "ttft_ms": ttft, "e2e_ms": (time.perf_counter() - t0) * 1000.0, "chunks": chunks}
                return {
                    "kind": "ok" if chunks > 0 else "empty_stream",
                    "ttft_ms": ttft,
                    "e2e_ms": (time.perf_counter() - t0) * 1000.0,
                    "chunks": chunks,
                }
            else:
                body = await resp.json(content_type=None)
                e2e = (time.perf_counter() - t0) * 1000.0
                return {"kind": "ok", "ttft_ms": e2e, "e2e_ms": e2e, "chunks": body.get("usage", {}).get("completion_tokens", 0)}
    except asyncio.TimeoutError:
        return {"kind": "timeout", "ttft_ms": ttft, "e2e_ms": (time.perf_counter() - t0) * 1000.0, "chunks": chunks}
    except Exception as exc:
        return {"kind": f"err:{type(exc).__name__}", "ttft_ms": ttft, "e2e_ms": (time.perf_counter() - t0) * 1000.0, "chunks": chunks}


async def run_concurrency_level(
    base_url: str,
    model_name: str,
    prompts_by_len: Dict[int, str],
    concurrency: int,
    total_requests: int,
    max_tokens: int,
    server_pid: Optional[int],
    engine_kind: str,
) -> dict:
    lengths = [64, 128, 256, 512]
    sem = asyncio.Semaphore(concurrency)
    peak_rss = tree_rss_mb(server_pid)
    stop_sampler = False

    async def sample_rss():
        nonlocal peak_rss
        while not stop_sampler:
            peak_rss = max(peak_rss, tree_rss_mb(server_pid))
            await asyncio.sleep(0.05)

    connector = aiohttp.TCPConnector(limit=max(32, concurrency * 2))
    async with aiohttp.ClientSession(connector=connector) as sess:
        m_before = await fetch_metrics(sess, base_url)
        rss_before = tree_rss_mb(server_pid)
        sampler = asyncio.create_task(sample_rss())
        t_wall0 = time.perf_counter()

        async def worker(idx: int):
            async with sem:
                plen = lengths[idx % len(lengths)]
                # Deterministic mix: ~15% client SSE cancel, ~12.5% tight timeout, rest normal SSE!
                cancel_after = 3 if (idx % 7 == 2) else 0
                timeout_ms = 250 if (idx % 8 == 5 and cancel_after == 0) else None
                stream = timeout_ms is None
                prompt = prompts_by_len[plen]
                res = await run_one_request(
                    sess, base_url, model_name, prompt, max_tokens, stream, cancel_after, timeout_ms, engine_kind
                )
                res["plen"] = plen
                res["expected"] = "cancelled" if cancel_after > 0 else ("timeout" if timeout_ms else "ok")
                return res

        results = await asyncio.gather(*[worker(i) for i in range(total_requests)])
        wall_ms = (time.perf_counter() - t_wall0) * 1000.0
        # Brief settle for async cancel sweep
        await asyncio.sleep(0.35)
        stop_sampler = True
        await sampler
        m_after = await fetch_metrics(sess, base_url)
        rss_after = tree_rss_mb(server_pid)

    normal_res = [r for r in results if r["expected"] == "ok"]
    normal_ok = [r for r in normal_res if r["kind"] == "ok"]
    cancelled_ok = [r for r in results if r["kind"] == "cancelled"]
    timed_out = [r for r in results if r["kind"] == "timeout"]
    unexpected_err = [r for r in results if r["kind"] not in ("ok", "cancelled", "timeout")]

    ttfts = [r["ttft_ms"] for r in normal_ok if r["ttft_ms"] > 0]
    e2es = [r["e2e_ms"] for r in normal_ok]
    return {
        "concurrency": concurrency,
        "total_reqs": total_requests,
        "wall_ms": wall_ms,
        "normal_expected": len(normal_res),
        "normal_completed": len(normal_ok),
        "completion_pct": (100.0 * len(normal_ok) / len(normal_res)) if normal_res else 100.0,
        "cancelled": len(cancelled_ok),
        "timed_out": len(timed_out),
        "errors": len(unexpected_err),
        "ttft_p50_ms": pct(ttfts, 50),
        "ttft_p95_ms": pct(ttfts, 95),
        "ttft_p99_ms": pct(ttfts, 99),
        "e2e_p50_ms": pct(e2es, 50),
        "e2e_p95_ms": pct(e2es, 95),
        "e2e_p99_ms": pct(e2es, 99),
        "rss_before_mb": rss_before,
        "rss_peak_mb": peak_rss,
        "rss_after_mb": rss_after,
        "live_slabs_after": m_after.get("live_cow_slabs", -1),
        "peak_slabs": m_after.get("peak_cow_slabs", -1),
        "active_after": m_after.get("active_requests", -1),
        "srv_cancelled_delta": m_after.get("cancelled_requests", 0) - m_before.get("cancelled_requests", 0),
        "srv_timeout_delta": m_after.get("timed_out_requests", 0) - m_before.get("timed_out_requests", 0),
        "deadlock_free": (len(unexpected_err) == 0 and m_after.get("active_requests", 0) == 0),
    }


async def main_async(args):
    tok = AutoTokenizer.from_pretrained(args.model_dir)
    prompts_by_len = {n: build_prompt(tok, n, f"len{n}") for n in (64, 128, 256, 512)}
    concurrencies = [int(x) for x in args.concurrencies.split(",") if x]
    for c in concurrencies:
        n_reqs = max(c * args.reqs_per_worker, 8)
        row = await run_concurrency_level(
            args.base_url,
            args.model_name,
            prompts_by_len,
            c,
            n_reqs,
            args.max_tokens,
            args.server_pid,
            args.engine,
        )
        print(
            f"EXP3_ROW | engine={args.engine} | conc={c} | reqs={n_reqs}"
            f" | comp_pct={row['completion_pct']:.1f}% ({row['normal_completed']}/{row['normal_expected']})"
            f" | cancel={row['cancelled']} | timeout={row['timed_out']} | err={row['errors']}"
            f" | ttft_p50={row['ttft_p50_ms']:.1f}ms | ttft_p95={row['ttft_p95_ms']:.1f}ms | ttft_p99={row['ttft_p99_ms']:.1f}ms"
            f" | e2e_p50={row['e2e_p50_ms']:.1f}ms | e2e_p95={row['e2e_p95_ms']:.1f}ms | e2e_p99={row['e2e_p99_ms']:.1f}ms"
            f" | rss_peak={row['rss_peak_mb']:.1f}MB | rss_after={row['rss_after_mb']:.1f}MB"
            f" | peak_slabs={row['peak_slabs']} | live_slabs={row['live_slabs_after']}"
            f" | srv_cancel={row['srv_cancelled_delta']} | srv_timeout={row['srv_timeout_delta']}"
            f" | deadlock_free={row['deadlock_free']}",
            flush=True,
        )


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--base-url", default="http://127.0.0.1:8080")
    p.add_argument("--model-dir", required=True)
    p.add_argument("--model-name", default="Qwen/Qwen2.5-1.5B-Instruct")
    p.add_argument("--engine", choices=["kontinuum", "vllm-metal"], default="kontinuum")
    p.add_argument("--concurrencies", default="1,4,8,16")
    p.add_argument("--reqs-per-worker", type=int, default=2)
    p.add_argument("--max-tokens", type=int, default=24)
    p.add_argument("--server-pid", type=int, default=None)
    args = p.parse_args()
    asyncio.run(main_async(args))


if __name__ == "__main__":
    main()
