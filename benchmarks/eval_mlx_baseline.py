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
from mlx_lm.generate import generation_stream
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


def propose_ngram_prompt_lookup(history, bigram_idx, max_w=4, min_ngram=2):
    """O(1)-indexed exact replica of Kontinuum's zero-draft C4/prompt n-gram proposer (`n=6..2`)."""
    h = len(history)
    if max_w <= 0 or h < 4:
        return []
    max_n = 6 if h > 7 else (h - 2)
    if max_n < min_ngram:
        return []
    for n in range(max_n, min_ngram - 1, -1):
        pat = history[h - n :]
        cands = bigram_idx.get((pat[0], pat[1]))
        if not cands:
            continue
        limit = h - n
        for pos in reversed(cands):
            if pos >= limit:
                continue
            if history[pos + n - 1] == pat[-1] and history[pos : pos + n] == pat:
                start = pos + n
                avail = h - start
                if avail > 0:
                    return history[start : start + min(avail, max_w)]
    return []


def run_mlx_spec_workflow(model, tokenizer, model_key, tasks, spec_w=4, prefill_step=512):
    """Idiomatic in-process `mlx-lm` + `LRUPromptCache` + Zero-Draft Prompt-Lookup Speculation (`w=4`)."""
    cache = LRUPromptCache(max_size=64)
    mx.reset_peak_memory()
    eos_ids = set(getattr(tokenizer, "eos_token_ids", None) or [])
    if getattr(tokenizer, "eos_token_id", None) is not None:
        eos_ids.add(tokenizer.eos_token_id)

    lat_all = []
    by_regime = {"cold_start": [], "partial_cross_repo": [], "high_same_repo": [], "turn2_session_hit": []}
    total_prompt, total_cached, total_gen = 0, 0, 0
    tot_draft, tot_acc, tot_passes = 0, 0, 0
    outputs = []

    t_wall0 = time.perf_counter()
    for _, regime, _, _, nodes, suffix, max_toks in tasks:
        prompt_str = render_c4_prompt(nodes, suffix)
        t0 = time.perf_counter()
        prompt_tokens = tokenizer.encode(prompt_str, add_special_tokens=False)
        n_prompt = len(prompt_tokens)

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

        # Build fast 2-gram index over prompt history once per request
        history = list(prompt_tokens)
        bigram_idx = {}
        for i in range(len(history) - 1):
            bg = (history[i], history[i + 1])
            lst = bigram_idx.get(bg)
            if lst is None:
                bigram_idx[bg] = [i]
            else:
                lst.append(i)

        with mx.stream(generation_stream):
            # Prefill uncached suffix in chunks (mirrors `speculative_generate_step._prefill`)
            if len(rest) > 1:
                pos = 0
                while pos < len(rest) - 1:
                    end = min(len(rest) - 1, pos + prefill_step)
                    model(mx.array([rest[pos:end]], mx.uint32), cache=prompt_cache)
                    mx.eval([c.state for c in prompt_cache])
                    pos = end

            # First greedy token from final prompt token
            logits = model(mx.array([[rest[-1]]], mx.uint32), cache=prompt_cache)
            first_y = mx.argmax(logits[0, -1, :], axis=-1)
            mx.eval(first_y, [c.state for c in prompt_cache])
            cur_tok = int(first_y.item())
            tot_passes += 1

            gen_toks = []
            if cur_tok not in eos_ids and max_toks > 0:
                gen_toks.append(cur_tok)
                history.append(cur_tok)
                if len(history) >= 2:
                    bg = (history[-2], history[-1])
                    bigram_idx.setdefault(bg, []).append(len(history) - 2)

                while len(gen_toks) < max_toks:
                    rem = max_toks - len(gen_toks)
                    max_w = min(spec_w, max(0, rem - 1))
                    drafts = (
                        propose_ngram_prompt_lookup(history, bigram_idx, max_w=max_w, min_ngram=2)
                        if max_w > 0
                        else []
                    )
                    inp = [cur_tok] + drafts
                    logits = model(mx.array([inp], mx.uint32), cache=prompt_cache)
                    preds_arr = mx.argmax(logits[0, :, :], axis=-1)
                    mx.eval(preds_arr, [c.state for c in prompt_cache])
                    preds = preds_arr.tolist()
                    tot_passes += 1
                    tot_draft += len(drafts)

                    accepted_drafts = 0
                    emitted = []
                    stopped = False
                    for i, y_i in enumerate(preds):
                        if y_i in eos_ids:
                            stopped = True
                            break
                        emitted.append(y_i)
                        if len(gen_toks) + len(emitted) >= max_toks:
                            stopped = True
                            break
                        if i < len(drafts) and y_i == drafts[i]:
                            accepted_drafts += 1
                        else:
                            break

                    tot_acc += accepted_drafts
                    trim_n = len(drafts) - accepted_drafts
                    if trim_n > 0:
                        trim_prompt_cache(prompt_cache, trim_n)

                    if emitted:
                        gen_toks.extend(emitted)
                        for tok_id in emitted:
                            history.append(tok_id)
                            if len(history) >= 2:
                                bg = (history[-2], history[-1])
                                bigram_idx.setdefault(bg, []).append(len(history) - 2)
                        cur_tok = emitted[-1]
                    if stopped:
                        break

        mx.synchronize()
        dt_ms = (time.perf_counter() - t0) * 1000.0
        # Insert cache keyed by the exact prefix length stored in `prompt_cache`
        full_seq = prompt_tokens + gen_toks
        cached_len = getattr(prompt_cache[0], "offset", len(full_seq) - (1 if gen_toks else 0))
        cache.insert_cache(model_key, full_seq[:cached_len], prompt_cache)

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
        "mean_tau": round(total_gen / max(1, tot_passes), 3),
        "accept_rate_pct": round(100.0 * tot_acc / max(1, tot_draft), 1) if tot_draft else 0.0,
        "peak_metal_mb": round(peak_metal_mb, 1),
        "peak_rss_mb": round(peak_rss_mb, 1),
        "outputs": outputs,
    }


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
    res_spec = run_mlx_spec_workflow(model, tokenizer, label, tasks, spec_w=4)

    exact_cached = sum(1 for a, b in zip(res_uncached["outputs"], res_cached["outputs"]) if a == b)
    exact_spec_vs_unc = sum(1 for a, b in zip(res_uncached["outputs"], res_spec["outputs"]) if a == b)
    exact_spec_vs_cache = sum(1 for a, b in zip(res_cached["outputs"], res_spec["outputs"]) if a == b)
    del res_uncached["outputs"]
    del res_cached["outputs"]
    del res_spec["outputs"]

    res_cached["output_exact_vs_uncached"] = f"{exact_cached}/{len(tasks)}"
    res_cached["speedup_vs_mlx_uncached"] = round(res_uncached["wall_s"] / max(1e-6, res_cached["wall_s"]), 3)
    res_spec["output_exact_vs_uncached"] = f"{exact_spec_vs_unc}/{len(tasks)}"
    res_spec["output_exact_vs_cached"] = f"{exact_spec_vs_cache}/{len(tasks)}"
    res_spec["speedup_vs_mlx_uncached"] = round(res_uncached["wall_s"] / max(1e-6, res_spec["wall_s"]), 3)
    res_spec["speedup_vs_mlx_cached"] = round(res_cached["wall_s"] / max(1e-6, res_spec["wall_s"]), 3)

    for tag, r in (
        ("mlx_uncached", res_uncached),
        ("mlx_prompt_cache", res_cached),
        ("mlx_cache_spec_w4", res_spec),
    ):
        tau_s = f" tau={r['mean_tau']:.2f}" if "mean_tau" in r else ""
        print(
            f"  {tag:18s} | wall={r['wall_s']:6.2f}s | p50={r['p50_ms']:5.0f}ms p95={r['p95_ms']:5.0f}ms | "
            f"prefill_saved={r['prefill_saved_pct']:4.1f}%{tau_s} | metal_peak={r['peak_metal_mb']:.0f}MB rss={r['peak_rss_mb']:.0f}MB"
        )
    print(f"  mlx_prompt_cache  vs uncached = {res_cached['speedup_vs_mlx_uncached']:.2f}x | exact={res_cached['output_exact_vs_uncached']}")
    print(
        f"  mlx_cache_spec_w4 vs uncached = {res_spec['speedup_vs_mlx_uncached']:.2f}x "
        f"(vs cache = {res_spec['speedup_vs_mlx_cached']:.2f}x) | "
        f"exact_vs_unc={res_spec['output_exact_vs_uncached']} exact_vs_cache={res_spec['output_exact_vs_cached']}"
    )
    return {
        "mlx_uncached": res_uncached,
        "mlx_prompt_cache": res_cached,
        "mlx_prompt_cache_spec_w4": res_spec,
    }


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
