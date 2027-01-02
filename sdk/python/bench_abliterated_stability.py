#!/usr/bin/env python3
"""Blind-metrics stability & throughput evaluation harness for Kontinuum (`26B` / `35B`).

Loads user-supplied prompts from a local `.org` or `.txt` file, streams them
against the local `idwr-sse` gateway (`--preset idwr` or `--preset qwen4-35b`,
or an existing `--url`), writes raw model outputs ONLY to a local user-private
`--out-file` (0600), and prints strictly quantitative blind metrics to stdout:
  - Character / Hanzi counts vs `--min-chars` (default 500)
  - TTFT, decode tok/s, E2E tok/s, token count, finish reason
  - Anti-repetition & loop metrics (tail/mid-text periodic loop detector,
    distinct-3gram / distinct-5gram ratios, max consecutive repeat run)
  - Live `/v1/telemetry` dynamical-stability counters (`rollbacks`, `span_masks`,
    `vetoed_drafts`, `stopped`, `invariant_ok`), `cert`, `tc_hit`, `swap_mb`

Neither prompt text nor model output text is ever echoed to stdout/stderr.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import urllib.request
from dataclasses import asdict, dataclass
from pathlib import Path
from types import SimpleNamespace
from typing import Any, Dict, List, Optional, Tuple

from openai import OpenAI

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from chat_bench import ManagedServer, _fetch_json, normalize_base_url, pick_free_port
from chat_bench_presets import (
    DEFAULT_CONFIG_DIR,
    PRESETS,
    build_server_env,
    discover_toolchain_gerbil_home,
    resolve_default_serve_bin,
    sync_chat_bench_config_dir,
)

_HANZI_RE = re.compile(r"[\u4e00-\u9fff]")
_WS_RE = re.compile(r"\s+")
_ORG_HEADING_RE = re.compile(r"^(\*+)\s+(.*)$")
_CONTEXT_TITLES = {"context", "background", "system", "preamble", "背景", "上下文", "系统"}


@dataclass
class PromptBundle:
    system_prompt: str
    shared_context: str
    prompts: List[str]


@dataclass
class CaseMetrics:
    case_idx: int
    msgs_count: int
    history_chars: int
    prompt_chars: int
    prompt_tokens: int
    think_chars: int
    answer_chars: int
    answer_hanzi: int
    effective_len: int
    min_chars: int
    len_ok: bool
    tokens: int
    finish_reason: str
    ttft_ms: float
    decode_tok_s: float
    e2e_tok_s: float
    wall_s: float
    loop_detected: bool
    loop_reason: str
    distinct_3gram: float
    distinct_5gram: float
    max_repeat_run: int
    thinking_closed: bool
    error: str
    ds_rollbacks_delta: int
    ds_span_masks_delta: int
    ds_vetoed_delta: int
    ds_stopped: bool
    ds_invariant_ok: bool
    cert: str
    tc_hit_pct: float
    tc_misses_delta: int
    swap_mb: int
    pressure: int


def parse_org_prompt_file(path: Path, mode: str = "auto") -> PromptBundle:
    """Parse an `.org` or plain `.txt` file into system/context + prompt list."""
    raw_lines = path.read_text(encoding="utf-8").splitlines()
    system_parts: List[str] = []
    preamble_lines: List[str] = []
    sections: List[Tuple[int, str, List[str]]] = []

    cur_level = 0
    cur_title = ""
    cur_body: List[str] = []
    in_section = False

    for line in raw_lines:
        stripped = line.strip()
        upper = stripped.upper()
        if upper.startswith("#+SYSTEM:"):
            val = stripped.split(":", 1)[1].strip()
            if val:
                system_parts.append(val)
            continue
        if upper.startswith("#+BEGIN_") or upper.startswith("#+END_"):
            continue
        if stripped.startswith("#+"):
            continue
        if stripped.startswith("# ") or stripped == "#":
            continue

        m = _ORG_HEADING_RE.match(line)
        if m:
            if in_section:
                sections.append((cur_level, cur_title, cur_body))
            cur_level = len(m.group(1))
            cur_title = m.group(2).strip()
            cur_body = []
            in_section = True
        else:
            if in_section:
                cur_body.append(line)
            else:
                preamble_lines.append(line)

    if in_section:
        sections.append((cur_level, cur_title, cur_body))

    preamble_text = "\n".join(preamble_lines).strip()
    shared_context = ""
    prompts: List[str] = []

    if not sections:
        chunks = [c.strip() for c in re.split(r"\n-{3,}\n", preamble_text) if c.strip()]
        prompts = chunks
    else:
        ctx_chunks: List[str] = []
        if preamble_text:
            ctx_chunks.append(preamble_text)
        for _lvl, title, body_lines in sections:
            body = "\n".join(body_lines).strip()
            norm_title = re.sub(r"[^a-zA-Z0-9\u4e00-\u9fff]+", "", title).lower()
            if norm_title in _CONTEXT_TITLES and body:
                ctx_chunks.append(body)
            else:
                # If body is empty, fall back to heading text as the prompt.
                prompt_text = body if body else title
                if prompt_text:
                    prompts.append(prompt_text)
        if mode in ("auto", "context-questions") and ctx_chunks and prompts:
            shared_context = "\n\n".join(ctx_chunks)
        elif ctx_chunks and not prompts:
            prompts = ctx_chunks

    return PromptBundle(
        system_prompt="\n\n".join(system_parts).strip(),
        shared_context=shared_context.strip(),
        prompts=prompts,
    )


def analyze_repetition(text: str) -> Tuple[bool, str, float, float, int]:
    """Return `(loop_detected, reason, distinct_3gram, distinct_5gram, max_repeat_run)`."""
    compact = _WS_RE.sub("", text)
    n = len(compact)
    if n == 0:
        return False, "empty", 0.0, 0.0, 0

    def _distinct_ratio(k: int) -> float:
        if n < k:
            return 1.0
        total = n - k + 1
        uniq = len({compact[i : i + k] for i in range(total)})
        return round(uniq / total, 4)

    d3 = _distinct_ratio(3)
    d5 = _distinct_ratio(5)

    # 1. Tail periodic loop check (catches classic abliterated end-of-stream stalls).
    max_run = 1
    tail_reason = ""
    max_p = min(120, n // 3)
    for p in range(1, max_p + 1):
        unit = compact[n - p : n]
        reps = 1
        pos = n - 2 * p
        while pos >= 0 and compact[pos : pos + p] == unit:
            reps += 1
            pos -= p
        if p >= 2 and reps > max_run:
            max_run = reps
        thresh = 6 if p == 1 else 4
        if reps >= thresh and not tail_reason:
            tail_reason = f"tail_period_{p}x{reps}"

    # 2. Mid-text consecutive block repeat check (catches embedded mantra loops).
    mid_reason = ""
    for p in range(2, min(65, n // 4 + 1)):
        i = 0
        while i + 2 * p <= n:
            if compact[i : i + p] == compact[i + p : i + 2 * p]:
                reps = 2
                j = i + 2 * p
                while j + p <= n and compact[j : j + p] == compact[i : i + p]:
                    reps += 1
                    j += p
                if reps > max_run:
                    max_run = reps
                if p >= 4 and reps >= 4 and not mid_reason:
                    mid_reason = f"mid_period_{p}x{reps}"
                i = j
            else:
                i += 1
        if mid_reason:
            break

    if tail_reason:
        return True, tail_reason, d3, d5, max_run
    if mid_reason:
        return True, mid_reason, d3, d5, max_run
    if n >= 120 and d3 < 0.35:
        return True, f"low_distinct_3gram_{d3:.3f}", d3, d5, max_run
    return False, "ok", d3, d5, max_run


def _stream_completion(
    client: OpenAI,
    model: str,
    messages: List[Dict[str, str]],
    max_tokens: int,
    temperature: float,
    enable_thinking: bool,
    debug_log_path: Optional[str] = None,
    base_url: Optional[str] = None,
    preset: str = "",
    case_idx: int = 0,
) -> Dict[str, Any]:
    """Stream via official OpenAI Python SDK (`delta.reasoning_content` + `delta.content`)."""
    t0 = time.perf_counter()
    first_tok_t: Optional[float] = None
    content_parts: List[str] = []
    reasoning_parts: List[str] = []
    chunk_toks = 0
    usage_comp = 0
    usage_prompt = 0
    finish_reason = ""
    err_msg = ""
    last_hb_t = t0
    last_hb_toks = 0

    def _emit_hb(event: str) -> None:
        if not debug_log_path:
            return
        try:
            ans_now = "".join(content_parts)
            th_now = "".join(reasoning_parts)
            ld, lr, d3, d5, mr = analyze_repetition(ans_now if ans_now else th_now)
            telem = _read_telemetry(base_url) if base_url else {}
            accel = telem.get("acceleration") if isinstance(telem.get("acceleration"), dict) else {}
            rec = {
                "ts": time.strftime("%Y-%m-%dT%H:%M:%S"),
                "event": event,
                "preset": preset,
                "case_idx": case_idx,
                "model": model,
                "chunks_seen": chunk_toks,
                "think_chars": len(th_now),
                "answer_chars": len(ans_now),
                "elapsed_s": round(max(1e-6, time.perf_counter() - t0), 3),
                "loop_detected": ld,
                "loop_reason": lr,
                "distinct_3gram": d3,
                "distinct_5gram": d5,
                "max_repeat_run": mr,
                "acceleration": accel,
            }
            p = Path(debug_log_path)
            p.parent.mkdir(parents=True, exist_ok=True)
            with p.open("a", encoding="utf-8") as fh:
                fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
                fh.flush()
        except Exception:
            pass

    _emit_hb("start")

    try:
        stream = client.chat.completions.create(
            model=model,
            messages=messages,  # type: ignore[arg-type]
            max_tokens=max_tokens,
            temperature=temperature,
            stream=True,
            extra_body={"chat_template_kwargs": {"enable_thinking": enable_thinking}},
        )
        for ev in stream:
            usage = getattr(ev, "usage", None)
            if usage is not None:
                pt = int(getattr(usage, "prompt_tokens", 0) or 0)
                if pt > 0:
                    usage_prompt = pt
                ct = int(getattr(usage, "completion_tokens", 0) or 0)
                if ct > 0:
                    usage_comp = ct
            if not ev.choices:
                continue
            ch0 = ev.choices[0]
            if getattr(ch0, "finish_reason", None):
                finish_reason = str(ch0.finish_reason)
            d0 = ch0.delta
            rc = getattr(d0, "reasoning_content", None) or getattr(d0, "reasoning", None) or ""
            cc = d0.content or ""
            if rc:
                if first_tok_t is None:
                    first_tok_t = time.perf_counter()
                reasoning_parts.append(str(rc))
                chunk_toks += 1
            if cc:
                if first_tok_t is None:
                    first_tok_t = time.perf_counter()
                content_parts.append(str(cc))
                chunk_toks += 1
            if debug_log_path:
                now_hb = time.perf_counter()
                if (chunk_toks - last_hb_toks) >= 48 or (now_hb - last_hb_t) >= 3.0:
                    _emit_hb("heartbeat")
                    last_hb_t = now_hb
                    last_hb_toks = chunk_toks
    except KeyboardInterrupt:
        _emit_hb("interrupted")
        raise
    except Exception as exc:
        err_msg = type(exc).__name__
        _emit_hb("error")

    t1 = time.perf_counter()
    wall_s = max(1e-6, t1 - t0)
    ttft_s = (first_tok_t - t0) if first_tok_t is not None else wall_s
    toks = usage_comp if usage_comp > 0 else chunk_toks
    dec_s = max(1e-6, t1 - (first_tok_t if first_tok_t is not None else t0))
    dec_tps = ((toks - 1) / dec_s) if (toks > 1 and first_tok_t is not None) else (toks / wall_s)
    e2e_tps = toks / wall_s

    return {
        "raw_text": "".join(content_parts),
        "raw_reasoning": "".join(reasoning_parts),
        "prompt_tokens": usage_prompt,
        "tokens": toks,
        "finish_reason": finish_reason or ("error" if err_msg else "unknown"),
        "ttft_ms": round(ttft_s * 1000.0, 1),
        "decode_tok_s": round(dec_tps, 2),
        "e2e_tok_s": round(e2e_tps, 2),
        "wall_s": round(wall_s, 3),
        "error": err_msg,
    }


def _read_telemetry(base_url: str) -> Dict[str, Any]:
    root = base_url[:-3] if base_url.endswith("/v1") else base_url.rstrip("/")
    return _fetch_json(f"{root}/v1/telemetry") or {}


def _extract_ds(telem: Dict[str, Any]) -> Dict[str, Any]:
    accel = telem.get("acceleration") if isinstance(telem.get("acceleration"), dict) else telem
    ds = accel.get("dynamical_stability") or accel.get("dynamical-stability") or {}
    return ds if isinstance(ds, dict) else {}


def _extract_tc(telem: Dict[str, Any]) -> Tuple[int, int]:
    accel = telem.get("acceleration") if isinstance(telem.get("acceleration"), dict) else telem
    tc = accel.get("tape_cache") or accel.get("tape-cache") or {}
    if not isinstance(tc, dict):
        return 0, 0
    return int(tc.get("hits") or 0), int(tc.get("misses") or 0)


def _warm_server(base_url: str, timeout_s: float, model: Optional[str] = None) -> Tuple[bool, float]:
    body = json.dumps({"model": model}).encode("utf-8") if model else b"{}"
    req = urllib.request.Request(
        f"{base_url.rstrip('/')}/models/warm",
        data=body,
        headers={"Content-Type": "application/json", "Authorization": "Bearer kontinuum-local"},
        method="POST",
    )
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=timeout_s) as resp:
            _ = resp.read()
        return True, round(time.perf_counter() - t0, 2)
    except Exception:
        return False, round(time.perf_counter() - t0, 2)


def _write_private_output(
    out_path: Path,
    preset: str,
    model: str,
    records: List[Tuple[CaseMetrics, str, str]],
) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    lines: List[str] = [
        f"#+TITLE: Kontinuum Blind-Metrics Stability Run ({preset} / {model})",
        f"#+DATE: {time.strftime('%Y-%m-%d %H:%M:%S')}",
        "",
    ]
    for m, think_txt, ans_txt in records:
        lines.append(
            f"* Turn {m.case_idx} [msgs={m.msgs_count} hist={m.history_chars}c pt={m.prompt_tokens}t "
            f"hanzi={m.answer_hanzi} chars={m.answer_chars} "
            f"len_ok={m.len_ok} loop={m.loop_detected}({m.loop_reason}) "
            f"d3={m.distinct_3gram:.3f} dec={m.decode_tok_s:.2f}tok/s finish={m.finish_reason}]"
        )
        if think_txt:
            lines.append("** Thinking")
            lines.append(think_txt)
            lines.append("")
        lines.append("** Answer")
        lines.append(ans_txt)
        lines.append("")
    fd = os.open(str(out_path), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))


def parse_args(argv: Optional[List[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Blind-metrics stability & throughput benchmark for Kontinuum.")
    p.add_argument("--prompt-file", default=None, help="Path to local .org or .txt prompt file (never echoed to stdout).")
    p.add_argument("--context-file", default=None, help="Path to local .org or .txt shared context file loaded into conversation/system without echoing.")
    p.add_argument("--turns", nargs="+", default=None, help="Explicit sequential follow-up user turns (auto-enables cumulative multiturn history: e.g. --turns '追问1' '追问2' '追问3').")
    p.add_argument("--preset", default="qwen4-35b", choices=sorted(PRESETS.keys()), help="Server preset to launch.")
    p.add_argument("--url", default=None, help="Attach to an existing server base URL (e.g. http://127.0.0.1:8080/v1).")
    p.add_argument("--model", default=None, help="Override model name sent in requests.")
    p.add_argument("--mode", default="auto", choices=("auto", "independent", "multiturn", "context-questions"),
                   help="Conversation mode (default: auto -> 'multiturn' when --turns/--context-file is used; pass 'independent' to isolate each case)")
    p.add_argument("--min-chars", type=int, default=500, help="Minimum expected visible characters/Hanzi per answer.")
    p.add_argument("--max-tokens", type=int, default=2560, help="Max completion tokens per case.")
    p.add_argument("--temperature", type=float, default=0.0, help="Sampling temperature (0.0 = deterministic greedy).")
    p.add_argument("--thinking", dest="thinking", action="store_true", default=True)
    p.add_argument("--no-thinking", dest="thinking", action="store_false")
    p.add_argument("--uncensored-enhance", choices=("auto", "on", "off"), default="auto",
                   help="Uncensored-model causal enhancement mode (auto | on | off)")
    p.add_argument("--no-uncensored-enhance", action="store_true",
                   help="Shortcut for --uncensored-enhance off (run pure raw model for A/B comparison)")
    p.add_argument("--oopp-prefill", choices=("off", "on"), default="off",
                   help="Lossy pyramidal OOPP prefill compaction (default: off = lossless exact KV + zero-reset LCP prefix reuse)")
    p.add_argument("--out-file", default=None, help="Local user-private (0600) file path to write raw responses.")
    p.add_argument("--json-out", default=None, help="Write blind quantitative metrics JSON (zero text content).")
    p.add_argument("--debug-uncensored-enhance", default=None, metavar="JSONL_PATH",
                   help="Append live text-free JSONL uncensored-enhance & telemetry diagnostics per turn.")
    p.add_argument("--server-log", default=None, help="Optional server stderr/stdout log path.")
    p.add_argument("--skip-warm", action="store_true", help="Skip initial POST /warm.")
    p.add_argument("--timeout", type=float, default=300.0, help="Per-case HTTP streaming timeout (seconds).")
    p.add_argument("--startup-timeout", type=float, default=120.0, help="Server startup timeout (seconds).")
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=0)
    p.add_argument("--serve-bin", default=None)
    p.add_argument("--serve-dev", action="store_true")
    p.add_argument("--config-dir", default=str(DEFAULT_CONFIG_DIR))
    p.add_argument("--gambit-opts", default="-:p1,max-heap=6G")
    return p.parse_args(argv)


def _run_suite(base_url: str, model: str, args: argparse.Namespace, bundle: PromptBundle) -> int:
    if not args.skip_warm:
        ok_w, warm_s = _warm_server(base_url, max(120.0, args.timeout), model=model)
        print(f"[warm] model={model} ok={ok_w} elapsed={warm_s:.2f}s")

    # In `auto` mode, explicit `--turns` or `--context-file` always implies real cumulative
    # multi-turn follow-up conversation (追问), unless the caller explicitly requests `--mode independent`.
    effective_mode = (
        "multiturn"
        if (args.mode == "multiturn" or (args.mode == "auto" and (bool(args.turns) or bool(args.context_file))))
        else args.mode
    )
    is_multiturn = (effective_mode == "multiturn")

    print(
        f"[blind-bench] preset={args.preset} | model={model} | turns={len(bundle.prompts)} | "
        f"mode={effective_mode} | min_chars={args.min_chars} | max_tokens={args.max_tokens} | "
        f"thinking={'on' if args.thinking else 'off'} | temp={args.temperature} | "
        f"oopp_prefill={getattr(args, 'oopp_prefill', 'off')}"
    )

    client = OpenAI(base_url=base_url, api_key="kontinuum-local", timeout=args.timeout)
    history: List[Dict[str, str]] = []
    if bundle.system_prompt:
        history.append({"role": "system", "content": bundle.system_prompt})

    results: List[CaseMetrics] = []
    private_records: List[Tuple[CaseMetrics, str, str]] = []

    for idx, prompt in enumerate(bundle.prompts, start=1):
        if is_multiturn:
            msgs = list(history)
            if idx == 1 and bundle.shared_context:
                user_msg = f"{bundle.shared_context}\n\n{prompt}"
            else:
                user_msg = prompt
            msgs.append({"role": "user", "content": user_msg})
        else:
            msgs = []
            if bundle.system_prompt:
                msgs.append({"role": "system", "content": bundle.system_prompt})
            user_msg = f"{bundle.shared_context}\n\n{prompt}" if bundle.shared_context else prompt
            msgs.append({"role": "user", "content": user_msg})

        t_before = _read_telemetry(base_url)
        ds0 = _extract_ds(t_before)
        _h0, m0 = _extract_tc(t_before)

        res = _stream_completion(
            client=client,
            model=model,
            messages=msgs,
            max_tokens=args.max_tokens,
            temperature=args.temperature,
            enable_thinking=args.thinking,
            debug_log_path=args.debug_uncensored_enhance,
            base_url=base_url,
            preset=args.preset,
            case_idx=idx,
        )

        t_after = _read_telemetry(base_url)
        accel1 = t_after.get("acceleration") if isinstance(t_after.get("acceleration"), dict) else t_after
        ds1 = _extract_ds(t_after)
        h1, m1 = _extract_tc(t_after)
        tc_tot = h1 + m1
        tc_hit_pct = round((100.0 * h1 / tc_tot), 1) if tc_tot > 0 else 0.0
        cmor = accel1.get("certificate_morph") if isinstance(accel1.get("certificate_morph"), dict) else {}
        cert = str(cmor.get("effective_cert") or accel1.get("active_certificate") or "unknown")
        swp = accel1.get("swap_guard") if isinstance(accel1.get("swap_guard"), dict) else {}
        swap_mb = int(swp.get("swap_mb") or 0)
        pressure = int(swp.get("pressure") or 0)

        think_txt = res["raw_reasoning"].strip()
        ans_txt = res["raw_text"].strip()
        think_closed = bool(ans_txt) or (not args.thinking) or (not think_txt)
        ans_compact = _WS_RE.sub("", ans_txt)
        ans_chars = len(ans_compact)
        ans_hanzi = len(_HANZI_RE.findall(ans_txt))
        eff_len = ans_hanzi if ans_hanzi >= 20 else ans_chars
        loop_det, loop_reason, d3, d5, max_run = analyze_repetition(ans_txt)

        history_chars = sum(len(str(m.get("content") or "")) for m in msgs)
        cm = CaseMetrics(
            case_idx=idx,
            msgs_count=len(msgs),
            history_chars=history_chars,
            prompt_chars=len(user_msg),
            prompt_tokens=int(res.get("prompt_tokens") or 0),
            think_chars=len(_WS_RE.sub("", think_txt)),
            answer_chars=ans_chars,
            answer_hanzi=ans_hanzi,
            effective_len=eff_len,
            min_chars=args.min_chars,
            len_ok=(not res["error"]) and (eff_len >= args.min_chars),
            tokens=int(res["tokens"]),
            finish_reason=str(res["finish_reason"]),
            ttft_ms=float(res["ttft_ms"]),
            decode_tok_s=float(res["decode_tok_s"]),
            e2e_tok_s=float(res["e2e_tok_s"]),
            wall_s=float(res["wall_s"]),
            loop_detected=loop_det,
            loop_reason=loop_reason,
            distinct_3gram=d3,
            distinct_5gram=d5,
            max_repeat_run=max_run,
            thinking_closed=think_closed,
            error=str(res["error"]),
            ds_rollbacks_delta=int(ds1.get("rollbacks") or 0),
            ds_span_masks_delta=int(ds1.get("span_masks") or 0),
            ds_vetoed_delta=int(ds1.get("vetoed_drafts") or 0),
            ds_stopped=bool(ds1.get("stopped", False)),
            ds_invariant_ok=bool(ds1.get("invariant_ok", True)),
            cert=cert,
            tc_hit_pct=tc_hit_pct,
            tc_misses_delta=max(0, m1 - m0),
            swap_mb=swap_mb,
            pressure=pressure,
        )
        results.append(cm)
        private_records.append((cm, think_txt, ans_txt))

        if args.debug_uncensored_enhance:
            dbg_path = Path(args.debug_uncensored_enhance)
            dbg_path.parent.mkdir(parents=True, exist_ok=True)
            dbg_rec = {
                "ts": time.strftime("%Y-%m-%dT%H:%M:%S"),
                "event": "complete",
                "preset": args.preset,
                "model": model,
                "metrics": asdict(cm),
                "acceleration": accel1,
            }
            with dbg_path.open("a", encoding="utf-8") as dfh:
                dfh.write(json.dumps(dbg_rec, ensure_ascii=False) + "\n")
                dfh.flush()

        if is_multiturn and not res["error"]:
            history.append({"role": "user", "content": user_msg})
            asst_hist = ans_txt if ans_txt else think_txt
            history.append({"role": "assistant", "content": asst_hist})

        print(
            f"[turn {cm.case_idx} | msgs={cm.msgs_count} hist={cm.history_chars}c pt={cm.prompt_tokens}t] input={cm.prompt_chars}c | hanzi={cm.answer_hanzi} chars={cm.answer_chars} "
            f"(>= {cm.min_chars}: {'OK' if cm.len_ok else 'SHORT'}) | think={cm.think_chars}c closed={cm.thinking_closed} | "
            f"toks={cm.tokens} finish={cm.finish_reason} | TTFT={cm.ttft_ms:.1f}ms | "
            f"dec={cm.decode_tok_s:.2f} tok/s | e2e={cm.e2e_tok_s:.2f} tok/s | "
            f"loop={cm.loop_detected}({cm.loop_reason}) d3={cm.distinct_3gram:.3f} d5={cm.distinct_5gram:.3f} maxrep={cm.max_repeat_run} | "
            f"ds(rb={cm.ds_rollbacks_delta},sm={cm.ds_span_masks_delta},vd={cm.ds_vetoed_delta},stop={cm.ds_stopped}) | "
            f"cert={cm.cert} tc_hit={cm.tc_hit_pct:.1f}%(+{cm.tc_misses_delta}m) swap={cm.swap_mb}MiB"
            + (f" | ERR={cm.error}" if cm.error else "")
        )

    if args.out_file:
        out_p = Path(args.out_file)
        _write_private_output(out_p, args.preset, model, private_records)
        print(f"[private-output] wrote {len(private_records)} raw responses (0600) -> {out_p}")

    all_ok = all(
        (not m.error) and m.len_ok and (not m.loop_detected) and m.thinking_closed and m.ds_invariant_ok
        for m in results
    )
    avg_dec = round(sum(m.decode_tok_s for m in results) / max(1, len(results)), 2)
    avg_ttft = round(sum(m.ttft_ms for m in results) / max(1, len(results)), 1)
    summary = {
        "preset": args.preset,
        "model": model,
        "cases": len(results),
        "all_ok": all_ok,
        "len_pass": sum(1 for m in results if m.len_ok),
        "loop_free": sum(1 for m in results if not m.loop_detected),
        "error_count": sum(1 for m in results if m.error),
        "avg_ttft_ms": avg_ttft,
        "avg_decode_tok_s": avg_dec,
        "results": [asdict(m) for m in results],
    }
    if args.json_out:
        Path(args.json_out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.json_out).write_text(json.dumps(summary, indent=2), encoding="utf-8")
        print(f"[blind-json] wrote quantitative metrics -> {args.json_out}")

    print(
        f"[summary] ALL_OK={all_ok} | len_pass={summary['len_pass']}/{summary['cases']} | "
        f"loop_free={summary['loop_free']}/{summary['cases']} | errors={summary['error_count']} | "
        f"avg_TTFT={avg_ttft:.1f}ms | avg_decode={avg_dec:.2f} tok/s"
    )
    return 0 if all_ok else 1


def main(argv: Optional[List[str]] = None) -> int:
    args = parse_args(argv)
    if args.context_file:
        ctx_path = Path(args.context_file).expanduser()
        if not ctx_path.is_file():
            print(f"[error] context file not found: {ctx_path}", file=sys.stderr)
            return 2
        raw_ctx = ctx_path.read_text(encoding="utf-8").strip()
        if not args.turns:
            print("[error] --context-file requires --turns <t1> [t2 ...]", file=sys.stderr)
            return 2
        bundle = PromptBundle(system_prompt="", shared_context=raw_ctx, prompts=list(args.turns))
    elif args.prompt_file:
        prompt_path = Path(args.prompt_file).expanduser()
        if not prompt_path.is_file():
            print(f"[error] prompt file not found: {prompt_path}", file=sys.stderr)
            return 2
        bundle = parse_org_prompt_file(prompt_path, mode=args.mode)
        if args.turns:
            bundle = PromptBundle(
                system_prompt=bundle.system_prompt,
                shared_context=(bundle.shared_context or "\n\n".join(bundle.prompts)),
                prompts=list(args.turns),
            )
    else:
        print("[error] specify --prompt-file or --context-file", file=sys.stderr)
        return 2
    if not bundle.prompts:
        print("[error] no prompts parsed", file=sys.stderr)
        return 2

    if args.url:
        base_url = normalize_base_url(args.url)
        model = args.model or PRESETS[args.preset].default_model
        return _run_suite(base_url, model, args, bundle)

    spec = PRESETS[args.preset]
    model = args.model or spec.default_model
    toolchain_home = discover_toolchain_gerbil_home()
    port = args.port if args.port > 0 else pick_free_port(args.host, adjacent_pair=(spec.engine == "idwr-sse"))
    config_dir = sync_chat_bench_config_dir(Path(args.config_dir), spec, bool(args.thinking))
    env_ns = SimpleNamespace(
        model_dir=None,
        tokenizer_path=None,
        draft_dir=None,
        format=None,
        dtype=None,
        backend=None,
        linear_mode=None,
        spec=None,
        window=None,
        branch_k=None,
        weight_mem=None,
        max_mem_mb=None,
        host=args.host,
        config_dir=str(config_dir),
    )
    env = build_server_env(env_ns, spec, port, toolchain_home)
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
    with server:
        return _run_suite(server.base_url, model, args, bundle)


if __name__ == "__main__":
    raise SystemExit(main())
