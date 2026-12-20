# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Local model preset registry and Actor-Fanout server launch environment helpers for `chat_bench.py`."""

from __future__ import annotations

import argparse
from dataclasses import dataclass, field
import hashlib
import json
import os
from pathlib import Path
import shutil
import sys
from typing import Dict, List, Optional, Tuple

REPO_ROOT = Path(__file__).resolve().parents[2]


def _discover_main_repo_root(repo_root: Path) -> Path:
    """Resolve the primary checkout root when running inside a `git worktree`."""
    git_marker = repo_root / ".git"
    if git_marker.is_file():
        try:
            first_line = git_marker.read_text(encoding="utf-8", errors="ignore").splitlines()[0].strip()
            if first_line.startswith("gitdir:"):
                gitdir = Path(first_line.split(":", 1)[1].strip())
                if not gitdir.is_absolute():
                    gitdir = (repo_root / gitdir).resolve()
                # Worktree gitdir is `<common>/.git/worktrees/<name>`; common parent is `<common>`.
                if gitdir.parent.name == "worktrees" and gitdir.parent.parent.name == ".git":
                    return gitdir.parent.parent.parent
                commondir_file = gitdir / "commondir"
                if commondir_file.is_file():
                    cd = Path(commondir_file.read_text(encoding="utf-8", errors="ignore").strip())
                    if not cd.is_absolute():
                        cd = (gitdir / cd).resolve()
                    if cd.name == ".git":
                        return cd.parent
        except Exception:
            pass
    return repo_root


MAIN_REPO_ROOT = _discover_main_repo_root(REPO_ROOT)
DEFAULT_SERVE_BIN = REPO_ROOT / ".gerbil" / "bin" / "kontinuum"
_SPECS_DIR = REPO_ROOT / "profiles" / "inference" / "specs"


def _load_profile_spec_json(name: str) -> Dict[str, object]:
    p = _SPECS_DIR / name
    if not p.is_file():
        return {}
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def _resolve_profile_gguf_from_specs(family_prefix: str, fallback: str) -> str:
    """Resolve `.cache/models/<checkpoint-dir>/<checkpoint-file>` dynamically from `profiles/inference/specs/*.json`."""
    cat = _load_profile_spec_json("model-catalog-default.json")
    active = cat.get("active-profile-ids")
    target_pid: Optional[str] = None
    if isinstance(active, list):
        for pid in active:
            if isinstance(pid, str) and pid.startswith(family_prefix):
                target_pid = pid
                break
    # Scan spec JSONs under profiles/inference/specs/ for matching profile-id.
    if target_pid and _SPECS_DIR.is_dir():
        for sp in sorted(_SPECS_DIR.glob("*.json")):
            obj = _load_profile_spec_json(sp.name)
            if obj.get("profile-id") == target_pid:
                cdir = obj.get("checkpoint-dir")
                cfile = obj.get("checkpoint-file")
                if isinstance(cdir, str) and cdir and isinstance(cfile, str) and cfile:
                    return f".cache/models/{cdir}/{cfile}"
    return fallback


def _resolve_default_enable_thinking() -> bool:
    srv = _load_profile_spec_json("host-symbiotic-serving-default.json")
    val = srv.get("enable-thinking")
    return bool(val) if isinstance(val, bool) else True


DEFAULT_ENABLE_THINKING: bool = _resolve_default_enable_thinking()
DEFAULT_CONFIG_DIR: Path = Path(os.environ.get("KONTINUUM_CONFIG_DIR") or str(REPO_ROOT / ".data" / "config"))
QWEN4_GGUF = _resolve_profile_gguf_from_specs(
    "qwen4-35b",
    ".cache/models/Qwen4-35B-A3B-Uncensored-GGUF/Qwen4-35B-A3B-Uncensored-Q4_K_M.gguf",
)
GEMMA4_GGUF = _resolve_profile_gguf_from_specs(
    "gemma4-26b",
    ".cache/models/Gemma4-26B-A4B-Uncensored-HauhauCS-Balanced/Gemma4-26B-A4B-Uncensored-HauhauCS-Balanced-Q4_K_M.gguf",
)
OPENJEV_TOK = ".cache/models/openjev-4b/tokenizer/tokenizer.json"


def _profile_checkpoint_exists(pid: str) -> bool:
    mroot = discover_models_root()
    if mroot is None or not _SPECS_DIR.is_dir():
        return False
    for sp in sorted(_SPECS_DIR.glob("*.json")):
        obj = _load_profile_spec_json(sp.name)
        if obj.get("profile-id") == pid:
            cdir = obj.get("checkpoint-dir")
            cfile = obj.get("checkpoint-file")
            if isinstance(cdir, str) and cdir and isinstance(cfile, str) and cfile:
                return (mroot / cdir / cfile).is_file()
    return False


def _profile_id_for_preset(preset_name: str) -> Optional[str]:
    cat = _load_profile_spec_json("model-catalog-default.json")
    active = [p for p in (cat.get("active-profile-ids") or []) if isinstance(p, str)]
    prefix_map = {
        "gemma4-26b": "gemma4-26b",
        "qwen4-35b": "qwen4-35b",
        "openjev-4b-idwr": "openjev-4b",
    }
    pfx = prefix_map.get(preset_name)
    if not pfx:
        return None
    base_pid = next((pid for pid in active if pid.startswith(pfx)), None)
    if base_pid and not _profile_checkpoint_exists(base_pid):
        unc_pid = f"{base_pid}-uncensored"
        if _profile_checkpoint_exists(unc_pid):
            return unc_pid
    return base_pid


def sync_chat_bench_config_dir(config_dir: Path, spec: PresetSpec, enable_thinking: bool) -> Path:
    """Maintain `<config-dir>` (`interface.ss`, `models.json`, `serving.json`) dynamically for `kontinuum`."""
    config_dir.mkdir(parents=True, exist_ok=True)
    # 1. Maintain `serving.json` override (`enable-thinking`) preserving any user-tuned fields.
    srv_path = config_dir / "serving.json"
    srv_obj: Dict[str, object] = {}
    if srv_path.is_file():
        try:
            loaded = json.loads(srv_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                srv_obj = loaded
        except Exception:
            srv_obj = {}
    srv_obj["enable-thinking"] = bool(enable_thinking)
    srv_path.write_text(json.dumps(srv_obj, indent=2) + "\n", encoding="utf-8")

    # 2. Maintain `models.json` override (`default-model-id` / `active-profile-ids`) preserving user edits.
    mod_path = config_dir / "models.json"
    mod_obj: Dict[str, object] = {}
    if mod_path.is_file():
        try:
            loaded = json.loads(mod_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                mod_obj = loaded
        except Exception:
            mod_obj = {}
    base_cat = _load_profile_spec_json("model-catalog-default.json")
    if "active-profile-ids" not in mod_obj and isinstance(base_cat.get("active-profile-ids"), list):
        mod_obj["active-profile-ids"] = list(base_cat["active-profile-ids"])
    target_pid = _profile_id_for_preset(spec.name)
    if target_pid:
        mod_obj["default-model-id"] = target_pid
        act = mod_obj.get("active-profile-ids")
        if isinstance(act, list) and target_pid not in act:
            act.append(target_pid)
    mod_path.write_text(json.dumps(mod_obj, indent=2) + "\n", encoding="utf-8")

    # 3. Ensure `interface.ss` layers `./models.json` and `./serving.json` over `./defaults/*.json`.
    iface_path = config_dir / "interface.ss"
    if not iface_path.is_file():
        iface_path.write_text(
            ";;; Declarative Dynamic Configuration Interface (managed by chat_bench.py)\n"
            "(config-interface\n"
            "  (domain models\n"
            "    (json \"./defaults/models.json\")\n"
            "    (json \"./models.json\"))\n"
            "  (domain serving\n"
            "    (json \"./defaults/serving.json\")\n"
            "    (json \"./serving.json\"))\n"
            "  (domain headroom\n"
            "    (json \"./defaults/headroom.json\"))\n"
            "  (domain concurrency\n"
            "    (json \"./defaults/concurrency.json\"))\n"
            "  (domain grammars\n"
            "    (json \"./defaults/grammars.json\"))\n"
            "  (domain tile-catalog\n"
            "    (json \"./defaults/tile-catalog.json\"))\n"
            "  (domain epistemic-annihilation\n"
            "    (json \"./defaults/epistemic-annihilation.json\")))\n",
            encoding="utf-8",
        )
    return config_dir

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
    "openjev-4b-idwr": PresetSpec(
        name="openjev-4b-idwr",
        engine="idwr-sse",
        description="OpenJEV-4B Q4_0 Metal 3 C4-RewriterStack + Q4GpuArena + M-Cone chat via IDWR SSE gateway",
        required_paths=(
            ".cache/models/openjev-4b/backbone-q4_0.gguf",
            OPENJEV_TOK,
        ),
        default_model="openjev-4b",
    ),
    "idwr": PresetSpec(
        name="idwr",
        engine="idwr-sse",
        description="Multi-model IDWR gateway (live `/model` swap: openjev-4b / gemma-4-26b-a4b / qwen4-35b-a3b)",
        required_paths=(QWEN4_GGUF, GEMMA4_GGUF),
        default_model="gemma-4-26b-a4b",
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
    "openjev-4b-idwr",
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
    if p.is_absolute():
        return p
    local = REPO_ROOT / p
    if local.exists():
        return local
    if MAIN_REPO_ROOT != REPO_ROOT:
        shared = MAIN_REPO_ROOT / p
        if shared.exists():
            return shared
    # Also support `KONTINUUM_MODELS_ROOT` for `.cache/models/...` paths.
    env_models = os.environ.get("KONTINUUM_MODELS_ROOT")
    if env_models and rel_or_abs.startswith(".cache/models/"):
        cand = Path(env_models) / rel_or_abs[len(".cache/models/") :]
        if cand.exists():
            return cand
    return local


def discover_models_root() -> Optional[Path]:
    env_models = os.environ.get("KONTINUUM_MODELS_ROOT")
    if env_models:
        p = Path(env_models)
        if p.is_dir():
            return p
    for root in (REPO_ROOT, MAIN_REPO_ROOT):
        cand = root / ".cache" / "models"
        if cand.is_dir():
            return cand
    return None


def resolve_default_serve_bin() -> Path:
    candidates: List[Path] = []
    gp = os.environ.get("GERBIL_PATH")
    if gp:
        candidates.append(Path(gp) / "bin" / "kontinuum")
    for root in (REPO_ROOT, MAIN_REPO_ROOT):
        candidates.extend(
            [
                root / ".gerbil" / "bin" / "kontinuum",
                root / ".gerbil" / "smp-home" / "bin" / "kontinuum",
                root / ".gerbil" / "bin" / "kontinuum-serve",
            ]
        )
    for cand in candidates:
        if cand.is_file() and os.access(cand, os.X_OK):
            return cand
    return DEFAULT_SERVE_BIN


def preset_missing_paths(spec: PresetSpec) -> List[str]:
    return [p for p in spec.required_paths if not resolve_repo_path(p).exists()]


def choose_auto_preset() -> str:
    for name in AUTO_PRESET_ORDER:
        if not preset_missing_paths(PRESETS[name]):
            return name
    return "openjev-4b"


def print_presets() -> None:
    models_root = discover_models_root()
    suffix = f", models={models_root}" if models_root is not None else ""
    print(f"Available presets (repo={REPO_ROOT}{suffix}):\n")
    for name in PRESETS:
        spec = PRESETS[name]
        missing = preset_missing_paths(spec)
        status = "READY  " if not missing else "MISSING"
        print(f"  [{status}] {name:<17} ({spec.engine:<15}) {spec.description}")
        if missing:
            print(f"            missing: {', '.join(missing)}")


def discover_toolchain_gerbil_home() -> Optional[Path]:
    candidates: List[Path] = []
    env_bin = os.environ.get("KONTINUUM_TOOLCHAIN_GERBIL_BIN")
    if env_bin:
        p = Path(env_bin)
        candidates.append(p.parent.parent if p.is_file() else p.parent)
    env_home = os.environ.get("GERBIL_HOME")
    if env_home:
        candidates.append(Path(env_home))
    # Prefer workspace-sibling SMP toolchain when present (matches `.gerbil/smp-home/lib` ABI).
    search_bases: List[Path] = []
    for root in (REPO_ROOT, MAIN_REPO_ROOT):
        for base in (root.parent, root.parent.parent):
            if base not in search_bases:
                search_bases.append(base)
    for base in search_bases:
        candidates.extend(
            [
                base / "gerbil-smp-kontinuum" / "build",
                base / "worktrees" / "gerbil-smp-kontinuum" / "build",
                base / "gerbil-smp" / "build",
            ]
        )
    # Fall back to `gxi` / `gerbil` installed on PATH (e.g. Homebrew `gerbil-scheme@0.19`).
    for exe_name in ("gxi", "gerbil"):
        found = shutil.which(exe_name)
        if found:
            resolved = Path(found).resolve()
            if resolved.parent.name == "bin":
                candidates.append(resolved.parent.parent)
    seen = set()
    for home in candidates:
        key = str(home)
        if key in seen:
            continue
        seen.add(key)
        if (home / "bin" / "gxi").is_file():
            return home
    return None


def _active_gerbil_path(env: Dict[str, str]) -> Path:
    cur = env.get("GERBIL_PATH")
    if cur:
        p = Path(cur)
        if (p / "lib").is_dir():
            return p
    smp_home = REPO_ROOT / ".gerbil" / "smp-home"
    std_home = REPO_ROOT / ".gerbil"
    smp_has = (smp_home / "lib" / "tao3k" / "kontinuum").is_dir()
    std_has = (std_home / "lib" / "tao3k" / "kontinuum").is_dir()
    if smp_has and std_has:
        probe = Path("lib") / "tao3k" / "kontinuum" / "server" / "delimited-control" / "http-sse.ssi"
        smp_mt = (smp_home / probe).stat().st_mtime if (smp_home / probe).is_file() else 0.0
        std_mt = (std_home / probe).stat().st_mtime if (std_home / probe).is_file() else 0.0
        return std_home if std_mt >= smp_mt else smp_home
    if std_has:
        return std_home
    if smp_has:
        return smp_home
    return smp_home if smp_home.is_dir() else std_home


def _dedup_paths(items: List[str]) -> List[str]:
    out: List[str] = []
    seen = set()
    for item in items:
        if item and item not in seen:
            seen.add(item)
            out.append(item)
    return out


def apply_toolchain_env(env: Dict[str, str], toolchain_home: Optional[Path]) -> None:
    gerbil_path = _active_gerbil_path(env)
    env["GERBIL_PATH"] = str(gerbil_path)

    active_lib = gerbil_path / "lib"
    if (active_lib / "tao3k" / "kontinuum").is_dir():
        # Strictly isolate active build artifacts so stale sibling `.gerbil/lib`
        # or `.gerbil/smp-lib` bundles can never be co-loaded via dlopen.
        loadpath_candidates = [str(active_lib)]
    else:
        loadpath_candidates = [
            str(active_lib),
            str(REPO_ROOT / ".gerbil" / "smp-home" / "lib"),
            str(REPO_ROOT / ".gerbil" / "lib"),
        ]
    lib_dirs: List[str] = []
    if toolchain_home is not None:
        env["GERBIL_HOME"] = str(toolchain_home)
        env["GERBIL_GSC"] = str(toolchain_home / "bin" / "gsc")
        loadpath_candidates.append(str(toolchain_home / "lib"))
        lib_dirs.append(str(toolchain_home / "lib"))
    loadpath_candidates.append(str(REPO_ROOT))
    prev_lp = env.get("GERBIL_LOADPATH", "")
    if prev_lp:
        for seg in prev_lp.split(":"):
            if seg and Path(seg).name != "smp-lib":
                loadpath_candidates.append(seg)
    existing_lp = [p for p in _dedup_paths(loadpath_candidates) if Path(p).is_dir()]
    env["GERBIL_LOADPATH"] = ":".join(existing_lp or [str(REPO_ROOT)])

    active_rt = gerbil_path / "runtime"
    rt_candidates = (
        (active_rt,)
        if active_rt.is_dir()
        else (
            REPO_ROOT / ".gerbil" / "smp-home" / "runtime",
            REPO_ROOT / ".gerbil" / "runtime",
            MAIN_REPO_ROOT / ".gerbil" / "runtime",
        )
    )
    for rt_dir in rt_candidates:
        if rt_dir.is_dir():
            lib_dirs.append(str(rt_dir))
    dyn_var = "DYLD_FALLBACK_LIBRARY_PATH" if sys.platform == "darwin" else "LD_LIBRARY_PATH"
    prev_dyn = env.get(dyn_var, "")
    if prev_dyn:
        lib_dirs.extend(prev_dyn.split(":"))
    env[dyn_var] = ":".join(_dedup_paths(lib_dirs))

    models_root = discover_models_root()
    if models_root is not None and not env.get("KONTINUUM_MODELS_ROOT"):
        env["KONTINUUM_MODELS_ROOT"] = str(models_root)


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
    # Resolve relative preset asset paths so git worktrees find shared `.cache/models`.
    for path_key in (
        "KONTINUUM_MODEL_DIR",
        "KONTINUUM_TOKENIZER_PATH",
        "KONTINUUM_DRAFT_MODEL_DIR",
        "KONTINUUM_LOOP_OVERLAY",
    ):
        raw_val = env.get(path_key)
        if raw_val:
            env[path_key] = str(resolve_repo_path(raw_val))
    env["KONTINUUM_HOST"] = args.host
    env["KONTINUUM_PORT"] = str(port)
    apply_toolchain_env(env, toolchain_home)
    return env


def _compiled_serve_ssi_paths() -> List[Path]:
    src_rels = (
        Path("server") / "http-plane" / "kontinuum-serve.ss",
        Path("server") / "delimited-control" / "serve.ss",
        Path("server") / "delimited-control" / "cli.ss",
        Path("server") / "delimited-control" / "http-sse.ss",
        Path("server") / "delimited-control" / "streaming.ss",
        Path("server") / "idwr-mesh" / "worker-process.ss",
        Path("runtime") / "residency" / "features" / "idwr-mesh" / "full-rt-rpc.ss",
        Path("runtime") / "residency" / "features" / "idwr-mesh" / "full-rt-rpc-client.ss",
        Path("runtime") / "residency" / "features" / "idwr-mesh" / "wave-session-runner.ss",
        Path("runtime") / "residency" / "features" / "idwr-mesh" / "full-rt-span-bridge.ss",
        Path("runtime") / "residency" / "features" / "idwr-tape-prewarm" / "tape-prewarm.ss",
        Path("runtime") / "dynamical-stability" / "features" / "wavefront-bridge" / "objects.ss",
        Path("profiles") / "config" / "dynamical-stability.ss",
        Path("runtime") / "residency" / "features" / "residency-guard" / "adaptive-circuit-breaker.ss",
        Path("runtime") / "wavefront" / "composable-rewriter-stack.ss",
        Path("runtime") / "wavefront" / "device-program.ss",
        Path("runtime") / "wavefront" / "pre-wired-inram-strided.ss",
        Path("runtime") / "epistemic-collapse" / "dflash-block-drafter.ss",
        Path("runtime") / "epistemic-collapse" / "entropy-certificate-bridge.ss",
        Path("runtime") / "epistemic-collapse" / "features" / "jacobi-lookahead" / "tree-grammar-driver.ss",
        Path("runtime") / "epistemic-collapse" / "features" / "jacobi-lookahead" / "shannon-bpat-optimality-policy.ss",
        Path("runtime") / "inference-engine" / "bpe-tokenizer.ss",
        Path("kernel") / "tile-pipeline" / "features" / "graph-ast" / "graph-pipeline-objects.ss",
        Path("std") / "algorithms" / "serving-acceleration-policy.ss",
        Path("std") / "algorithms" / "weight-wiring-and-attention-cert-policy.ss",
        Path("std") / "algorithms" / "entropy-feedback-telemetry-policy.ss",
        Path("std") / "algorithms" / "resumable-wiring-and-holographic-moe-policy.ss",
        Path("std") / "algorithms" / "certificate-morph-and-swap-guard-policy.ss",
        Path("runtime") / "residency" / "features" / "idwr-mesh" / "weight-wiring-scheduler.ss",
        Path("runtime") / "residency" / "features" / "idwr-mesh" / "worker-acceleration-telemetry.ss",
        Path("std") / "algorithms" / "breaker-birth-and-sse-framing-policy.ss",
    )
    found: List[Path] = []
    for rel in src_rels:
        p = REPO_ROOT / rel
        if p.is_file():
            found.append(p)
    for rt_dir in (
        REPO_ROOT / ".gerbil" / "smp-home" / "runtime",
        REPO_ROOT / ".gerbil" / "runtime",
    ):
        for lib_name in ("libkontinuum_substrate.dylib", "libkontinuum_substrate.so"):
            p = rt_dir / lib_name
            if p.is_file():
                found.append(p)
    return found


def compute_serve_sources_sha256() -> str:
    """Deterministic SHA-256 content digest over critical AOT server sources & substrate dylib."""
    h = hashlib.sha256()
    for p in _compiled_serve_ssi_paths():
        try:
            rel = str(p.relative_to(REPO_ROOT))
        except ValueError:
            rel = str(p)
        h.update(rel.encode("utf-8"))
        h.update(b"\0")
        h.update(p.read_bytes())
        h.update(b"\0")
    return h.hexdigest()


def serve_bin_fingerprint_path(serve_bin: Path) -> Path:
    return serve_bin.with_name(serve_bin.name + ".sha256")


def write_serve_bin_fingerprint(serve_bin: Path) -> Path:
    fp = serve_bin_fingerprint_path(serve_bin)
    fp.write_text(compute_serve_sources_sha256() + "\n", encoding="utf-8")
    return fp


def serve_bin_staleness_reason(
    serve_bin: Path,
    explicit_bin: bool,
    force_serve_dev: bool,
) -> Optional[str]:
    if force_serve_dev:
        return "--serve-dev"
    if explicit_bin:
        return None
    if not serve_bin.is_file():
        return f"missing {serve_bin.name}"
    fp = serve_bin_fingerprint_path(serve_bin)
    if fp.is_file():
        recorded = fp.read_text(encoding="utf-8", errors="ignore").strip()
        if recorded and recorded == compute_serve_sources_sha256():
            return None
        return "source content changed since AOT build"
    compiled_ssis = _compiled_serve_ssi_paths()
    bin_mtime = serve_bin.stat().st_mtime
    newer = [p for p in compiled_ssis if p.stat().st_mtime > bin_mtime]
    if newer:
        sample = newer[0].name
        extra = f" (+{len(newer) - 1} more)" if len(newer) > 1 else ""
        return f"mtime newer: {sample}{extra}"
    return None


def should_use_serve_dev(serve_bin: Path, explicit_bin: bool, force_serve_dev: bool) -> bool:
    return serve_bin_staleness_reason(serve_bin, explicit_bin, force_serve_dev) is not None
