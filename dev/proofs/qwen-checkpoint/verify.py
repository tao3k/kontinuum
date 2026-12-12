"""Run the bounded Qwen architecture witness with one Gerbil actor HTTP runtime."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import http.client
import json
import os
from pathlib import Path
import platform
import selectors
import socket
import subprocess
import tempfile
import time

import numpy as np

from qwen_reference import Reference, digest, import_pair, require


def content_id(obj):
    return hashlib.sha256(json.dumps(obj, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def compile_plans(here, cfg, inputs, store):
    repo = here.parents[2]
    env = os.environ.copy()
    for key in ("GERBIL_HOME", "GERBIL_PATH", "GAMBOPT"):
        env.pop(key, None)
    env["GERBIL_LOADPATH"] = subprocess.check_output(
        ["just", "--evaluate", "kontinuum_loadpath"], cwd=repo, text=True).strip()
    spec = {"identity": inputs["normalized_sha256"], "tokenizer": inputs["files"]["tokenizer.json"],
            "config": cfg}
    result = subprocess.run([env.get("KONTINUUM_PLAN_GERBIL", "gerbil"), "-:max-heap=2G,debug=q",
                             str(here/"compile.ss")], input=json.dumps(spec) + "\n", cwd=repo,
                            env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=90)
    require(result.returncode == 0, "plan compiler failed: " + (result.stdout + result.stderr)[-2400:])
    plans = json.loads(result.stdout)
    plans["logical_id"] = content_id(plans["logical"])
    device = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    for target in ("cpu", "metal"):
        p = plans[target]
        require(p["target"] == target and p["logical_model"] == spec["identity"], "plan identity")
        p["logical_id"] = plans["logical_id"]
        p["host"] = {"hardware": device, "os": platform.platform()}
        p["adapter"] = ({"source": digest(here/"qwen_reference.py"), "numpy": np.__version__}
                        if target == "cpu" else {"substrate": digest(store/"runtime/libkontinuum_substrate.dylib")})
        p["id"] = content_id(p)
    return plans


def read_segment(port, target):
    client = http.client.HTTPConnection("127.0.0.1", port, timeout=120)
    try:
        client.request("GET", "/" + target)
        response = client.getresponse()
        require(response.status == 200 and response.headers.get_content_type() == "text/event-stream",
                "unexpected stream response")
        chunks = []
        while True:
            raw = response.readline()
            require(raw, "incomplete SSE stream")
            line = raw.decode().strip()
            if line == "data: [DONE]":
                break
            if line.startswith("data: "):
                seen = time.monotonic_ns()
                event = json.loads(line[6:])
                require(event["id"] == target, "misrouted stream")
                chunks.append((json.loads(event["choices"][0]["delta"]["content"]), seen))
        require(len(chunks) == 1, "expected exactly one committed segment")
        return chunks[0]
    finally:
        client.close()


def run(gxi, store, model_dir):
    here = Path(__file__).resolve().parent
    linked = subprocess.check_output(["otool", "-L", str(gxi)], text=True)
    gambit = next(Path(line.strip().split(" (")[0]) for line in linked.splitlines()
                  if "libgambit.dylib (" in line)
    if str(gambit).startswith("@"):
        gambit = gxi.resolve().parent.parent/"lib/libgambit.dylib"
    cohort = {"gxi": gxi.resolve(), "libgambit": gambit, "substrate": store/"runtime/libkontinuum_substrate.dylib"}
    binaries = {name: digest(path) for name, path in cohort.items()}
    cfg, weights, inputs = import_pair(model_dir)
    plans = compile_plans(here, cfg, inputs, store)
    ref = Reference(cfg, weights)
    with tempfile.TemporaryDirectory() as tmp:
        d = Path(tmp)
        plan_file = d/"plans.json"
        plan_file.write_text(json.dumps(plans) + "\n")
        # Metal gets the second container and configuration only. Its HF
        # fallback cannot silently supply the weights for this verification.
        for name in ("config.json", "kontinuum_q4_0.bin"):
            (d / name).symlink_to((model_dir / name).resolve())
        (d / "toolchain-store/lib").mkdir(parents=True)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        prefix = gxi.resolve().parent.parent
        env = dict(os.environ, GERBIL_HOME=str(prefix), GERBIL_PATH=str(d/"toolchain-store"),
                   GERBIL_LOADPATH=str(store.resolve()/"smp-lib"), KONTINUUM_WITNESS_PORT=str(port),
                   KONTINUUM_WITNESS_MODEL=tmp, KONTINUUM_WITNESS_PLANS=str(plan_file))
        log = d/"server.log"
        with log.open("w") as errors, selectors.DefaultSelector() as sel, ThreadPoolExecutor(1) as client:
            proc = subprocess.Popen([str(gxi), "-:p2,max-heap=2G,debug=q", str(here/"witness.ss")],
                                    env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                    stderr=errors, text=True)
            sel.register(proc.stdout, selectors.EVENT_READ)
            def message():
                if not sel.select(120):
                    raise TimeoutError("actor witness stopped responding")
                line = proc.stdout.readline()
                require(line, "actor witness exited: " + log.read_text()[-2000:])
                try:
                    return json.loads(line)
                except json.JSONDecodeError as exc:
                    raise ValueError("actor protocol error: " + line.strip() + " " +
                                     log.read_text()[-1000:]) from exc
            def reply(value):
                proc.stdin.write(json.dumps(value)+"\n")
                proc.stdin.flush()
            targets = {}
            try:
                require(message() == ["ready"], "startup handshake")
                reply(True)
                for target in ("cpu", "metal"):
                    start = time.monotonic_ns()
                    wire = client.submit(read_segment, port, target)
                    times = {}
                    observed = {}
                    chosen = None
                    while True:
                        op, *args = message()
                        if op in ("custody", "replays", "resources", "alternate"):
                            require(args[0] == target and op not in observed, "unexpected observation")
                            observed[op] = args[1]
                            reply(True)
                        elif op in ("generated", "commit", "drained"):
                            require(args[0] == target and op not in times, "invalid owner event")
                            times[op] = time.monotonic_ns()
                            if op == "commit":
                                chosen = args[1]
                            reply(True)
                            if op == "drained":
                                break
                        elif op == "failed":
                            raise ValueError("Scheme assertion: " + log.read_text()[-2000:])
                        else:
                            require(target == "cpu", "reference invoked by Metal")
                            reply(ref.call(op, args))
                    received, seen = wire.result(timeout=5)
                    require(received == chosen and times["generated"] <= times["commit"] <= seen,
                            "read before commit or different segment")
                    require(not ref.roots and not ref.pending, "orphan CPU state")
                    require(observed["replays"] == [received]*3 and not observed["custody"]["stale_adopted"],
                            "branch evidence did not match the published segment")
                    if target == "cpu":
                        observed["resources"] = {"roots": len(ref.roots), "tickets": len(ref.pending)}
                    else:
                        require(observed["custody"]["pin_after_cancel"] == 1 and
                                observed["custody"]["pin_after_retire"] == 0 and
                                observed["custody"]["command_after_cancel"] == "pending" and
                                observed["custody"]["command_after_retire"] == "unknown" and
                                observed["resources"]["inflight"] == observed["resources"]["live_blocks"] == 0,
                                "device custody evidence")
                    targets[target] = {"plan_id": plans[target]["id"], "committed_ids": received,
                                       **observed, "first_ms_from_request": {
                        k: round((t-start)/1e6, 3) for k, t in
                        (("speculative",times["generated"]), ("committed",times["commit"]), ("client",seen))}}
                require(targets["cpu"]["committed_ids"] == targets["metal"]["committed_ids"],
                        f"CPU and Metal greedy observations differ: {targets}")
                require(targets["cpu"]["alternate"] == targets["metal"]["alternate"]
                        and targets["cpu"]["alternate"] != targets["cpu"]["committed_ids"],
                        "alternate branch disagreement")
                require(all(digest(path) == binaries[name] for name, path in cohort.items()),
                        "runtime binary changed during the witness")
                return {"inputs": inputs, "plans": plans, "targets": targets, "seed_token": 2518,
                        "platform": platform.platform(),
                        "runtime_sha256": binaries,
                        "witness_sha256": {p.name: digest(p) for p in
                            (here/"compile.ss", here/"witness.ss", here/"qwen_reference.py", Path(__file__))}}
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--toolchain-gxi", required=True, type=Path)
    parser.add_argument("--store", type=Path, default=Path(".gerbil"))
    parser.add_argument("--model-dir", type=Path, default=Path(".cache/models/Qwen2.5-0.5B-Instruct"))
    args = parser.parse_args()
    print(json.dumps(run(args.toolchain_gxi, args.store, args.model_dir), indent=2, sort_keys=True))
