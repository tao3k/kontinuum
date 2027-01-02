;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Dual-Timescale Loop-Graph Serving Control Plane
;;; (`server/actor-protocol/features/epistemic-control/unified-dual-timescale-plane.ss`).
;;;
;;; Couples Layer 6 (`Reasoning.temporal-causality`: `unified-loop-graph-governor`,
;;; `beyond-transformer-deliberation`) and Layer 7 (`Runtime.Edvm`:
;;; `unified-latent-loop-laws`, `two-sided-spacetime`; `Runtime.InferenceContext`:
;;; `dual-sedimentation-and-lease-protocol`) into one certified stateful product
;;; (`MacroGraphState` x `MicroLoopState`) with `0` OS mutexes and `0` C/FFI.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .o force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/reasoning/temporal-causality/unified-loop-graph-governor
        :tao3k/kontinuum/runtime/edvm/unified-latent-loop-laws
        (only-in :tao3k/kontinuum/runtime/edvm/two-sided-spacetime
                 EdvmTwoSidedSpacetimeProto.
                 edvm-spine-preserving-subdepth-admissible?)
        :tao3k/kontinuum/runtime/inference-context/features/reasoning-causality/dual-sedimentation-and-lease-protocol)

(export
  UnifiedDualTimescalePlane.
  (struct-out dual-timescale-plane-state)
  (struct-out dual-timescale-step-receipt)
  default-unified-dual-timescale-telemetry-sink
  unified-dual-timescale-metrics
  reset-unified-dual-timescale-metrics!
  create-dual-timescale-plane-state
  dual-timescale-plane-invariant-ok?
  dual-timescale-plane-step!
  dual-timescale-plane-sediment-crystal!
  dual-timescale-plane-dred-reopen!
  dual-timescale-plane-graduate!)

;; ── 1. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-unified-dual-timescale-telemetry-sink
  (make-still-telemetry-sink
    8
    '(udtp-macro-steps
      udtp-micro-loop-steps
      udtp-crystallizations
      udtp-trunk-bifurcations
      udtp-sediment-commits
      udtp-dred-reopens
      udtp-graduations-admitted
      udtp-graduations-rejected)))

(def (%udtp-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-unified-dual-timescale-telemetry-sink slot delta))
  (void))

(def (%udtp-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-unified-dual-timescale-telemetry-sink slot)))
    s))

(def (reset-unified-dual-timescale-metrics!) => :void
  (telemetry-sink-reset! default-unified-dual-timescale-telemetry-sink)
  (void))

(def (unified-dual-timescale-metrics) => :list
  [['macro-steps          . (%udtp-tel-ref 0)]
   ['micro-loop-steps     . (%udtp-tel-ref 1)]
   ['crystallizations     . (%udtp-tel-ref 2)]
   ['trunk-bifurcations   . (%udtp-tel-ref 3)]
   ['sediment-commits     . (%udtp-tel-ref 4)]
   ['dred-reopens         . (%udtp-tel-ref 5)]
   ['graduations-admitted . (%udtp-tel-ref 6)]
   ['graduations-rejected . (%udtp-tel-ref 7)]])

;; ── 2. Coupled Macro x Micro Stateful Product ────────────────────────────────

(defstruct dual-timescale-plane-state
  ((coords               : latent-coord-state)
   (det-sched            : bounded-det-schedule-state)
   (risk-ledger          : conformal-risk-ledger)
   (sediment-saga        : dual-sediment-state)
   (trunk-lease          : bitemporal-lease-state)
   (memory-partition     : dual-memory-partition)
   (dred-epoch           : :integer)
   (plasticity-epoch     : :integer)
   (crystal-dred-epoch   : :integer)
   (crystal-plast-epoch  : :integer)
   (epoch-steps          : :integer)
   (cert-rank            : :integer)
   (tainted?             : :boolean)
   (crystallized-l0?     : :boolean)
   (promoted-count       : :integer))
  transparent: #t
  final: #t)

(defstruct dual-timescale-step-receipt
  ((macro-action         : :symbol)
   (micro-verdict        : :symbol)
   (hysteresis-regime    : :fixnum)
   (neural-waves-used    : :integer)
   (subdepth-moe-layers  : :integer)
   (risk-admitted?       : :boolean)
   (trunk-fork-granted?  : :boolean)
   (l0-hit-admissible?   : :boolean)
   (next-state           : dual-timescale-plane-state))
  transparent: #t
  final: #t)

(def (create-dual-timescale-plane-state
       tau-cert:       (tau-cert : :integer := 105)
       max-det-consec: (max-det-consec : :integer := 3)
       cert-rank:      (cert-rank : :integer := 0)
       dred-epoch:     (dred-epoch : :integer := 0)
       plast-epoch:    (plast-epoch : :integer := 0))
  => dual-timescale-plane-state
  (make-dual-timescale-plane-state
    (make-latent-coord-state 0 0 0)
    (make-bounded-det-schedule-state 0 max-det-consec 0 0)
    (make-conformal-risk-ledger-init tau-cert)
    (dual-sediment-init dred-epoch cert-rank)
    (bitemporal-lease-init 0 0 dred-epoch #t)
    (make-dual-memory-partition 0 0 0 0)
    dred-epoch plast-epoch dred-epoch plast-epoch
    0 cert-rank #f #f 0))

;; Joint safety invariant verified in `StatefulProduct.lean`:
;; coordinate lock + cumulative conformal risk bound + bitemporal lease skew &
;; zero-zombie property + no stale/tainted L0 crystal admission.
(def (dual-timescale-plane-invariant-ok? (st : dual-timescale-plane-state)) => :boolean
  (using (r st.risk-ledger :- conformal-risk-ledger)
    (using (l st.trunk-lease :- bitemporal-lease-state)
      (and (latent-coords-locked? st.coords)
           (<= r.admitted-risk r.tau-cert)
           (<= l.local-knowledge-time (+ l.auth-valid-time +bitemporal-skew-bound+))
           (<= l.auth-valid-time (+ l.local-knowledge-time +bitemporal-skew-bound+))
           (or l.parent-grant-active? (= l.active-sub-branches 0))
           (or (not st.crystallized-l0?)
               (and (not st.tainted?)
                    (= st.crystal-dred-epoch st.dred-epoch)
                    (= st.crystal-plast-epoch st.plasticity-epoch)
                    (< st.cert-rank 2)))))))

;; ── 3. Certified Macro -> Micro Coupled Step ─────────────────────────────────

(def (dual-timescale-plane-step!
       (st : dual-timescale-plane-state)
       (halt-in : unified-halt-inputs)
       stage-risk:              (stage-risk : :integer := 0)
       trained-adapter?:        (trained-adapter? : :boolean := #f)
       sphere-within-envelope?: (sphere-ok? : :boolean := #t)
       loop-step-idx:           (step-idx : :integer := 0)
       max-loop-steps:          (max-steps : :integer := 4)
       live-h-mbits:            (live-h : :integer := 800)
       calm-floor-mbits:        (calm-floor : :integer := 900)
       cycle-detected?:         (cycle? : :boolean := #f)
       step-cost:               (step-cost : :integer := 18)
       total-cost:              (total-cost : :integer := 120)
       cur-acc:                 (cur-acc : :integer := 2)
       marg-gain:               (marg-gain : :integer := 2)
       blk-width:               (blk-width : :integer := 8)
       total-layers:            (total-layers : :integer := 30)
       exit-layer:              (exit-layer : :integer := 18)
       margin-milli:            (margin-milli : :integer := 1500)
       min-margin-milli:        (min-margin : :integer := 1200)
       trunk-lease-expiry:      (lease-exp : :integer := 10))
  => dual-timescale-step-receipt
  (%udtp-tel! 0 1)
  (def macro-act (decide-unified-epistemic-halt halt-in))
  (def h-regime  (depth-hysteresis-regime live-h calm-floor))
  (def moe-l     (spine-preserving-moe-layers
                   st.cert-rank total-layers exit-layer
                   live-h calm-floor margin-milli min-margin))
  (def l0-ok?    (l0-crystal-hit-admissible?
                   st.crystallized-l0? st.tainted?
                   st.crystal-dred-epoch st.dred-epoch
                   st.crystal-plast-epoch st.plasticity-epoch
                   st.cert-rank))
  (def next-risk (conformal-risk-ledger-admit! st.risk-ledger stage-risk))
  (def risk-ok?  (and next-risk #t))
  (def eff-risk  (or next-risk st.risk-ledger))

  (cond
    ((not (eq? macro-act 'dispatch-synthesis-hole))
     (let-values (((_kind next-sched)
                   (if (eq? macro-act 'dispatch-deterministic-task)
                     (step-bounded-det-schedule st.det-sched #t (> halt-in.ready-synth-holes 0))
                     (values 'idle st.det-sched))))
       (def next-st
         (make-dual-timescale-plane-state
           st.coords next-sched eff-risk st.sediment-saga st.trunk-lease
           st.memory-partition st.dred-epoch st.plasticity-epoch
           st.crystal-dred-epoch st.crystal-plast-epoch
           st.epoch-steps st.cert-rank st.tainted? st.crystallized-l0?
           st.promoted-count))
       (make-dual-timescale-step-receipt
         macro-act 'no-neural-wave h-regime 0 moe-l risk-ok? #f l0-ok? next-st)))

    ((not risk-ok?)
     (make-dual-timescale-step-receipt
       'halt-conformal-risk-cap 'risk-cap-suppressed h-regime 0 total-layers
       #f #f l0-ok? st))

    (else
     (def micro-vd
       (decide-latent-loop-verdict
         st.cert-rank trained-adapter? sphere-ok?
         step-idx max-steps live-h calm-floor cycle?
         step-cost total-cost cur-acc marg-gain blk-width))
     (def next-coords
       (match micro-vd
         ('continue-latent         (latent-micro-step-coords #t st.coords))
         ('crystallize-and-emit    (crystallize-coords st.coords))
         ('exact-lossless-fallback (crystallize-coords st.coords))
         (else                     st.coords)))
     (let-values (((_sk next-sched) (step-bounded-det-schedule st.det-sched #f #t))
                  ((fork-ok? next-lease)
                   (if (eq? micro-vd 'bifurcate-context-trunk)
                     (bitemporal-lease-monitor-step
                       st.trunk-lease ['execute-sub-branch lease-exp st.dred-epoch])
                     (values #f st.trunk-lease))))
       (match micro-vd
         ('continue-latent         (%udtp-tel! 1 1))
         ('crystallize-and-emit    (%udtp-tel! 2 1))
         ('bifurcate-context-trunk (when fork-ok? (%udtp-tel! 3 1)))
         (else (void)))
       (def next-st
         (make-dual-timescale-plane-state
           next-coords next-sched eff-risk st.sediment-saga next-lease
           st.memory-partition st.dred-epoch st.plasticity-epoch
           st.crystal-dred-epoch st.crystal-plast-epoch
           (+ st.epoch-steps 1) st.cert-rank st.tainted? st.crystallized-l0?
           st.promoted-count))
       (make-dual-timescale-step-receipt
         macro-act micro-vd h-regime
         (if (eq? micro-vd 'continue-latent) 1 moe-l)
         moe-l #t fork-ok? l0-ok? next-st)))))

;; ── 4. Three-Phase Dual-Sedimentation, DReD Reopen & AR01/AR05 Graduation ───

;; Atomically sediments verified lemma into `EpistemicOrgGraphIndex` + `L0` crystal.
(def (dual-timescale-plane-sediment-crystal! (st : dual-timescale-plane-state))
  (def s0 (dual-sediment-init st.dred-epoch st.cert-rank))
  (let*-values (((ok1 s1) (dual-sediment-monitor-step s0 'stage-symbolic-org))
                ((ok2 s2) (if ok1 (dual-sediment-monitor-step s1 'pivot-commit-org) (values #f s1)))
                ((ok3 s3) (if ok2 (dual-sediment-monitor-step s2 'seal-neural-l0-crystal) (values #f s2))))
    (if (and ok1 ok2 ok3)
      (begin
        (%udtp-tel! 4 1)
        (values #t
                (make-dual-timescale-plane-state
                  st.coords st.det-sched st.risk-ledger s3 st.trunk-lease
                  st.memory-partition st.dred-epoch st.plasticity-epoch
                  st.dred-epoch st.plasticity-epoch
                  st.epoch-steps st.cert-rank st.tainted? #t st.promoted-count)))
      (values #f st))))

;; Bitemporal DReD reopen: bumps `dred-epoch`, revokes parent lease with zero
;; zombie branches, decrystallizes stale `L0` crystal, resets `epoch-steps = 0`,
;; and performs surgical culprit rewind preserving 100% orthogonal lemmas/KV.
(def (dual-timescale-plane-dred-reopen! (st : dual-timescale-plane-state))
  => dual-timescale-plane-state
  (%udtp-tel! 5 1)
  (let-values (((_ok next-lease)
                (bitemporal-lease-monitor-step st.trunk-lease 'revoke-parent-and-bump-dred)))
    (def next-part (dual-surgical-culprit-rewind st.memory-partition))
    (def next-dred (+ st.dred-epoch 1))
    (make-dual-timescale-plane-state
      st.coords st.det-sched st.risk-ledger
      (dual-sediment-init next-dred st.cert-rank)
      next-lease next-part
      next-dred st.plasticity-epoch
      st.crystal-dred-epoch st.crystal-plast-epoch
      0 st.cert-rank st.tainted? #f st.promoted-count)))

;; AR01/AR05 deterministic-verifier weighted quorum graduation gate.
(def (dual-timescale-plane-graduate! (st : dual-timescale-plane-state)
                                     (approvers : :list))
  (if (verifier-quorum-admitted? approvers)
    (begin
      (%udtp-tel! 6 1)
      (values #t
              (make-dual-timescale-plane-state
                st.coords st.det-sched st.risk-ledger st.sediment-saga st.trunk-lease
                st.memory-partition st.dred-epoch st.plasticity-epoch
                st.crystal-dred-epoch st.crystal-plast-epoch
                st.epoch-steps st.cert-rank st.tainted? st.crystallized-l0?
                (+ st.promoted-count 1))))
    (begin
      (%udtp-tel! 7 1)
      (values #f st))))

;; ── 5. Open `:clan/poo` CLOS-MOP Plane Object ────────────────────────────────

(.def (UnifiedDualTimescalePlane. self)
  feature-name:        'server-unified-dual-timescale-epistemic-plane
  implementation-name: 'coupled-macro-graph-and-micro-edvm-control-plane
  governor:            UnifiedLoopGraphGovernorProto.
  latent-loop-laws:    UnifiedLatentLoopLawProto.
  spacetime-proto:     EdvmTwoSidedSpacetimeProto.
  sediment-saga:       DualSedimentationSagaProto.
  trunk-lease:         BitemporalTrunkLeaseProto.
  create-state:        create-dual-timescale-plane-state
  invariant-ok?:       dual-timescale-plane-invariant-ok?
  step!:               dual-timescale-plane-step!
  sediment-crystal!:   dual-timescale-plane-sediment-crystal!
  dred-reopen!:        dual-timescale-plane-dred-reopen!
  graduate!:           dual-timescale-plane-graduate!
  admit-evidence?:     context-evidence-admitted?
  subdepth-admissible?: edvm-spine-preserving-subdepth-admissible?)

(force-object UnifiedDualTimescalePlane.)
