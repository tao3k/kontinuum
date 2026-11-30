#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Experiment 1 (vllm-metal APC baseline): Branching efficiency & memory probe.

Launches a local `vllm serve` server backed by `vllm-metal` with Automatic
Prefix Caching enabled (`--enable-prefix-caching`) on the exact same HuggingFace
Qwen2.5-1.5B-Instruct / Qwen2.5-3B-Instruct weights in FP16, then runs the same
(context_len in {512, 2048, 4096} x branches in {1, 4, 8, 16, 32, 64}) two-phase
branching + 50% pruning + cancellation workload while recording:
  - Total wall time (ms), shared prefix warmup time (ms), branch decode time (ms)
  - Marginal wall time per added branch
  - Total process-tree RSS (MB) via psutil (API server + EngineCore worker)
  - Cancellation / reclamation latency & exact failure / memory ceiling points
"""

import argparse
import asyncio
import json
import os
import signal
import subprocess
import sys
import time
from typing import List, Tuple

import aiohttp
import psutil
from transformers import AutoTokenizer


def tree_rss_mb(pid: int) -> float:
    try:
        proc = psutil.Process(pid)
        total = proc.memory_info().rss
        for child in proc.children(recursive=True):
            try:
                total += child.memory_info().rss
            except psutil.Error:
                pass
        return total / (1024.0 * 1024.0)
    except psutil.Error:
        return 0.0


def build_exact_prompt(tok, target_tokens: int) -> str:
    head = (
        "<|im_start|>system\nYou are a concise, precise systems engineer analyzing "
        "distributed KV cache protocols and continuation scheduling.<|im_end|>\n"
        "<|im_start|>user\nAnalyze the following telemetry trace and produce structured recommendations:\n"
    )
    filler = "Segment metric: slab_refcount=2 tier=hbm block_size=16 latency_ms=0.42 status=ok verified=true. "
    head_ids = tok.encode(head, add_special_tokens=False)
    fill_ids = tok.encode(filler, add_special_tokens=False)
    ids = list(head_ids)
    while len(ids) < target_tokens:
        ids.extend(fill_ids)
    ids = ids[:target_tokens]
    return tok.decode(ids, skip_special_tokens=False)


async def wait_server_ready(base_url: str, proc: subprocess.Popen, timeout_s: float = 240.0) -> None:
    deadline = time.perf_counter() + timeout_s
    async with aiohttp.ClientSession() as sess:
        while time.perf_counter() < deadline:
            if proc.poll() is not None:
                raise RuntimeError(f"vllm-metal server exited early with code {proc.returncode}")
            try:
                async with sess.get(f"{base_url}/health", timeout=aiohttp.ClientTimeout(total=3)) as resp:
                    if resp.status == 200:
                        return
            except Exception:
                pass
            await asyncio.sleep(1.0)
    raise TimeoutError("Timed out waiting for vllm-metal server /health")


async def run_branch_request(
    sess: aiohttp.ClientSession,
    base_url: str,
    model_id: str,
    prompt: str,
    max_tokens: int,
    seed: int,
    cancel_after_chunks: int = 0,
) -> Tuple[str, float, float, int]:
    t0 = time.perf_counter()
    ttft = 0.0
    chunks = 0
    payload = {
        "model": model_id,
        "prompt": prompt,
        "max_tokens": max_tokens,
        "temperature": 0.0,
        "seed": seed,
        "stream": True,
    }
    try:
        async with sess.post(
            f"{base_url}/v1/completions",
            json=payload,
            timeout=aiohttp.ClientTimeout(total=180),
        ) as resp:
            if resp.status != 200:
                return (f"http_{resp.status}", 0.0, (time.perf_counter() - t0) * 1000.0, 0)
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
                if cancel_after_chunks > 0 and chunks >= cancel_after_chunks:
                    resp.close()
                    return ("pruned", ttft, (time.perf_counter() - t0) * 1000.0, chunks)
        return ("ok", ttft, (time.perf_counter() - t0) * 1000.0, chunks)
    except Exception as exc:
        return (f"err:{type(exc).__name__}", ttft, (time.perf_counter() - t0) * 1000.0, chunks)


async def run_branching_trial(
    base_url: str,
    model_id: str,
    prompt: str,
    ctx_len: int,
    n_branches: int,
    gen_len: int,
    server_pid: int,
) -> dict:
    # Add unique salt per trial so APC only shares WITHIN this branching tree (matching Kontinuum)!
    tree_prompt = f"[tree_ctx={ctx_len}_b={n_branches}_ts={int(time.time()*1000)}] " + prompt
    rss_before = tree_rss_mb(server_pid)
    peak_rss = rss_before
    stop_sampler = False

    async def sample_rss():
        nonlocal peak_rss
        while not stop_sampler:
            peak_rss = max(peak_rss, tree_rss_mb(server_pid))
            await asyncio.sleep(0.05)

    sampler = asyncio.create_task(sample_rss())
    connector = aiohttp.TCPConnector(limit=max(64, n_branches * 2))
    async with aiohttp.ClientSession(connector=connector) as sess:
        t_total0 = time.perf_counter()
        # Step 1: Prefill shared prefix once (1-token warmup primes APC prefix cache)
        t_pf0 = time.perf_counter()
        st0, _, _, _ = await run_branch_request(sess, base_url, model_id, tree_prompt, 1, seed=0)
        prefill_ms = (time.perf_counter() - t_pf0) * 1000.0
        if st0 != "ok":
            stop_sampler = True
            await sampler
            return {"status": st0, "ctx": ctx_len, "branches": n_branches, "rss_peak_mb": peak_rss}

        # Step 2: Launch N concurrent branches sharing `tree_prompt` via APC.
        # Half are pruned mid-stream at `gen_len // 2` tokens (HTTP disconnect cancel),
        # half complete full `gen_len` tokens — matching Kontinuum's Exp 1 workflow!
        keep_n = n_branches // 2 if n_branches >= 2 else n_branches
        half_len = max(1, gen_len // 2)
        t_dec0 = time.perf_counter()
        tasks = []
        for i in range(n_branches):
            # Vary tiny trailing branch selector? No — keep exact shared prefix for max APC hit!
            cancel_at = 0 if i < keep_n else half_len
            tasks.append(
                run_branch_request(
                    sess, base_url, model_id, tree_prompt, gen_len, seed=100 + i, cancel_after_chunks=cancel_at
                )
            )
        results = await asyncio.gather(*tasks)
        decode_ms = (time.perf_counter() - t_dec0) * 1000.0
        total_ms = (time.perf_counter() - t_total0) * 1000.0

        # Wait briefly and record post-cancel RSS settle
        t_rel0 = time.perf_counter()
        rss_after = tree_rss_mb(server_pid)
        reclaim_ms = (time.perf_counter() - t_rel0) * 1000.0

    stop_sampler = True
    await sampler
    errs = [r[0] for r in results if r[0] not in ("ok", "pruned")]
    ok_cnt = sum(1 for r in results if r[0] in ("ok", "pruned"))
    return {
        "status": "ok" if not errs else f"partial_err({len(errs)}:{errs[0]})",
        "ctx": ctx_len,
        "branches": n_branches,
        "ok_cnt": ok_cnt,
        "total_ms": total_ms,
        "prefill_ms": prefill_ms,
        "decode_ms": decode_ms,
        "reclaim_ms": reclaim_ms,
        "rss_before_mb": rss_before,
        "rss_peak_mb": peak_rss,
        "rss_after_mb": rss_after,
    }


async def main_async(args):
    tok = AutoTokenizer.from_pretrained(args.model_dir)
    vllm_bin = os.path.join(os.path.dirname(sys.executable), "vllm")
    cmd = [
        vllm_bin,
        "serve",
        args.model_dir,
        "--host",
        "127.0.0.1",
        "--port",
        str(args.port),
        "--dtype",
        args.dtype,
        "--max-model-len",
        "4608",
        "--gpu-memory-utilization",
        str(args.mem_fraction),
        "--enable-prefix-caching",
    ]
    env = os.environ.copy()
    print(f"Launching vllm-metal: {' '.join(cmd)}", flush=True)
    log_file = open(args.server_log, "w")
    proc = subprocess.Popen(cmd, stdout=log_file, stderr=subprocess.STDOUT, env=env)
    base_url = f"http://127.0.0.1:{args.port}"
    try:
        t_boot0 = time.perf_counter()
        await wait_server_ready(base_url, proc)
        boot_ms = (time.perf_counter() - t_boot0) * 1000.0
        print(
            f"VLLM_METAL_READY | model={args.model_dir} | boot_ms={boot_ms:.1f} | idle_rss_mb={tree_rss_mb(proc.pid):.1f}",
            flush=True,
        )
        contexts = [int(x) for x in args.contexts.split(",") if x]
        branches = [int(x) for x in args.branches.split(",") if x]
        for ctx_len in contexts:
            prompt = build_exact_prompt(tok, ctx_len)
            print(f"--- vllm-metal Context = {ctx_len} tokens ---", flush=True)
            base_ms = None
            base_rss = None
            for nb in branches:
                res = await run_branching_trial(base_url, args.model_dir, prompt, ctx_len, nb, args.gen_len, proc.pid)
                if res["status"] == "ok" and nb == 1:
                    base_ms = res["total_ms"]
                    base_rss = res["rss_peak_mb"]
                marg_ms = (res["total_ms"] - base_ms) / (nb - 1) if (base_ms and nb > 1 and "total_ms" in res) else 0.0
                marg_rss = (res["rss_peak_mb"] - base_rss) / (nb - 1) if (base_rss and nb > 1) else 0.0
                print(
                    f"VLLM_EXP1_ROW | ctx={ctx_len} | branches={nb} | status={res['status']}"
                    f" | total_ms={res.get('total_ms', 0.0):.2f} | prefill_ms={res.get('prefill_ms', 0.0):.2f}"
                    f" | decode_ms={res.get('decode_ms', 0.0):.2f} | marg_ms={marg_ms:.2f}"
                    f" | rss_before_mb={res.get('rss_before_mb', 0.0):.1f}"
                    f" | rss_peak_mb={res['rss_peak_mb']:.1f} | rss_after_mb={res.get('rss_after_mb', 0.0):.1f}"
                    f" | marg_rss_mb={marg_rss:.2f}",
                    flush=True,
                )
                if res["status"] != "ok":
                    break
    finally:
        if proc.poll() is None:
            proc.send_signal(signal.SIGTERM)
            try:
                proc.wait(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()
        log_file.close()


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--model-dir", required=True)
    p.add_argument("--port", type=int, default=18081)
    p.add_argument("--contexts", default="512,2048,4096")
    p.add_argument("--branches", default="1,4,8,16,32")
    p.add_argument("--gen-len", type=int, default=32)
    p.add_argument("--dtype", default="auto")
    p.add_argument("--mem-fraction", type=float, default=0.55)
    p.add_argument("--server-log", default=".cache/vllm-metal-exp1.log")
    args = p.parse_args()
    asyncio.run(main_async(args))


if __name__ == "__main__":
    main()
