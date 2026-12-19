;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +epistemic-frame-scheduler)`
;;; (`runtime/epistemic-collapse/features/epistemic-frame-scheduler/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-governor)

(export
  (struct-out epistemic-request-desc)
  (struct-out epistemic-dispatch-verdict)
  (struct-out epistemic-frame-scheduler)
  (interface-out EpistemicFrameSchedulerIface)
  DecodeEpistemicFrameSchedulerFeatureContract)

;; Epistemic request descriptor entering the frame scheduler.
(defstruct epistemic-request-desc
  ((bisim-hash              : :fixnum)
   (inv-mask                : :fixnum)
   (domain-scope            : :fixnum)
   (fwht-a                  : :fixnum)
   (fwht-b                  : :fixnum)
   (fwht-c                  : :fixnum)
   (fwht-d                  : :fixnum)
   (fwht-e                  : :fixnum)
   (unresolved-bifurcations : :fixnum)
   (legal-choices           : :fixnum)
   (fingerprint-known?      : :boolean)
   (grammar-constrained?    : :boolean)
   (est-gpu-us              : :fixnum)
   (est-weight-bytes        : :fixnum)
   (delta-entropy-bits      : :flonum))
  transparent: #t
  final: #t)

;; Structured scheduling verdict for a single epistemic request.
;; `route`:
;;   'pcore-zero-dram         -> Symbolic-First closure (`0` GPU, `0 B` DRAM)
;;   'l0-tlb-short-circuit    -> Pure-Gambit L0 TLB hit (`~250 ns`, `0 B` DRAM)
;;   'intent-open-panel       -> Autonomy firewall: must surface via Decision Panel
;;   'closed-set-narrow-panel -> AST/DFA narrowed closed-set ranker (`2..16`)
;;   'l3-cold-fast-bypass     -> Cold-novelty fast-bypass straight to L3
;;   'l3-decision-panel       -> 120Hz FrameQuantumBank admitted L3 GPU micro-quantum
;;   'l3-deferred-vsync       -> FrameQuantumBank saturated; deferred cleanly to next tick
(defstruct epistemic-dispatch-verdict
  ((route            : :symbol)
   (granted-us       : :fixnum)
   (no-allocate-slc? : :boolean)
   (tlb-slot         : :fixnum)
   (ui-headroom-us   : :fixnum)
   (silent-dram?     : :boolean))
  transparent: #t
  final: #t)

;; Live multi-Actor Epistemic Frame Scheduler.
;; Hot counters use lock-free `:std/sync/atomic` fxboxes; `FrameQuantumBank` and
;; `sealed-epistemic-policy` updates synchronize cleanly under `mu`.
(defstruct epistemic-frame-scheduler
  ((mu                   : :t)
   (closed-b             : :t)       ;; exact-once atomic shutdown freeze
   (ui-headroom-b        : :t)       ;; wait-free mirror of bank UI headroom (us)
   (tlb-slab             : epistemic-tlb-slab)
   (frame-bank           : frame-quantum-bank)
   (policy               : sealed-epistemic-policy)
   (total-requests       : :t)
   (silent-pcore-hits    : :t)
   (silent-l0-hits       : :t)
   (intent-open-halts    : :t)
   (closed-set-hits      : :t)
   (cold-fast-bypasses   : :t)
   (l3-admitted          : :t)
   (l3-deferred          : :t)
   (bg-admitted-us       : :t)
   (bg-denied            : :t)
   (elevator-dispatches  : :t)
   (verified-commits     : :t)
   (entropy-milli-total  : :t)
   (dram-bytes-avoided   : :t)
   (ranker-hits          : :t)
   (ranker-tries         : :t))
  final: #t)

(interface EpistemicFrameSchedulerIface
  (create-scheduler tlb-slots)
  (close! sched)
  (closed? sched)
  (begin-vsync-frame! sched fg-waiting host-pressure)
  (invalidate-cone! sched dirty-write-mask)
  (record-counterexample! sched slot observed-delta)
  (admit-request! sched req c-ranker-us c-l3-us)
  (admit-bg-work! sched req-us)
  (elevator-tick! sched runnable-symbolic elevator-depth oldest-fg-age-us)
  (evolve-policy! sched cand)
  (slc-admitted? tlb-mib lattice-mib microcore-mib host-slc-mib)
  (telemetry sched elapsed-sec)
  (reset-metrics! sched))

(def DecodeEpistemicFrameSchedulerFeatureContract
  (make-feature-scope-contract
    'decode/epistemic-frame-scheduler-feature
    'epistemic-frame-scheduler
    'decode-epistemic-frame-scheduler
    'decode-epistemic-request-and-frame-quantum-scheduler
    required-export-slot: 'epistemic-frame-scheduler-iface))
