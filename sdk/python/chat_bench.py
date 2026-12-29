#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["openai>=1.0"]
# ///
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Single-command interactive chat & speed benchmark CLI (`openai` Python SDK).

Manages the full local server lifecycle for both Kontinuum serving backends:
  - `kontinuum-serve` (AOT binary or Actor-Fanout `serve-dev` via `gxi`):
      Full autoregressive OpenAI chat/completions for dense & hybrid-SSM models
      (`openjev-4b`, `openjev-4b-mxfp4`, `openjev-4b-ptq1`, `3b`, `0.5b`, `27b`).
  - `idwr-sse` (`server/http-plane/features/delimited-gateway/cli.ss serve`):
      0-MB-GPU Coordinator + isolated MoE Worker OS process (`active_big <= 1`)
      serving `qwen4-35b-a3b` (40L + Cold PLE) and `gemma-4-26b-a4b` (30L Q4_0)
      with live `/model <id>` switching and `/v1/telemetry`.

Pass `--base-url http://127.0.0.1:PORT` to attach to an already-running server.

Examples:
    python3 sdk/python/chat_bench.py --list-presets
    python3 sdk/python/chat_bench.py --preset openjev-4b
    python3 sdk/python/chat_bench.py --preset qwen4-35b --max-tokens 32
    python3 sdk/python/chat_bench.py --preset gemma4-26b --max-tokens 32
    python3 sdk/python/chat_bench.py --preset idwr           # switch /model live
    python3 sdk/python/chat_bench.py --preset openjev-4b-ptq1
"""

from __future__ import annotations

import argparse
import atexit
from collections import deque
import json
import os
from pathlib import Path
import select
import signal
import socket
import subprocess
import sys
import threading
import time
from typing import Any, Deque, Dict, List, Optional, Tuple
import unicodedata
import urllib.request

try:
    import termios as _termios
except ImportError:
    _termios = None  # type: ignore[assignment]

_USE_GNU_READLINE = False
try:
    import readline as _readline  # enables line editing & history in TTY

    _rl_backend = getattr(_readline, "backend", "") or ""
    _rl_doc = (_readline.__doc__ or "").lower()
    # Apple macOS libedit/editline has a known bug where CJK IME input triggers
    # spurious EOFError in input(). Only use input()+readline with GNU readline.
    _USE_GNU_READLINE = (_rl_backend != "editline") and ("libedit" not in _rl_doc)
except ImportError:
    _USE_GNU_READLINE = False


def _configure_utf8_stdio() -> None:
    for stream in (sys.stdin, sys.stdout, sys.stderr):
        reconf = getattr(stream, "reconfigure", None)
        if callable(reconf):
            try:
                reconf(encoding="utf-8", errors="replace")
            except Exception:
                pass


def _char_display_width(ch: str) -> int:
    if ch == "\t":
        return 4
    w = unicodedata.east_asian_width(ch)
    return 2 if w in ("W", "F") else 1


def _format_paste_pill(idx: int, text: str) -> str:
    n_chars = len(text)
    n_lines = text.count("\n") + 1
    if n_lines > 1:
        return f"[Pasted text #{idx}: {n_chars:,} chars, {n_lines:,} lines]"
    return f"[Pasted text #{idx}: {n_chars:,} chars]"


def _read_utf8_char_fd(fd: int, first_byte: bytes) -> str:
    b0 = first_byte[0]
    if b0 < 0x80:
        return first_byte.decode("ascii", errors="replace")
    if (b0 & 0xE0) == 0xC0:
        need = 1
    elif (b0 & 0xF0) == 0xE0:
        need = 2
    elif (b0 & 0xF8) == 0xF0:
        need = 3
    else:
        return first_byte.decode("utf-8", errors="replace")
    buf = bytearray(first_byte)
    while len(buf) < 1 + need:
        nxt = os.read(fd, 1 + need - len(buf))
        if not nxt:
            break
        buf.extend(nxt)
    return bytes(buf).decode("utf-8", errors="replace")


def _read_tty_with_bracketed_paste(prompt: str) -> str:
    """TTY reader supporting CJK IME, instant Ctrl+C, and silent collapsed bracketed paste."""
    fd = sys.stdin.fileno()
    old_attr = _termios.tcgetattr(fd)
    new_attr = _termios.tcgetattr(fd)
    # Turn off ICANON and ECHO while keeping ISIG ON so Ctrl+C raises KeyboardInterrupt immediately.
    new_attr[3] = (new_attr[3] & ~(_termios.ICANON | _termios.ECHO)) | _termios.ISIG
    new_attr[6][_termios.VMIN] = 1
    new_attr[6][_termios.VTIME] = 0

    # Each segment is (actual_text, displayed_text)
    segments: List[Tuple[str, str]] = []
    paste_idx = 0
    is_tty = sys.stdout.isatty()
    sys.stdout.write(prompt)
    if is_tty:
        sys.stdout.write("\x1b[?2004h")
    sys.stdout.flush()
    _termios.tcsetattr(fd, _termios.TCSADRAIN, new_attr)
    try:
        while True:
            b = os.read(fd, 1)
            if not b:
                if not segments:
                    raise EOFError
                break
            b0 = b[0]
            if b0 == 0x04:  # Ctrl+D
                if not segments:
                    raise EOFError
                continue
            if b0 in (0x0D, 0x0A):  # Enter
                # If non-bracketed paste burst still has buffered bytes right behind newline, capture as collapsed paste!
                rdy, _, _ = select.select([fd], [], [], 0.025)
                if rdy:
                    burst = bytearray(b"\n")
                    while True:
                        r2, _, _ = select.select([fd], [], [], 0.04)
                        if not r2:
                            break
                        chunk = os.read(fd, 65536)
                        if not chunk:
                            break
                        burst.extend(chunk)
                    extra = bytes(burst).decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")
                    paste_idx += 1
                    pill = _format_paste_pill(paste_idx, extra)
                    segments.append((extra, pill))
                    sys.stdout.write(f" \033[36m{pill}\033[0m\n" if is_tty else f" {pill}\n")
                    sys.stdout.flush()
                    break
                sys.stdout.write("\n")
                sys.stdout.flush()
                break
            if b0 in (0x7F, 0x08):  # Backspace
                if segments:
                    _act, disp = segments.pop()
                    w = sum(_char_display_width(c) for c in disp)
                    sys.stdout.write("\b" * w + " " * w + "\b" * w)
                    sys.stdout.flush()
                continue
            if b0 == 0x15:  # Ctrl+U clear line
                while segments:
                    _act, disp = segments.pop()
                    w = sum(_char_display_width(c) for c in disp)
                    sys.stdout.write("\b" * w + " " * w + "\b" * w)
                sys.stdout.flush()
                continue
            if b0 == 0x1B:  # ESC sequence (check bracketed paste \x1b[200~ ... \x1b[201~)
                seq = bytearray(b)
                while len(seq) < 6:
                    rdy, _, _ = select.select([fd], [], [], 0.03)
                    if not rdy:
                        break
                    nxt = os.read(fd, 1)
                    if not nxt:
                        break
                    seq.extend(nxt)
                    if nxt[0] in (ord("~"), ord("A"), ord("B"), ord("C"), ord("D"), ord("H"), ord("F")):
                        break
                if bytes(seq) == b"\x1b[200~":
                    pbuf = bytearray()
                    end_marker = b"\x1b[201~"
                    while True:
                        chunk = os.read(fd, 65536)
                        if not chunk:
                            break
                        pbuf.extend(chunk)
                        pos = pbuf.find(end_marker)
                        if pos >= 0:
                            pbuf = pbuf[:pos]
                            break
                    pasted = bytes(pbuf).decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")
                    if len(pasted) > 160 or "\n" in pasted:
                        paste_idx += 1
                        pill = _format_paste_pill(paste_idx, pasted)
                        segments.append((pasted, pill))
                        sys.stdout.write(f"\033[36m{pill}\033[0m" if is_tty else pill)
                        sys.stdout.flush()
                    else:
                        for ch in pasted:
                            segments.append((ch, ch))
                        sys.stdout.write(pasted)
                        sys.stdout.flush()
                continue
            if b0 < 0x20 and b0 != 0x09:
                continue
            ch = _read_utf8_char_fd(fd, b)
            segments.append((ch, ch))
            sys.stdout.write(ch)
            sys.stdout.flush()
    finally:
        _termios.tcsetattr(fd, _termios.TCSADRAIN, old_attr)
        if is_tty:
            sys.stdout.write("\x1b[?2004l")
            sys.stdout.flush()
    return "".join(seg[0] for seg in segments)


def _read_user_line(prompt: str) -> str:
    """Read UTF-8 user input with silent collapsed multi-line paste in TTY."""
    if sys.stdin.isatty() and _termios is not None:
        return _read_tty_with_bracketed_paste(prompt)
    if _USE_GNU_READLINE and sys.stdin.isatty():
        return input(prompt)
    sys.stdout.write(prompt)
    sys.stdout.flush()
    line = sys.stdin.readline()
    if line == "":
        raise EOFError
    return line.rstrip("\r\n")

# Defer `openai` / `httpx` (~0.9s cold Python import) until after the local
# server process is already spawning so startup overlaps 100% with server boot.
OpenAI = Any  # type: ignore[assignment]

try:
    from chat_bench_presets import (
        DEFAULT_CONFIG_DIR,
        DEFAULT_ENABLE_THINKING,
        DEFAULT_SERVE_BIN,
        PRESETS,
        REPO_ROOT,
        PresetSpec,
        build_server_env,
        choose_auto_preset,
        discover_models_root,
        discover_toolchain_gerbil_home,
        preset_missing_paths,
        print_presets,
        resolve_default_serve_bin,
        resolve_repo_path,
        serve_bin_staleness_reason,
        should_use_serve_dev,
        sync_chat_bench_config_dir,
    )
except ImportError:
    from .chat_bench_presets import (
        DEFAULT_CONFIG_DIR,
        DEFAULT_ENABLE_THINKING,
        DEFAULT_SERVE_BIN,
        PRESETS,
        REPO_ROOT,
        PresetSpec,
        build_server_env,
        choose_auto_preset,
        discover_models_root,
        discover_toolchain_gerbil_home,
        preset_missing_paths,
        print_presets,
        resolve_default_serve_bin,
        resolve_repo_path,
        serve_bin_staleness_reason,
        should_use_serve_dev,
        sync_chat_bench_config_dir,
    )


def pick_free_port(host: str = "127.0.0.1", adjacent_pair: bool = False) -> int:
    if not adjacent_pair:
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
            s.bind((host, 0))
            return int(s.getsockname()[1])
    for _ in range(64):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s1:
            s1.bind((host, 0))
            p1 = int(s1.getsockname()[1])
            try:
                with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s2:
                    s2.bind((host, p1 + 1))
                    return p1
            except OSError:
                continue
    return pick_free_port(host, adjacent_pair=False)


def normalize_base_url(raw: str) -> str:
    url = raw.rstrip("/")
    return url if url.endswith("/v1") else f"{url}/v1"


class ManagedServer:
    """Starts `kontinuum-serve` or the IDWR SSE gateway in its own session with clean teardown."""

    def __init__(
        self,
        spec: PresetSpec,
        serve_bin: Path,
        explicit_bin: bool,
        force_serve_dev: bool,
        toolchain_home: Optional[Path],
        env: Dict[str, str],
        host: str,
        port: int,
        startup_timeout: float,
        gambit_opts: str,
        log_path: Optional[str] = None,
    ) -> None:
        self.spec = spec
        self.serve_bin = serve_bin
        self.explicit_bin = explicit_bin
        self.force_serve_dev = force_serve_dev
        self.toolchain_home = toolchain_home
        self.env = env
        self.host = host
        self.port = port
        self.startup_timeout = startup_timeout
        self.gambit_opts = gambit_opts
        self.log_path = log_path
        self.base_url = f"http://{host}:{port}/v1"
        self.proc: Optional[subprocess.Popen[str]] = None
        self.logs: Deque[str] = deque(maxlen=250)
        self._lock = threading.Lock()
        self._stopped = False
        self._log_fh = None
        self._reader: Optional[threading.Thread] = None
        self._ready_ev = threading.Event()
        self._start_err: Optional[BaseException] = None
        self._boot_t0: float = 0.0
        self._ready_elapsed_s: Optional[float] = None

    def _spawn_process(self, quiet: bool = False) -> Tuple[float, str]:
        cmd, label = self._build_command()
        if self.log_path:
            self._log_fh = open(self.log_path, "w", encoding="utf-8")
        t0 = time.perf_counter()
        self._boot_t0 = t0
        if not quiet:
            print(f"[server] starting {label} on {self.host}:{self.port}...", flush=True)
        # Isolated session keeps terminal Ctrl-C scoped to Python and tears down Coordinator + Worker cleanly.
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
        return t0, label

    def _poll_until_healthy(self, t0: float, quiet: bool = False) -> str:
        assert self.proc is not None
        health_url = f"http://{self.host}:{self.port}/health"
        deadline = t0 + self.startup_timeout
        while time.perf_counter() < deadline:
            if self.proc.poll() is not None:
                if self._reader:
                    self._reader.join(timeout=1.0)
                tail = "\n".join(list(self.logs)[-30:])
                raise RuntimeError(f"server exited early (rc={self.proc.returncode}):\n{tail}")
            try:
                with urllib.request.urlopen(health_url, timeout=1.0) as resp:
                    if resp.status == 200:
                        self._ready_elapsed_s = time.perf_counter() - t0
                        if not quiet:
                            print(f"[server] ready in {self._ready_elapsed_s:.2f}s (pid={self.proc.pid})", flush=True)
                        return self.base_url
            except Exception:
                time.sleep(0.05)
        self.stop(quiet=True)
        tail = "\n".join(list(self.logs)[-30:])
        raise TimeoutError(f"server did not become healthy within {self.startup_timeout:.0f}s:\n{tail}")

    def start(self) -> str:
        t0, _label = self._spawn_process(quiet=False)
        try:
            url = self._poll_until_healthy(t0, quiet=False)
            self._ready_ev.set()
            return url
        except BaseException as exc:
            self._start_err = exc
            self._ready_ev.set()
            raise

    def start_async(self) -> str:
        """Silence boot: spawn server & poll `/health` on a background thread so `You>` opens in <10ms."""
        t0, _label = self._spawn_process(quiet=True)

        def _bg_wait() -> None:
            try:
                self._poll_until_healthy(t0, quiet=True)
            except BaseException as exc:
                self._start_err = exc
            finally:
                self._ready_ev.set()

        threading.Thread(target=_bg_wait, daemon=True).start()
        return self.base_url

    def wait_ready(self, show_wait: bool = True) -> None:
        if not self._ready_ev.is_set():
            shown = False
            t_wait = time.perf_counter()
            while not self._ready_ev.wait(timeout=0.15):
                if show_wait and sys.stdout.isatty():
                    shown = True
                    sys.stdout.write(f"\r\033[2m[connecting {time.perf_counter() - t_wait:.1f}s...]\033[0m")
                    sys.stdout.flush()
            if shown and sys.stdout.isatty():
                sys.stdout.write("\r\033[2K")
                sys.stdout.flush()
        if self._start_err is not None:
            raise self._start_err
    def _drain_stdout(self) -> None:
        assert self.proc is not None and self.proc.stdout is not None
        for line in self.proc.stdout:
            text = line.rstrip("\r\n")
            self.logs.append(text)
            if self._log_fh is not None:
                self._log_fh.write(line)
                self._log_fh.flush()

    def _build_command(self) -> Tuple[List[str], str]:
        if self.spec.engine == "idwr-sse":
            missing = preset_missing_paths(self.spec)
            if missing:
                raise FileNotFoundError(f"Missing model file(s) for `{self.spec.name}`: {', '.join(missing)}")
            models_root = self.env.get("KONTINUUM_MODELS_ROOT") or (
                str(discover_models_root()) if discover_models_root() is not None else ".cache/models"
            )
            config_dir = self.env.get("KONTINUUM_CONFIG_DIR") or str(DEFAULT_CONFIG_DIR)
            stale_reason = serve_bin_staleness_reason(self.serve_bin, self.explicit_bin, self.force_serve_dev)
            if stale_reason is None and self.serve_bin.is_file() and self.serve_bin.name == "kontinuum":
                cmd = [
                    str(self.serve_bin),
                    self.gambit_opts,
                    "gateway",
                    str(self.port),
                    "--config-dir",
                    config_dir,
                    "--model-root",
                    models_root,
                ]
                return cmd, f"idwr-sse [aot] ({self.spec.default_model}, worker_port={self.port + 1})"
            if self.toolchain_home is None:
                raise FileNotFoundError(
                    "Actor-Fanout `gxi` not found (set GERBIL_HOME / KONTINUUM_TOOLCHAIN_GERBIL_BIN or put `gxi` on PATH)"
                )
            gxi = str(self.toolchain_home / "bin" / "gxi")
            expr = (
                '(begin '
                '(load-module "tao3k/kontinuum/server/http-plane/features/delimited-gateway/serve") '
                '((eval (quote tao3k/kontinuum/server/http-plane/features/delimited-gateway/serve#main)) '
                f'"serve" "{self.port}" "--config-dir" {json.dumps(config_dir)} '
                f'"--model-root" {json.dumps(models_root)}))'
            )
            fb_tag = f"gxi-fallback: {stale_reason}" if stale_reason else "gxi-fallback"
            return [gxi, self.gambit_opts, "-e", expr], f"idwr-sse [{fb_tag}] ({self.spec.default_model}, worker_port={self.port + 1})"

        model_rel = self.env.get("KONTINUUM_MODEL_DIR", "")
        model_path = resolve_repo_path(model_rel)
        if not model_path.exists():
            raise FileNotFoundError(f"Model path does not exist: {model_path}")
        tok_rel = self.env.get("KONTINUUM_TOKENIZER_PATH")
        if tok_rel and not resolve_repo_path(tok_rel).exists():
            raise FileNotFoundError(f"Tokenizer path does not exist: {resolve_repo_path(tok_rel)}")

        use_dev = should_use_serve_dev(self.serve_bin, self.explicit_bin, self.force_serve_dev)
        if use_dev:
            if self.toolchain_home is None:
                raise FileNotFoundError(
                    f"Missing AOT binary `{self.serve_bin}` and Actor-Fanout `gxi` (run `just build`)"
                )
            gxi = str(self.toolchain_home / "bin" / "gxi")
            cmd = [
                gxi,
                self.gambit_opts,
                "-e",
                '(begin (load-module "tao3k/kontinuum/server/http-plane/kontinuum-serve") '
                '((eval (quote tao3k/kontinuum/server/http-plane/kontinuum-serve#main))))',
            ]
            label = f"{model_rel} [serve-dev, backend={self.env.get('KONTINUUM_BACKEND')}, dtype={self.env.get('KONTINUUM_DTYPE')}]"
            return cmd, label

        if not self.serve_bin.is_file():
            raise FileNotFoundError(
                f"Missing server binary: {self.serve_bin} (run `just build-serve` or `just build`)"
            )
        label = f"{model_rel} [aot, backend={self.env.get('KONTINUUM_BACKEND')}, spec={self.env.get('KONTINUUM_SELF_SPEC')}]"
        if self.serve_bin.name == "kontinuum":
            return [str(self.serve_bin), self.gambit_opts, "serve"], label
        return [str(self.serve_bin), self.gambit_opts], label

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


def list_server_models(client: OpenAI) -> List[str]:
    try:
        return [m.id for m in client.models.list(timeout=3.0).data if getattr(m, "id", None)]
    except Exception:
        return []


def resolve_model(client: OpenAI, requested: Optional[str], preferred: Optional[str] = None) -> str:
    if requested:
        return requested
    if preferred:
        return preferred
    available = list_server_models(client)
    if available:
        return available[0]
    return "kontinuum"


def _fetch_json(url: str) -> Optional[Dict[str, object]]:
    try:
        with urllib.request.urlopen(url, timeout=3.0) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None


def _print_acceleration_summary(base_url: str) -> None:
    root = base_url[:-3] if base_url.endswith("/v1") else base_url
    telem = _fetch_json(f"{root}/v1/telemetry")
    accel = telem.get("acceleration") if isinstance(telem, dict) else None
    if not isinstance(accel, dict) or not accel:
        return
    layers = accel.get("active_layers") or []
    parts = [f"layers=[{','.join(layers)}]"]
    cs32 = accel.get("certified_super32")
    if isinstance(cs32, dict):
        parts.append(
            f"super32=({cs32.get('certificate')}, rw={cs32.get('rewritten_waves', 0)}, "
            f"skip={cs32.get('hw_skipped_blocks', 0)}/{cs32.get('hw_eval_blocks', 0)})"
        )
    sens = accel.get("entropy_sensor")
    if isinstance(sens, dict):
        parts.append(
            f"sensor=(H={sens.get('last_wave_spine_h', 0.0):.2f}b, "
            f"mrg={sens.get('last_wave_min_margin', 0.0):.2f}, fresh={sens.get('fresh_polls', 0)})"
        )
    gov = accel.get("entropy_governor")
    if isinstance(gov, dict):
        parts.append(
            f"gov=(ewma={gov.get('live_h_ewma', 0.0):.2f}b, throt={gov.get('live_h_throttles', 0)}, "
            f"bpat={gov.get('bpat_gb', 0.0):.2f}GB)"
        )
    tjit = accel.get("trace_jit")
    if isinstance(tjit, dict):
        parts.append(
            f"tjit=(cart={tjit.get('active_cartridges', 0)}, hits={tjit.get('live_hits', 0)}, "
            f"acc={tjit.get('live_draft_acc', 0)})"
        )
    holo = accel.get("holographic_moe")
    if isinstance(holo, dict):
        kept_raw = ""
        if holo.get("hw_raw_unique", 0) > 0:
            kept_raw = f", kept={holo.get('hw_kept_unique', 0)}/{holo.get('hw_raw_unique', 0)}"
        parts.append(
            f"holo=(L={holo.get('n_moe_layers', 0)}, coords={holo.get('holo_coords', 0)}, "
            f"up={holo.get('mask_uploads', 0)}, clr={holo.get('slc_ring_clears', 0)}{kept_raw})"
        )
    cmor = accel.get("certificate_morph")
    if isinstance(cmor, dict):
        parts.append(
            f"cert=({cmor.get('effective_cert')}, m={cmor.get('morph_count', 0)}, "
            f"r={cmor.get('relax_count', 0)}/t={cmor.get('tighten_count', 0)}, pr={cmor.get('tape_promos', 0)})"
        )
    swp = accel.get("swap_guard")
    if isinstance(swp, dict):
        parts.append(f"swap=({swp.get('swap_mb', 0)}MiB, p={swp.get('pressure', 0)})")
    tc = accel.get("tape_cache")
    if isinstance(tc, dict):
        hits = tc.get("hits", 0)
        misses = tc.get("misses", 0)
        pct = tc.get("hit_rate_pct", 100.0)
        parts.append(f"tape=({hits}/{hits + misses} {pct:.1f}%, miss={misses})")
    nf = accel.get("natural_fork")
    if isinstance(nf, dict):
        parts.append(
            f"mcone=({nf.get('trigger')}, W={nf.get('lanes', 1)}, "
            f"bpat={nf.get('bpat_gb', 0.0)}GB/{nf.get('bpat_reduction_x', 1.0)}x, "
            f"rpf={nf.get('re_prefill_tokens', 0)})"
        )
    pw = accel.get("prewired_moe")
    if isinstance(pw, dict):
        ir_tag = (
            f", inram=(pf={pw.get('inram_1cb_prefill', 0)}, dec={pw.get('inram_1cb_decode', 0)}, "
            f"gg={pw.get('inram_1cb_verify_gg', 0)})"
            if pw.get("inram_strided")
            else ""
        )
        parts.append(
            f"pw=(hot={pw.get('live_hot', 0)}/{pw.get('be_env_cap', 0)}, "
            f"sb={pw.get('sb_hits', 0)}/{pw.get('sb_hits', 0) + pw.get('sb_misses', 0)}, "
            f"ev={pw.get('evictions', 0)}, stg={pw.get('stage_copies', 0)}{ir_tag})"
        )
    df = accel.get("dflash")
    if isinstance(df, dict):
        parts.append(
            f"dflash=(w={df.get('has_weights', False)}, blk={df.get('total_blocks', 0)}, "
            f"prop={df.get('total_proposed', 0)}, ctx={df.get('ctx_len', 0)}, "
            f"reb={df.get('ctx_rebases', 0)}, lv={df.get('loop_vetoes', 0)}, "
            f"eblk={df.get('entropy_blocked', 0)}, el={df.get('last_el', 0)}, "
            f"ms={df.get('last_draft_ms', 0)})"
        )
    em = accel.get("emmu_org_gql")
    if isinstance(em, dict):
        parts.append(
            f"ics=(nodes={em.get('gql_nodes', 0)}, slots={em.get('emmu_slots', 0)}, "
            f"arch={em.get('archived_toks', 0)}t, fold={em.get('folded_turns', 0)}t/{em.get('folded_sections', 0)}s, "
            f"ratio={em.get('comp_ratio_pct', 100)}%, rw={em.get('thinking_rewinds', 0)})"
        )
    wire = accel.get("weight_wiring")
    if isinstance(wire, dict):
        res_n = wire.get("resumes", 0)
        suffix = f" (res={res_n})" if res_n else ""
        parts.append(f"wiring={wire.get('advised_mb', 0)}/{wire.get('total_mb', 0)}MiB{suffix}")
    ds = accel.get("dynamical_stability")
    if isinstance(ds, dict):
        parts.append(
            f"stab=(w={ds.get('waves_observed', 0)}, eg={ds.get('committed_egress', 0)}, "
            f"rb={ds.get('rollbacks', 0)}, sm={ds.get('span_masks', 0)}, "
            f"vd={ds.get('vetoed_drafts', 0)}, stop={ds.get('stopped', False)}, "
            f"inv={ds.get('invariant_ok', True)})"
        )
    print(f"[accel] {' | '.join(parts)}")


def print_server_metrics(base_url: str) -> None:
    root = base_url[:-3] if base_url.endswith("/v1") else base_url
    data = _fetch_json(f"{root}/metrics")
    if data:
        shown = False
        perf = {
            k: data[k]
            for k in (
                "gpu_utilization_pct",
                "gpu_active_ms_total",
                "gpu_idle_gap_ms_total",
                "linear_mode",
                "linear_provider",
                "weight_mem_mode",
            )
            if k in data
        }
        if perf:
            print(f"  runtime_perf: {json.dumps(perf, sort_keys=True)}")
            shown = True
        for key in ("scheduler_fastpath", "self_spec", "draft_provider", "external_draft"):
            if key in data and isinstance(data[key], dict):
                print(f"  {key}: {json.dumps(data[key], sort_keys=True)}")
                shown = True
        if not shown:
            print(f"  metrics: {json.dumps(data, sort_keys=True)}")
        return
    telem = _fetch_json(f"{root}/v1/telemetry")
    health = _fetch_json(f"{root}/health")
    if telem or health:
        if health:
            print(f"  health: {json.dumps(health, sort_keys=True)}")
        if telem:
            print(f"  telemetry: {json.dumps(telem, sort_keys=True)}")
            _print_acceleration_summary(base_url)
        return
    print("[metrics/telemetry unavailable]", file=sys.stderr)


def _extract_usage(obj: object) -> Tuple[int, int, bool]:
    usage = getattr(obj, "usage", None)
    if not usage:
        return 0, 0, False
    pt = int(getattr(usage, "prompt_tokens", 0) or 0)
    ct = int(getattr(usage, "completion_tokens", 0) or 0)
    return pt, ct, ct > 0 or pt > 0


class _TtftWaitIndicator:
    """Shows a non-intrusive live `[warming/prefill 0.8s...]` timer on TTY until first token."""

    def __init__(self, label: str = "warming/prefill", prefix: str = "Assistant> ") -> None:
        self._label = label
        self._prefix = prefix
        self._stop = threading.Event()
        self._cleared = False
        self._shown_len = 0
        self._is_tty = sys.stdout.isatty()
        self._t0 = time.perf_counter()
        self._lock = threading.Lock()
        self._th: Optional[threading.Thread] = None

    def start(self) -> None:
        if not self._is_tty:
            return
        self._th = threading.Thread(target=self._run, daemon=True)
        self._th.start()

    def _run(self) -> None:
        while not self._stop.wait(0.15):
            with self._lock:
                if self._cleared:
                    return
                dt = time.perf_counter() - self._t0
                msg = f"[{self._label} {dt:.1f}s...]"
                sys.stdout.write(f"\r{self._prefix}{msg}\033[K")
                sys.stdout.flush()
                self._shown_len = len(msg)

    def clear(self) -> None:
        self._stop.set()
        with self._lock:
            if not self._cleared and self._shown_len > 0:
                sys.stdout.write(f"\r{self._prefix}\033[K")
                sys.stdout.flush()
                self._shown_len = 0
            self._cleared = True
        if self._th is not None:
            self._th.join(timeout=0.3)


class _ThinkingStreamRenderer:
    """Renders standard OpenAI `reasoning_content` and `content` deltas with clear visual separation."""

    def __init__(self, thinking_enabled: bool) -> None:
        self._in_think = False
        self._started = False
        self._is_tty = sys.stdout.isatty()

    def emit_reasoning(self, chunk: str) -> None:
        if not chunk:
            return
        if not self._started:
            self._started = True
            self._in_think = True
            sys.stdout.write("\033[2m[Thinking]\n" if self._is_tty else "[Thinking]\n")
        elif not self._in_think:
            self._in_think = True
            sys.stdout.write("\n\033[2m[Thinking]\n" if self._is_tty else "\n[Thinking]\n")
        sys.stdout.write(chunk)
        sys.stdout.flush()

    def emit_content(self, chunk: str) -> None:
        if not chunk:
            return
        if self._started and self._in_think:
            sys.stdout.write("\n[/Thinking]\033[0m\n" if self._is_tty else "\n[/Thinking]\n")
            self._in_think = False
        elif not self._started:
            self._started = True
            self._in_think = False
        sys.stdout.write(chunk)
        sys.stdout.flush()

    def finish(self) -> None:
        if self._started and self._in_think:
            sys.stdout.write("\n[/Thinking]\033[0m" if self._is_tty else "\n[/Thinking]")
            self._in_think = False
        sys.stdout.flush()

    def abort(self) -> None:
        if self._started and self._in_think:
            sys.stdout.write("\n[/Thinking (aborted)]\033[0m" if self._is_tty else "\n[/Thinking (aborted)]")
            self._in_think = False
        elif self._is_tty:
            sys.stdout.write("\033[0m")
        sys.stdout.flush()


def _analyze_repetition_local(text: str) -> Tuple[bool, str, float, float, int]:
    """Self-contained text-free repetition / collapse metrics (zero external module dependency)."""
    clean = "".join(text.split())
    n = len(clean)
    if n < 24:
        return False, "ok", 1.0, 1.0, 1
    g3 = [clean[i:i + 3] for i in range(n - 2)]
    g5 = [clean[i:i + 5] for i in range(n - 4)] if n >= 5 else []
    d3 = len(set(g3)) / max(1, len(g3))
    d5 = len(set(g5)) / max(1, len(g5)) if g5 else 1.0
    max_rep = 1
    for p in range(1, min(64, n // 3) + 1):
        unit = clean[n - p:]
        reps = 1
        pos = n - 2 * p
        while pos >= 0 and clean[pos:pos + p] == unit:
            reps += 1
            pos -= p
        if reps > max_rep:
            max_rep = reps
    if max_rep >= 5:
        return True, f"tail_repeat_x{max_rep}", round(d3, 3), round(d5, 3), max_rep
    if n >= 80 and d3 < 0.35:
        return True, f"low_distinct3={d3:.3f}", round(d3, 3), round(d5, 3), max_rep
    if n >= 120 and d5 < 0.45:
        return True, f"low_distinct5={d5:.3f}", round(d3, 3), round(d5, 3), max_rep
    return False, "ok", round(d3, 3), round(d5, 3), max_rep


def _append_uncensored_enhance_log(
    log_path: Optional[str],
    base_url: Optional[str],
    event: str,
    turn_idx: int,
    model: str,
    chunks: List[str],
    r_chunks: List[str],
    non_empty_chunks: int,
    t0: float,
    first_tok_t: Optional[float],
    prompt_toks: int = 0,
    comp_toks: int = 0,
    finish_reason: Optional[str] = None,
    err_name: str = "",
) -> Tuple[bool, str]:
    """Append a strictly text-free JSONL uncensored-enhance telemetry record and flush+fsync immediately."""
    if not log_path:
        return False, "ok"
    try:
        ans_clean = "".join(chunks)
        think_clean = "".join(r_chunks)
        loop_det, loop_reason, d3, d5, mrep = _analyze_repetition_local(ans_clean if ans_clean else think_clean)
        now = time.perf_counter()
        elapsed_s = max(1e-6, now - t0)
        ttft_ms = round(((first_tok_t - t0) * 1000.0) if first_tok_t is not None else (elapsed_s * 1000.0), 1)
        accel: Dict[str, Any] = {}
        if base_url:
            try:
                root = base_url[:-3] if base_url.endswith("/v1") else base_url.rstrip("/")
                tmo = 2.5 if event in ("complete", "interrupted", "error") else 0.6
                telem = _fetch_json(f"{root}/v1/telemetry", timeout=tmo) or {}
                if isinstance(telem, dict):
                    a = telem.get("acceleration")
                    if isinstance(a, dict):
                        accel = a
            except Exception:
                accel = {}
        rec: Dict[str, Any] = {
            "ts": time.strftime("%Y-%m-%dT%H:%M:%S"),
            "event": event,
            "turn": turn_idx,
            "model": model,
            "prompt_tokens": prompt_toks,
            "completion_tokens": comp_toks if comp_toks > 0 else non_empty_chunks,
            "chunks_seen": non_empty_chunks,
            "think_chars": len(think_clean),
            "answer_chars": len(ans_clean),
            "ttft_ms": ttft_ms,
            "total_s": round(elapsed_s, 3),
            "finish_reason": finish_reason or event,
            "loop_detected": loop_det,
            "loop_reason": loop_reason,
            "distinct_3gram": d3,
            "distinct_5gram": d5,
            "max_repeat_run": mrep,
            "acceleration": accel,
        }
        if err_name:
            rec["error"] = err_name
        dbg_p = Path(log_path)
        dbg_p.parent.mkdir(parents=True, exist_ok=True)
        with dbg_p.open("a", encoding="utf-8") as dfh:
            dfh.write(json.dumps(rec, ensure_ascii=False) + "\n")
            dfh.flush()
            try:
                os.fsync(dfh.fileno())
            except OSError:
                pass
        return loop_det, loop_reason
    except Exception as _log_exc:
        print(f"[uncensored-enhance-log warning: {type(_log_exc).__name__}: {_log_exc}]", file=sys.stderr, flush=True)
        return False, "ok"


def compute_effective_ttft_timeout(
    base_ttft_s: float,
    messages: List[Dict[str, str]],
    *,
    is_overram: bool = False,
    first_turn_cold: bool = False,
) -> Optional[float]:
    """Return `None` (no artificial client wall-clock abort) when `base_ttft_s <= 0`
    (the production default). Only when the caller explicitly passes `--ttft-timeout > 0`
    does this compute a token-scaled explicit SLA cap.
    """
    raw = float(base_ttft_s)
    if raw <= 0.0:
        return None
    base = max(0.05, raw)
    if base < 1.0:
        return base
    total_chars = sum(len(str(m.get("content") or "")) for m in messages)
    last_chars = len(str(messages[-1].get("content") or "")) if messages else 0
    est_toks = max(total_chars, last_chars)
    rate_s_per_tok = 0.0085 if is_overram else 0.0035
    extra_s = max(0, est_toks - 512) * rate_s_per_tok
    cold_pad_s = 12.0 if first_turn_cold else 0.0
    return min(300.0, base + extra_s + cold_pad_s)


def _make_stream_http_timeout(read_timeout_s: Optional[float]) -> Any:
    """Return a structured `httpx.Timeout` (`read=None` when disabled so healthy
    prefill/thinking is never killed by an arbitrary elapsed-seconds cap)."""
    rt = None if read_timeout_s is None else max(0.05, float(read_timeout_s))
    try:
        import httpx  # type: ignore[import-not-found]
        return httpx.Timeout(connect=10.0, read=rt, write=30.0, pool=10.0)
    except Exception:
        return rt


def run_turn(
    client: OpenAI,
    model: str,
    messages: List[Dict[str, str]],
    max_tokens: int,
    temperature: float,
    stream: bool,
    raw_completions: bool,
    include_usage_opt: bool = True,
    decode_strategy: Optional[str] = None,
    enable_thinking: bool = DEFAULT_ENABLE_THINKING,
    wait_prefix: str = "Assistant> ",
    wait_label_override: Optional[str] = None,
    debug_log_path: Optional[str] = None,
    debug_base_url: Optional[str] = None,
    debug_turn: int = 1,
    ttft_timeout: float = 0.0,
    is_overram: bool = False,
    first_turn_cold: bool = False,
) -> Tuple[str, int, int, float, float, bool, Optional[str]]:
    """Execute one request and return (text, prompt_toks, comp_toks, ttft_s, total_s, exact_usage, finish_reason)."""
    t0 = time.perf_counter()
    first_tok_t: Optional[float] = None
    chunks: List[str] = []
    r_chunks: List[str] = []
    non_empty_chunks = 0
    prompt_toks = 0
    comp_toks = 0
    exact_usage = False
    finish_reason: Optional[str] = None
    last_hb_t = t0
    last_hb_chunks = 0
    hb_loop_logged = False
    if debug_log_path:
        _append_uncensored_enhance_log(
            debug_log_path, debug_base_url, "start", debug_turn, model,
            chunks, r_chunks, 0, t0, None,
        )
    extra_stream: Dict[str, Any] = {"stream_options": {"include_usage": True}} if include_usage_opt else {}
    eb: Dict[str, Any] = {"chat_template_kwargs": {"enable_thinking": enable_thinking}}
    if decode_strategy:
        eb["decode_strategy"] = decode_strategy
    extra_body: Dict[str, Any] = {"extra_body": eb}
    wait_ind = _TtftWaitIndicator(
        wait_label_override or ("thinking/prefill" if enable_thinking else "warming/prefill"),
        prefix=wait_prefix,
    )
    renderer = _ThinkingStreamRenderer(enable_thinking and not raw_completions)
    active_resp: Any = None
    stream_timeout = compute_effective_ttft_timeout(
        ttft_timeout,
        messages,
        is_overram=is_overram,
        first_turn_cold=first_turn_cold,
    )
    http_stream_timeout = _make_stream_http_timeout(stream_timeout)
    nonstream_timeout = _make_stream_http_timeout(None if stream_timeout is None else max(stream_timeout, 60.0))
    wait_ind.start()
    try:
        if raw_completions:
            prompt = messages[-1]["content"]
            if stream:
                resp = client.completions.create(
                    model=model,
                    prompt=prompt,
                    max_tokens=max_tokens,
                    temperature=temperature,
                    stream=True,
                    timeout=http_stream_timeout,
                    **extra_stream,  # type: ignore[arg-type]
                )
                active_resp = resp
                for ev in resp:
                    if first_tok_t is None and stream_timeout is not None and (time.perf_counter() - t0) > stream_timeout:
                        raise TimeoutError(
                            f"TTFT/prefill exceeded {stream_timeout:.2f}s timeout (abnormal prefill stall)"
                        )
                    if ev.choices:
                        if getattr(ev.choices[0], "finish_reason", None):
                            finish_reason = ev.choices[0].finish_reason
                        delta = ev.choices[0].text or ""
                        if delta:
                            if first_tok_t is None:
                                first_tok_t = time.perf_counter()
                                wait_ind.clear()
                            non_empty_chunks += 1
                            chunks.append(delta)
                            sys.stdout.write(delta)
                            sys.stdout.flush()
                    pt, ct, ok = _extract_usage(ev)
                    if ok:
                        prompt_toks, comp_toks, exact_usage = pt, ct, True
            else:
                resp = client.completions.create(
                    model=model,
                    prompt=prompt,
                    max_tokens=max_tokens,
                    temperature=temperature,
                    stream=False,
                    timeout=nonstream_timeout,
                )
                first_tok_t = time.perf_counter()
                wait_ind.clear()
                if resp.choices:
                    finish_reason = getattr(resp.choices[0], "finish_reason", None)
                text = (resp.choices[0].text or "") if resp.choices else ""
                chunks.append(text)
                sys.stdout.write(text)
                sys.stdout.flush()
                prompt_toks, comp_toks, exact_usage = _extract_usage(resp)
        elif stream:
            resp = client.chat.completions.create(
                model=model,
                messages=messages,  # type: ignore[arg-type]
                max_tokens=max_tokens,
                temperature=temperature,
                stream=True,
                timeout=http_stream_timeout,
                **extra_stream,  # type: ignore[arg-type]
                **extra_body,  # type: ignore[arg-type]
            )
            active_resp = resp
            for ev in resp:
                if first_tok_t is None and stream_timeout is not None and (time.perf_counter() - t0) > stream_timeout:
                    raise TimeoutError(
                        f"TTFT/prefill exceeded {stream_timeout:.2f}s timeout (abnormal prefill stall)"
                    )
                if ev.choices:
                    if getattr(ev.choices[0], "finish_reason", None):
                        finish_reason = ev.choices[0].finish_reason
                    d0 = ev.choices[0].delta
                    r_chunk = getattr(d0, "reasoning_content", None) or getattr(d0, "reasoning", None) or ""
                    c_chunk = d0.content or ""
                    if r_chunk or c_chunk:
                        if first_tok_t is None:
                            first_tok_t = time.perf_counter()
                            wait_ind.clear()
                        non_empty_chunks += 1
                        if r_chunk:
                            r_chunks.append(r_chunk)
                            renderer.emit_reasoning(r_chunk)
                        if c_chunk:
                            chunks.append(c_chunk)
                            renderer.emit_content(c_chunk)
                        if debug_log_path:
                            _now_hb = time.perf_counter()
                            if (non_empty_chunks - last_hb_chunks) >= 24 or (_now_hb - last_hb_t) >= 2.0:
                                _ld, _lr = _append_uncensored_enhance_log(
                                    debug_log_path, debug_base_url, "heartbeat", debug_turn,
                                    model, chunks, r_chunks, non_empty_chunks, t0, first_tok_t,
                                    prompt_toks, comp_toks, finish_reason,
                                )
                                last_hb_t = _now_hb
                                last_hb_chunks = non_empty_chunks
                                if _ld and not hb_loop_logged:
                                    hb_loop_logged = True
                pt, ct, ok = _extract_usage(ev)
                if ok:
                    prompt_toks, comp_toks, exact_usage = pt, ct, True
            renderer.finish()
        else:
            resp = client.chat.completions.create(
                model=model,
                messages=messages,  # type: ignore[arg-type]
                max_tokens=max_tokens,
                temperature=temperature,
                stream=False,
                timeout=nonstream_timeout,
                **extra_body,  # type: ignore[arg-type]
            )
            first_tok_t = time.perf_counter()
            wait_ind.clear()
            if resp.choices:
                finish_reason = getattr(resp.choices[0], "finish_reason", None)
            msg0 = resp.choices[0].message if resp.choices else None
            r_text = (getattr(msg0, "reasoning_content", None) or getattr(msg0, "reasoning", None) or "") if msg0 else ""
            text = (msg0.content or "") if msg0 else ""
            if r_text:
                renderer.emit_reasoning(r_text)
            if text:
                chunks.append(text)
                renderer.emit_content(text)
            renderer.finish()
            prompt_toks, comp_toks, exact_usage = _extract_usage(resp)
    except KeyboardInterrupt:
        if debug_log_path:
            _append_uncensored_enhance_log(
                debug_log_path, debug_base_url, "interrupted", debug_turn,
                model, chunks, r_chunks, non_empty_chunks, t0, first_tok_t,
                prompt_toks, comp_toks, "interrupted",
            )
        if active_resp is not None:
            close_fn = getattr(active_resp, "close", None)
            if callable(close_fn):
                try:
                    close_fn()
                except Exception:
                    pass
        wait_ind.clear()
        renderer.abort()
        raise
    except Exception as _exc:
        if active_resp is not None:
            close_fn = getattr(active_resp, "close", None)
            if callable(close_fn):
                try:
                    close_fn()
                except Exception:
                    pass
        if debug_log_path:
            _append_uncensored_enhance_log(
                debug_log_path, debug_base_url, "error", debug_turn,
                model, chunks, r_chunks, non_empty_chunks, t0, first_tok_t,
                prompt_toks, comp_toks, "error", err_name=type(_exc).__name__,
            )
        raise
    finally:
        wait_ind.clear()

    t1 = time.perf_counter()
    total_s = max(t1 - t0, 1e-9)
    ttft_s = (first_tok_t - t0) if first_tok_t is not None else total_s
    if not exact_usage:
        comp_toks = non_empty_chunks
    return "".join(chunks), prompt_toks, comp_toks, ttft_s, total_s, exact_usage, finish_reason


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
        description="Single-command managed Kontinuum (`kontinuum-serve` + IDWR SSE) interactive chat & tok/s tester."
    )
    p.add_argument("--list-presets", action="store_true", help="List all presets with local cache status and exit")
    p.add_argument(
        "--base-url",
        default=os.environ.get("KONTINUUM_BASE_URL"),
        help="Attach to an existing OpenAI-compatible server instead of spawning a local server",
    )
    p.add_argument(
        "--preset",
        choices=["auto", *PRESETS.keys()],
        default="auto",
        help="Auto-launched local model preset (default: auto-detect cached model)",
    )
    p.add_argument("--serve-bin", default=None, help=f"Path to unified `kontinuum` binary (default: {DEFAULT_SERVE_BIN})")
    p.add_argument("--config-dir", default=str(DEFAULT_CONFIG_DIR), help=f"Dynamic config directory maintained for `kontinuum` (default: {DEFAULT_CONFIG_DIR})")
    p.add_argument("--serve-dev", action="store_true", help="Force Actor-Fanout `gxi` dev mode (server/http-plane/kontinuum.ss)")
    p.add_argument("--no-warm", action="store_true", help="Skip /v1/models/warm before single-turn --prompt benchmark (cold-start test)")
    p.add_argument("--warm-async", action="store_true", help="Use non-blocking Silence async warm (`async: true`) in single-turn --prompt mode")
    p.add_argument("--host", default="127.0.0.1", help="Bind host for managed server (default: 127.0.0.1)")
    p.add_argument("--port", type=int, default=0, help="Bind port for managed server (0 = auto free port)")
    p.add_argument("--startup-timeout", type=float, default=180.0, help="Seconds to wait for /health")
    p.add_argument(
        "--ttft-timeout",
        type=float,
        default=0.0,
        help="Optional explicit wall-clock prefill/TTFT cap in seconds (default: 0.0 = disabled; healthy forward progress is never hard-aborted by elapsed seconds)",
    )
    p.add_argument(
        "--warm-timeout",
        type=float,
        default=45.0,
        help="Max seconds to wait for /v1/models/warm (default: 45.0)",
    )
    p.add_argument("--gambit-opts", default="-:p4,max-heap=6G,debug=q", help="Gambit runtime options")
    p.add_argument("--server-log", default=None, help="Optional file path to mirror server stdout/stderr")
    # Optional preset overrides
    p.add_argument("--model-dir", default=None, help="Override KONTINUUM_MODEL_DIR")
    p.add_argument("--tokenizer-path", default=None, help="Override KONTINUUM_TOKENIZER_PATH (for weight-only GGUF)")
    p.add_argument("--format", default=None, help="Override KONTINUUM_FORMAT (auto | gguf | safetensors)")
    p.add_argument("--draft-dir", default=None, help="Override KONTINUUM_DRAFT_MODEL_DIR ('' disables)")
    p.add_argument("--dtype", default=None, help="Override KONTINUUM_DTYPE (q4_0 | q8_0 | mxfp4 | ptq1_0)")
    p.add_argument("--backend", default=None, help="Override KONTINUUM_BACKEND (metal | cpu)")
    p.add_argument("--linear-mode", default=None, help="Override KONTINUUM_LINEAR_MODE (fast | audit)")
    p.add_argument("--spec", default=None, help="Override KONTINUUM_SELF_SPEC (off | tree | looped | dynamic)")
    p.add_argument("--strategy", default=None, help="IDWR decode strategy (lossless-spec | tree-spec | turbo-graded-k | b1-baseline)")
    p.add_argument(
        "--uncensored-enhance",
        choices=("auto", "on", "off"),
        default="auto",
        help="Uncensored-model causal enhancement mode (auto | on | off; 'off' runs raw model with zero enhancement intervention)",
    )
    p.add_argument(
        "--no-uncensored-enhance",
        action="store_true",
        help="Shortcut for --uncensored-enhance off (run pure raw model for A/B comparison)",
    )
    p.add_argument(
        "--oopp-prefill",
        choices=("off", "on"),
        default="off",
        help="Lossy pyramidal OOPP prefill compaction (default: off = 100%% lossless exact KV + zero-reset multi-turn LCP KV reuse)",
    )
    p.add_argument("--window", type=int, default=None, help="Override KONTINUUM_SELF_SPEC_WINDOW")
    p.add_argument("--branch-k", type=int, default=None, help="Override KONTINUUM_DRAFT_K (1..4)")
    p.add_argument("--weight-mem", choices=("auto", "mmap", "q2t"), default=None, help="Override KONTINUUM_WEIGHT_MEM")
    p.add_argument("--max-mem-mb", type=int, default=None, help="Override KONTINUUM_MAX_MEM_MB (0 = no eviction)")
    # Chat / benchmark options
    p.add_argument("--api-key", default=os.environ.get("OPENAI_API_KEY", "kontinuum"), help="API key")
    p.add_argument("--model", default=None, help="Model ID (auto-detected from /v1/models or preset if omitted)")
    p.add_argument("--system", default=None, help="Optional system prompt")
    p.add_argument("--max-tokens", type=int, default=16384, help="Max completion tokens per turn (default: 16384)")
    p.add_argument("--temperature", type=float, default=0.0, help="Sampling temperature (default: 0.0)")
    p.add_argument(
        "--thinking",
        action=argparse.BooleanOptionalAction,
        default=DEFAULT_ENABLE_THINKING,
        help=f"Enable visible reasoning/thinking chain (default: {'on' if DEFAULT_ENABLE_THINKING else 'off'} from profiles/inference/specs/host-symbiotic-serving-default.json)",
    )
    p.add_argument("--no-stream", action="store_true", help="Disable SSE streaming")
    p.add_argument("--completions", action="store_true", help="Use raw /v1/completions instead of chat")
    p.add_argument("--prompt", default=None, help="Run a single prompt and exit")
    p.add_argument(
        "--debug-uncensored-enhance",
        default=None,
        metavar="JSONL_PATH",
        help="Append live text-free JSONL uncensored-enhance & telemetry diagnostics per turn (never writes prompt or answer text)",
    )
    return p.parse_args(argv)


def make_openai_client(base_url: str, api_key: str, is_idwr: bool, timeout_s: Optional[float] = None) -> Any:
    from openai import OpenAI as _OpenAI
    # Both `kontinuum-serve` and `idwr-sse` run native RFC 9112 Keep-Alive + chunked SSE.
    timeout_obj = _make_stream_http_timeout(None if (timeout_s is None or timeout_s <= 0.0) else max(5.0, float(timeout_s)))
    return _OpenAI(base_url=base_url, api_key=api_key, timeout=timeout_obj, max_retries=0)


def run_chat_session(
    base_url: str,
    args: argparse.Namespace,
    server: Optional[ManagedServer],
    spec: Optional[PresetSpec],
) -> int:
    is_idwr = spec is not None and spec.engine == "idwr-sse"
    ttft_timeout = max(0.0, float(getattr(args, "ttft_timeout", 0.0)))
    warm_timeout = max(1.0, float(getattr(args, "warm_timeout", 45.0)))
    client = make_openai_client(base_url, args.api_key, is_idwr, timeout_s=None if ttft_timeout <= 0.0 else max(ttft_timeout, 300.0))
    preferred = spec.default_model if spec is not None else None
    silence_boot = (server is not None and is_idwr and args.prompt is None)
    model = args.model or preferred or (resolve_model(client, args.model, preferred=preferred) if not silence_boot else "kontinuum")
    def _is_overram_model(m_id: str) -> bool:
        lo = (m_id or "").lower()
        return any(k in lo for k in ("35b", "70b", "72b", "120b", "235b"))
    stream = not args.no_stream
    max_tokens = max(1, args.max_tokens)
    temperature = args.temperature
    strategy = args.strategy
    enable_thinking = bool(args.thinking)

    def init_messages() -> List[Dict[str, str]]:
        return [{"role": "system", "content": args.system}] if args.system else []

    messages = init_messages()
    tot_turns = 0
    tot_comp_toks = 0
    tot_wall_s = 0.0
    tot_ttft_s = 0.0

    if args.prompt is not None:
        if is_idwr and args.completions:
            print("[note] IDWR SSE gateway serves /v1/chat/completions; ignoring --completions", file=sys.stderr)
        if is_idwr and not getattr(args, "no_warm", False) and model:
            t_w0 = time.perf_counter()
            warm_async = bool(getattr(args, "warm_async", False))
            try:
                wbody = json.dumps({"model": model, "async": warm_async}).encode("utf-8")
                wreq = urllib.request.Request(
                    f"{base_url.rstrip('/')}/models/warm",
                    data=wbody,
                    headers={"Content-Type": "application/json"},
                    method="POST",
                )
                with urllib.request.urlopen(wreq, timeout=warm_timeout) as _wresp:
                    wraw = _wresp.read().decode("utf-8", errors="replace")
                wdata = json.loads(wraw) if wraw.strip().startswith("{") else {}
                wstat = wdata.get("status", "warm")
                wph = wdata.get("warm_phase", 4)
                print(f"[warm] model={model} status={wstat} phase={wph} ready in {time.perf_counter() - t_w0:.2f}s", flush=True)
            except Exception as _wexc:
                print(f"[warm deferred: {_wexc}]", file=sys.stderr, flush=True)
        if getattr(args, "debug_uncensored_enhance", None):
            _append_uncensored_enhance_log(
                args.debug_uncensored_enhance, base_url, "session_open", 0, model,
                [], [], 0, time.perf_counter(), None,
            )
        messages.append({"role": "user", "content": args.prompt})
        try:
            reply, pt, ct, ttft_s, total_s, exact, fin_reason = run_turn(
                client,
                model,
                messages,
                max_tokens,
                temperature,
                stream,
                args.completions and not is_idwr,
                include_usage_opt=not is_idwr,
                decode_strategy=args.strategy,
                enable_thinking=enable_thinking,
                wait_prefix="",
                debug_log_path=getattr(args, "debug_uncensored_enhance", None),
                debug_base_url=base_url,
                debug_turn=1,
                ttft_timeout=ttft_timeout,
                is_overram=_is_overram_model(model),
                first_turn_cold=bool(getattr(args, "no_warm", False) or getattr(args, "warm_async", False)),
            )
        except Exception as _texc:
            print(f"\n[timeout/error: {type(_texc).__name__}: {_texc}]", file=sys.stderr, flush=True)
            return 2
        if getattr(args, "debug_uncensored_enhance", None):
            _append_uncensored_enhance_log(
                args.debug_uncensored_enhance, base_url, "complete", 1, model,
                [reply], [], ct, time.perf_counter() - total_s,
                time.perf_counter() - max(0.0, total_s - ttft_s),
                pt, ct, fin_reason or "stop",
            )
        if not reply.endswith("\n"):
            print()
        fr_tag = f" | finish={fin_reason}" if fin_reason else ""
        print(f"\n[speed] model={model} | {format_stats(pt, ct, ttft_s, total_s, stream, exact)}{fr_tag}")
        if is_idwr:
            _print_acceleration_summary(base_url)
        if fin_reason == "length":
            print("[note] output reached max_tokens; pass --max-tokens N (e.g. 4096) for longer replies.")
        return 0

    mode = "completions" if (args.completions and not is_idwr) else "chat"
    tag = f"preset={spec.name} ({spec.engine})" if (server is not None and spec is not None) else "external"
    ue_mode = "off" if getattr(args, "no_uncensored_enhance", False) else getattr(args, "uncensored_enhance", "auto")
    oopp_mode = getattr(args, "oopp_prefill", "off")
    print(
        f"Kontinuum Chat Bench ({tag}) | url={base_url} | model={model} | "
        f"mode={mode} | stream={stream} | thinking={'on' if enable_thinking else 'off'} | "
        f"uncensored_enhance={ue_mode} | oopp_prefill={oopp_mode} | max_tokens={max_tokens} | temp={temperature}"
    )
    if is_idwr:
        if silence_boot:
            print(f"[idwr] silence boot active for {model} (use `/models` or `/model <id>` to switch live)")
        else:
            print(f"[idwr] models={', '.join(list_server_models(client))} (use `/model <id>` to switch live; full Metal 3 chat)")
    if getattr(args, "debug_uncensored_enhance", None):
        _append_uncensored_enhance_log(
            args.debug_uncensored_enhance, base_url, "session_open", 0, model,
            [], [], 0, time.perf_counter(), None,
        )
        print(f"[uncensored-enhance-log] live text-free JSONL telemetry -> {Path(args.debug_uncensored_enhance).resolve()}", flush=True)

    warm_done_ev = threading.Event()
    if not is_idwr:
        warm_done_ev.set()

    def _trigger_bg_warm(target_model: str) -> None:
        if not is_idwr or not target_model:
            warm_done_ev.set()
            return
        warm_done_ev.clear()

        def _warm() -> None:
            try:
                if server is not None:
                    server.wait_ready(show_wait=False)
                body = json.dumps({"model": target_model, "async": True}).encode("utf-8")
                req = urllib.request.Request(
                    f"{base_url.rstrip('/')}/models/warm",
                    data=body,
                    headers={"Content-Type": "application/json"},
                    method="POST",
                )
                with urllib.request.urlopen(req, timeout=warm_timeout) as _resp:
                    _resp.read()
            except Exception:
                pass
            finally:
                warm_done_ev.set()

        threading.Thread(target=_warm, daemon=True).start()

    if not silence_boot:
        _trigger_bg_warm(model)
    else:
        warm_done_ev.set()
    print(
        "Commands: /models, /model <id>, /think [on|off], /paste, /file <path>, /strategy <name>, /reset, /stats, /metrics, "
        "/logs, /max <N>, /temp <F>, /stream, /help, /quit\n"
        "Tips: Paste huge multi-line text directly (auto-collapsed); press Ctrl+C anytime during thinking/streaming to abort.\n"
    )

    while True:
        try:
            user_text = _read_user_line("You> ").strip()
        except UnicodeDecodeError as exc:
            print(f"\n[input encoding error: {exc}; please retry]\n", file=sys.stderr)
            continue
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
            print(
                "Commands: /models, /model <id>, /think [on|off], /paste, /file <path>, /strategy <name>, /reset, /stats, /metrics, "
                "/logs, /max <N>, /temp <F>, /stream, /quit\n"
            )
            continue
        if user_text == "/paste":
            print("[paste mode: paste multi-line text, then enter `/end` on its own line (or Ctrl+D)]")
            plines: List[str] = []
            while True:
                try:
                    ln = sys.stdin.readline()
                except KeyboardInterrupt:
                    plines = []
                    print("\n[paste cancelled]\n")
                    break
                if ln == "" or ln.rstrip("\r\n") == "/end":
                    break
                plines.append(ln)
            user_text = "".join(plines).strip()
            if not user_text:
                continue
            print(f"{_format_paste_pill(1, user_text)}")
        elif user_text.startswith("/file "):
            fpath = Path(user_text[6:].strip()).expanduser()
            if not fpath.is_file():
                print(f"[file not found: {fpath}]\n")
                continue
            user_text = fpath.read_text(encoding="utf-8", errors="replace").strip()
            if not user_text:
                print(f"[file empty: {fpath}]\n")
                continue
            print(f"[Loaded {fpath.name}: {len(user_text):,} chars, {user_text.count(chr(10)) + 1:,} lines — collapsed]")
        if user_text == "/think" or user_text.startswith("/think "):
            arg = user_text[6:].strip().lower()
            if arg in ("on", "1", "true"):
                enable_thinking = True
            elif arg in ("off", "0", "false"):
                enable_thinking = False
            else:
                enable_thinking = not enable_thinking
            print(f"[thinking={'on' if enable_thinking else 'off'}]\n")
            continue
        if user_text == "/models":
            if server is not None:
                server.wait_ready(show_wait=True)
            avail = list_server_models(client)
            print(f"[models] active={model} | available={', '.join(avail) if avail else '(none)'}\n")
            continue
        if user_text.startswith("/model "):
            target = user_text.split(None, 1)[1].strip()
            if target:
                model = target
                _trigger_bg_warm(model)
                print(f"[model={model}]\n")
            continue
        if user_text.startswith("/strategy "):
            target = user_text.split(None, 1)[1].strip()
            strategy = None if target in ("", "default", "none") else target
            print(f"[strategy={strategy or 'default'}]\n")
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
                f"avg_ttft={avg_ttft:.1f}ms | avg_e2e={avg_tps:.2f} tok/s | wall={tot_wall_s:.3f}s"
            )
            _print_acceleration_summary(base_url)
            print()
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
        if server is not None:
            server.wait_ready(show_wait=True)
        sys.stdout.write("Assistant> ")
        sys.stdout.flush()
        try:
            if is_idwr and not warm_done_ev.is_set():
                warm_done_ev.wait(timeout=2.0)
            reply, pt, ct, ttft_s, total_s, exact, fin_reason = run_turn(
                client,
                model,
                messages,
                max_tokens,
                temperature,
                stream,
                args.completions and not is_idwr,
                include_usage_opt=not is_idwr,
                decode_strategy=strategy,
                enable_thinking=enable_thinking,
                debug_log_path=getattr(args, "debug_uncensored_enhance", None),
                debug_base_url=base_url,
                debug_turn=tot_turns + 1,
                ttft_timeout=ttft_timeout,
                is_overram=_is_overram_model(model),
                first_turn_cold=(tot_turns == 0 and silence_boot),
            )
        except KeyboardInterrupt:
            print("\n[interrupted — generation aborted]\n")
            messages.pop()
            continue
        except Exception as exc:
            print(f"\n[error: {exc}]\n", file=sys.stderr)
            messages.pop()
            continue

        if not reply.endswith("\n"):
            print()
        fr_tag = f" | finish={fin_reason}" if fin_reason else ""
        print(f"[speed] model={model} | {format_stats(pt, ct, ttft_s, total_s, stream, exact)}{fr_tag}")
        if fin_reason == "length":
            print("[note] output reached max_tokens; type `/max 4096` (or higher) for longer replies.")
        print()
        if not (args.completions and not is_idwr):
            messages.append({"role": "assistant", "content": reply})
        tot_turns += 1
        tot_comp_toks += ct
        tot_wall_s += total_s
        tot_ttft_s += ttft_s
        if getattr(args, "debug_uncensored_enhance", None):
            _append_uncensored_enhance_log(
                args.debug_uncensored_enhance, base_url, "complete", tot_turns, model,
                [reply], [], ct, time.perf_counter() - total_s,
                time.perf_counter() - max(0.0, total_s - ttft_s),
                pt, ct, fin_reason or "stop",
            )

    return 0


def main(argv: Optional[List[str]] = None) -> int:
    _configure_utf8_stdio()
    args = parse_args(argv)
    if args.list_presets:
        print_presets()
        return 0
    if args.base_url:
        return run_chat_session(normalize_base_url(args.base_url), args, None, None)

    preset_name = choose_auto_preset() if args.preset == "auto" else args.preset
    spec = PRESETS[preset_name]
    toolchain_home = discover_toolchain_gerbil_home()
    port = args.port if args.port > 0 else pick_free_port(args.host, adjacent_pair=(spec.engine == "idwr-sse"))
    config_dir = sync_chat_bench_config_dir(Path(args.config_dir), spec, bool(args.thinking))
    env = build_server_env(args, spec, port, toolchain_home)
    env["KONTINUUM_CONFIG_DIR"] = str(config_dir)
    ue_mode = "off" if getattr(args, "no_uncensored_enhance", False) else getattr(args, "uncensored_enhance", "auto")
    if ue_mode in ("on", "off"):
        env["KONTINUUM_UNCENSORED_ENHANCE"] = ue_mode
    else:
        env.pop("KONTINUUM_UNCENSORED_ENHANCE", None)
    if getattr(args, "oopp_prefill", "off") == "off":
        env["KONTINUUM_OOPP_PREFILL"] = "off"
    else:
        env.pop("KONTINUUM_OOPP_PREFILL", None)
    if not getattr(args, "no_warm", False):
        auto_model = args.model or spec.default_model
        if auto_model:
            env["KONTINUUM_AUTO_WARM_MODEL"] = auto_model
    else:
        env["KONTINUUM_DISABLE_AUTO_WARM"] = "1"
    if float(getattr(args, "ttft_timeout", 0.0)) > 0.0:
        env["KONTINUUM_PREFILL_TIMEOUT_MS"] = str(max(50, int(round(max(0.05, float(args.ttft_timeout)) * 1000.0))))
    else:
        env.pop("KONTINUUM_PREFILL_TIMEOUT_MS", None)
    explicit_bin = args.serve_bin is not None
    serve_bin = Path(args.serve_bin) if explicit_bin else resolve_default_serve_bin()

    server = ManagedServer(
        spec=spec,
        serve_bin=serve_bin,
        explicit_bin=explicit_bin,
        force_serve_dev=args.serve_dev,
        toolchain_home=toolchain_home,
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
        if spec.engine == "idwr-sse" and args.prompt is None:
            server.start_async()
            try:
                return run_chat_session(server.base_url, args, server, spec)
            finally:
                server.stop(quiet=False)
        with server:
            return run_chat_session(server.base_url, args, server, spec)
    except KeyboardInterrupt:
        print("\nInterrupted.")
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
