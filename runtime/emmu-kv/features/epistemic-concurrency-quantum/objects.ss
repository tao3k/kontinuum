;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime Multi-Agent Speculative Epistemic Concurrency (`OESTM` + `SRFI-226`
;;; Single-Flight), Preemptive Micro-Quantum Scheduling, Open Multi-Objective
;;; Pareto Evolution, and Cross-Silicon Dimensionless Roofline Feature
;;; (`runtime/emmu-kv/features/epistemic-concurrency-quantum/objects.ss`).
;;;
;;; Unifies with ZERO new C11 primitives:
;;;   1. `EpistemicConcurrencyQuantumEngine.` (`SECC-1..2`, `PMQE-1..3`, `SIL-1..2`);
;;;   2. Optional attached `holographic-evolution-runtime` (automatically syncs
;;;      `DRed` defeats and `plasticity-epoch` bumps into holographic co-routing);
;;;   3. Live Lake-locked `FormalProofKernelCap.` (`1/5` `closePending` recertification);
;;;   4. Lock-free 128B `still-telemetry-sink`.
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/epistemic-concurrency-quantum
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/holographic-evolution/objects
                 holographic-evolution-runtime
                 holographic-evolution-dred-defeat-sync!))

(export
  (struct-out epistemic-concurrency-quantum-runtime)
  default-ecq-telemetry-sink
  ecq-metrics
  reset-ecq-metrics!
  ecq-runtime-create
  ecq-commit-orthogonal-tx!
  ecq-single-flight-join-or-lead!
  ecq-single-flight-broadcast!
  ecq-schedule-micro-quantum!
  ecq-admit-pareto-evolution!
  ecq-tune-micro-quantum-recert!
  ecq-route-and-plan-silicon!
  ecq-runtime-stats
  EmmuEpistemicConcurrencyQuantumExports
  EnableEmmuEpistemicConcurrencyQuantum)

(declare (block) (standard-bindings) (extended-bindings))

(def +ecq-telemetry-slots+
  '((oestm-commits-ok           . 0)
    (oestm-conflicts-aborted    . 1)
    (single-flight-coalesced    . 2)
    (single-flight-bytes-saved  . 3)
    (micro-quantum-preempts-ok  . 4)
    (pareto-evolutions-admitted . 5)
    (silicon-vector-routed      . 6)
    (silicon-matrix-routed      . 7)))

(def default-ecq-telemetry-sink
  (make-still-telemetry-sink
    8
    '(ecq-oestm-commits-ok
      ecq-oestm-conflicts-aborted
      ecq-single-flight-coalesced
      ecq-single-flight-bytes-saved
      ecq-micro-quantum-preempts-ok
      ecq-pareto-evolutions-admitted
      ecq-silicon-vector-routed
      ecq-silicon-matrix-routed)))

(def (%inc-ecq-metric! (slot : :fixnum) (delta : :fixnum)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-ecq-telemetry-sink slot delta))
  (void))

(def (%ref-ecq-metric (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-ecq-telemetry-sink slot)))
    s))

(def (ecq-metrics) => :list
  (map (lambda (kv) (cons (car kv) (%ref-ecq-metric (cdr kv))))
       +ecq-telemetry-slots+))

(def (reset-ecq-metrics!) => :void
  (telemetry-sink-reset! default-ecq-telemetry-sink)
  (void))

(defstruct epistemic-concurrency-quantum-runtime
  ((oestm           : oestm-state)
   (single-flight   : single-flight-table)
   (pareto-registry : pareto-evolution-registry)
   (silicon-env     : silicon-envelope)
   (holo-runtime    : :t)) ;; optional `holographic-evolution-runtime`
  final: #t)

(def (ecq-runtime-create
       (initial-dred-epoch 1)
       (initial-plasticity-epoch 1)
       (initial-envelope (make-evo-envelope 1500 262144 50000 105))
       (initial-vec (make-evo-vector #t 1200 131072 25000 60))
       (silicon-env (make-apple-uma-silicon-envelope))
       (holo-runtime #f))
  => epistemic-concurrency-quantum-runtime
  (make-epistemic-concurrency-quantum-runtime
    (make-oestm-state-store initial-dred-epoch initial-plasticity-epoch)
    (make-single-flight-coalescer)
    (create-pareto-evolution-registry
      initial-envelope
      initial-vec
      '(pure-scheme-edvm-base
        quaternary-acid-plasticity-mixin
        three-dim-spacetime-mixin
        five-tier-thermodynamic-mixin
        cross-arch-federation-mixin
        self-evolving-superwave-mixin))
    silicon-env
    holo-runtime))

;; Commit an orthogonal multi-agent causal STM transaction, syncing any defeated
;; `DRed` vertices straight into an attached `holographic-evolution-runtime`.
(def (ecq-commit-orthogonal-tx! (rt : epistemic-concurrency-quantum-runtime)
                                (tx : oestm-tx))
  => oestm-commit-verdict
  (let ((v (oestm-commit-orthogonal! (epistemic-concurrency-quantum-runtime-oestm rt) tx)))
    (if (eq? (oestm-commit-verdict-status v) 'committed)
      (begin
        (%inc-ecq-metric! 0 1)
        (let ((holo (epistemic-concurrency-quantum-runtime-holo-runtime rt)))
          (when (and holo (pair? (oestm-tx-defeat-vertices tx)))
            (for-each (lambda (vid) (holographic-evolution-dred-defeat-sync! holo vid))
                      (oestm-tx-defeat-vertices tx)))))
      (%inc-ecq-metric! 1 1))
    v))

;; Acquire leader or coalesce onto an in-flight 4-tuple epoch-fenced promise.
;; Automatically stamps current `(plasticity-epoch, dred-epoch)` from `oestm` when
;; `override-plasticity-epoch` / `override-dred-epoch` are negative.
(def (ecq-single-flight-join-or-lead! (rt : epistemic-concurrency-quantum-runtime)
                                      (spine-digest : :fixnum)
                                      (subgoal-hash : :fixnum)
                                      (dma-slot-id : :fixnum)
                                      (per-wave-bytes : :fixnum)
                                      (on-follower-resume #f)
                                      (override-plasticity-epoch -1)
                                      (override-dred-epoch -1))
  => single-flight-join-receipt
  (let* ((st   (epistemic-concurrency-quantum-runtime-oestm rt))
         (pep  (if (fx>= override-plasticity-epoch 0)
                 override-plasticity-epoch
                 (oestm-plasticity-epoch st)))
         (dep  (if (fx>= override-dred-epoch 0)
                 override-dred-epoch
                 (oestm-dred-epoch st)))
         (key  (make-epistemic-promise-key spine-digest pep dep subgoal-hash))
         (rcpt (single-flight-acquire-or-join!
                 (epistemic-concurrency-quantum-runtime-single-flight rt)
                 key dma-slot-id per-wave-bytes on-follower-resume)))
    (when (fx> (single-flight-join-receipt-coalesced-waves rcpt) 0)
      (%inc-ecq-metric! 2 (single-flight-join-receipt-coalesced-waves rcpt))
      (%inc-ecq-metric! 3 per-wave-bytes))
    rcpt))

(def (ecq-single-flight-broadcast! (rt : epistemic-concurrency-quantum-runtime)
                                   (slot : single-flight-slot)
                                   immutable-payload
                                   (linear-dma-release-fn #f))
  => single-flight-broadcast-receipt
  (single-flight-complete-broadcast!
    (epistemic-concurrency-quantum-runtime-single-flight rt)
    slot immutable-payload linear-dma-release-fn))

(def (ecq-schedule-micro-quantum! (_rt : epistemic-concurrency-quantum-runtime)
                                  (sched : micro-quantum-schedule))
  => micro-quantum-verdict
  (let ((v (micro-quantum-evaluate-and-schedule sched)))
    (when (micro-quantum-verdict-admissible? v)
      (%inc-ecq-metric! 4 1))
    v))

(def (ecq-admit-pareto-evolution! (rt : epistemic-concurrency-quantum-runtime)
                                  (capability-sym : :symbol)
                                  (cand : evo-vector))
  => pareto-evolution-verdict
  (let ((v (pareto-admit-evolution-candidate!
             (epistemic-concurrency-quantum-runtime-pareto-registry rt)
             capability-sym cand)))
    (when (eq? (pareto-evolution-verdict-status v) 'admitted-pareto-strict)
      (%inc-ecq-metric! 5 1))
    v))

(def (ecq-tune-micro-quantum-recert! (rt : epistemic-concurrency-quantum-runtime)
                                     (new-quantum-plus-switch-us : :fixnum)
                                     (new-slo-cap-us : :fixnum))
  => micro-quantum-recert-verdict
  (pareto-tune-micro-quantum-recert!
    (epistemic-concurrency-quantum-runtime-pareto-registry rt)
    new-quantum-plus-switch-us new-slo-cap-us))

(def (ecq-route-and-plan-silicon! (rt : epistemic-concurrency-quantum-runtime)
                                  (m-eff : :fixnum)
                                  (stages : :fixnum)
                                  (base-sram : :fixnum)
                                  (max-stage-sram : :fixnum)
                                  (act-bytes : :fixnum)
                                  (override-env #f))
  => :list
  (let* ((env   (if (silicon-envelope? override-env)
                  override-env
                  (epistemic-concurrency-quantum-runtime-silicon-env rt)))
         (route (silicon-route-compute-path env m-eff))
         (sram  (silicon-plan-pingpong-superwave env stages base-sram max-stage-sram act-bytes)))
    (if (eq? (silicon-route-verdict-compute-path route) 'asymmetric-vector-or-amx)
      (%inc-ecq-metric! 6 1)
      (%inc-ecq-metric! 7 1))
    (list (cons 'profile (silicon-envelope-profile-tag env))
          (cons 'route route)
          (cons 'pingpong-sram sram))))

(def (ecq-runtime-stats (rt : epistemic-concurrency-quantum-runtime)) => :list
  (let ((st  (epistemic-concurrency-quantum-runtime-oestm rt))
        (sf  (epistemic-concurrency-quantum-runtime-single-flight rt))
        (reg (epistemic-concurrency-quantum-runtime-pareto-registry rt)))
    (list (cons 'oestm-version (oestm-snapshot-version st))
          (cons 'oestm-dred-epoch (oestm-dred-epoch st))
          (cons 'oestm-plasticity-epoch (oestm-plasticity-epoch st))
          (cons 'oestm-commits (atomic-fxbox-ref (oestm-state-commits-box st) (memory-order acquire)))
          (cons 'oestm-aborts (atomic-fxbox-ref (oestm-state-aborts-box st) (memory-order acquire)))
          (cons 'single-flight-leaders
                (atomic-fxbox-ref (single-flight-table-leaders-box sf) (memory-order acquire)))
          (cons 'single-flight-coalesced
                (atomic-fxbox-ref (single-flight-table-coalesced-box sf) (memory-order acquire)))
          (cons 'single-flight-double-frees
                (atomic-fxbox-ref (single-flight-table-double-free-box sf) (memory-order acquire)))
          (cons 'pareto-capabilities (pareto-capability-count reg))
          (cons 'pareto-generation
                (atomic-fxbox-ref (pareto-evolution-registry-generation-box reg) (memory-order acquire)))
          (cons 'pareto-cert-mask
                (atomic-fxbox-ref (pareto-evolution-registry-cert-mask-box reg) (memory-order acquire))))))

(def EmmuEpistemicConcurrencyQuantumExports
  (.o feature:                   'epistemic-concurrency-quantum
      engine-proto:              EpistemicConcurrencyQuantumEngine.
      create-runtime:            ecq-runtime-create
      commit-orthogonal-tx!:     ecq-commit-orthogonal-tx!
      single-flight-join-or-lead!: ecq-single-flight-join-or-lead!
      single-flight-broadcast!:  ecq-single-flight-broadcast!
      schedule-micro-quantum!:   ecq-schedule-micro-quantum!
      admit-pareto-evolution!:   ecq-admit-pareto-evolution!
      tune-micro-quantum-recert!: ecq-tune-micro-quantum-recert!
      route-and-plan-silicon!:   ecq-route-and-plan-silicon!
      stats:                     ecq-runtime-stats
      metrics:                   ecq-metrics
      reset-metrics!:            reset-ecq-metrics!))

(def (EnableEmmuEpistemicConcurrencyQuantum self super)
  (.o (:: @ super)
      epistemic-concurrency-quantum: EmmuEpistemicConcurrencyQuantumExports))
