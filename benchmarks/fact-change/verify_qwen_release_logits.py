#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Read the completed Metal logits from the current Qwen release dylib."""
import argparse
import ctypes as C
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from qualify_mps_prefill import Engine
from sglang_qwen_request import digest


def make_reader(metal, output):
    # Compile just the frozen private context declaration and a const getter.
    # All forward, allocation and argmax symbols come from the release library.
    source = (metal / "kontinuum_metal_exec.m").read_text()
    layout = re.search(r"^struct kont_metal_ctx \{.*?^\};", source, re.M | re.S)
    if layout is None:
        raise ValueError("Missing Metal context declaration")
    unit = output / "read_logits.m"
    unit.write_text('#include "kontinuum_metal_internal.h"\n#import <os/lock.h>\n'
                    + layout[0] + '''
const float *completed_logits(const kont_metal_ctx_t *ctx) {
    return ctx->buf_logits.contents;
}
''')
    library = output / "read_logits.dylib"
    subprocess.run(["/usr/bin/cc", "-O2", "-fobjc-arc", "-dynamiclib", "-DKONT_ENABLE_METAL",
                    "-I" + str(metal), "-I" + str(Path("csrc").resolve()), unit, "-o", library,
                    "-framework", "Metal", "-framework", "Foundation"], check=True)
    return library


def capture(library, weights, output, reader=None):
    e = Engine(library, weights, max_seq_len=4096, arena_blocks=256, native_only=reader is not None)
    seq = e.seq_create(e.arena, e.blocks_per_seq)
    try:
        if not seq or e.vocab != 151936 or e.prompt("red", 2048) != [2518] * 2048:
            raise ValueError("Unexpected serving geometry or prompt")
        if reader is None:
            read = e.probe_logits
        else:
            read = C.CDLL(str(reader.resolve())).completed_logits
            read.argtypes, read.restype = [C.c_void_p], C.POINTER(C.c_float)
        e.forward([(seq, pos, 2518) for pos in range(2047)], True, False)
        token = 2518
        scores, ids = [], []
        for pos in range(2047, 2071):
            e.forward([(seq, pos, token)], True, True)
            row = np.ctypeslib.as_array(read(e.metal), (e.vocab,)).copy()
            token = e.batch_result_token(e.batch, 0)
            if not np.isfinite(row).all() or int(np.argmax(row)) != token:
                raise ValueError("Invalid logits or native argmax")
            scores.append(row)
            ids.append(token)
        np.save(output / "scores.npy", scores)
        (output / "ids.json").write_text(json.dumps(ids))
    finally:
        if seq:
            e.seq_release_all(seq)
        e.close()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "_capture":
        capture(*(Path(s) for s in sys.argv[2:]))
        sys.exit()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("reference_probe", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--metal-source", type=Path, default=Path("csrc/metal"))
    args = parser.parse_args()
    weights = Path(".cache/models/Qwen2.5-0.5B-Instruct")
    manifest = json.loads((args.bundle / "manifest.json").read_text())
    args.output.mkdir(parents=True, exist_ok=False)
    results = {}
    for arm in ("reference", "current"):
        out = args.output / arm
        out.mkdir()
        if arm == "reference":
            lib = args.reference_probe
            reader = []
        else:
            name = "libkontinuum_substrate.dylib"
            lib = args.bundle / name
            if digest(lib) != manifest["files"][name]:
                raise ValueError(f"Corrupt {arm} release library")
            reader = [make_reader(args.metal_source, out)]
        subprocess.run([sys.executable, __file__, "_capture", lib, weights, out, *reader], check=True)
        logits = np.load(out / "scores.npy").view(np.uint32)
        ids = json.loads((out / "ids.json").read_text())
        if arm == "reference":
            reference, ref_ids = logits, ids
        if (logits.shape != (24, 151936) or not np.array_equal(logits, reference)
                or ids != ref_ids or ids != manifest["token_ids"]):
            raise ValueError(f"{arm} differs from the full-vocabulary reference")
        results[arm] = dict(sha256=digest(lib), logits_sha256=hashlib.sha256(logits.tobytes()).hexdigest(),
                            words=logits.size, unequal_words=0, max_ulp=0, token_ids=ids)
    (args.output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
