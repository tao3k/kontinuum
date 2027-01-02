;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; S-Tile-Lang Operator Optimization & Parallel Wave Orchestrator
;;; (`reasoning/evolution/features/optimizer/wave-runner.ss`).
;;;
;;; Lives cleanly in Layer 6 (`reasoning/`) so Layer 3 (`kernel/tile-crucible/`)
;;; has ZERO upward dependencies on `runtime/concurrency/` or `reasoning/evolution/`
;;; (`RFC-0007` `SC-5` 6-layer purity).

(declare (block) (standard-bindings) (extended-bindings))

(import :tao3k/kontinuum/std/testing/syntax
        (only-in :tao3k/kontinuum/std/contracts/staged-pipeline-port-capability
                 staged-pipeline-receipt-results
                 staged-pipeline-run-dual-stage!
                 staged-pipeline-run-parallel-items!)
        "objects.ss"
        "graph-loop-projection.ss")

(export
  run-s-tile-operator-optimization!
  run-s-tile-operator-parallel-wave!)

;; Driven by `agentic-ai-lab`'s Epistemic Graph Loop (ASCENT obligation discharge,
;; Kleene frontier fixed-point, zero-headroom Lyapunov plateau, oscillation guard)
;; instead of a hardcoded `max-iters` imperative loop (`safety-fuse` is purely a
;; DoS upper bound).
(def (run-s-tile-operator-optimization!
       spec proposer
       (safety-fuse : :fixnum := 32)
       target-speedup: (target-speedup : :t := #f)
       target-roofline-pct: (target-roofline-pct : :t := #f)
       headroom-epsilon: (headroom-epsilon : :real := 0.02)
       plateau-window: (plateau-window : :fixnum := 2)
       deterministic-first?: (det-first? : :boolean := #f))
  (let ((sess (create-opt-session spec)))
    (let-values (((s rcpt summary)
                  (opt-run-epistemic-graph-loop!
                   sess proposer
                   target-speedup: target-speedup
                   target-roofline-pct: target-roofline-pct
                   headroom-epsilon: headroom-epsilon
                   plateau-window: plateau-window
                   safety-fuse-cap: safety-fuse
                   deterministic-first?: det-first?)))
      (values s (reverse (opt-session-history-rev s))
              (cons (cons 'epistemic-loop-receipt rcpt) summary)))))

;; Composes the 3 orthogonal layers with zero boundary conflation:
;;   1. Proposer / Agent Core (`optimizer-propose-batch` on `proposer`) selects K candidates
;;   2. Actor Core (`Runtime.Concurrency` `StagedDevicePipeline.` over Chase-Lev `WSDeque`
;;      Actor Pool) runs parallel CPU compile || exclusive single-lane GPU timing
;;   3. Evolution Ledger (`opt-commit-batch!`) commits results deterministically in
;;      canonical order into the monotone non-regression ledger & taboo memory.
(def (run-s-tile-operator-parallel-wave! spec
                                         proposer: (proposer KernelFactorGuidedOptimizer.)
                                         max-candidates: (max-candidates : :fixnum := 6)
                                         max-workers: (max-workers : :fixnum := 4))
  (let* ((sess      (create-opt-session spec))
         (props     (optimizer-propose-batch proposer sess max-candidates))
         (resolved  (opt-resolve-batch-configs sess props))
         (two-stg?  (operator-spec-two-stage? spec))
         (receipt
          (if two-stg?
            (staged-pipeline-run-dual-stage!
              resolved
              (lambda (pair _idx)
                (let ((cfg (cdr pair)))
                  (if cfg (prepare-operator-candidate spec cfg) 'invalid)))
              (lambda (pair _idx st payload)
                (let ((cfg (cdr pair)))
                  (if (and cfg (eq? st 'ok) (not (eq? payload 'invalid)))
                    (measure-operator-candidate spec cfg payload)
                    #f)))
              max-workers: max-workers)
            (staged-pipeline-run-parallel-items!
              resolved
              (lambda (pair _idx)
                (let ((cfg (cdr pair)))
                  (if cfg (evaluate-operator-candidate spec cfg) #f)))
              max-workers: max-workers)))
         (res-vec   (staged-pipeline-receipt-results receipt))
         (entries   (let lp ((xs resolved) (i 0) (acc '()))
                      (if (null? xs)
                        (reverse acc)
                        (let ((pair (car xs)))
                          (lp (cdr xs) (fx+ i 1)
                              (cons (list (car pair) (cdr pair) (vector-ref res-vec i)) acc)))))))
    (let-values (((_recs _proms _rejs) (opt-commit-batch! sess entries)))
      (values sess receipt (opt-session-summary sess)))))
