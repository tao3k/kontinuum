;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Phase-0 / Phase-0.5 Executable Value Verification Scenario (RFC 0001).
;;; Quantifies Kontinuum's end-to-end architectural ROI before Phase-1 GPU investment:
;;;   1. Adversarial Gerbil-Parser LR + Gerbil-POO Contract Rollback (multi-violation)
;;;   2. Deep Multi-Level Recursive Continuation Tree (nested fork/suspend/prune, >85% COW KV)
;;;   3. Gerbil-Ascent Multi-Node Prefix-Affine Routing, Spillover & 40-Tick Incremental Latency
;;;   4. Kernel Moat: Ascent Persistent Megakernel Waves + Off-Heap RingBuffer 100k-op Throughput

(import :clan/poo/object
        "../../runtime/recurrent-state/objects.ss"
        "../../compiler/contract-decoder/objects.ss"
        "../../compiler/ascent-scheduler/objects.ss"
        "../../runtime/inference-engine/objects.ss"
        "../../kernel/tile-schedule/objects.ss"
        "../../kernel/ring-buffer/objects.ss")
(export run-phase0-verification)

(def (display-banner (title : :string))
  => :void
  (displayln "")
  (displayln "========================================================================")
  (displayln "  " title)
  (displayln "========================================================================")
  (void))

(def (scenario-1-adversarial-poo-decoding)
  => :void
  (display-banner "SCENARIO 1: Adversarial Structural Parser + POO Multi-Violation Rollback")
  (let* ((kont-pool (create-kv-pool 128))
         (base-pool (create-kv-pool 128))
         (bench (run-adversarial-contract-benchmark kont-pool base-pool)))
    (displayln "Violations Tested             : 3x LR Syntax Traps + Duplicate Step + Budget Overflow")
    (displayln "Kontinuum Accepted & Valid    : " (cdr (assq 'kontinuum-accepted? bench)))
    (displayln "Kontinuum Tokens / Wasted     : "
               (cdr (assq 'kontinuum-tokens bench)) " total / "
               (cdr (assq 'kontinuum-wasted bench)) " wasted")
    (displayln "Baseline Tokens / Wasted      : "
               (cdr (assq 'baseline-tokens bench)) " total / "
               (cdr (assq 'baseline-wasted bench)) " wasted")
    (displayln "Pre-Sample LR Syntax Masks    : " (cdr (assq 'kontinuum-syntax-masks bench)))
    (displayln "Mid-Stream POO Rollbacks      : " (cdr (assq 'kontinuum-backtracks bench)))
    (displayln "Token Waste Reduction         : " (cdr (assq 'waste-reduction-pct bench)) "%")
    (void)))

(def (scenario-2-deep-continuation-tree)
  (display-banner "SCENARIO 2: Deep Multi-Level Continuation Tree (Fork + Suspend + Prune)")
  (let* ((pool (create-kv-pool 1024))
         (rep (run-deep-continuation-tree pool 32 3 4)))
    (displayln "Tree Shape (Prefix/Depth/Fan) : 32 ctx tokens / depth="
               (deep-tree-report-depth rep) " / branching="
               (deep-tree-report-branching-factor rep))
    (displayln "Trajectories Explored / Pruned: "
               (deep-tree-report-total-trajectories rep) " / "
               (deep-tree-report-pruned-trajectories rep))
    (displayln "Mid-Tree Tool Suspensions     : " (deep-tree-report-tool-suspensions rep))
    (displayln "Logical vs Physical KV Blocks : "
               (deep-tree-report-logical-kv-blocks rep) " logical -> "
               (deep-tree-report-physical-kv-blocks rep) " physical")
    (displayln "COW KV Memory Saved           : "
               (inexact->exact (round (* 100.0 (deep-tree-report-kv-sharing-ratio rep)))) "%")
    (displayln "Zero KV Leak Verified         : "
               (deep-tree-report-zero-leak? rep)
               " (live=" (deep-tree-report-live-blocks-after-reclaim rep) ")")
    (displayln "Control Overhead / Trajectory : "
               (inexact->exact (round (deep-tree-report-us-per-trajectory rep))) " us")))

(def (scenario-3-ascent-incremental-cluster)
  (display-banner "SCENARIO 3: Gerbil-Ascent Multi-Node Routing + Incremental Tick Latency")
  (let ((bench (benchmark-ascent-incremental-ticks 40 12)))
    (displayln "Cluster Stream                : "
               (cdr (assq 'ticks bench)) " ticks x "
               (cdr (assq 'continuations-per-tick bench)) " live continuations")
    (displayln "Incremental Latency / Tick    : "
               (inexact->exact (round (cdr (assq 'us-per-tick bench)))) " us/tick")
    (displayln "Prefix-Affine Routes Derived  : " (cdr (assq 'affine-routes bench)))
    (displayln "Overload Spillover Migrations : " (cdr (assq 'spillover-migrations bench)))
    (displayln "HBM Offloads / Prefetches     : "
               (cdr (assq 'offloads bench)) " / " (cdr (assq 'prefetches bench)))
    (displayln "Pruned KV Reclaims Derived    : " (cdr (assq 'reclaims bench)))))

(def (scenario-4-kernel-moat-and-ringbuffer)
  (display-banner "SCENARIO 4: Kernel Persistent Megakernel Waves + Off-Heap RingBuffer")
  (let* ((tasks (list RMSNormTile. QKVProjectionTile. TreeAttentionTile. SSMStepTile.))
         (plan (synthesize-megakernel-schedule tasks))
         (ring-bench (benchmark-ring-throughput 100000)))
    (displayln "Megakernel Tier & Acyclic DAG : "
               (.@ plan backend-tier) " / acyclic=" (.@ plan acyclic?))
    (displayln "Batch-Invariant Reductions    : " (.@ plan deterministic-reduction?))
    (displayln "Ascent Synthesized Barriers   : " (.@ plan barrier-edges))
    (displayln "Ascent Execution Waves        : " (.@ plan execution-waves))
    (displayln "Off-Heap RingBuffer (100k ops): "
               (inexact->exact (round (cdr (assq 'ns-per-op ring-bench)))) " ns/op ("
               (/ (inexact->exact (round (* 100.0 (cdr (assq 'mops-per-sec ring-bench))))) 100.0)
               " M ops/sec)")))

(def (run-phase0-verification)
  => :symbol
  (scenario-1-adversarial-poo-decoding)
  (scenario-2-deep-continuation-tree)
  (scenario-3-ascent-incremental-cluster)
  (scenario-4-kernel-moat-and-ringbuffer)
  (displayln "")
  (displayln "KONTINUUM-PHASE0-SCENARIO-OK")
  'ok)
