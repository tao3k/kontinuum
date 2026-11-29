# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Compare Kontinuum FP16 prefill routes on independent KV state, using the logits probe."""

import argparse
import ctypes as C
import hashlib
import json
from pathlib import Path
import platform
from statistics import mean

import numpy as np


TEXT = {
    "red": (" red", ""),
    "english": (" The weather station records one sea-level reading every hour.",
                "\nSummarize the measurements in plain English."),
    "chinese": (" 甲的预算是三百元，乙的预算是两百元。这次报价更新只涉及一项。",
                "\n哪一个报价需要重新选择？"),
    "code": ("\ndef update(values, key, delta):\n    values[key] += delta\n    return values[key]\n",
             "\n# Explain the return value.\n"),
}
MIX = ("english", "chinese", "code", "red")
LITERAL = {
    "weather-question": "At noon the west station recorded 17.5 C; the east station recorded 15 C. "
                        "At midnight both recorded 9 C. Which station had the larger drop and by how much?",
    "报价": "甲的预算是三百元，乙的预算是两百元。报价 Q 从一百八十元涨到了二百四十元。"
          "还有一个一百九十元的备用报价。请说明谁应该更改选择，以及为什么。",
    "python-question": "def count(items):\n    result = {}\n    for key in items:\n"
                       "        result[key] = result.get(key, 0) + 1\n    return result\n"
                       "# What does count(['a', 'b', 'a']) return?",
}
# (case, bank, tokens per independent sequence, maximum rows in a prefill call).
CASES = [
    ("below-threshold", MIX[:1], (24,), 2048),
    ("below-threshold-b4", MIX, (24,) * 4, 2048),
    ("threshold", MIX[:1], (25,), 2048),
    ("above-threshold", ("chinese",), (26,), 2048),
    ("128-b1", MIX[:1], (128,), 2048),
    ("128-b2", MIX[:2], (128,) * 2, 2048),
    ("128-b4", MIX, (128,) * 4, 2048),
    ("512-chunk64", ("code",), (512,), 64),
    ("ragged-b4", MIX, (65, 128, 257, 512), 64),
    ("long-small-chunks", ("red",), (512,), 23),
    ("2048-serving-input", ("red",), (2048,), 2048),
    ("2048-b2", MIX[:2], (2048,) * 2, 2048),
    ("literal-b3", tuple(LITERAL), (None,) * 3, 2048),
]


def fingerprint(data):
    return hashlib.sha256(data).hexdigest()


def prefill_waves(prompts, chunk, mixed):
    if mixed:
        wave = []
        for pos in range(max(map(len, prompts)) - 1):
            for i, prompt in enumerate(prompts):
                if pos < len(prompt) - 1:
                    wave.append((i, pos))
                    if len(wave) == chunk:
                        yield wave
                        wave = []
        if wave:
            yield wave
    else:
        for start in range(0, max(map(len, prompts)) - 1, chunk):
            for i, prompt in enumerate(prompts):
                stop = min(start + chunk, len(prompt) - 1)
                if start < stop:
                    yield [(i, pos) for pos in range(start, stop)]


class Engine:
    def __init__(self, library, weights, max_rows=2048, max_seq_len=2112, *,
                 native_only=False, arena_blocks=None):
        self.lib = C.CDLL(str(library.resolve()))
        p, u, i, s = C.c_void_p, C.c_uint32, C.c_int32, C.c_char_p
        signatures = {
            "model_load_hf_dir": (p, s, u), "model_destroy": (None, p),
            "model_vocab_size": (u, p), "model_weight_dtype": (u, p),
            "model_kv_block_bytes": (u, p), "arena_create": (p, u, u),
            "arena_live_blocks": (u, p), "arena_destroy": (None, p),
            "seq_create": (p, p, u), "seq_release_all": (i, p),
            "metal_ctx_create": (p, p, p, u, u), "metal_ctx_destroy": (None, p),
            "batch_ctx_create": (p, p, u, u), "batch_ctx_destroy": (None, p),
            "batch_reset": (None, p), "batch_push": (i, p, p, u, i, p),
            "metal_batch_exec_ex": (i, p, p, i, i), "batch_result_token": (i, p, u),
            "tok_load": (p, s), "tok_destroy": (None, p), "tok_encode_buf_len": (i, p, s),
            "tok_encode_buf_at": (i, p, i), "tok_eos_id": (i, p), "metal_device_name": (s,),
        }
        if not native_only:
            signatures.update(probe_mps_count=(u,), probe_gpu_ms=(C.c_double,),
                              probe_logits=(C.POINTER(C.c_float), p))
        for name, (result, *args) in signatures.items():
            fn = getattr(self.lib, "kont_" + name)
            fn.argtypes, fn.restype = args, result
            setattr(self, name, fn)
        self.tile_count = getattr(self.lib, "kont_probe_tile_count", None)
        if self.tile_count:
            self.tile_count.argtypes, self.tile_count.restype = [], u
        self.gate_packs = getattr(self.lib, "kont_probe_gate_packs", None)
        if self.gate_packs:
            self.gate_packs.argtypes, self.gate_packs.restype = [], u
        self.gate_tiles = getattr(self.lib, "kont_probe_gate_tiles", None)
        if self.gate_tiles:
            self.gate_tiles.argtypes, self.gate_tiles.restype = [], u
        self.paired_tiles = getattr(self.lib, "kont_probe_paired_tiles", None)
        if self.paired_tiles:
            self.paired_tiles.argtypes, self.paired_tiles.restype = [], u
        self.kv_only_count = getattr(self.lib, "kont_probe_kv_only_count", None)
        if self.kv_only_count:
            self.kv_only_count.argtypes, self.kv_only_count.restype = [], u
        skips_tail = getattr(self.lib, "kont_probe_mps_skips_tail", None)
        self.mps_projections_per_wave = 7 * 24 - (4 if skips_tail and skips_tail() else 0)
        self.model = self.model_load_hf_dir(bytes(weights), 16)
        self.tokenizer = self.tok_load(bytes(weights / "tokenizer.json"))
        if not self.model or not self.tokenizer or self.model_weight_dtype(self.model) != 1:
            raise RuntimeError("expected the unquantized checkpoint loaded into FP16")
        self.vocab = self.model_vocab_size(self.model)
        self.blocks_per_seq = (max_seq_len + 15) // 16
        capacity = max(544, self.blocks_per_seq) if arena_blocks is None else arena_blocks
        self.arena = self.arena_create(capacity, self.model_kv_block_bytes(self.model))
        self.metal = self.metal_ctx_create(self.model, self.arena, max_rows, max_seq_len)
        self.batch = self.batch_ctx_create(self.model, max_rows, max_seq_len)
        if not all((self.arena, self.metal, self.batch)):
            raise RuntimeError("unable to create Metal execution context")

    def close(self):
        self.batch_ctx_destroy(self.batch)
        self.metal_ctx_destroy(self.metal)
        self.arena_destroy(self.arena)
        self.model_destroy(self.model)
        self.tok_destroy(self.tokenizer)

    def encode(self, text):
        n = self.tok_encode_buf_len(self.tokenizer, text.encode())
        if n < 0:
            raise ValueError("tokenization failed")
        return [self.tok_encode_buf_at(self.tokenizer, i) for i in range(n)]

    def prompt(self, family, size):
        if size is None:
            return self.encode(LITERAL[family])
        body, suffix = TEXT[family]
        # Use token IDs so every shape is exact. Keep the question at the end.
        ids, tail = self.encode(body), self.encode(suffix) if suffix else []
        if len(tail) > size:
            raise ValueError("prompt suffix exceeds requested size")
        return (ids * (1 + size // len(ids)))[:size - len(tail)] + tail

    def forward(self, rows, det, logits):
        self.batch_reset(self.batch)
        for i, (seq, pos, token) in enumerate(rows):
            if self.batch_push(self.batch, seq, pos, token, None) != i:
                raise RuntimeError("invalid Metal batch")
        if self.metal_batch_exec_ex(self.metal, self.batch, det, logits) != len(rows):
            raise RuntimeError("Metal forward failed")

    def wave(self, rows, det, logits):
        self.forward(rows, det, logits)
        elapsed = self.probe_gpu_ms()
        if not elapsed > 0:
            raise RuntimeError("missing device timestamps")
        return elapsed, self.probe_mps_count()

    def generate(self, prompts, chunk, det, steps, teacher=None, mixed_prefill=False):
        seqs = [self.seq_create(self.arena, self.blocks_per_seq) for _ in prompts]
        try:
            prefill = decode = 0.
            mps_calls = tile_calls = gate_packs = gate_tiles = paired_tiles = kv_only_layers = 0
            ids, scores = [], []
            for wave in prefill_waves(prompts, chunk, mixed_prefill):
                dt, calls = self.wave([(seqs[i], pos, prompts[i][pos]) for i, pos in wave],
                                      det, False)
                prefill += dt
                mps_calls += calls
                tile_calls += self.tile_count() if self.tile_count else 0
                gate_packs += self.gate_packs() if self.gate_packs else 0
                gate_tiles += self.gate_tiles() if self.gate_tiles else 0
                paired_tiles += self.paired_tiles() if self.paired_tiles else 0
                kv_only_layers += self.kv_only_count() if self.kv_only_count else 0
            inputs = [p[-1] for p in prompts]
            for step in range(steps):
                rows = [(seq, len(p) - 1 + step, t) for seq, p, t in zip(seqs, prompts, inputs)]
                dt, calls = self.wave(rows, True, True)
                if calls or (self.tile_count and self.tile_count()):
                    raise RuntimeError("prefill route entered the fixed decode path")
                if step == 0:
                    prefill += dt
                else:
                    decode += dt
                chosen = [self.batch_result_token(self.batch, i) for i in range(len(rows))]
                ids.append(chosen)
                view = np.ctypeslib.as_array(self.probe_logits(self.metal), (len(rows) * self.vocab,))
                scores.append(view.reshape(len(rows), self.vocab).copy())
                inputs = chosen if teacher is None else teacher[step]
            return dict(prefill_ms=prefill, decode_ms=decode, mps_calls=mps_calls,
                        tile_calls=tile_calls, paired_tiles=paired_tiles, gate_tiles=gate_tiles, gate_packs=gate_packs,
                        kv_only_layers=kv_only_layers, ids=ids, scores=scores)
        finally:
            for seq in seqs:
                self.seq_release_all(seq)
            if self.arena_live_blocks(self.arena):
                raise RuntimeError("KV blocks retained between arms")


def ordered_bits(bits):
    # Monotonic IEEE-754 rank with the two signed zeroes at the same rank.
    magnitude = (bits & 0x7fffffff).astype(np.int64)
    return np.where(bits >> 31, -magnitude, magnitude)


def compare(reference, candidate):
    per_step = []
    for a, b in zip(reference["scores"], candidate["scores"], strict=True):
        if not np.isfinite(a).all() or not np.isfinite(b).all():
            raise ValueError("nonfinite logits")
        aw, bw = a.view(np.uint32), b.view(np.uint32)
        mismatch = aw != bw
        ulp = np.abs(ordered_bits(aw) - ordered_bits(bw))
        per_step.append(dict(different=mismatch.sum(axis=1).tolist(),
                             max_ulp=ulp.max(axis=1).tolist(),
                             max_abs=np.abs(a - b).max(axis=1).tolist()))
    return per_step


def first_difference(reference, candidate):
    for t, (a, b) in enumerate(zip(reference["scores"], candidate["scores"], strict=True)):
        aw, bw = a.view(np.uint32), b.view(np.uint32)
        mismatch = np.argwhere(aw != bw)
        if len(mismatch):
            i, v = map(int, mismatch[0])
            return dict(output_step=t + 1, sequence=i, vocab_id=v,
                        baseline=float(a[i, v]), mps=float(b[i, v]),
                        baseline_bits=f"0x{aw[i, v]:08x}", mps_bits=f"0x{bw[i, v]:08x}")
    return None


def qualify(engine, case):
    name, bank, sizes, chunk = case
    prompts = [engine.prompt(f, n) for f, n in zip(bank, sizes, strict=True)]
    sizes = tuple(map(len, prompts))
    if name == "2048-serving-input" and prompts[0] != [2518] * 2048:
        raise ValueError("formal benchmark prompt differs")
    # Populate the per-shape pipeline cache before AB/BA measured passes.
    for det in (True, False):
        engine.generate(prompts, chunk, det, 1)
    ref = engine.generate(prompts, chunk, True, 24)
    cand = engine.generate(prompts, chunk, False, 24, ref["ids"])
    diffs = compare(ref, cand)
    expected_calls = engine.mps_projections_per_wave * sum(
        min(chunk, n - 1 - offset) >= 24 for n in sizes for offset in range(0, n - 1, chunk))
    if ref["mps_calls"] != 0 or cand["mps_calls"] != expected_calls:
        raise ValueError(f"unexpected MPS dispatch count for {name}")
    # In reverse order run the candidate freely to check the actual greedy trajectory.
    free = engine.generate(prompts, chunk, False, 24)
    ref2 = engine.generate(prompts, chunk, True, 24)
    if (ref2["ids"] != ref["ids"] or free["mps_calls"] != expected_calls
            or any(x.tobytes() != y.tobytes() for x, y in zip(ref["scores"], ref2["scores"]))):
        raise ValueError(f"unstable reference or dispatch for {name}")
    if cand["ids"] == ref["ids"] and free["ids"] != cand["ids"]:
        raise ValueError("greedy replay differs with identical history")
    count = sum(sum(step["different"]) for step in diffs)
    if not expected_calls and (count or free["ids"] != ref["ids"]):
        raise ValueError("same-kernel negative control failed")
    for result in (ref, cand, free):
        if any(s.argmax(axis=1).tolist() != ids for s, ids in zip(result["scores"], result["ids"], strict=True)):
            raise ValueError("captured logits disagree with the native greedy tokens")

    def times(results):
        return [{k: r[k] for k in ("prefill_ms", "decode_ms", "mps_calls")} for r in results]
    return dict(case=name, prompts=list(bank), lengths=list(sizes), chunk=chunk, steps=24,
                prompt_sha256=[fingerprint(np.asarray(p, dtype="<i4").tobytes()) for p in prompts],
                baseline=times((ref, ref2)), candidate=times((cand, free)),
                baseline_ids=ref["ids"], forced_candidate_ids=cand["ids"], free_candidate_ids=free["ids"],
                differing_logits=count, compared_logits=24 * len(bank) * engine.vocab,
                first_difference=first_difference(ref, cand), same_history=diffs)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--weights", type=Path, default=Path(".cache/models/Qwen2.5-0.5B-Instruct"))
    parser.add_argument("--case", action="append", choices=[c[0] for c in CASES],
                        help="Run a specific workload; repeat to select several")
    args = parser.parse_args()
    with args.output.open("x") as output:
        engine = Engine(args.library, args.weights)
        try:
            with (args.weights / "model.safetensors").open("rb") as weights_file:
                sha = hashlib.file_digest(weights_file, "sha256").hexdigest()
            print(json.dumps(dict(model=args.weights.name, weight_sha256=sha, vocab=engine.vocab,
                                  eos=engine.tok_eos_id(engine.tokenizer), macOS=platform.mac_ver()[0],
                                  device=engine.metal_device_name().decode(),
                                  probe_sha256=fingerprint(args.library.read_bytes()))), file=output, flush=True)
            for case in CASES:
                if args.case and case[0] not in args.case:
                    continue
                row = qualify(engine, case)
                print(json.dumps(row, separators=(",", ":")), file=output, flush=True)
                print(row["case"], row["differing_logits"], "/",
                      row["compared_logits"], "different;",
                      round(mean(x["prefill_ms"] for x in row["baseline"]), 2), "->",
                      round(mean(x["prefill_ms"] for x in row["candidate"]), 2), "GPU ms", flush=True)
        finally:
            engine.close()
