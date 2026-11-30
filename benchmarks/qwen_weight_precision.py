# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Audit BF16-to-FP16 conversion for the dense Qwen checkpoint loaded by Kontinuum."""
import argparse
import ctypes
import hashlib
import json
import math
import struct
from pathlib import Path

import numpy as np


def inspect(weights, library=None):
    with weights.open("rb") as source:
        header_size, = struct.unpack("<Q", source.read(8))
        tensors = json.loads(source.read(header_size))
        source.seek(0)
        digest = hashlib.file_digest(source, "sha256").hexdigest()

    counts = np.zeros(1 << 16, dtype=np.int64)
    matrices = vectors = vector_coefficients = 0
    for name, tensor in tensors.items():
        if name == "__metadata__":
            continue
        if tensor["dtype"] != "BF16":
            raise ValueError(f"expected BF16 in {name}")
        shape = tensor["shape"]
        if len(shape) == 1 and (name.endswith("norm.weight") or name.endswith(".bias")):
            vectors += 1
            vector_coefficients += shape[0]
            continue
        if len(shape) != 2 or not name.endswith(".weight"):
            raise ValueError(f"unrecognized tensor {name}")
        matrices += 1
        offset, end = tensor["data_offsets"]
        elements = math.prod(shape)
        if end - offset != 2 * elements:
            raise ValueError(f"inconsistent size for {name}")
        words = np.memmap(weights, dtype="<u2", mode="r", offset=8 + header_size + offset,
                          shape=(elements,))
        # Count the stored values a chunk at a time. Convert each distinct bit pattern once.
        block = 1 << 18
        for start in range(0, elements, block):
            counts += np.bincount(words[start:start + block], minlength=len(counts))
        del words
    used = np.flatnonzero(counts)
    original = (used.astype(np.uint32) << 16).view(np.float32)
    half = original.astype(np.float16)
    if library is not None:
        pack = ctypes.CDLL(str(library.resolve())).kont_pack_f16
        pack.argtypes, pack.restype = [ctypes.c_float], ctypes.c_uint16
        native_half = np.fromiter((pack(value) for value in original), dtype=np.uint16)
        if not np.array_equal(native_half, half.view(np.uint16)):
            raise ValueError("native packing and NumPy disagree on stored matrix values")
    expanded = half.astype(np.float32)
    if not np.isfinite(original).all() or not np.isfinite(expanded).all():
        raise ValueError("nonfinite coefficients before or after conversion")
    frequencies = counts[used]
    return dict(weight_sha256=digest, matrices=matrices, vectors=vectors,
                distinct_matrix_patterns=len(used), checked_native_pack=library is not None,
                matrix_coefficients=int(frequencies.sum()), vector_coefficients=vector_coefficients,
                different_after_bf16_to_f16=int(frequencies[original.view(np.uint32) != expanded.view(np.uint32)].sum()),
                underflow_to_zero=int(frequencies[(original != 0) & (expanded == 0)].sum()),
                max_abs_conversion_error=float(np.abs(original - expanded).max()))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("weights", type=Path)
    parser.add_argument("--library", type=Path, help="Verify each stored pattern against the native FP16 packer")
    args = parser.parse_args()
    print(json.dumps(inspect(args.weights, args.library), indent=2))
