#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Relay one versioned fact and its repair decision between installed Gerbil runtimes."""
import argparse
import json
import os
from pathlib import Path
import select
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--toolchain-gxi", required=True)
    parser.add_argument("--semantic-gerbil", default="gerbil")
    parser.add_argument("--semantic-loadpath", required=True)
    parser.add_argument("--native-loadpath", help="Run the positive-mask experiment with these native FFI modules")
    parser.add_argument("--base-url", help="Exclusive Kontinuum server for the one-token quote-choice experiment")
    parser.add_argument("--metal-trace", type=Path, help="AUDIT_GPU log from that server")
    args = parser.parse_args()
    if bool(args.base_url) != bool(args.metal_trace):
        parser.error("--base-url and --metal-trace must be supplied together")
    if args.base_url:
        from http_replay import QuoteReplay
        replay = QuoteReplay(args.base_url, args.metal_trace)
        replay.prepare()
    here = Path(__file__).resolve().parent
    with subprocess.Popen(
        [args.toolchain_gxi, "-:p2,max-heap=2G,debug=q", str(here / "resume.ss")],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
    ) as runtime_proc:
        try:
            if not select.select([runtime_proc.stdout], [], [], 60)[0]:
                raise TimeoutError("actor did not publish a fact")
            event = runtime_proc.stdout.readline()
            if not event:
                raise RuntimeError("actor runtime closed before publishing")
            decision = subprocess.run(
                [args.semantic_gerbil, "-:max-heap=2G,debug=q", str(here / "select.ss")],
                input=event, stdout=subprocess.PIPE, text=True, check=True, timeout=120,
                env=dict(os.environ, GERBIL_LOADPATH=args.semantic_loadpath),
            ).stdout
            receipt, _ = runtime_proc.communicate(decision, timeout=60)
            if runtime_proc.returncode:
                raise RuntimeError(f"actor runtime exited with status {runtime_proc.returncode}")
            print(event + decision + receipt, end="")
            outcome = json.loads(receipt.splitlines()[-1])
            if args.base_url:
                replay.compare(outcome["resumed"], outcome["eligible"])
            if args.native_loadpath:
                ids = " ".join(str(int(i)) for i in outcome["resumed"])
                pairs = " ".join(f"({int(b)} {int(q)})" for b, q in outcome["eligible"])
                subprocess.run([args.toolchain_gxi, "-:p2,max-heap=2G,debug=q", str(here / "native.ss")],
                               input=f"(({ids}) ({pairs}))\n", text=True, check=True, timeout=120,
                               env=dict(os.environ, GERBIL_LOADPATH=args.native_loadpath))
        finally:
            if runtime_proc.poll() is None:
                runtime_proc.kill()
                runtime_proc.wait()


if __name__ == "__main__":
    main()
