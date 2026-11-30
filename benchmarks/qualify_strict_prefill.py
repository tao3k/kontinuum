# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Check a candidate default against an independent original FP16 Metal runtime."""
import argparse
import hashlib
import json
import os
import platform
from pathlib import Path

import numpy as np

from qualify_mps_prefill import CASES, Engine, compare, fingerprint, prefill_waves

GRID = CASES + [
    ("mixed-64-b4", ("english", "chinese", "code", "red"), (17, 17, 17, 17), 64),
    ("mixed-ragged-b3", ("english", "chinese", "code"), (64, 128, 257), 128),
    ("no-prefix", ("red",), (1,), 2048),
    *((f"prefix-{n}", ("english",), (n + 1,), 2048) for n in (63, 64, 65, 2048)),
]


LONG_GRID = [
    ("4096-chunk8192", ("red",), (4096,), 8192),
    ("8000-chunk8192", ("red",), (8000,), 8192),
    ("8000-chunk2048", ("red",), (8000,), 2048),
    ("prefix-2049", ("code",), (2050,), 8192),
    ("prefix-8192", ("english",), (8193,), 8192),
]

PROJECTION_GRID = [
    # The final prompt token runs with logits. Length n+1 places exactly n
    # rows in the projection wave and exercises both sides of the layout switch.
    *((f"paired-prefix-{n}", ("code",), (n + 1,), 8192)
      for n in (1023, 1024, 2046, 2047, 2048, 2049)),
    ("mixed-paired-1024", ("english", "chinese"), (513, 513), 2048),
    ("mixed-gate-2047", ("english", "chinese"), (1024, 1025), 2048),
    ("2048-serving-input", ("red",), (2048,), 2048),
]


def measure_mma(reference, candidate, case):
    name, bank, lengths, chunk = case
    prompts = [reference.prompt(bank[0], lengths[0])]
    if prompts[0] != [2518] * lengths[0]:
        raise ValueError("serving prompt differs")
    original = reference.generate(prompts, chunk, True, 24)
    fast = candidate.generate(prompts, chunk, True, 24)
    if fast["tile_calls"] or fast["mps_calls"]:
        raise ValueError("expected the Metal MMA path")
    ids = [step[0] for step in fast["ids"]]
    reference_ids = [step[0] for step in original["ids"]]
    same_history = fast if ids == reference_ids else candidate.generate(
        prompts, chunk, True, 24, teacher=original["ids"])
    for arm in (original, fast, same_history):
        if [s.argmax(axis=1).tolist() for s in arm["scores"]] != arm["ids"]:
            raise ValueError("captured logits disagree with native greedy IDs")
    deltas = compare(original, same_history)
    return dict(case=name, n=lengths[0], ch=chunk, ids=ids, reference_ids=reference_ids,
                matching_ids=sum(a == b for a, b in zip(ids, reference_ids, strict=True)),
                logit_count=len(ids) * candidate.vocab, first_step_different=deltas[0]["different"][0],
                differing_logits=sum(d["different"][0] for d in deltas),
                max_abs=max(d["max_abs"][0] for d in deltas),
                max_ulp=max(d["max_ulp"][0] for d in deltas),
                prefill_ms=fast["prefill_ms"], decode_ms=fast["decode_ms"])


def run(reference, candidate, case):
    name, bank, lengths, chunk = case
    prompts = [reference.prompt(f, n) for f, n in zip(bank, lengths, strict=True)]
    if name == "2048-serving-input" and prompts[0] != [2518] * 2048:
        raise ValueError("serving prompt differs")
    mixed = name.startswith("mixed-")
    rows = [len(wave) for wave in prefill_waves(prompts, chunk, mixed)]
    original = reference.generate(prompts, chunk, True, 24, mixed_prefill=mixed)
    current = candidate.generate(prompts, chunk, True, 24, mixed_prefill=mixed)
    diffs = compare(original, current)
    steps = len(original["ids"])
    expected_tiles = sum(64 <= b <= 8192 for b in rows) * (23 * 7 + 3)
    long_waves = sum(1024 <= b <= 2048 for b in rows)
    if candidate.kv_only_count:
        expected_tiles -= long_waves
        if current["kv_only_layers"] != long_waves:
            raise ValueError(f"{name} expected {long_waves} final K/V-only layers")
    fused_layers = 23 * rows.count(2047) if candidate.gate_packs else 0
    if current["gate_packs"] != fused_layers:
        raise ValueError(f"{name} expected {fused_layers} packed weight dispatches")
    expected_tiles -= fused_layers
    actual_dispatch = (original["tile_calls"], current["tile_calls"],
                       original["mps_calls"], current["mps_calls"])
    if actual_dispatch != (0, expected_tiles, 0, 0):
        raise ValueError(f"{name} dispatch counts {actual_dispatch}, expected {expected_tiles} tiles")
    if candidate.paired_tiles:
        # The earlier two-layout candidate also remapped down on 23 full layers.
        expected_paired = long_waves * (24 * 2 + (0 if candidate.kv_only_count else 23))
        if current["paired_tiles"] != expected_paired:
            raise ValueError(f"{name} observed {current['paired_tiles']} paired tiles, expected {expected_paired}")
    if candidate.gate_tiles:
        expected_gate_tiles = 2 * 23 * rows.count(2047) - fused_layers
        if current["gate_tiles"] != expected_gate_tiles:
            raise ValueError(f"{name} expected {expected_gate_tiles} gate/up tiles, got {current['gate_tiles']}")
    ids_match = original["ids"] == current["ids"]
    for arm in (original, current):
        if any(s.argmax(axis=1).tolist() != ids for s, ids in zip(arm["scores"], arm["ids"], strict=True)):
            raise ValueError(f"{name} greedy IDs differ from captured logits")
    count = sum(sum(step["different"]) for step in diffs)
    return dict(case=name, prompts=bank, lengths=list(map(len, prompts)), chunk=chunk,
                prompt_sha256=[fingerprint(np.asarray(p, dtype="<i4").tobytes()) for p in prompts],
                mixed_prefill=mixed, position_count=steps * len(prompts), logit_count=steps * len(prompts) * reference.vocab,
                differing_logits=count, max_ulp=max(max(step["max_ulp"]) for step in diffs),
                same_ids=ids_match, ids=original["ids"], tile_dispatches=expected_tiles,
                gate_up_pack_dispatches=current["gate_packs"] if candidate.gate_packs else None,
                gate_up_tile_dispatches=current["gate_tiles"] if candidate.gate_tiles else None,
                paired_tile_dispatches=current["paired_tiles"] if candidate.paired_tiles else None,
                kv_only_layers=current["kv_only_layers"] if candidate.kv_only_count else None,
                times_ms={k: [a[k] for a in (original, current)] for k in ("prefill_ms", "decode_ms")})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--weights", type=Path, default=Path(".cache/models/Qwen2.5-0.5B-Instruct"))
    groups = parser.add_mutually_exclusive_group()
    groups.add_argument("--long", action="store_true", help="Check long prefill waves up to 8192 rows")
    groups.add_argument("--projection", action="store_true", help="Check long projection boundaries and final-layer dispatch counts")
    groups.add_argument("--mma-serving", action="store_true",
                        help="Measure alternate MMA logits on the four HTTP workloads against the original model")
    args = parser.parse_args()
    if args.reference.samefile(args.candidate):
        parser.error("provide independent reference and candidate builds")
    if args.mma_serving != (os.getenv("KONTINUUM_MMA_PREFILL") == "1"):
        parser.error("set KONTINUUM_MMA_PREFILL=1 only for --mma-serving")
    with args.output.open("x") as out:
        geometry = dict(max_rows=8192, max_seq_len=8224) if args.long or args.mma_serving or args.projection else {}
        reference = Engine(args.reference, args.weights, **geometry)
        candidate = Engine(args.candidate, args.weights, **geometry)
        try:
            with (args.weights / "model.safetensors").open("rb") as f:
                model_hash = hashlib.file_digest(f, "sha256").hexdigest()
            print(json.dumps(dict(model=args.weights.name, weight_sha256=model_hash,
                                  device=candidate.metal_device_name().decode(), macOS=platform.mac_ver()[0],
                                  probe_sha256=[fingerprint(p.read_bytes()) for p in (args.reference, args.candidate)],
                                  timing="single serial run per arm; GPU command-buffer timestamps")),
                  file=out, flush=True)
            if args.mma_serving:
                workloads = [case for case in GRID if case[0] == "2048-serving-input"] + LONG_GRID[:3]
                for case in workloads:
                    print(json.dumps(measure_mma(reference, candidate, case)), file=out, flush=True)
                return
            if args.projection and not (candidate.paired_tiles or candidate.kv_only_count):
                raise ValueError("the projection suite requires a probe with long-projection counters")
            for case in (PROJECTION_GRID if args.projection else LONG_GRID if args.long else GRID):
                row = run(reference, candidate, case)
                print(json.dumps(row, separators=(",", ":")), file=out, flush=True)
                print(row["case"], row["differing_logits"], row["same_ids"], row["times_ms"], flush=True)
                if row["differing_logits"] or not row["same_ids"]:
                    raise ValueError("strict prefill regression")
        finally:
            reference.close()
            candidate.close()


if __name__ == "__main__":
    main()
