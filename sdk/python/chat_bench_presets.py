# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Local model preset registry and Actor-Fanout server launch environment helpers for `chat_bench.py`."""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
import os
from pathlib import Path
from typing import Dict, List, Optional, Tuple

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_SERVE_BIN = REPO_ROOT / ".gerbil" / "bin" / "kontinuum-serve"
QWEN4_GGUF = ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
GEMMA4_GGUF = ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
OPENJEV_TOK = ".cache/models/openjev-4b/tokenizer/tokenizer.json"

_BASE_SERVE_ENV: Dict[str, str] = {
    "KONTINUUM_BACKEND": "metal",
    "KONTINUUM_KV_DTYPE": "q8_0",
    "KONTINUUM_LINEAR_MODE": "fast",
    "KONTINUUM_SELF_SPEC": "off",
    "KONTINUUM_MAX_BATCH": "16",
    "KONTINUUM_MAX_SEQ_LEN": "4096",
    "KONTINUUM_PREFILL_CHUNK": "64",
    "KONTINUUM_PREFILL_CHUNK_MODE": "adaptive",
    "KONTINUUM_PREFILL_CHUNK_MAX": "256",
    "KONTINUUM_SKIP_HW_CALIB": "1",
}

_SSM_SERVE_ENV: Dict[str, str] = {
    **_BASE_SERVE_ENV,
    "KONTINUUM_FORMAT": "gguf",
    "KONTINUUM_SSM_DECOUPLED": "1",
    "KONTINUUM_SSM_STATE": "q8_0",
    "KONTINUUM_GDN_STATE_Q8": "1",
    "KONTINUUM_SSM_SLOTS": "10",
    "KONTINUUM_TOKENS_PER_BLOCK": "64",
}


@dataclass(frozen=True)
class PresetSpec:
    name: str
    engine: str  # "kontinuum-serve" | "idwr-sse"
    description: str
    env: Dict[str, str] = field(default_factory=dict)
    required_paths: Tuple[str, ...] = ()
    default_model: Optional[str] = None


def _serve_preset(
    name: str,
    description: str,
    base: Dict[str, str],
    overrides: Dict[str, str],
) -> PresetSpec:
    env = {**base, **overrides}
    req: List[str] = []
    for k in (
        "KONTINUUM_MODEL_DIR",
        "KONTINUUM_TOKENIZER_PATH",
        "KONTINUUM_DRAFT_MODEL_DIR",
        "KONTINUUM_LOOP_OVERLAY",
    ):
        val = env.get(k)
        if val:
            req.append(val)
    return PresetSpec(
        name=name,
        engine="kontinuum-serve",
        description=description,
        env=env,
        required_paths=tuple(req),
    )


PRESETS: Dict[str, PresetSpec] = {
    "openjev-4b": _serve_preset(
        "openjev-4b",
        "OpenJEV-4B Qwen3.5 Hybrid-SSM Q4_0 GGUF (full chat + Metal)",
        _SSM_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/openjev-4b/backbone-q4_0.gguf",
            "KONTINUUM_TOKENIZER_PATH": OPENJEV_TOK,
            "KONTINUUM_DTYPE": "q4_0",
        },
    ),
    "openjev-4b-mxfp4": _serve_preset(
        "openjev-4b-mxfp4",
        "OpenJEV-4B Qwen3.5 Hybrid-SSM MXFP4 GGUF (full chat + Metal)",
        _SSM_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/openjev-4b/backbone-mxfp4.gguf",
            "KONTINUUM_TOKENIZER_PATH": OPENJEV_TOK,
            "KONTINUUM_DTYPE": "mxfp4",
        },
    ),
    "openjev-4b-ptq1": _serve_preset(
        "openjev-4b-ptq1",
        "OpenJEV-4B Qwen3.5 Hybrid-SSM PTQ1_0 ternary GGUF (q2t)",
        _SSM_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/openjev-4b/backbone-ptq1_0.gguf",
            "KONTINUUM_TOKENIZER_PATH": OPENJEV_TOK,
            "KONTINUUM_DTYPE": "ptq1_0",
            "KONTINUUM_WEIGHT_MEM": "q2t",
        },
    ),
    "qwen4-35b": PresetSpec(
        name="qwen4-35b",
        engine="idwr-sse",
        description="Qwen4-35B-A3B 40L full Metal 3 chat (HC + GDN + QSA + 256E MoE + PLE)",
        required_paths=(QWEN4_GGUF, GEMMA4_GGUF),
        default_model="qwen4-35b-a3b",
    ),
    "gemma4-26b": PresetSpec(
        name="gemma4-26b",
        engine="idwr-sse",
        description="Gemma-4-26B-A4B 30L full Metal 3 chat (SWA/Global + Dense + 128E MoE)",
        required_paths=(QWEN4_GGUF, GEMMA4_GGUF),
        default_model="gemma-4-26b-a4b",
    ),
    "idwr": PresetSpec(
        name="idwr",
        engine="idwr-sse",
        description="Dual-MoE IDWR gateway (live hot-swap between real Gemma-4-26B & Qwen4-35B)",
        required_paths=(QWEN4_GGUF, GEMMA4_GGUF),
        default_model="qwen4-35b-a3b",
    ),
    "3b": _serve_preset(
        "3b",
        "Qwen2.5-3B-Instruct Q4_0 Metal",
        _BASE_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/Qwen2.5-3B-Instruct",
            "KONTINUUM_FORMAT": "auto",
            "KONTINUUM_DTYPE": "q4_0",
        },
    ),
    "3b-draft": _serve_preset(
        "3b-draft",
        "Qwen2.5-3B + 0.5B speculative tree draft",
        _BASE_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/Qwen2.5-3B-Instruct",
            "KONTINUUM_FORMAT": "auto",
            "KONTINUUM_DTYPE": "q4_0",
            "KONTINUUM_DRAFT_MODEL_DIR": ".cache/models/Qwen2.5-0.5B-Instruct",
            "KONTINUUM_DRAFT_DTYPE": "q4_0",
            "KONTINUUM_DRAFT_K": "1",
            "KONTINUUM_DRAFT_MIN_PROB": "0.35",
            "KONTINUUM_DRAFT_ADAPTIVE": "1",
            "KONTINUUM_SELF_SPEC": "tree",
            "KONTINUUM_SELF_SPEC_WINDOW": "5",
        },
    ),
    "0.5b": _serve_preset(
        "0.5b",
        "Qwen2.5-0.5B-Instruct Q4_0 Metal",
        _BASE_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/Qwen2.5-0.5B-Instruct",
            "KONTINUUM_FORMAT": "auto",
            "KONTINUUM_DTYPE": "q4_0",
        },
    ),
    "27b": _serve_preset(
        "27b",
        "Ternary-Bonsai-2.5-27B PTQ1_0 T=1 q2t",
        _SSM_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/Ternary-Bonsai-2.5-27B/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
            "KONTINUUM_DTYPE": "ptq1_0",
            "KONTINUUM_WEIGHT_MEM": "q2t",
            "KONTINUUM_MAX_MEM_MB": "0",
            "KONTINUUM_MAX_BATCH": "32",
        },
    ),
    "27b-loop": _serve_preset(
        "27b-loop",
        "Ternary-Bonsai-2.5-27B PTQ1_0 T=3 looped",
        _SSM_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/Ternary-Bonsai-2.5-27B/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
            "KONTINUUM_DTYPE": "ptq1_0",
            "KONTINUUM_WEIGHT_MEM": "q2t",
            "KONTINUUM_MAX_MEM_MB": "0",
            "KONTINUUM_MAX_BATCH": "32",
            "KONTINUUM_LOOP_OVERLAY": ".cache/models/Ternary-Bonsai-2.5-27B/v3.1/ckpt_200.safetensors",
            "KONTINUUM_LOOP_CORE_START": "24",
            "KONTINUUM_LOOP_CORE_END": "40",
            "KONTINUUM_LOOP_MAX_PASSES": "4",
            "KONTINUUM_LOOP_PASSES": "3",
            "KONTINUUM_LOOP_CODA_LAYERS": "12",
            "KONTINUUM_LOOP_LORA_ALPHA": "32.0",
            "KONTINUUM_LOOP_OMEGA": "0.5",
            "KONTINUUM_SELF_SPEC": "looped",
            "KONTINUUM_SELF_SPEC_WINDOW": "4",
        },
    ),
    "27b-5g": _serve_preset(
        "27b-5g",
        "Ternary-Bonsai-2.5-27B PTQ1_0 T=3 mmap 5.1 GB low-RAM",
        _SSM_SERVE_ENV,
        {
            "KONTINUUM_MODEL_DIR": ".cache/models/Ternary-Bonsai-2.5-27B/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
            "KONTINUUM_DTYPE": "ptq1_0",
            "KONTINUUM_WEIGHT_MEM": "mmap",
            "KONTINUUM_MAX_MEM_MB": "5120",
            "KONTINUUM_MAX_BATCH": "32",
            "KONTINUUM_LOOP_OVERLAY": ".cache/models/Ternary-Bonsai-2.5-27B/v3.1/ckpt_200.safetensors",
            "KONTINUUM_LOOP_CORE_START": "24",
            "KONTINUUM_LOOP_CORE_END": "40",
            "KONTINUUM_LOOP_MAX_PASSES": "4",
            "KONTINUUM_LOOP_PASSES": "3",
            "KONTINUUM_LOOP_CODA_LAYERS": "12",
            "KONTINUUM_LOOP_LORA_ALPHA": "32.0",
            "KONTINUUM_LOOP_OMEGA": "0.5",
            "KONTINUUM_SELF_SPEC": "tree",
            "KONTINUUM_SELF_SPEC_WINDOW": "3",
        },
    ),
}

AUTO_PRESET_ORDER = (
    "openjev-4b",
    "qwen4-35b",
    "gemma4-26b",
    "openjev-4b-mxfp4",
    "openjev-4b-ptq1",
    "3b",
    "0.5b",
    "27b",
)


def resolve_repo_path(rel_or_abs: str) -> Path:
    p = Path(rel_or_abs)
    return p if p.is_absolute() else (REPO_ROOT / p)


def preset_missing_paths(spec: PresetSpec) -> List[str]:
    return [p for p in spec.required_paths if not resolve_repo_path(p).exists()]


def choose_auto_preset() -> str:
    for name in AUTO_PRESET_ORDER:
        if not preset_missing_paths(PRESETS[name]):
            return name
    return "openjev-4b"


def print_presets() -> None:
    print(f"Available presets (repo={REPO_ROOT}):\n")
    for name in PRESETS:
        spec = PRESETS[name]
        missing = preset_missing_paths(spec)
        status = "READY  " if not missing else "MISSING"
        print(f"  [{status}] {name:<17} ({spec.engine:<15}) {spec.description}")
        if missing:
            print(f"            missing: {', '.join(missing)}")


def discover_toolchain_gerbil_home() -> Optional[Path]:
    env_bin = os.environ.get("KONTINUUM_TOOLCHAIN_GERBIL_BIN")
    candidates: List[Path] = []
    if env_bin:
        candidates.append(Path(env_bin).parent)
    candidates.extend(
        [
            REPO_ROOT.parent / "gerbil-smp-kontinuum" / "build",
            REPO_ROOT.parent / "gerbil-smp" / "build",
        ]
    )
    for home in candidates:
        if (home / "bin" / "gxi").is_file():
            return home
    return None


def apply_toolchain_env(env: Dict[str, str], toolchain_home: Optional[Path]) -> None:
    build_gerbil_path = REPO_ROOT / ".gerbil" / "smp-home"
    build_lib_dir = REPO_ROOT / ".gerbil" / "smp-lib"
    native_dir = REPO_ROOT / ".gerbil" / "runtime"
    env["GERBIL_PATH"] = str(build_gerbil_path)
    loadpath = [str(build_lib_dir), str(build_gerbil_path / "lib"), str(REPO_ROOT)]
    lib_dirs = [str(native_dir)]
    if toolchain_home is not None:
        env["GERBIL_HOME"] = str(toolchain_home)
        env["GERBIL_GSC"] = str(toolchain_home / "bin" / "gsc")
        lib_dirs.insert(0, str(toolchain_home / "lib"))
    prev_dyld = env.get("DYLD_FALLBACK_LIBRARY_PATH", "")
    if prev_dyld:
        lib_dirs.append(prev_dyld)
    env["DYLD_FALLBACK_LIBRARY_PATH"] = ":".join(lib_dirs)
    env["GERBIL_LOADPATH"] = ":".join(loadpath)


def build_server_env(
    args: argparse.Namespace,
    spec: PresetSpec,
    port: int,
    toolchain_home: Optional[Path],
) -> Dict[str, str]:
    env = os.environ.copy()
    env.update(spec.env)
    if args.model_dir:
        env["KONTINUUM_MODEL_DIR"] = args.model_dir
        env.pop("KONTINUUM_LOOP_OVERLAY", None)
        if args.draft_dir is None:
            env.pop("KONTINUUM_DRAFT_MODEL_DIR", None)
    if args.tokenizer_path is not None:
        if args.tokenizer_path == "":
            env.pop("KONTINUUM_TOKENIZER_PATH", None)
        else:
            env["KONTINUUM_TOKENIZER_PATH"] = args.tokenizer_path
    if args.draft_dir is not None:
        if args.draft_dir == "":
            env.pop("KONTINUUM_DRAFT_MODEL_DIR", None)
        else:
            env["KONTINUUM_DRAFT_MODEL_DIR"] = args.draft_dir
            env.setdefault("KONTINUUM_DRAFT_DTYPE", args.dtype or "q4_0")
    if args.format:
        env["KONTINUUM_FORMAT"] = args.format
    if args.dtype:
        env["KONTINUUM_DTYPE"] = args.dtype
    if args.backend:
        env["KONTINUUM_BACKEND"] = args.backend
    if args.linear_mode:
        env["KONTINUUM_LINEAR_MODE"] = args.linear_mode
    if args.spec:
        env["KONTINUUM_SELF_SPEC"] = args.spec
    if args.window is not None:
        env["KONTINUUM_SELF_SPEC_WINDOW"] = str(args.window)
    if args.branch_k is not None:
        env["KONTINUUM_DRAFT_K"] = str(args.branch_k)
    if args.weight_mem:
        env["KONTINUUM_WEIGHT_MEM"] = args.weight_mem
    if args.max_mem_mb is not None:
        env["KONTINUUM_MAX_MEM_MB"] = str(args.max_mem_mb)
    env["KONTINUUM_HOST"] = args.host
    env["KONTINUUM_PORT"] = str(port)
    apply_toolchain_env(env, toolchain_home)
    return env


def should_use_serve_dev(serve_bin: Path, explicit_bin: bool, force_serve_dev: bool) -> bool:
    if force_serve_dev:
        return True
    if explicit_bin:
        return False
    build_engine_ssi = REPO_ROOT / ".gerbil" / "smp-lib" / "tao3k" / "kontinuum" / "csrc" / "ffi-engine.ssi"
    if not serve_bin.is_file():
        return build_engine_ssi.is_file()
    if build_engine_ssi.is_file() and build_engine_ssi.stat().st_mtime > serve_bin.stat().st_mtime:
        return True
    return False
