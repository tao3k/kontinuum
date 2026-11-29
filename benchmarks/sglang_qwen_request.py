# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Measure the Kontinuum side of SGLang PR 41264's Apple MLX speed table.

Run from the repository root with the local unquantized Qwen checkpoint and
packaged server present. Pass an empty directory for the logs.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import platform
import re
import shutil
import socket
import statistics
import subprocess
import time
from urllib.request import Request, urlopen


MODEL = "Qwen/Qwen2.5-0.5B-Instruct"


def digest(path):
    with path.open("rb") as source:
        sha = hashlib.sha256()
        for block in iter(lambda: source.read(1 << 20), b""):
            sha.update(block)
        return sha.hexdigest()


def request(url, payload=None):
    body = None if payload is None else json.dumps(payload).encode()
    req = Request(url, data=body, headers={"Content-Type": "application/json"})
    start = time.perf_counter_ns()
    with urlopen(req, timeout=300) as response:
        raw = response.read()
        elapsed = (time.perf_counter_ns() - start) / 1e9
    return json.loads(raw), elapsed


def wired_bytes():
    vm = subprocess.check_output(["/usr/bin/vm_stat"], text=True)
    page = re.search(r"page size of (\d+) bytes", vm)
    wired = re.search(r"^Pages wired down:\s+(\d+)", vm, re.MULTILINE)
    if not page or not wired:
        raise ValueError("vm_stat did not report wired pages and page size")
    return int(page[1]) * int(wired[1])


def warmup_with_memory(url, payload):
    idle = wired_bytes()
    samples = [idle]
    with ThreadPoolExecutor(max_workers=1) as executor:
        future = executor.submit(request, url, payload)
        while not future.done():
            samples.append(wired_bytes())
            time.sleep(0.05)
        data, seconds = future.result()
    samples.append(wired_bytes())
    return data, seconds, dict(idle_wired_bytes=idle, peak_wired_bytes=max(samples),
                               peak_wired_delta_bytes=max(samples) - idle, samples=len(samples),
                               sleep_between_polls_s=0.05)


def measure(root, dest, report, server_path, library_path, input_tokens=2048, chunk=2048,
            sample_wired=False, inference_request=request):
    if platform.system() == "Darwin":
        links = subprocess.check_output(["/usr/bin/otool", "-L", server_path], text=True)
        required = {"@executable_path/" + name for name in
                    ("libgambit.dylib", "libkontinuum_substrate.dylib")}
        linked = {line.strip().split(" (compatibility version", 1)[0] for line in links.splitlines()[1:]}
        if not required <= linked:
            raise ValueError("Use the current service built by just serve or server/http-gateway/package_macos_service.py")
    with TemporaryDirectory(dir=dest) as directory:
        _measure(root, dest, Path(directory), report, server_path, library_path, input_tokens,
                 chunk, sample_wired, inference_request)


def _measure(root, dest, staging, report, server_path, library_path, input_tokens, chunk,
             sample_wired, inference_request):
    model_dir = root / ".cache/models" / MODEL.split("/")[1]
    binary = Path(shutil.copy2(server_path, staging / "kontinuum-serve"))
    library = Path(shutil.copy2(library_path, staging / "libkontinuum_substrate.dylib"))
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    max_seq = 4096 if input_tokens == 2048 else 8192
    settings = {
        "KONTINUUM_PORT": str(port),
        "KONTINUUM_MODEL_DIR": str(model_dir),
        "KONTINUUM_QUANT": "fp16",
        "KONTINUUM_PREFILL_CHUNK": str(chunk),
        "KONTINUUM_MAX_SEQ_LEN": str(max_seq),
        "KONTINUUM_MAX_BATCH": "1",
        "KONTINUUM_TOKENS_PER_BLOCK": "16",
        "KONTINUUM_ARENA_BLOCKS": str(max_seq // 16),
    }
    if "KONTINUUM_PROBE_MPS_PREFILL" in os.environ:
        settings["KONTINUUM_PROBE_MPS_PREFILL"] = os.environ["KONTINUUM_PROBE_MPS_PREFILL"]
    url = f"http://127.0.0.1:{port}"
    command = [str(binary), "-:p8,max-heap=2G,debug=q"]
    files = [binary, library, model_dir / "model.safetensors", model_dir / "tokenizer.json",
             model_dir / "config.json"]

    if platform.system() == "Darwin":
        gambit = server_path.with_name("libgambit.dylib")
        files.append(Path(shutil.copy2(gambit, staging / gambit.name)))

    def write(row):
        print(json.dumps(row, ensure_ascii=False), file=report, flush=True)

    write({"command": command, "env": settings, "macOS": platform.mac_ver()[0],
           "sha256": {p.name: digest(p) for p in files},
           "git_head": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
           "fp16_dispatch_environment": {key: os.getenv(key) for key in
                                         ("KONTINUUM_MMA_PREFILL", "KONTINUUM_PROBE_MPS_PREFILL")},
           "prompt": f" red repeated {input_tokens} times, including the leading space each time",
           "endpoint": "/v1/completions", "upstream": "https://github.com/sgl-project/sglang/pull/41264"})
    log_path = dest / "server.log"
    with log_path.open("w") as log:
        env = {**os.environ, **settings}
        for key in ("DYLD_LIBRARY_PATH", "DYLD_FALLBACK_LIBRARY_PATH", "DYLD_INSERT_LIBRARIES"):
            env.pop(key, None)
        proc = subprocess.Popen(command, env=env, stdout=log, stderr=log)
        try:
            deadline = time.monotonic() + 120
            while f"READY on {url}" not in log_path.read_text(errors="replace"):
                if proc.poll() is not None:
                    raise RuntimeError(f"Server exited with status {proc.returncode} during startup. See {log_path}")
                if time.monotonic() > deadline:
                    raise RuntimeError(f"Server readiness timed out. See {log_path}")
                time.sleep(0.1)
            health, _ = request(url + "/health")
            idle_metrics, _ = request(url + "/metrics")
            write({"health": health, "idle_rss_kb": idle_metrics["rss_kb"]})
            if (health["model"] != MODEL or health["backend"] != "metal"
                    or health["max_batch"] != 1 or health["max_seq_len"] != max_seq):
                raise ValueError(health)
            payload = {"model": MODEL, "prompt": " red" * input_tokens, "max_tokens": 24,
                       "temperature": 0, "stream": False}
            times = []
            for i in range(6):
                if sample_wired and i == 0:
                    data, seconds, memory = warmup_with_memory(url + "/v1/completions", payload)
                else:
                    data, seconds = inference_request(url + "/v1/completions", payload)
                phase = "warmup" if i == 0 else "measured"
                write({"phase": phase, "request": i, "seconds": seconds, "response": data})
                print(phase, i, round(seconds, 4), data["usage"], flush=True)
                if (data["usage"]["prompt_tokens"] != input_tokens or data["usage"]["completion_tokens"] != 24
                        or data["choices"][0]["finish_reason"] != "length"
                        or data["kontinuum"]["radix_ttl_cached_tokens"] != 0
                        or data["kontinuum"]["radix_ttl_hit"]):
                    raise ValueError("Request failed token-count or cache validation")
                if phase == "measured":
                    times.append(seconds)
            metrics, _ = request(url + "/metrics")
            summary = {"median_seconds": statistics.median(times), "metrics": metrics}
            if sample_wired:
                summary["first_request_memory"] = memory
            write(summary)
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--server", type=Path, default=Path(".gerbil/service/kontinuum-serve"))
    parser.add_argument("--library", type=Path, help="Override the packaged substrate for an experiment")
    parser.add_argument("--input-tokens", type=int, choices=(2048, 4096, 8000), default=2048)
    parser.add_argument("--chunk", type=int, choices=(2048, 8192), default=2048)
    parser.add_argument("--sample-wired", action="store_true",
                        help="Sample system wired bytes over the first request, outside the five timed trials")
    args = parser.parse_args()
    dest = args.output.resolve()
    dest.mkdir(exist_ok=True, parents=True)
    if any(dest.iterdir()):
        parser.error("Use an empty output directory to preserve earlier results")
    with (dest / "requests.jsonl").open("x") as report:
        library = args.library or args.server.with_name("libkontinuum_substrate.dylib")
        measure(Path.cwd(), dest, report, args.server, library, args.input_tokens, args.chunk, args.sample_wired)
