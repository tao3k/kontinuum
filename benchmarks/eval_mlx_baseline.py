#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""
Phase E3 External Optimized Apple Silicon Baseline:
  Benchmarks `mlx-lm` (uncached vs `LRUPromptCache` / `PromptTrie`) on the exact
  same 24-request (12-Agent x 3-Repo x 2-Turn, 32,020 prompt tokens, 1,344 decode
  tokens) C4-linearized workflow as Kontinuum C0..C3.
"""
import json
import math
import os
import resource
import statistics
import sys
import time

import mlx.core as mx
import mlx.nn as nn
from mlx_lm import load, stream_generate
from mlx_lm.models.cache import LRUPromptCache, make_prompt_cache, trim_prompt_cache

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "benchmarks"))
import eval_step_d_scientific as sd


def pct(vals, p):
    if not vals:
        return 0.0
    s = sorted(vals)
    idx = min(len(s) - 1, max(0, int(math.ceil(p / 100.0 * len(s))) - 1))
    return s[idx]


def emit_compact(v):
    if v is None:
        return "none"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return str(v)
    if isinstance(v, str):
        return v
    if isinstance(v, dict):
        return "; ".join(f"{k}={emit_compact(v[k])}" for k in sorted(v.keys()))
    if isinstance(v, list):
        return ", ".join(emit_compact(x) for x in v)
    return str(v)


def render_c4_prompt(nodes, task_suffix):
    """Exact replica of `graph-kv-serve.ss` default compact-canonical C4 wire format."""
    parts = [f"[{nd['id']}@v{nd['version']}] {emit_compact(nd['payload'])}\n" for nd in nodes]
    return "".join(parts) + task_suffix


def greedy_sampler(logits):
    return mx.argmax(logits, axis=-1)


def run_mlx_workflow(model, tokenizer, model_key, use_cache, tasks):
    cache = LRUPromptCache(max_size=64) if use_cache else None
    mx.reset_peak_memory()

    lat_all = []
    by_regime = {"cold_start": [], "partial_cross_repo": [], "high_same_repo": [], "turn2_session_hit": []}
    total_prompt, total_cached, total_gen = 0, 0, 0
    outputs = []

    t_wall0 = time.perf_counter()
    for _, regime, _, _, nodes, suffix, max_toks in tasks:
        prompt_str = render_c4_prompt(nodes, suffix)
        t0 = time.perf_counter()
        prompt_tokens = tokenizer.encode(prompt_str, add_special_tokens=False)
        n_prompt = len(prompt_tokens)

        if use_cache:
            prompt_cache, rest = cache.fetch_nearest_cache(model_key, prompt_tokens)
            if prompt_cache is None:
                prompt_cache = make_prompt_cache(model)
                rest = prompt_tokens
                cached = 0
            else:
                if len(rest) == 0:
                    trim_prompt_cache(prompt_cache, 1)
                    rest = prompt_tokens[-1:]
                cached = n_prompt - len(rest)
        else:
            prompt_cache = make_prompt_cache(model)
            rest = prompt_tokens
            cached = 0

        gen_toks = []
        for resp in stream_generate(
            model,
            tokenizer,
            prompt=rest,
            max_tokens=max_toks,
            prompt_cache=prompt_cache,
            sampler=greedy_sampler,
        ):
            gen_toks.append(resp.token)
        mx.synchronize()
        dt_ms = (time.perf_counter() - t0) * 1000.0

        if use_cache:
            cache.insert_cache(model_key, prompt_tokens + gen_toks, prompt_cache)

        lat_all.append(dt_ms)
        by_regime[regime].append(dt_ms)
        total_prompt += n_prompt
        total_cached += cached
        total_gen += len(gen_toks)
        outputs.append(tokenizer.decode(gen_toks))

    wall_s = time.perf_counter() - t_wall0
    peak_metal_mb = mx.get_peak_memory() / (1024.0 * 1024.0)
    peak_rss_mb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / (1024.0 * 1024.0)
    return {
        "wall_s": round(wall_s, 3),
        "p50_ms": round(pct(lat_all, 50), 1),
        "p95_ms": round(pct(lat_all, 95), 1),
        "p99_ms": round(pct(lat_all, 99), 1),
        "cold_start_ms": round(statistics.mean(by_regime["cold_start"]), 1),
        "partial_cross_repo_ms": round(statistics.mean(by_regime["partial_cross_repo"]), 1),
        "high_same_repo_ms": round(statistics.mean(by_regime["high_same_repo"]), 1),
        "turn2_hit_ms": round(statistics.mean(by_regime["turn2_session_hit"]), 1),
        "prefill_tokens_total": total_prompt,
        "prefill_tokens_reused": total_cached,
        "prefill_saved_pct": round(100.0 * total_cached / max(1, total_prompt), 1),
        "decode_tokens_total": total_gen,
        "peak_metal_mb": round(peak_metal_mb, 1),
        "peak_rss_mb": round(peak_rss_mb, 1),
        "outputs": outputs,
    }


def bench_model(label, model_dir, quantize_4bit=False):
    print(f"\n================ E3 EXTERNAL BASELINE: mlx-lm ({label}) ================")
    t_ld = time.perf_counter()
    model, tokenizer = load(model_dir)
    if quantize_4bit:
        nn.quantize(model, group_size=64, bits=4)
        mx.eval(model.parameters())
    print(f"  Loaded {label} in {time.perf_counter() - t_ld:.2f}s (mlx {mx.__version__})")

    tasks = sd.build_agent_workflow_requests()
    w_cache = make_prompt_cache(model)
    for _ in stream_generate(model, tokenizer, prompt="Hello", max_tokens=4, prompt_cache=w_cache, sampler=greedy_sampler):
        pass
    mx.synchronize()

    res_uncached = run_mlx_workflow(model, tokenizer, label, False, tasks)
    res_cached = run_mlx_workflow(model, tokenizer, label, True, tasks)
    exact_match = sum(1 for a, b in zip(res_uncached["outputs"], res_cached["outputs"]) if a == b)
    del res_uncached["outputs"]
    del res_cached["outputs"]
    res_cached["output_exact_vs_uncached"] = f"{exact_match}/{len(tasks)}"
    res_cached["speedup_vs_mlx_uncached"] = round(res_uncached["wall_s"] / max(1e-6, res_cached["wall_s"]), 3)

    for tag, r in (("mlx_uncached", res_uncached), ("mlx_prompt_cache", res_cached)):
        print(
            f"  {tag:18s} | wall={r['wall_s']:6.2f}s | p50={r['p50_ms']:5.0f}ms p95={r['p95_ms']:5.0f}ms | "
            f"prefill_saved={r['prefill_saved_pct']:4.1f}% | metal_peak={r['peak_metal_mb']:.0f}MB rss={r['peak_rss_mb']:.0f}MB"
        )
    print(f"  mlx_prompt_cache vs mlx_uncached = {res_cached['speedup_vs_mlx_uncached']:.2f}x | exact={res_cached['output_exact_vs_uncached']}")
    return {"mlx_uncached": res_uncached, "mlx_prompt_cache": res_cached}


def main():
    out = {
        "qwen25_0_5b_bf16": bench_model(
            "Qwen2.5-0.5B-Instruct (BF16)",
            os.path.join(ROOT, ".cache/models/Qwen2.5-0.5B-Instruct"),
            quantize_4bit=False,
        ),
        "qwen25_3b_q4_g64": bench_model(
            "Qwen2.5-3B-Instruct (4-bit g64)",
            os.path.join(ROOT, ".cache/models/Qwen2.5-3B-Instruct"),
            quantize_4bit=True,
        ),
    }
    out_path = os.path.join(ROOT, ".cache", "phase_e3_mlx_baseline.json")
    with open(out_path, "w") as f:
        json.dump(out, f, indent=2)
    print(f"\nSaved E3 mlx-lm baseline results to {out_path}")


if __name__ == "__main__":
    main()
