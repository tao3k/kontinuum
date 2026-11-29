"""Independent CPU oracle for the resident Qwen2 BF16 -> Kontinuum Q4_0 profile."""
import hashlib
import json
import math
import mmap
import struct
from dataclasses import dataclass
from pathlib import Path

import numpy as np


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


@dataclass
class Matrix:
    packed: np.ndarray
    scales: np.ndarray

    def rows(self, sl):
        lo = (self.packed[sl] & 15).astype(np.int8) - 8
        hi = (self.packed[sl] >> 4).astype(np.int8) - 8
        pairs = np.stack((lo, hi), axis=-1).reshape(len(lo), -1, 32)
        return (pairs * self.scales[sl, :, None].astype(np.float32)).reshape(len(lo), -1)

    def project(self, x):
        # Bound the temporary for the tied 151936-row output embedding.
        out = np.empty(len(self.packed), dtype=np.float32)
        for start in range(0, len(out), 2048):
            sl = slice(start, start + 2048)
            out[sl] = self.rows(sl) @ x
        return out


def tensors(c):
    h, ff, v = c["hidden_size"], c["intermediate_size"], c["vocab_size"]
    kv = h * c["num_key_value_heads"] // c["num_attention_heads"]
    yield "model.embed_tokens.weight", (v, h)
    yield "model.norm.weight", (h,)
    for layer in range(c["num_hidden_layers"]):
        prefix = f"model.layers.{layer}."
        for name, shape in (
            ("input_layernorm.weight", (h,)), ("post_attention_layernorm.weight", (h,)),
            ("self_attn.q_proj.weight", (h, h)), ("self_attn.k_proj.weight", (kv, h)),
            ("self_attn.v_proj.weight", (kv, h)), ("self_attn.o_proj.weight", (h, h)),
            ("mlp.gate_proj.weight", (ff, h)), ("mlp.up_proj.weight", (ff, h)),
            ("mlp.down_proj.weight", (h, ff)), ("self_attn.q_proj.bias", (h,)),
            ("self_attn.k_proj.bias", (kv,)), ("self_attn.v_proj.bias", (kv,)),
        ):
            yield prefix + name, shape


def normalize(raw):
    if raw.ndim == 1:
        return (raw.astype("<u4") << 16).view("<f4")
    n, k = raw.shape
    require(k % 32 == 0, "Q4 group shape")
    packed = np.empty((n, k // 2), dtype=np.uint8)
    scales = np.empty((n, k // 32), dtype="<f2")
    for i in range(0, n, 256):
        sl = slice(i, i + 256)
        x = (raw[sl].astype("<u4") << 16).view("<f4").reshape(-1, k // 32, 32)
        d = np.max(np.abs(x), axis=2) / np.float32(7)
        inv = np.divide(np.float32(1), d, out=np.zeros_like(d), where=d > 0)
        # The recorded arm64 quantizer contracts this multiply-add. Preserve
        # the one FP32 rounding before floor, including integer boundaries.
        biased = (x.astype(np.float64) * inv[:, :, None] + 8.5).astype(np.float32)
        q = np.clip(np.floor(biased), 0, 15).astype(np.uint8)
        packed[sl] = (q[:, :, ::2] | (q[:, :, 1::2] << 4)).reshape(len(x), -1)
        scales[sl] = d
    return Matrix(packed, scales)


def import_pair(root: Path):
    c = json.loads((root / "config.json").read_text())
    require(c["model_type"] == "qwen2" and c["hidden_act"] == "silu"
            and c["tie_word_embeddings"] and not c["use_sliding_window"], "unsupported ModelSpec")
    hf = root / "model.safetensors"
    cache = root / "kontinuum_q4_0.bin"
    layout = list(tensors(c))
    weights = {}
    identity = hashlib.sha256()
    metadata = {name: digest(root / name) for name in
                ("config.json", "tokenizer.json", "tokenizer_config.json")}
    identity.update(json.dumps(metadata, sort_keys=True).encode())
    header = struct.Struct("<10I2f")
    expected = header.pack(0x4B4E5451, 1, c["num_hidden_layers"], c["hidden_size"],
                           c["num_attention_heads"], c["num_key_value_heads"], c["intermediate_size"],
                           c["vocab_size"], 1, 1, c["rms_norm_eps"], c["rope_theta"])
    with hf.open("rb") as src, cache.open("rb") as dst, mmap.mmap(
            dst.fileno(), 0, access=mmap.ACCESS_READ) as cached:
        size, = struct.unpack("<Q", src.read(8))
        index = json.loads(src.read(size))
        index.pop("__metadata__", None)
        require(index.keys() == {name for name, _ in layout}, "unmapped or missing Qwen tensor")
        require(cached[:header.size] == expected, "Q4 cache schema or model parameters")
        cursor = header.size
        for name, shape in layout:
            meta = index[name]
            off, end = meta["data_offsets"]
            require(meta["shape"] == list(shape) and meta["dtype"] == "BF16" and
                    0 <= off <= end <= hf.stat().st_size - 8 - size
                    and end - off == 2 * math.prod(shape), name)
            val = normalize(np.memmap(hf, dtype="<u2", mode="r", offset=8+size+off, shape=shape))
            weights[name] = val
            parts = (val.packed, val.scales) if isinstance(val, Matrix) else (val,)
            identity.update(json.dumps([name, shape, "Q4_0" if len(shape) == 2 else "F32"]).encode())
            for part in parts:
                extent = part.nbytes
                view = memoryview(part).cast("B")
                require(view == memoryview(cached)[cursor:cursor+extent], name + " normalized bytes differ")
                identity.update(view)
                cursor += extent
                if isinstance(val, Matrix) and part is val.packed:
                    cursor += (-extent) % 16
        require(cursor == len(cached), "unexpected Q4 payload length")
    return c, weights, {"normalized_sha256": identity.hexdigest(), "tensor_count": len(layout),
                         "files": {**metadata, hf.name: digest(hf), cache.name: digest(cache)}}


class Reference:
    """Each handle owns an immutable tuple of per-token KV images, including after fork."""
    def __init__(self, config, weights):
        self.c = config
        self.w = weights
        self.roots = {}
        self.pending = {}
        self.serial = 0

    def alloc(self, value, table):
        self.serial += 1
        table[self.serial] = value
        return self.serial

    def step(self, history, token):
        c, w = self.c, self.w
        nh, nk = c["num_attention_heads"], c["num_key_value_heads"]
        dim = c["hidden_size"] // nh
        pos = len(history)
        theta = np.float32(c["rope_theta"]) ** (-np.arange(0, dim, 2, dtype="f4") / dim)
        cs, sn = np.cos(pos * theta), np.sin(pos * theta)
        def rope(z):
            a, b = np.split(z.reshape(-1, dim), 2, axis=1)
            return np.concatenate((a*cs-b*sn, b*cs+a*sn), axis=1)
        def norm(x, weight):
            return x * (1 / np.sqrt(np.mean(x*x) + np.float32(c["rms_norm_eps"]))) * weight
        embed = w["model.embed_tokens.weight"]
        x = embed.rows(slice(token, token+1))[0]
        image = []
        for l in range(c["num_hidden_layers"]):
            p = f"model.layers.{l}."
            z = norm(x, w[p+"input_layernorm.weight"])
            def proj(which):
                name = p+"self_attn."+which+"_proj"
                return w[name+".weight"].project(z) + w[name+".bias"]
            q = rope(proj("q"))
            k, v = rope(proj("k")).astype("f2"), proj("v").reshape(nk, dim).astype("f2")
            image.append((k, v))
            past = [item[l] for item in history] + [(k, v)]
            keys, values = (np.repeat(np.stack(arr, axis=1).astype("f4"), nh//nk, axis=0)
                            for arr in zip(*past))
            scores = np.einsum("hd,htd->ht", q, keys) / np.sqrt(np.float32(dim))
            probs = np.exp(scores - scores.max(axis=1, keepdims=True))
            probs /= probs.sum(axis=1, keepdims=True)
            attn = np.einsum("ht,htd->hd", probs, values).ravel()
            x = x + w[p+"self_attn.o_proj.weight"].project(attn)
            z = norm(x, w[p+"post_attention_layernorm.weight"])
            gate = w[p+"mlp.gate_proj.weight"].project(z)
            up = w[p+"mlp.up_proj.weight"].project(z)
            x = x + w[p+"mlp.down_proj.weight"].project((gate/(1+np.exp(-gate))) * up)
        logits = embed.project(norm(x, w["model.norm.weight"]))
        require(np.isfinite(logits).all(), "nonfinite CPU logits")
        return history + (tuple(image),), int(np.argmax(logits))

    def call(self, op, args):
        if op == "root":
            return self.alloc((), self.roots)
        if op == "fork":
            return self.alloc(self.roots[args[0]], self.roots)
        if op == "release":
            del self.roots[args[0]]
            return True
        if op == "submit":
            handle, pos, token = args
            require(len(self.roots[handle]) == pos, "CPU logical cursor")
            self.roots[handle], result = self.step(self.roots[handle], token)
            return self.alloc(result, self.pending)
        if op == "retire":
            return self.pending.pop(args[0])
        raise ValueError(op)
