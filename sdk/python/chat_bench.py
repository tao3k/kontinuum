#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["openai>=1.0"]
# ///
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Single-command interactive chat & speed benchmark CLI (`openai` Python SDK).

Manages the full `kontinuum-serve` lifecycle in one script:
  1. Launches `.gerbil/bin/kontinuum-serve` on a free localhost port (or custom `--port`).
  2. Polls `/health` until ready (showing startup diagnostics on error).
  3. Opens a streaming OpenAI-SDK chat window printing TTFT, decode tok/s, ITL, and e2e tok/s.
  4. Gracefully terminates `kontinuum-serve` (`SIGTERM`, fallback `SIGKILL`) on `/quit`,
     Ctrl-D, Ctrl-C, SIGHUP, SIGTERM, or uncaught exception, printing the shutdown slab line.

Pass `--base-url http://127.0.0.1:PORT` to attach to an already-running server instead.

Examples:
    python3 sdk/python/chat_bench.py                         # default preset: 3b (max M2 Metal)
    python3 sdk/python/chat_bench.py --preset 3b-draft       # Qwen2.5-3B + 0.5B draft (code)
    python3 sdk/python/chat_bench.py --preset 0.5b           # Qwen2.5-0.5B Q4_0 (~186-230 tok/s)
    python3 sdk/python/chat_bench.py --preset 27b            # 27B T=1 q2t max cold speed
    python3 sdk/python/chat_bench.py --preset 27b-loop       # 27B T=3 q2t looped (max warm speed)
    python3 sdk/python/chat_bench.py --preset 27b-5g         # 27B T=3 mmap 5.1 GB low-RAM mode
    python3 sdk/python/chat_bench.py --base-url http://127.0.0.1:8080
"""

from __future__ import annotations

import argparse
import atexit
from collections import deque
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import threading
import time
from typing import Deque, Dict, List, Optional, Tuple
import urllib.request

try:
    import readline  # noqa: F401 - enables line editing & history in TTY
except ImportError:
    pass

from openai import OpenAI

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_SERVE_BIN = REPO_ROOT / ".gerbil" / "bin" / "kontinuum-serve"

PRESETS: Dict[str, Dict[str, str]] = {
    "3b": {
        "KONTINUUM_BACKEND": "metal",
        "KONTINUUM_MODEL_DIR": ".cache/models/Qwen2.5-3B-Instruct",
        "KONTINUUM_FORMAT": "auto",
        "KONTINUUM_DTYPE": "q4_0",
        "KONTINUUM_KV_DTYPE": "q8_0",
        "KONTINUUM_LINEAR_MODE": "fast",
        "KONTINUUM_SELF_SPEC": "off",
        "KONTINUUM_MAX_BATCH": "16",
        "KONTINUUM_MAX_SEQ_LEN": "4096",
        "KONTINUUM_PREFILL_CHUNK": "64",
        "KONTINUUM_PREFILL_CHUNK_MODE": "adaptive",
        "KONTINUUM_PREFILL_CHUNK_MAX": "256",
        "KONTINUUM_SKIP_HW_CALIB": "1",
    },
    "3b-draft": {
        "KONTINUUM_BACKEND": "metal",
        "KONTINUUM_MODEL_DIR": ".cache/models/Qwen2.5-3B-Instruct",
        "KONTINUUM_FORMAT": "auto",
        "KONTINUUM_DTYPE": "q4_0",
        "KONTINUUM_KV_DTYPE": "q8_0",
        "KONTINUUM_LINEAR_MODE": "fast",
        "KONTINUUM_DRAFT_MODEL_DIR": ".cache/models/Qwen2.5-0.5B-Instruct",
        "KONTINUUM_DRAFT_DTYPE": "q4_0",
        "KONTINUUM_DRAFT_K": "1",
        "KONTINUUM_DRAFT_MIN_PROB": "0.35",
        "KONTINUUM_DRAFT_ADAPTIVE": "1",
        "KONTINUUM_SELF_SPEC": "tree",
        "KONTINUUM_SELF_SPEC_WINDOW": "5",
        "KONTINUUM_MAX_BATCH": "16",
        "KONTINUUM_MAX_SEQ_LEN": "4096",
        "KONTINUUM_PREFILL_CHUNK": "64",
        "KONTINUUM_PREFILL_CHUNK_MODE": "adaptive",
        "KONTINUUM_PREFILL_CHUNK_MAX": "256",
        "KONTINUUM_SKIP_HW_CALIB": "1",
    },
    "0.5b": {
        "KONTINUUM_BACKEND": "metal",
        "KONTINUUM_MODEL_DIR": ".cache/models/Qwen2.5-0.5B-Instruct",
        "KONTINUUM_FORMAT": "auto",
        "KONTINUUM_DTYPE": "q4_0",
        "KONTINUUM_KV_DTYPE": "q8_0",
        "KONTINUUM_LINEAR_MODE": "fast",
        "KONTINUUM_SELF_SPEC": "off",
        "KONTINUUM_MAX_BATCH": "16",
        "KONTINUUM_MAX_SEQ_LEN": "4096",
        "KONTINUUM_PREFILL_CHUNK": "64",
        "KONTINUUM_PREFILL_CHUNK_MODE": "adaptive",
        "KONTINUUM_PREFILL_CHUNK_MAX": "256",
        "KONTINUUM_SKIP_HW_CALIB": "1",
    },
    "27b": {
        "KONTINUUM_BACKEND": "metal",
        "KONTINUUM_MODEL_DIR": ".cache/models/Ternary-Bonsai-2.5-27B/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
        "KONTINUUM_FORMAT": "gguf",
        "KONTINUUM_DTYPE": "ptq1_0",
        "KONTINUUM_LINEAR_MODE": "fast",
        "KONTINUUM_WEIGHT_MEM": "q2t",
        "KONTINUUM_KV_DTYPE": "q8_0",
        "KONTINUUM_SSM_DECOUPLED": "1",
        "KONTINUUM_SSM_STATE": "q8_0",
        "KONTINUUM_GDN_STATE_Q8": "1",
        "KONTINUUM_SSM_SLOTS": "10",
        "KONTINUUM_MAX_MEM_MB": "0",
        "KONTINUUM_MAX_BATCH": "32",
        "KONTINUUM_MAX_SEQ_LEN": "4096",
        "KONTINUUM_TOKENS_PER_BLOCK": "64",
        "KONTINUUM_PREFILL_CHUNK": "64",
        "KONTINUUM_PREFILL_CHUNK_MODE": "adaptive",
        "KONTINUUM_PREFILL_CHUNK_MAX": "256",
        "KONTINUUM_SELF_SPEC": "off",
        "KONTINUUM_SKIP_HW_CALIB": "1",
    },
    "27b-loop": {
        "KONTINUUM_BACKEND": "metal",
        "KONTINUUM_MODEL_DIR": ".cache/models/Ternary-Bonsai-2.5-27B/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
        "KONTINUUM_FORMAT": "gguf",
        "KONTINUUM_DTYPE": "ptq1_0",
        "KONTINUUM_LINEAR_MODE": "fast",
        "KONTINUUM_WEIGHT_MEM": "q2t",
        "KONTINUUM_KV_DTYPE": "q8_0",
        "KONTINUUM_SSM_DECOUPLED": "1",
        "KONTINUUM_SSM_STATE": "q8_0",
        "KONTINUUM_GDN_STATE_Q8": "1",
        "KONTINUUM_SSM_SLOTS": "10",
        "KONTINUUM_MAX_MEM_MB": "0",
        "KONTINUUM_MAX_BATCH": "32",
        "KONTINUUM_MAX_SEQ_LEN": "4096",
        "KONTINUUM_TOKENS_PER_BLOCK": "64",
        "KONTINUUM_PREFILL_CHUNK": "64",
        "KONTINUUM_PREFILL_CHUNK_MODE": "adaptive",
        "KONTINUUM_PREFILL_CHUNK_MAX": "256",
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
        "KONTINUUM_SKIP_HW_CALIB": "1",
    },
    "27b-5g": {
        "KONTINUUM_BACKEND": "metal",
        "KONTINUUM_MODEL_DIR": ".cache/models/Ternary-Bonsai-2.5-27B/Ternary-Bonsai-2.5-27B-PTQ1_0.gguf",
        "KONTINUUM_FORMAT": "gguf",
        "KONTINUUM_DTYPE": "ptq1_0",
        "KONTINUUM_LINEAR_MODE": "fast",
        "KONTINUUM_WEIGHT_MEM": "mmap",
        "KONTINUUM_KV_DTYPE": "q8_0",
        "KONTINUUM_SSM_DECOUPLED": "1",
        "KONTINUUM_SSM_STATE": "q8_0",
        "KONTINUUM_GDN_STATE_Q8": "1",
        "KONTINUUM_SSM_SLOTS": "10",
        "KONTINUUM_MAX_MEM_MB": "5120",
        "KONTINUUM_MAX_BATCH": "32",
        "KONTINUUM_MAX_SEQ_LEN": "4096",
        "KONTINUUM_TOKENS_PER_BLOCK": "64",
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
        "KONTINUUM_SKIP_HW_CALIB": "1",
    },
}


def pick_free_port(host: str = "127.0.0.1") -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind((host, 0))
        return int(s.getsockname()[1])


def normalize_base_url(raw: str) -> str:
    url = raw.rstrip("/")
    return url if url.endswith("/v1") else f"{url}/v1"


def build_server_env(args: argparse.Namespace, port: int) -> Dict[str, str]:
    env = os.environ.copy()
    env.update(PRESETS[args.preset])
    if args.model_dir:
        env["KONTINUUM_MODEL_DIR"] = args.model_dir
        env.pop("KONTINUUM_LOOP_OVERLAY", None)
        if args.draft_dir is None:
            env.pop("KONTINUUM_DRAFT_MODEL_DIR", None)
    if args.draft_dir is not None:
        if args.draft_dir == "":
            env.pop("KONTINUUM_DRAFT_MODEL_DIR", None)
        else:
            env["KONTINUUM_DRAFT_MODEL_DIR"] = args.draft_dir
            env.setdefault("KONTINUUM_DRAFT_DTYPE", args.dtype or "q4_0")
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

    lib_dirs = [str(REPO_ROOT / ".gerbil" / "runtime")]
    smp_lib = REPO_ROOT.parent / "gerbil-smp-kontinuum" / "build" / "lib"
    if smp_lib.is_dir():
        lib_dirs.append(str(smp_lib))
    prev_dyld = env.get("DYLD_FALLBACK_LIBRARY_PATH", "")
    if prev_dyld:
        lib_dirs.append(prev_dyld)
    env["DYLD_FALLBACK_LIBRARY_PATH"] = ":".join(lib_dirs)
    return env


class ManagedServer:
    """Starts `kontinuum-serve` in its own session and guarantees clean SIGTERM teardown."""

    def __init__(
        self,
        serve_bin: Path,
        env: Dict[str, str],
        host: str,
        port: int,
        startup_timeout: float,
        gambit_opts: str,
        log_path: Optional[str] = None,
    ) -> None:
        self.serve_bin = serve_bin
        self.env = env
        self.host = host
        self.port = port
        self.startup_timeout = startup_timeout
        self.gambit_opts = gambit_opts
        self.log_path = log_path
        self.base_url = f"http://{host}:{port}/v1"
        self.proc: Optional[subprocess.Popen[str]] = None
        self.logs: Deque[str] = deque(maxlen=200)
        self._lock = threading.Lock()
        self._stopped = False
        self._log_fh = None
        self._reader: Optional[threading.Thread] = None

    def _drain_stdout(self) -> None:
        assert self.proc is not None and self.proc.stdout is not None
        for line in self.proc.stdout:
            text = line.rstrip("\r\n")
            self.logs.append(text)
            if self._log_fh is not None:
                self._log_fh.write(line)
                self._log_fh.flush()

    def start(self) -> str:
        if not self.serve_bin.is_file():
            raise FileNotFoundError(
                f"Missing server binary: {self.serve_bin} (run `just build-serve` first)"
            )
        model_rel = self.env.get("KONTINUUM_MODEL_DIR", "")
        model_path = Path(model_rel) if os.path.isabs(model_rel) else (REPO_ROOT / model_rel)
        if not model_path.exists():
            raise FileNotFoundError(f"Model path does not exist: {model_path}")
        if self.log_path:
            self._log_fh = open(self.log_path, "w", encoding="utf-8")

        cmd = [str(self.serve_bin), self.gambit_opts]
        t0 = time.perf_counter()
        print(
            f"[server] starting {model_rel} on {self.host}:{self.port} "
            f"(backend={self.env.get('KONTINUUM_BACKEND')}, spec={self.env.get('KONTINUUM_SELF_SPEC')})...",
            flush=True,
        )
        # Isolated session keeps terminal Ctrl-C scoped to Python so teardown stays graceful.
        self.proc = subprocess.Popen(
            cmd,
            cwd=str(REPO_ROOT),
            env=self.env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            start_new_session=True,
        )
        atexit.register(self.stop, True)
        self._reader = threading.Thread(target=self._drain_stdout, daemon=True)
        self._reader.start()

        health_url = f"http://{self.host}:{self.port}/health"
        deadline = t0 + self.startup_timeout
        while time.perf_counter() < deadline:
            if self.proc.poll() is not None:
                if self._reader:
                    self._reader.join(timeout=1.0)
                tail = "\n".join(list(self.logs)[-25:])
                raise RuntimeError(
                    f"kontinuum-serve exited early (rc={self.proc.returncode}):\n{tail}"
                )
            try:
                with urllib.request.urlopen(health_url, timeout=1.0) as resp:
                    if resp.status == 200:
                        print(
                            f"[server] ready in {time.perf_counter() - t0:.2f}s (pid={self.proc.pid})",
                            flush=True,
                        )
                        return self.base_url
            except Exception:
                time.sleep(0.15)

        self.stop(quiet=True)
        tail = "\n".join(list(self.logs)[-25:])
        raise TimeoutError(
            f"kontinuum-serve did not become healthy within {self.startup_timeout:.0f}s:\n{tail}"
        )

    def stop(self, quiet: bool = False) -> None:
        with self._lock:
            if self._stopped:
                return
            self._stopped = True
            proc = self.proc
        if proc is None:
            return
        if proc.poll() is None:
            if not quiet:
                print(f"[server] stopping pid={proc.pid} (SIGTERM)...", flush=True)
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                proc.wait(timeout=10.0)
            except subprocess.TimeoutExpired:
                if not quiet:
                    print(f"[server] pid={proc.pid} did not exit in 10s; sending SIGKILL", file=sys.stderr)
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait(timeout=5.0)
        if self._reader is not None:
            self._reader.join(timeout=1.0)
        if self._log_fh is not None:
            try:
                self._log_fh.close()
            except Exception:
                pass
        if not quiet:
            summary = next((ln.strip() for ln in reversed(self.logs) if "SHUTDOWN" in ln), "")
            suffix = f" ({summary})" if summary else ""
            print(f"[server] stopped rc={proc.returncode}{suffix}", flush=True)

    def __enter__(self) -> "ManagedServer":
        self.start()
        return self

    def __exit__(self, _exc_type, _exc, _tb) -> None:
        self.stop(quiet=False)


def resolve_model(client: OpenAI, requested: Optional[str]) -> str:
    if requested:
        return requested
    try:
        models = client.models.list()
        if models.data:
            return models.data[0].id
    except Exception:
        pass
    return "kontinuum"


def fetch_server_metrics(base_url: str) -> Optional[Dict[str, object]]:
    root = base_url[:-3] if base_url.endswith("/v1") else base_url
    try:
        with urllib.request.urlopen(f"{root}/metrics", timeout=3.0) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        print(f"[metrics unavailable: {exc}]", file=sys.stderr)
        return None


def print_server_metrics(base_url: str) -> None:
    data = fetch_server_metrics(base_url)
    if not data:
        return
    for key in ("self_spec", "draft_provider", "external_draft"):
        if key in data and isinstance(data[key], dict):
            print(f"  {key}: {json.dumps(data[key], sort_keys=True)}")


def run_turn(
    client: OpenAI,
    model: str,
    messages: List[Dict[str, str]],
    max_tokens: int,
    temperature: float,
    stream: bool,
    raw_completions: bool,
) -> Tuple[str, int, int, float, float, bool]:
    """Execute one request and return (text, prompt_toks, comp_toks, ttft_s, total_s, exact_usage)."""
    t0 = time.perf_counter()
    first_tok_t: Optional[float] = None
    chunks: List[str] = []
    non_empty_chunks = 0
    prompt_toks = 0
    comp_toks = 0
    exact_usage = False

    if raw_completions:
        prompt = messages[-1]["content"]
        if stream:
            resp = client.completions.create(
                model=model,
                prompt=prompt,
                max_tokens=max_tokens,
                temperature=temperature,
                stream=True,
                stream_options={"include_usage": True},
            )
            for ev in resp:
                if ev.choices:
                    delta = ev.choices[0].text or ""
                    if delta:
                        if first_tok_t is None:
                            first_tok_t = time.perf_counter()
                        non_empty_chunks += 1
                        chunks.append(delta)
                        sys.stdout.write(delta)
                        sys.stdout.flush()
                if getattr(ev, "usage", None):
                    prompt_toks = int(ev.usage.prompt_tokens or 0)
                    comp_toks = int(ev.usage.completion_tokens or 0)
                    exact_usage = True
        else:
            resp = client.completions.create(
                model=model,
                prompt=prompt,
                max_tokens=max_tokens,
                temperature=temperature,
                stream=False,
            )
            first_tok_t = time.perf_counter()
            text = (resp.choices[0].text or "") if resp.choices else ""
            chunks.append(text)
            sys.stdout.write(text)
            sys.stdout.flush()
            if getattr(resp, "usage", None):
                prompt_toks = int(resp.usage.prompt_tokens or 0)
                comp_toks = int(resp.usage.completion_tokens or 0)
                exact_usage = True
    elif stream:
        resp = client.chat.completions.create(
            model=model,
            messages=messages,  # type: ignore[arg-type]
            max_tokens=max_tokens,
            temperature=temperature,
            stream=True,
            stream_options={"include_usage": True},
        )
        for ev in resp:
            if ev.choices:
                delta = ev.choices[0].delta.content or ""
                if delta:
                    if first_tok_t is None:
                        first_tok_t = time.perf_counter()
                    non_empty_chunks += 1
                    chunks.append(delta)
                    sys.stdout.write(delta)
                    sys.stdout.flush()
            if getattr(ev, "usage", None):
                prompt_toks = int(ev.usage.prompt_tokens or 0)
                comp_toks = int(ev.usage.completion_tokens or 0)
                exact_usage = True
    else:
        resp = client.chat.completions.create(
            model=model,
            messages=messages,  # type: ignore[arg-type]
            max_tokens=max_tokens,
            temperature=temperature,
            stream=False,
        )
        first_tok_t = time.perf_counter()
        text = (resp.choices[0].message.content or "") if resp.choices else ""
        chunks.append(text)
        sys.stdout.write(text)
        sys.stdout.flush()
        if getattr(resp, "usage", None):
            prompt_toks = int(resp.usage.prompt_tokens or 0)
            comp_toks = int(resp.usage.completion_tokens or 0)
            exact_usage = True

    t1 = time.perf_counter()
    total_s = max(t1 - t0, 1e-9)
    ttft_s = (first_tok_t - t0) if first_tok_t is not None else total_s
    if not exact_usage:
        comp_toks = non_empty_chunks
    return "".join(chunks), prompt_toks, comp_toks, ttft_s, total_s, exact_usage


def format_stats(
    prompt_toks: int, comp_toks: int, ttft_s: float, total_s: float, stream: bool, exact_usage: bool
) -> str:
    tag = "" if exact_usage else "~"
    e2e_tps = comp_toks / total_s if comp_toks > 0 else 0.0
    parts = [f"tokens={tag}{comp_toks}"]
    if prompt_toks > 0:
        parts.insert(0, f"prompt={prompt_toks}")
    if stream:
        decode_s = max(total_s - ttft_s, 1e-9)
        if comp_toks > 1:
            dec_tps = (comp_toks - 1) / decode_s
            itl_ms = (decode_s * 1000.0) / (comp_toks - 1)
            parts.append(f"TTFT={ttft_s * 1000.0:.1f}ms")
            parts.append(f"decode={tag}{dec_tps:.2f} tok/s ({itl_ms:.2f} ms/tok)")
        else:
            parts.append(f"TTFT={ttft_s * 1000.0:.1f}ms")
    parts.append(f"e2e={tag}{e2e_tps:.2f} tok/s")
    parts.append(f"total={total_s:.3f}s")
    return " | ".join(parts)


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        description="Single-command managed `kontinuum-serve` + OpenAI-SDK interactive chat & tok/s tester."
    )
    # Connection vs auto-managed server lifecycle
    p.add_argument(
        "--base-url",
        default=os.environ.get("KONTINUUM_BASE_URL"),
        help="Attach to an existing OpenAI-compatible server instead of spawning `kontinuum-serve`",
    )
    p.add_argument(
        "--preset",
        choices=sorted(PRESETS.keys()),
        default="3b",
        help="Auto-launched local model preset (default: 3b)",
    )
    p.add_argument("--serve-bin", default=str(DEFAULT_SERVE_BIN), help="Path to `kontinuum-serve` binary")
    p.add_argument("--host", default="127.0.0.1", help="Bind host for managed server (default: 127.0.0.1)")
    p.add_argument("--port", type=int, default=0, help="Bind port for managed server (0 = auto free port)")
    p.add_argument("--startup-timeout", type=float, default=120.0, help="Seconds to wait for /health")
    p.add_argument("--gambit-opts", default="-:p4,max-heap=2G", help="Gambit runtime options")
    p.add_argument("--server-log", default=None, help="Optional file path to mirror server stdout/stderr")
    # Optional preset overrides
    p.add_argument("--model-dir", default=None, help="Override KONTINUUM_MODEL_DIR")
    p.add_argument("--draft-dir", default=None, help="Override KONTINUUM_DRAFT_MODEL_DIR ('' disables)")
    p.add_argument("--dtype", default=None, help="Override KONTINUUM_DTYPE (e.g. q4_0, q8_0, ptq1_0)")
    p.add_argument("--backend", default=None, help="Override KONTINUUM_BACKEND (metal | cpu)")
    p.add_argument("--linear-mode", default=None, help="Override KONTINUUM_LINEAR_MODE (fast | audit)")
    p.add_argument("--spec", default=None, help="Override KONTINUUM_SELF_SPEC (off | tree | looped | dynamic)")
    p.add_argument("--window", type=int, default=None, help="Override KONTINUUM_SELF_SPEC_WINDOW")
    p.add_argument("--branch-k", type=int, default=None, help="Override KONTINUUM_DRAFT_K (1..4)")
    p.add_argument("--weight-mem", choices=("auto", "mmap", "q2t"), default=None, help="Override KONTINUUM_WEIGHT_MEM")
    p.add_argument("--max-mem-mb", type=int, default=None, help="Override KONTINUUM_MAX_MEM_MB (0 = no eviction)")
    # Chat / benchmark options
    p.add_argument("--api-key", default=os.environ.get("OPENAI_API_KEY", "kontinuum"), help="API key")
    p.add_argument("--model", default=None, help="Model ID (auto-detected from /v1/models if omitted)")
    p.add_argument("--system", default=None, help="Optional system prompt")
    p.add_argument("--max-tokens", type=int, default=256, help="Max completion tokens per turn")
    p.add_argument("--temperature", type=float, default=0.0, help="Sampling temperature (default: 0.0)")
    p.add_argument("--no-stream", action="store_true", help="Disable SSE streaming")
    p.add_argument("--completions", action="store_true", help="Use raw /v1/completions instead of chat")
    p.add_argument("--prompt", default=None, help="Run a single prompt and exit")
    return p.parse_args(argv)


def run_chat_session(base_url: str, args: argparse.Namespace, server: Optional[ManagedServer]) -> int:
    client = OpenAI(base_url=base_url, api_key=args.api_key)
    model = resolve_model(client, args.model)
    stream = not args.no_stream
    max_tokens = args.max_tokens
    temperature = args.temperature

    def init_messages() -> List[Dict[str, str]]:
        return [{"role": "system", "content": args.system}] if args.system else []

    messages = init_messages()
    tot_turns = 0
    tot_comp_toks = 0
    tot_wall_s = 0.0
    tot_ttft_s = 0.0

    if args.prompt is not None:
        messages.append({"role": "user", "content": args.prompt})
        reply, pt, ct, ttft_s, total_s, exact = run_turn(
            client, model, messages, max_tokens, temperature, stream, args.completions
        )
        if not reply.endswith("\n"):
            print()
        print(f"\n[speed] {format_stats(pt, ct, ttft_s, total_s, stream, exact)}")
        return 0

    mode = "completions" if args.completions else "chat"
    tag = f"preset={args.preset}" if server is not None else "external"
    print(
        f"Kontinuum Chat Bench ({tag}) | url={base_url} | model={model} | "
        f"mode={mode} | stream={stream} | max_tokens={max_tokens} | temp={temperature}"
    )
    print("Commands: /reset, /stats, /metrics, /logs, /max <N>, /temp <F>, /stream, /help, /quit\n")

    while True:
        try:
            user_text = input("You> ").strip()
        except (EOFError, KeyboardInterrupt):
            print("\nBye.")
            break
        if not user_text:
            continue
        if user_text in ("/quit", "/exit"):
            print("Bye.")
            break
        if user_text in ("/reset", "/clear"):
            messages = init_messages()
            print("[history cleared]\n")
            continue
        if user_text == "/help":
            print("Commands: /reset, /stats, /metrics, /logs, /max <N>, /temp <F>, /stream, /quit\n")
            continue
        if user_text == "/metrics":
            print_server_metrics(base_url)
            print()
            continue
        if user_text == "/logs":
            if server is None:
                print("[not managing a local server process]\n")
            else:
                for ln in list(server.logs)[-20:]:
                    print(f"  {ln}")
                print()
            continue
        if user_text == "/stream":
            stream = not stream
            print(f"[stream={stream}]\n")
            continue
        if user_text == "/stats":
            avg_tps = (tot_comp_toks / tot_wall_s) if tot_wall_s > 0 else 0.0
            avg_ttft = (tot_ttft_s * 1000.0 / tot_turns) if tot_turns > 0 else 0.0
            print(
                f"[session] turns={tot_turns} | tokens={tot_comp_toks} | "
                f"avg_ttft={avg_ttft:.1f}ms | avg_e2e={avg_tps:.2f} tok/s | wall={tot_wall_s:.3f}s\n"
            )
            continue
        if user_text.startswith("/max "):
            try:
                max_tokens = max(1, int(user_text.split(None, 1)[1]))
                print(f"[max_tokens={max_tokens}]\n")
            except ValueError:
                print("[usage: /max <positive int>]\n")
            continue
        if user_text.startswith("/temp "):
            try:
                temperature = max(0.0, float(user_text.split(None, 1)[1]))
                print(f"[temperature={temperature}]\n")
            except ValueError:
                print("[usage: /temp <float >= 0>]\n")
            continue

        messages.append({"role": "user", "content": user_text})
        sys.stdout.write("Assistant> ")
        sys.stdout.flush()
        try:
            reply, pt, ct, ttft_s, total_s, exact = run_turn(
                client, model, messages, max_tokens, temperature, stream, args.completions
            )
        except KeyboardInterrupt:
            print("\n[interrupted]\n")
            messages.pop()
            continue
        except Exception as exc:
            print(f"\n[error: {exc}]\n", file=sys.stderr)
            messages.pop()
            continue

        if not reply.endswith("\n"):
            print()
        print(f"[speed] {format_stats(pt, ct, ttft_s, total_s, stream, exact)}\n")
        if not args.completions:
            messages.append({"role": "assistant", "content": reply})
        tot_turns += 1
        tot_comp_toks += ct
        tot_wall_s += total_s
        tot_ttft_s += ttft_s

    return 0


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    if args.base_url:
        return run_chat_session(normalize_base_url(args.base_url), args, None)

    port = args.port if args.port > 0 else pick_free_port(args.host)
    env = build_server_env(args, port)
    server = ManagedServer(
        serve_bin=Path(args.serve_bin),
        env=env,
        host=args.host,
        port=port,
        startup_timeout=args.startup_timeout,
        gambit_opts=args.gambit_opts,
        log_path=args.server_log,
    )

    def _handle_term(signum: int, _frame) -> None:
        server.stop(quiet=False)
        raise SystemExit(128 + signum)

    for sig_name in ("SIGTERM", "SIGHUP"):
        sig = getattr(signal, sig_name, None)
        if sig is not None:
            signal.signal(sig, _handle_term)

    try:
        with server:
            return run_chat_session(server.base_url, args, server)
    except KeyboardInterrupt:
        print("\nInterrupted.")
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
