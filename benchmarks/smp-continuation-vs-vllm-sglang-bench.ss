;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Kontinuum True-SMP Delimited Continuation (SRFI-226) Amplification &
;;; Head-to-Head Comparison Suite vs. vLLM / SGLang Architectural Baselines.
;;;
;;; Workloads are modularized under `benchmarks/lib/`:
;;;   - `compare-tree-workloads.ss`:  [1] Deep MCTS Tree Search, [2] Semantic Rollback
;;;   - `compare-agent-workloads.ss`: [3] Linear Fence + Tool Agent, [4] 3-Tag Marks, [5] GRPO 0-ULP

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/benchmarks/lib/common
        :tao3k/kontinuum/benchmarks/lib/compare-tree-workloads
        :tao3k/kontinuum/benchmarks/lib/compare-agent-workloads)
(export main)

(def (main . _args)
  (let* ((env-w (getenv "KONTINUUM_WORKERS" #f))
         (workers (or (and env-w (string->number env-w))
                      (##current-vm-processor-count)))
         (procs (##current-vm-processor-count))
         (backend (backend-name (host-backend-kind))))
    (displayln "=== Kontinuum True-SMP Delimited Continuation (SRFI-226) vs. vLLM / SGLang Evidence Suite ===")
    (displayln "  VM processors: " procs " | Active SMP workers: " workers " | Native backend: " backend)
    (let* ((mcts-res (bench-mcts-tree-search))
           (fork-us (cadr mcts-res)))
      (bench-semantic-rollback)
      (bench-linear-fence-and-tool-agent workers)
      (let ((ctrl-us (bench-nested-multiprompt workers)))
        (bench-grpo-determinism-and-ctoken fork-us ctrl-us)))
    (displayln "=== True-SMP Delimited Continuation Comparison Suite PASS ===")))
