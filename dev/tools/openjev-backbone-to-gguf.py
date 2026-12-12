#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Zero-dependency NumPy converter: OpenJev-4B HuggingFace BF16 safetensors backbone
(.cache/models/openjev-4b/backbone) -> Kontinuum-native Q4_0 / Q8_0 GGUF v3.

Exact mathematical transforms verified against OpenJev-4B (Qwen3_5TextModel) and
Kontinuum's hybrid Gated DeltaNet + output-gated GQA runtime (`csrc/formats/gguf.c`,
`csrc/core/hybrid_ssm_cpu.c`, `csrc/backends/metal/metal_hybrid_ssm.m`):
  1. Zero-centered RMSNorm weights (`+1.0f`): norm.weight, input_layernorm,
     post_attention_layernorm, q_norm, k_norm (linear_attn.norm.weight unchanged).
  2. Grouped GDN head permutation `[n_k=16, rep=2] -> [rep=2, n_k=16]` so
     `k_h = h % n_k` matches Kontinuum's Metal/CUDA/CPU GDN kernels identically.
  3. `A_log -> ssm_a = -exp(A_log)` and `dt_bias -> ssm_dt.bias`.
  4. Standard GGML Q4_0 (18 B / 32 elems) or Q8_0 (34 B / 32 elems) block packing.
"""

import argparse
import ctypes
import json
import mmap
import pathlib
import struct
import sys
import time
import numpy as np

GGUF_MAGIC = 0x46554747
GGUF_VERSION = 3
GGUF_ALIGN = 32

GGUF_TYPE_UINT32 = 4
GGUF_TYPE_FLOAT32 = 6
GGUF_TYPE_STRING = 8

GGML_TYPE_F32 = 0
GGML_TYPE_Q4_0 = 2
GGML_TYPE_Q8_0 = 8
GGML_TYPE_MXFP4 = 39
GGML_TYPE_PTQ1_0 = 143


class SafetensorsReader:
    def __init__(self, bdir: pathlib.Path):
        self.bdir = bdir
        idx = json.loads((bdir / "model.safetensors.index.json").read_text())
        self.weight_map = idx["weight_map"]
        self._shards = {}

    def _open_shard(self, fname: str):
        if fname not in self._shards:
            f = open(self.bdir / fname, "rb")
            mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
            hlen = struct.unpack("<Q", mm[:8])[0]
            hdr = json.loads(mm[8 : 8 + hlen])
            self._shards[fname] = (f, mm, 8 + hlen, hdr)
        return self._shards[fname]

    def load_f32(self, name: str) -> np.ndarray:
        fname = self.weight_map[name]
        _, mm, base, hdr = self._open_shard(fname)
        info = hdr[name]
        s0, s1 = info["data_offsets"]
        shape = tuple(info["shape"])
        raw = memoryview(mm)[base + s0 : base + s1]
        dt = info["dtype"]
        if dt == "F32":
            return np.frombuffer(raw, dtype=np.float32).reshape(shape).copy()
        if dt == "BF16":
            u16 = np.frombuffer(raw, dtype=np.uint16)
            u32 = u16.astype(np.uint32) << 16
            return u32.view(np.float32).reshape(shape).copy()
        if dt == "F16":
            return np.frombuffer(raw, dtype=np.float16).astype(np.float32).reshape(shape)
        raise ValueError(f"Unsupported dtype {dt} for {name}")

    def close(self):
        for f, mm, _, _ in self._shards.values():
            mm.close()
            f.close()
        self._shards.clear()


def perm_gdn_v_axis(arr: np.ndarray, axis: int, n_k: int = 16, rep: int = 2) -> np.ndarray:
    """Permute grouped GDN value-head axis from HF `[n_k, rep, ...]` to Kontinuum `[rep, n_k, ...]`."""
    shape = list(arr.shape)
    assert shape[axis] % (n_k * rep) == 0, f"bad axis {axis} for shape {shape}"
    rem = shape[axis] // (n_k * rep)
    new_shape = shape[:axis] + [n_k, rep, rem] + shape[axis + 1 :]
    perm = list(range(len(new_shape)))
    perm[axis], perm[axis + 1] = perm[axis + 1], perm[axis]
    out_shape = shape[:axis] + [n_k * rep * rem] + shape[axis + 1 :]
    return np.ascontiguousarray(arr.reshape(new_shape).transpose(perm).reshape(out_shape))


def pack_q4_0(mat_f32: np.ndarray) -> bytes:
    """Pack 2D [rows, cols] float32 matrix into GGML Q4_0 (18 B / 32 elems, chunked over rows)."""
    rows, cols = mat_f32.shape
    assert cols % 32 == 0, f"cols={cols} must be divisible by 32"
    nb = cols // 32
    out = bytearray(rows * nb * 18)
    chunk = 2048
    for r0 in range(0, rows, chunk):
        r1 = min(rows, r0 + chunk)
        w = mat_f32[r0:r1].reshape(-1, 32)
        idx = np.argmax(np.abs(w), axis=1, keepdims=True)
        amax = np.take_along_axis(w, idx, axis=1)
        d = amax / np.float32(-8.0)
        id_ = np.where(d != 0.0, np.float32(1.0) / d, np.float32(0.0))
        q = np.clip(np.floor(w * id_ + np.float32(8.5)), 0, 15).astype(np.uint8)
        qs = q[:, :16] | (q[:, 16:] << 4)
        d16 = d.reshape(-1).astype(np.float16).view(np.uint8).reshape(-1, 2)
        blk = np.concatenate([d16, qs], axis=1)
        b0 = r0 * nb * 18
        b1 = r1 * nb * 18
        out[b0:b1] = blk.tobytes()
    return bytes(out)


def pack_q8_0(mat_f32: np.ndarray) -> bytes:
    """Pack 2D [rows, cols] float32 matrix into GGML Q8_0 (34 B / 32 elems)."""
    rows, cols = mat_f32.shape
    assert cols % 32 == 0
    nb = cols // 32
    out = bytearray(rows * nb * 34)
    chunk = 2048
    for r0 in range(0, rows, chunk):
        r1 = min(rows, r0 + chunk)
        w = mat_f32[r0:r1].reshape(-1, 32)
        amax = np.max(np.abs(w), axis=1, keepdims=True)
        d = amax / np.float32(127.0)
        id_ = np.where(d != 0.0, np.float32(1.0) / d, np.float32(0.0))
        q = np.clip(np.rint(w * id_), -127, 127).astype(np.int8).view(np.uint8)
        d16 = d.reshape(-1).astype(np.float16).view(np.uint8).reshape(-1, 2)
        blk = np.concatenate([d16, q], axis=1)
        b0 = r0 * nb * 34
        b1 = r1 * nb * 34
        out[b0:b1] = blk.tobytes()
    return bytes(out)


def make_native_packer(lib_path: str, kind: str):
    """Exact Kontinuum C11 packer for MXFP4 (17B/32) or PTQ1_0 (28B/128) via libkontinuum_substrate."""
    lib = ctypes.CDLL(lib_path)
    if kind == "mxfp4":
        fn = lib.kont_mxfp4_quantize_dequant_f32
        fn.argtypes = [ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_uint8),
                       ctypes.POINTER(ctypes.c_float), ctypes.c_uint32]
        fn.restype = ctypes.c_int32

        def _pack(mat_f32: np.ndarray) -> bytes:
            rows, cols = mat_f32.shape
            assert cols % 32 == 0, f"MXFP4 cols={cols} must divide 32"
            nb_row = cols // 32
            out = bytearray(rows * nb_row * 17)
            chunk = 1024
            deq = np.empty(chunk * cols, dtype=np.float32)
            pkt = np.empty(chunk * nb_row * 17, dtype=np.uint8)
            for r0 in range(0, rows, chunk):
                r1 = min(rows, r0 + chunk)
                n_r = r1 - r0
                sub = np.ascontiguousarray(mat_f32[r0:r1], dtype=np.float32)
                nb = n_r * nb_row
                ok = fn(sub.ctypes.data_as(ctypes.POINTER(ctypes.c_float)),
                        pkt.ctypes.data_as(ctypes.POINTER(ctypes.c_uint8)),
                        deq.ctypes.data_as(ctypes.POINTER(ctypes.c_float)),
                        nb)
                assert ok == 1
                out[r0 * nb_row * 17 : r1 * nb_row * 17] = pkt[: nb * 17].tobytes()
            return bytes(out)

        return _pack

    fn = lib.kont_ptq1_quantize_dequant_f32
    fn.argtypes = [ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_uint8),
                   ctypes.POINTER(ctypes.c_float), ctypes.c_uint32]
    fn.restype = ctypes.c_int32

    def _pack_ptq1(mat_f32: np.ndarray) -> bytes:
        rows, cols = mat_f32.shape
        assert cols % 128 == 0, f"PTQ1_0 cols={cols} must divide 128"
        nb_row = cols // 128
        out = bytearray(rows * nb_row * 28)
        chunk = 1024
        deq = np.empty(chunk * cols, dtype=np.float32)
        pkt = np.empty(chunk * nb_row * 28, dtype=np.uint8)
        for r0 in range(0, rows, chunk):
            r1 = min(rows, r0 + chunk)
            n_r = r1 - r0
            sub = np.ascontiguousarray(mat_f32[r0:r1], dtype=np.float32)
            ne = n_r * cols
            ok = fn(sub.ctypes.data_as(ctypes.POINTER(ctypes.c_float)),
                    pkt.ctypes.data_as(ctypes.POINTER(ctypes.c_uint8)),
                    deq.ctypes.data_as(ctypes.POINTER(ctypes.c_float)),
                    ne)
            assert ok == 1
            out[r0 * nb_row * 28 : r1 * nb_row * 28] = pkt[: n_r * nb_row * 28].tobytes()
        return bytes(out)

    return _pack_ptq1


def encode_str(s: str) -> bytes:
    b = s.encode("utf-8")
    return struct.pack("<Q", len(b)) + b


def encode_kv(key: str, vtype: int, val) -> bytes:
    buf = encode_str(key) + struct.pack("<I", vtype)
    if vtype == GGUF_TYPE_UINT32:
        return buf + struct.pack("<I", int(val))
    if vtype == GGUF_TYPE_FLOAT32:
        return buf + struct.pack("<f", float(val))
    if vtype == GGUF_TYPE_STRING:
        return buf + encode_str(str(val))
    raise ValueError(f"Unsupported KV type {vtype}")


def align_up(n: int, a: int = GGUF_ALIGN) -> int:
    return (n + a - 1) & ~(a - 1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--backbone-dir", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--dtype", choices=("q4_0", "q8_0", "mxfp4", "ptq1_0"), default="q4_0")
    ap.add_argument("--native-lib", default=".gerbil/runtime/libkontinuum_substrate.dylib")
    args = ap.parse_args()

    t0 = time.perf_counter()
    bdir = pathlib.Path(args.backbone_dir)
    cfg = json.loads((bdir / "config.json").read_text())
    n_layers = int(cfg["num_hidden_layers"])
    H = int(cfg["hidden_size"])
    n_heads = int(cfg["num_attention_heads"])
    n_kv_heads = int(cfg["num_key_value_heads"])
    head_dim = int(cfg["head_dim"])
    ffn_dim = int(cfg["intermediate_size"])
    vocab = int(cfg["vocab_size"])
    rms_eps = float(cfg["rms_norm_eps"])
    rope_theta = float(cfg["rope_parameters"]["rope_theta"])
    partial_rot = float(cfg["partial_rotary_factor"])
    rope_dim = int(round(head_dim * partial_rot)) & ~1
    ssm_nk = int(cfg["linear_num_key_heads"])
    ssm_nv = int(cfg["linear_num_value_heads"])
    ssm_dk = int(cfg["linear_key_head_dim"])
    ssm_dv = int(cfg["linear_value_head_dim"])
    ssm_ck = int(cfg["linear_conv_kernel_dim"])
    rep = ssm_nv // ssm_nk
    layer_types = cfg["layer_types"]
    kinds_str = "".join("S" if lt == "linear_attention" else "A" for lt in layer_types)

    if args.dtype == "q4_0":
        q_ggml, grp, bpb, pack_mat = GGML_TYPE_Q4_0, 32, 18, pack_q4_0
    elif args.dtype == "q8_0":
        q_ggml, grp, bpb, pack_mat = GGML_TYPE_Q8_0, 32, 34, pack_q8_0
    elif args.dtype == "mxfp4":
        q_ggml, grp, bpb, pack_mat = GGML_TYPE_MXFP4, 32, 17, make_native_packer(args.native_lib, "mxfp4")
    else:
        q_ggml, grp, bpb, pack_mat = GGML_TYPE_PTQ1_0, 128, 28, make_native_packer(args.native_lib, "ptq1_0")
    # Keep token_embd at Q4_0 when quantizing projections to PTQ1_0 (standard lookup stability)
    emb_ggml, emb_grp, emb_bpb, pack_emb = (GGML_TYPE_Q4_0, 32, 18, pack_q4_0) if args.dtype == "ptq1_0" else (q_ggml, grp, bpb, pack_mat)

    # Metadata KVs (matching csrc/formats/gguf.c exact keys)
    kvs = [
        ("general.architecture", GGUF_TYPE_STRING, "qwen35"),
        ("general.name", GGUF_TYPE_STRING, "openjev-4b-backbone"),
        ("general.alignment", GGUF_TYPE_UINT32, GGUF_ALIGN),
        ("qwen35.block_count", GGUF_TYPE_UINT32, n_layers),
        ("qwen35.embedding_length", GGUF_TYPE_UINT32, H),
        ("qwen35.attention.head_count", GGUF_TYPE_UINT32, n_heads),
        ("qwen35.attention.head_count_kv", GGUF_TYPE_UINT32, n_kv_heads),
        ("qwen35.attention.key_length", GGUF_TYPE_UINT32, head_dim),
        ("qwen35.feed_forward_length", GGUF_TYPE_UINT32, ffn_dim),
        ("qwen35.vocab_size", GGUF_TYPE_UINT32, vocab),
        ("qwen35.attention.layer_norm_rms_epsilon", GGUF_TYPE_FLOAT32, rms_eps),
        ("qwen35.rope.freq_base", GGUF_TYPE_FLOAT32, rope_theta),
        ("qwen35.rope.dimension_count", GGUF_TYPE_UINT32, rope_dim),
        ("qwen35.rope.neox", GGUF_TYPE_UINT32, 1),
        ("qwen35.full_attention_interval", GGUF_TYPE_UINT32, int(cfg["full_attention_interval"])),
        ("qwen35.ssm.head_count", GGUF_TYPE_UINT32, ssm_nv),
        ("qwen35.ssm.group_count", GGUF_TYPE_UINT32, ssm_nk),
        ("qwen35.ssm.head_k_dim", GGUF_TYPE_UINT32, ssm_dk),
        ("qwen35.ssm.head_v_dim", GGUF_TYPE_UINT32, ssm_dv),
        ("qwen35.ssm.conv_kernel", GGUF_TYPE_UINT32, ssm_ck),
        ("qwen35.ssm.layer_kinds", GGUF_TYPE_STRING, kinds_str),
    ]

    # Build ordered tensor plan: (gguf_name, dims_gguf, ggml_type, nbytes, loader_fn)
    # Note GGUF 2D matrix dims = [cols, rows] (dims[0]=cols, dims[1]=rows).
    plan = []

    def add_vec(gname: str, length: int, fn):
        plan.append((gname, (length,), GGML_TYPE_F32, length * 4, fn))

    def add_mat(gname: str, rows: int, cols: int, ggml_t: int, fn, m_grp=None, m_bpb=None):
        g = grp if m_grp is None else m_grp
        b = bpb if m_bpb is None else m_bpb
        nb = (rows * cols * 4) if ggml_t == GGML_TYPE_F32 else (rows * (cols // g) * b)
        plan.append((gname, (cols, rows), ggml_t, nb, fn))

    reader = SafetensorsReader(bdir)

    add_mat("token_embd.weight", vocab, H, emb_ggml,
            lambda: pack_emb(reader.load_f32("embed_tokens.weight")),
            m_grp=emb_grp, m_bpb=emb_bpb)
    add_vec("output_norm.weight", H, lambda: (reader.load_f32("norm.weight") + np.float32(1.0)).tobytes())

    D_k = ssm_nk * ssm_dk
    D_v = ssm_nv * ssm_dv
    D_qkv = 2 * D_k + D_v
    q_dim = n_heads * head_dim
    kv_dim = n_kv_heads * head_dim

    for l in range(n_layers):
        p = f"layers.{l}"
        add_vec(f"blk.{l}.attn_norm.weight", H,
                lambda p=p: (reader.load_f32(f"{p}.input_layernorm.weight") + np.float32(1.0)).tobytes())
        add_vec(f"blk.{l}.ffn_norm.weight", H,
                lambda p=p: (reader.load_f32(f"{p}.post_attention_layernorm.weight") + np.float32(1.0)).tobytes())

        if layer_types[l] == "linear_attention":
            def _load_qkv(p=p):
                w = reader.load_f32(f"{p}.linear_attn.in_proj_qkv.weight")
                w[2 * D_k :] = perm_gdn_v_axis(w[2 * D_k :], 0, ssm_nk, rep)
                return pack_mat(w)

            def _load_conv(p=p):
                w = reader.load_f32(f"{p}.linear_attn.conv1d.weight").reshape(D_qkv, ssm_ck)
                w[2 * D_k :] = perm_gdn_v_axis(w[2 * D_k :], 0, ssm_nk, rep)
                return np.ascontiguousarray(w, dtype=np.float32).tobytes()

            add_mat(f"blk.{l}.attn_qkv.weight", D_qkv, H, q_ggml, _load_qkv)
            add_mat(f"blk.{l}.attn_gate.weight", D_v, H, q_ggml,
                    lambda p=p: pack_mat(perm_gdn_v_axis(reader.load_f32(f"{p}.linear_attn.in_proj_z.weight"), 0, ssm_nk, rep)))
            add_mat(f"blk.{l}.ssm_alpha.weight", ssm_nv, H, GGML_TYPE_F32,
                    lambda p=p: perm_gdn_v_axis(reader.load_f32(f"{p}.linear_attn.in_proj_a.weight"), 0, ssm_nk, rep).tobytes())
            add_mat(f"blk.{l}.ssm_beta.weight", ssm_nv, H, GGML_TYPE_F32,
                    lambda p=p: perm_gdn_v_axis(reader.load_f32(f"{p}.linear_attn.in_proj_b.weight"), 0, ssm_nk, rep).tobytes())
            add_vec(f"blk.{l}.ssm_conv1d.weight", D_qkv * ssm_ck, _load_conv)
            add_vec(f"blk.{l}.ssm_dt.bias", ssm_nv,
                    lambda p=p: perm_gdn_v_axis(reader.load_f32(f"{p}.linear_attn.dt_bias"), 0, ssm_nk, rep).tobytes())
            add_vec(f"blk.{l}.ssm_a", ssm_nv,
                    lambda p=p: (-np.exp(perm_gdn_v_axis(reader.load_f32(f"{p}.linear_attn.A_log"), 0, ssm_nk, rep))).astype(np.float32).tobytes())
            add_vec(f"blk.{l}.ssm_norm.weight", ssm_dv,
                    lambda p=p: reader.load_f32(f"{p}.linear_attn.norm.weight").tobytes())
            add_mat(f"blk.{l}.ssm_out.weight", H, D_v, q_ggml,
                    lambda p=p: pack_mat(perm_gdn_v_axis(reader.load_f32(f"{p}.linear_attn.out_proj.weight"), 1, ssm_nk, rep)))
        else:
            add_mat(f"blk.{l}.attn_q.weight", 2 * q_dim, H, q_ggml,
                    lambda p=p: pack_mat(reader.load_f32(f"{p}.self_attn.q_proj.weight")))
            add_mat(f"blk.{l}.attn_k.weight", kv_dim, H, q_ggml,
                    lambda p=p: pack_mat(reader.load_f32(f"{p}.self_attn.k_proj.weight")))
            add_mat(f"blk.{l}.attn_v.weight", kv_dim, H, q_ggml,
                    lambda p=p: pack_mat(reader.load_f32(f"{p}.self_attn.v_proj.weight")))
            add_mat(f"blk.{l}.attn_output.weight", H, q_dim, q_ggml,
                    lambda p=p: pack_mat(reader.load_f32(f"{p}.self_attn.o_proj.weight")))
            add_vec(f"blk.{l}.attn_q_norm.weight", head_dim,
                    lambda p=p: (reader.load_f32(f"{p}.self_attn.q_norm.weight") + np.float32(1.0)).tobytes())
            add_vec(f"blk.{l}.attn_k_norm.weight", head_dim,
                    lambda p=p: (reader.load_f32(f"{p}.self_attn.k_norm.weight") + np.float32(1.0)).tobytes())

        add_mat(f"blk.{l}.ffn_gate.weight", ffn_dim, H, q_ggml,
                lambda p=p: pack_mat(reader.load_f32(f"{p}.mlp.gate_proj.weight")))
        add_mat(f"blk.{l}.ffn_up.weight", ffn_dim, H, q_ggml,
                lambda p=p: pack_mat(reader.load_f32(f"{p}.mlp.up_proj.weight")))
        add_mat(f"blk.{l}.ffn_down.weight", H, ffn_dim, q_ggml,
                lambda p=p: pack_mat(reader.load_f32(f"{p}.mlp.down_proj.weight")))

    # Assemble GGUF v3 header + tensor descriptors
    hdr = bytearray()
    hdr += struct.pack("<IIQQ", GGUF_MAGIC, GGUF_VERSION, len(plan), len(kvs))
    for k, vt, v in kvs:
        hdr += encode_kv(k, vt, v)

    cur_off = 0
    offsets = []
    for gname, dims, ggml_t, nbytes, _ in plan:
        cur_off = align_up(cur_off, GGUF_ALIGN)
        offsets.append(cur_off)
        hdr += encode_str(gname)
        hdr += struct.pack("<I", len(dims))
        for d in dims:
            hdr += struct.pack("<Q", d)
        hdr += struct.pack("<IQ", ggml_t, cur_off)
        cur_off += nbytes

    data_start = align_up(len(hdr), GGUF_ALIGN)
    hdr += b"\x00" * (data_start - len(hdr))

    out_path = pathlib.Path(args.out)
    tmp_path = out_path.with_suffix(out_path.suffix + ".tmp")
    with open(tmp_path, "wb") as f:
        f.write(hdr)
        written = 0
        for idx, (gname, dims, ggml_t, nbytes, loader) in enumerate(plan):
            pad = offsets[idx] - written
            if pad > 0:
                f.write(b"\x00" * pad)
                written += pad
            raw = loader()
            assert len(raw) == nbytes, f"{gname}: got {len(raw)} != expected {nbytes}"
            f.write(raw)
            written += nbytes
            if (idx + 1) % 50 == 0 or idx + 1 == len(plan):
                print(f"  [{idx + 1:3d}/{len(plan)}] {gname:32s} ({written / 1e9:.2f} GB)", flush=True)
    tmp_path.rename(out_path)
    reader.close()
    dt = time.perf_counter() - t0
    print(f"CONVERTED_OK: {out_path} ({out_path.stat().st_size / 1e9:.3f} GB) in {dt:.1f}s")


if __name__ == "__main__":
    main()
