#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Join GPU stages to the six serial responses from sglang_qwen_request.py."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path


def profile(run):
    http = [json.loads(line) for line in (run / "requests.jsonl").read_text().splitlines()]
    log = (run / "server.log").read_bytes()
    requests = [entry for entry in http if "response" in entry]
    clocks, passes = [], []
    for line in log.decode().splitlines():
        if line.startswith("AUDIT_GPU "):
            batch, first, last, mask, logits, begin, end = line.split()[1:]
            clocks.append((int(batch), int(first), int(last), int(logits), (float(end) - float(begin)) * 1000))
        elif line.startswith("PREFILL_STAGES "):
            passes.append(json.loads(line.removeprefix("PREFILL_STAGES ")))
    assert len(requests) == 6 and len(clocks) == 25 * len(requests)
    assert not passes or len(passes) == 2 * len(requests)
    trials = []
    for i, request in enumerate(requests):
        waves = clocks[25*i:25*(i+1)]
        assert waves[0][:4] == (2047, 0, 2046, 0)
        assert all(w[:4] == (1, 2047+j, 2047+j, 1) for j, w in enumerate(waves[1:]))
        response = request["response"]
        assert response["usage"] == {"prompt_tokens": 2048, "completion_tokens": 24, "total_tokens": 2072}
        assert response["kontinuum"]["radix_ttl_cached_tokens"] == 0
        trial = dict(warmup=i == 0, wall_ms=request["seconds"] * 1000,
                     prefill_ms=waves[0][4] + waves[1][4], first_output_ms=waves[1][4],
                     decode_ms=sum(w[4] for w in waves[2:]))
        if passes:
            stages, layer_qkv, detail = {}, [], []
            for j, wave in enumerate(passes[2*i:2*i+2]):
                assert wave["rows"] == waves[j][0]
                assert abs(wave["command_ms"] - waves[j][4]) < .01
                intervals = wave["passes"]
                scale = wave["ms_per_tick"]
                ticks = intervals[-1][3] - intervals[0][2]
                assert abs(ticks * scale - waves[j][4]) < max(.5, .005 * waves[j][4])
                assert all(b >= a for _, _, a, b in intervals)
                assert all(right[2] >= left[3] for left, right in zip(intervals, intervals[1:]))
                qkv = []
                for layer, name, begin, end in intervals:
                    elapsed = (end - begin) * scale
                    stages[name] = stages.get(name, 0) + elapsed
                    if name == "qkv":
                        assert layer == len(qkv)
                        qkv.append(elapsed)
                labels = Counter(name for _, name, _, _ in intervals)
                for label in ("norm_att", "qkv", "rope_kv"):
                    assert labels[label] == 24
                for label in ("attention", "out_projection", "gate_up", "down"):
                    assert labels[label] == 23 + j
                assert labels["embed"] == 1 and labels["lm_head"] == j
                assert len(qkv) == 24
                layer_qkv.append(qkv)
                detail.append(dict(rows=wave["rows"], passes=len(intervals), ms_per_tick=scale))
            stages["encoder_gaps"] = trial["prefill_ms"] - sum(stages.values())
            assert stages["encoder_gaps"] >= -.01
            trial.update(stages_ms=stages, layer_qkv_ms=layer_qkv, sampling=detail)
        trials.append(trial)
    return dict(identity=http[0], log_sha256=hashlib.sha256(log).hexdigest(), trials=trials)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runs", type=Path, nargs="+")
    for folder in parser.parse_args().runs:
        print(json.dumps(dict(run=folder.name, **profile(folder)), separators=(",", ":")))
