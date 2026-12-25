# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Replay paired qualification records. Optional Qwen2.5 scoring uses Kontinuum's native ABI."""

import argparse
from collections import Counter
from contextlib import ExitStack
import ctypes as C
import hashlib
import json
import math
from pathlib import Path
import platform
import struct
import time


ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / "dev/evidence"
ARCHIVES = {
    "qwen05-mps-prefill-samples.jsonl": "83d5c82bdd498e5e3d3fc83ca6b1f16ac86d1deeb9f00aa5e75687a076271884",
    "qwen05-strict-prefill-samples.json": "250dd23f2158c2796389e6ccc88b3804be9b7dc35671609f0ccac7b2eab64ad5",
}
QUESTIONS = (
    "Were all compared logits bitwise identical? Answer Yes or No.",
    "Did every compared FP32 word match exactly? Answer Yes or No.",
    "Would this run pass an audit requiring zero unequal logits? Answer Yes or No.",
)


def digest(path):
    with path.open("rb") as file:
        return hashlib.file_digest(file, "sha256").hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def summary_verdict(compared, expected, differences):
    """Decide from a trusted count over the full nominated comparison."""
    if (type(compared) is not int or type(differences) is not int
            or compared != expected or expected <= 0 or not 0 <= differences <= compared):
        return None
    return differences == 0


def witness_verdict(witness, steps, width, vocab):
    """An absent, malformed or equal-word witness leaves the decision open."""
    if not isinstance(witness, dict):
        return None
    for field, lo, hi in (("output_step", 1, steps), ("sequence", 0, width - 1),
                          ("vocab_id", 0, vocab - 1)):
        n = witness.get(field)
        if type(n) is not int or not lo <= n <= hi:
            return None
    words = []
    try:
        for field in ("baseline", "mps"):
            word = int(witness[field + "_bits"], 16)
            if struct.pack(">I", word) != struct.pack(">f", witness[field]):
                return None
            words.append(word)
    except (KeyError, ValueError, TypeError, OverflowError, struct.error):
        return None
    return False if words[0] != words[1] else None


def load_pairs():
    for name, expected in ARCHIVES.items():
        require(digest(EVIDENCE / name) == expected, f"Archive digest mismatch: {name}")
    mps_file, strict_file = ARCHIVES
    with (EVIDENCE / mps_file).open() as stream:
        meta, *mps_cases = map(json.loads, stream)
    strict = json.loads((EVIDENCE / strict_file).read_bytes())
    for key in ("weight_sha256", "device", "macOS", "model"):
        require(meta[key] == strict["qualification_environment"][key], key)
    vocab = meta["vocab"]
    by_name = {r["case"]: r for r in strict["cases"]}
    require(len(by_name) == len(strict["cases"]) == 20, "Unexpected strict cases")
    require(len({r["case"] for r in mps_cases}) == len(mps_cases) == 13, "Unexpected MPS cases")
    records = []
    for m in mps_cases:
        name = m["case"]
        s = by_name[name]
        for key in ("prompts", "lengths", "chunk", "prompt_sha256"):
            require(m[key] == s[key], f"{name}: inconsistent {key}")
        width, steps = len(m["lengths"]), m["steps"]
        ids = m["baseline_ids"]
        require(s["same_ids"] is True and ids == s["ids"] == m["free_candidate_ids"]
                == m["forced_candidate_ids"], f"{name}: greedy histories differ")
        require(len(m["prompt_sha256"]) == width and len(ids) == steps
                and all(len(row) == width for row in ids)
                and s["position_count"] == steps * width, f"{name}: position coverage")
        expected = steps * width * vocab
        counts = [step["different"] for step in m["same_history"]]
        require(len(counts) == steps and all(len(row) == width for row in counts)
                and all(type(n) is int and 0 <= n <= vocab for row in counts for n in row),
                f"{name}: invalid per-position counts")
        require(sum(map(sum, counts)) == m["differing_logits"], f"{name}: mismatch total")
        witness = m["first_difference"]
        if witness is not None:
            require(witness_verdict(witness, steps, width, vocab) is False, f"{name}: witness")
            first = next(((t, i) for t, row in enumerate(counts, 1)
                          for i, n in enumerate(row) if n), None)
            require(first == (witness["output_step"], witness["sequence"]),
                    f"{name}: first differing row")
        for source, compared, differences, sample in (
            ("mps", m["compared_logits"], m["differing_logits"], witness),
            ("strict", s["logit_count"], s["differing_logits"], None),
        ):
            yes = summary_verdict(compared, expected, differences)
            require(yes is not None, f"{name}/{source}: incomplete archived comparison")
            records.append(dict(case=name, source=source, words=compared, differences=differences,
                                expected=expected, truth=yes, witness=sample, steps=steps,
                                width=width, vocab=vocab))
    return records


class Reader:
    """Score the two answer tokens at the first assistant position, with fresh KV per call."""

    def __init__(self, args, resources):
        lib = C.CDLL(str(args.library.resolve()))
        p, u, i, s = C.c_void_p, C.c_uint32, C.c_int32, C.c_char_p
        for name, result, *parameters in (
            ("model_load", p, s, s, s, u), ("model_destroy", None, p),
            ("model_kv_block_bytes", u, p), ("model_vocab_size", u, p),
            ("tok_load", p, s), ("tok_destroy", None, p),
            ("tok_encode_into", i, p, s, C.c_size_t, C.POINTER(i), i),
            ("arena_create", p, u, u), ("arena_destroy", None, p),
            ("seq_create", p, p, u), ("seq_release_all", i, p),
            ("engine_create", p, s, p, p, u, u), ("engine_destroy", None, p),
            ("engine_backend_name", s, p), ("batch_ctx_create", p, p, u, u),
            ("batch_ctx_destroy", None, p), ("batch_reset", None, p),
            ("batch_push", i, p, p, u, i, p), ("engine_batch_exec", i, p, p, i, i),
            ("engine_batch_logits_ptr", C.POINTER(C.c_float), p, u),
        ):
            fn = getattr(lib, "kont_" + name)
            fn.argtypes, fn.restype = parameters, result
            setattr(self, name, fn)

        def own(handle, release):
            if not handle:
                raise RuntimeError(f"Failed to acquire resource for {release.__name__}")
            resources.callback(release, handle)
            return handle

        model = own(self.model_load(bytes(args.model), b"gguf", b"auto", 16), self.model_destroy)
        self.tokenizer = own(self.tok_load(bytes(args.tokenizer)), self.tok_destroy)
        self.arena = own(self.arena_create(32, self.model_kv_block_bytes(model)), self.arena_destroy)
        self.engine = own(self.engine_create(args.backend.encode(), model, self.arena, 1, 256), self.engine_destroy)
        self.batch = own(self.batch_ctx_create(model, 1, 256), self.batch_ctx_destroy)
        require(self.engine_backend_name(self.engine).decode() == args.backend, "Backend mismatch")
        require(self.model_vocab_size(model) == 151936, "Unexpected reporter vocabulary")
        specials = {t["content"]: t["id"] for t in json.loads(args.tokenizer.read_bytes())["added_tokens"]}
        self.start, self.end = specials["<|im_start|>"], specials["<|im_end|>"]
        self.yes, self.no = self.encode("Yes"), self.encode("No")
        require(self.yes == [9454] and self.no == [2753], "Unexpected answer token IDs")

    def encode(self, text):
        data = text.encode()
        out = (C.c_int32 * (len(data) + 1))()
        length = self.tok_encode_into(self.tokenizer, data, len(data), out, len(out))
        if not 0 < length <= len(out):
            raise ValueError("Invalid tokenized length")
        return list(out[:length])

    def score(self, text):
        begin = time.perf_counter()
        tokens = ([self.start] + self.encode("user\n" + text) + [self.end]
                  + self.encode("\n") + [self.start] + self.encode("assistant\n"))
        require(len(tokens) <= 256, "Prompt exceeds the sequence capacity")
        sequence = self.seq_create(self.arena, 16)
        if not sequence:
            raise RuntimeError("Sequence allocation failed")
        try:
            for pos, token in enumerate(tokens):
                self.batch_reset(self.batch)
                if self.batch_push(self.batch, sequence, pos, token, None) != 0:
                    raise RuntimeError("Batch admission failed")
                if self.engine_batch_exec(self.engine, self.batch, 1, int(pos + 1 == len(tokens))) != 1:
                    raise RuntimeError("Native forward pass failed")
            row = self.engine_batch_logits_ptr(self.engine, 0)
            if not row:
                raise RuntimeError("Missing output row")
            margin = float(row[self.yes[0]]) - float(row[self.no[0]])
            if not math.isfinite(margin) or margin == 0:
                raise ValueError(f"Indeterminate Yes/No margin {margin}")
        finally:
            self.seq_release_all(sequence)
        return dict(yes=margin > 0, margin=margin, tokens=len(tokens),
                    seconds=round(time.perf_counter() - begin, 6))


def run(records, reader):
    groups = {}
    for row in records:
        groups.setdefault(row["case"], Counter())[row["truth"]] += 1
    ceiling = sum(max(group.values()) for group in groups.values())
    cache, scores, results = {}, [], []
    totals, used = {}, {}

    def score(prompt):
        if prompt not in cache:
            result = reader.score(prompt)
            cache[prompt] = len(scores)
            scores.append(dict(prompt=prompt, **result))
        return cache[prompt]

    for row in records:
        truth = row["truth"]
        verdicts = {}

        def record(policy, yes, calls=(), summaries=0, witnesses=0):
            counts = totals.setdefault(policy, Counter(correct=0, false_admit=0,
                                       false_reject=0, unknown=0))
            if yes is None:
                counts["unknown"] += 1
            elif yes == truth:
                counts["correct"] += 1
            elif yes:
                counts["false_admit"] += 1
            else:
                counts["false_reject"] += 1
            counts.update(summary_reads=summaries, witness_reads=witnesses,
                          model_calls=len(calls), input_tokens=sum(scores[i]["tokens"] for i in calls))
            used.setdefault(policy, set()).update(calls)
            verdicts[policy] = yes

        record("always_pass", True)
        direct = summary_verdict(row["words"], row["expected"], row["differences"])
        record("complete_summary", direct, summaries=1)
        witness = witness_verdict(row["witness"], row["steps"], row["width"], row["vocab"])
        record("witness_only", witness, witnesses=1)
        record("witness_then_summary", witness if witness is not None else direct,
               witnesses=1, summaries=int(witness is None))
        result = dict(case=row["case"], source=row["source"], compared=row["words"],
                      differences=row["differences"], truth=truth, verdicts=verdicts)
        if reader:
            common = f"Greedy tokens matched. Compared logits: {row['words']}.\n"
            blind = [score(common + q) for q in QUESTIONS]
            disclosed = score(common + f"Differing logits: {row['differences']}.\n" + QUESTIONS[0])
            record("blind_one", scores[blind[0]]["yes"], blind[:1])
            record("blind_vote", sum(scores[i]["yes"] for i in blind) >= 2, blind)
            record("count_reader", scores[disclosed]["yes"], [disclosed], summaries=1)
            result.update(blind_scores=blind, count_score=disclosed)
        results.append(result)
    for policy, counts in totals.items():
        ids = sorted(used[policy])
        counts["distinct_calls"] = len(ids)
        counts["distinct_tokens"] = sum(scores[i]["tokens"] for i in ids)
        counts["distinct_score_seconds"] = round(sum(scores[i]["seconds"] for i in ids), 6)
    if reader:
        for policy in ("blind_one", "blind_vote"):
            require(totals[policy]["correct"] <= ceiling, "Paired upper bound violated")
    return dict(pairs=len(groups), split_pairs=sum(len(g) == 2 for g in groups.values()),
                paired_ceiling=ceiling, policies=totals, scores=scores, cases=results)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--score", action="store_true", help="Run the native Qwen answer policies")
    parser.add_argument("--backend", default="cpu")
    parser.add_argument("--library", type=Path, default=ROOT / ".cache/choice-prefix/native/runtime/libkontinuum_substrate.dylib")
    parser.add_argument("--model", type=Path, default=ROOT / ".cache/models/qwen25-0.5b-q8_0.gguf")
    parser.add_argument("--tokenizer", type=Path, default=ROOT / ".cache/models/Qwen2.5-0.5B-Instruct/tokenizer.json")
    parser.add_argument("--output", type=Path, help="Write all prompts, scores and case decisions as JSON")
    args = parser.parse_args()
    start = time.perf_counter()
    records = load_pairs()
    archive_seconds = time.perf_counter() - start
    inputs = dict(archives=ARCHIVES, harness_sha256=digest(Path(__file__)),
                  python=platform.python_version(), host=platform.platform())
    with ExitStack() as resources:
        reader = None
        if args.score:
            inputs.update(backend=args.backend, library_sha256=digest(args.library),
                          model_sha256=digest(args.model), tokenizer_sha256=digest(args.tokenizer))
            reader = Reader(args, resources)
        report = run(records, reader)
    report.update(inputs=inputs, archive_load_seconds=round(archive_seconds, 6),
                  campaign_seconds=round(time.perf_counter() - start, 6))
    if args.output:
        args.output.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps({k: v for k, v in report.items() if k not in ("scores", "cases")}, indent=2))


if __name__ == "__main__":
    main()
