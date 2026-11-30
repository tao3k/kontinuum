#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Join verified native trial order to its dedicated Metal command-buffer trace."""
import argparse
import json
from pathlib import Path
from statistics import mean


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stdout", type=Path)
    parser.add_argument("trace", type=Path)
    parser.add_argument("--warmup-pairs", type=int, default=0)
    args = parser.parse_args()
    waves = [s.split() for s in args.trace.read_text().splitlines() if s.startswith("AUDIT_GPU ")]
    if len(waves) < 6 or [w[5] for w in waves[:6]] != ["0"] * 3 + ["1"] * 3:
        raise ValueError("missing the three shared prefills and initial choices")
    records = [s for s in args.stdout.read_text().splitlines() if s.startswith("(verified ")]
    pair_count, remainder = divmod(len(records), 4)
    if remainder or not 0 <= args.warmup_pairs < pair_count:
        raise ValueError("invalid pair count or warmup")
    pos = 6
    summaries = []
    for phase, baseline in enumerate(("all", "batched")):
        pairs = []
        for trial in range(pair_count):
            pair = {}
            order = (baseline, "selected") if trial % 2 == 0 else ("selected", baseline)
            for step, arm in enumerate(order):
                ids = "2" if arm == "selected" else "1 2 3"
                record = records[2 * pair_count * phase + 2 * trial + step]
                if record != f'(verified {trial} {arm} ({ids}) #(#f "Q" "S" "R"))':
                    raise ValueError(f"unexpected result {record}")
                sizes = [3] if arm == "batched" else [1] * len(ids.split())
                elapsed = 0.
                for size in sizes:
                    _, batch, first, last, masked, logits, start, end = waves[pos]
                    if (int(batch) != size or first != last or masked != "1" or logits != "1"
                            or not 0 < float(start) < float(end)):
                        raise ValueError(f"unexpected decode wave {waves[pos]}")
                    elapsed += (float(end) - float(start)) * 1000
                    pos += 1
                pair[arm] = elapsed
            pairs.append(pair)
        measured = pairs[args.warmup_pairs:]
        a, b = (mean(p[arm] for p in measured) for arm in (baseline, "selected"))
        summaries.append(dict(baseline=baseline, warmup_pairs=args.warmup_pairs, pairs_ms=pairs,
                              baseline_ms=a, selected_ms=b,
                              saved_ms=a-b, saved_fraction=(a-b)/a))
    if pos != len(waves):
        raise ValueError("unattributed output or device work")
    print(json.dumps(summaries, indent=2))


if __name__ == "__main__":
    main()
