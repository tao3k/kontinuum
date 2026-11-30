#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Compile a private, single-inflight timing build of the Kontinuum HTTP server."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess


def replace_once(source, before, after):
    if source.count(before) != 1:
        raise ValueError(f"Check the instrumentation site: {before}")
    return source.replace(before, after)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--gxc", required=True, type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    out = args.output.resolve()
    src = out / "source"
    (src / "bin").mkdir(parents=True, exist_ok=True)
    shutil.copy(root / "gerbil.pkg", src)
    source = (root / "server/http-gateway/main.ss").read_text()
    # Clock samples for one serial request. The queue mutex publishes queued-at
    # to the scheduler. The scheduler owns all later samples through completion.
    helpers = """
(def queued-at 0.0)
(def admitted-at 0.0)
(def finish-start 0.0)
(def native-seconds 0.0)
(def prefill-mode (if (equal? (getenv "KONTINUUM_PROBE_MPS_PREFILL" "0") "1") 0 1))
(def (timed-metal-call mc bc det logits)
  (let* ((start (now-s))
         (count (c-kont-metal-batch-exec-ex mc bc det logits))
         (end (now-s)))
    (set! native-seconds (+ native-seconds (- end start)))
    count))
"""
    source = replace_once(source, "(def (env-int ", helpers + "\n(def (env-int ")
    source = replace_once(source, "(set! s.pending-reqs (append",
                          "(set! queued-at (now-s))\n    (set! s.pending-reqs (append")
    source = replace_once(source, "(admit-req! s r)",
                          "(set! admitted-at (now-s))\n                  (set! native-seconds 0.0)\n"
                          "                  (admit-req! s r)")
    for flag, mode in [(0, "prefill-mode"), (1, "1")]:
        source = replace_once(source, f"(c-kont-metal-batch-exec-ex s.mctx s.bctx 1 {flag})",
                              f"(timed-metal-call s.mctx s.bctx {mode} {flag})")
    source = replace_once(source, "(when r.in-repair?\n      (set! r.recompute-ms",
                          "(set! finish-start (now-s))\n    (when r.in-repair?\n      (set! r.recompute-ms")
    mark = "(atomic-fxbox-fetch-add! s.toks-generated n-gen (memory-order relaxed))"
    source = replace_once(source, mark, mark + """
        (displayln "AUDIT_REQUEST " r.id " " queued-at " " admitted-at " "
                   finish-start " " (now-s) " " native-seconds)
        (displayln "AUDIT_IDS " r.id " " ordered)
        (force-output)""")
    target = src / "server/http-gateway/main.ss"
    target.write_text(source)
    native = root / ".gerbil/runtime"
    (out / "gerbil/lib").mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, GERBIL_PATH=str(out / "gerbil"),
               GERBIL_LOADPATH=str(root / ".gerbil/smp-lib"), COMPILER_PATH="/usr/bin",
               CPATH="/opt/homebrew/opt/openssl@3/include", LIBRARY_PATH="/opt/homebrew/opt/openssl@3/lib")
    subprocess.run([str(args.gxc.absolute()), "-O", "-exe", "-cc-options", f"-I{root}/csrc",
                    "-ld-options", f"-L{native} -lkontinuum_substrate -Wl,-rpath,{native}",
                    "-o", str(out / "kontinuum-serve"), str(target)], cwd=src, env=env, check=True)


if __name__ == "__main__":
    main()
