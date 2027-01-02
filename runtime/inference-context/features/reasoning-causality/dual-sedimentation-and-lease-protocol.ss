;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Three-Phase Atomic Dual-Sedimentation `PivotSaga` & Strict-Uncertainty
;;; Bitemporal `ContextTrunk` Delegation Lease Protocol
;;; (`runtime/inference-context/features/reasoning-causality/dual-sedimentation-and-lease-protocol.ss`).
;;;
;;; Bound 1-to-1 with `UnifiedLoopGraphEpistemicEvolutionLaw.BusinessProtocols`
;;; (`DomainEquivalenceOracle` laws 180 and 181).
;;; Layer 7 pure Gerbil Scheme: ZERO upward imports, ZERO C/FFI, ZERO OS mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/telemetry/objects)

(export
  DualSedimentationSagaProto.
  BitemporalTrunkLeaseProto.
  +bitemporal-skew-bound+
  (struct-out dual-sediment-state)
  (struct-out bitemporal-lease-state)
  default-dual-sediment-lease-telemetry-sink
  dual-sediment-lease-metrics
  reset-dual-sediment-lease-metrics!
  saga-phase-code->symbol
  dual-sediment-event-code->symbol
  dual-sediment-init
  dual-sediment-auth?
  dual-sediment-apply
  dual-sediment-monitor-step
  bitemporal-lease-init
  bitemporal-lease-auth?
  bitemporal-lease-apply
  bitemporal-lease-monitor-step)

(def +bitemporal-skew-bound+ 2)

;; ── 1. Lock-Free 128B `still` Telemetry Sink ─────────────────────────────────

(def default-dual-sediment-lease-telemetry-sink
  (make-still-telemetry-sink
    8
    '(dsl-saga-staged
      dsl-saga-pivoted
      dsl-saga-sealed
      dsl-saga-aborted-or-preempted
      dsl-saga-suppressed
      dsl-lease-granted
      dsl-lease-revoked
      dsl-lease-suppressed)))

(def (%dsl-tel! (slot : :fixnum) (delta : :fixnum := 1)) => :void
  (when (and (fx>= slot 0) (fx< slot 8) (fx> delta 0))
    (telemetry-sink-record-slot! default-dual-sediment-lease-telemetry-sink slot delta))
  (void))

(def (%dsl-tel-ref (slot : :fixnum)) => :fixnum
  (let-values (((_c s _mx _lv)
                (telemetry-sink-read-slot default-dual-sediment-lease-telemetry-sink slot)))
    s))

(def (reset-dual-sediment-lease-metrics!) => :void
  (telemetry-sink-reset! default-dual-sediment-lease-telemetry-sink)
  (void))

(def (dual-sediment-lease-metrics) => :list
  [['saga-staged               . (%dsl-tel-ref 0)]
   ['saga-pivoted              . (%dsl-tel-ref 1)]
   ['saga-sealed               . (%dsl-tel-ref 2)]
   ['saga-aborted-or-preempted . (%dsl-tel-ref 3)]
   ['saga-suppressed           . (%dsl-tel-ref 4)]
   ['lease-granted             . (%dsl-tel-ref 5)]
   ['lease-revoked             . (%dsl-tel-ref 6)]
   ['lease-suppressed          . (%dsl-tel-ref 7)]])

;; ── 2. Three-Phase Atomic Dual-Sedimentation `PivotSaga` (Law 180) ───────────

(defstruct dual-sediment-state
  ((phase                 : :symbol)   ;; 'compensable | 'pivoted | 'completed | 'aborted
   (hist-epoch            : :integer)
   (dred-epoch            : :integer)
   (sedimented-dred-epoch : :integer)
   (cert-rank             : :integer)
   (tainted?              : :boolean)
   (staged-org-index?     : :boolean)
   (live-org-index?       : :boolean)
   (live-l0-crystal?      : :boolean))
  transparent: #t
  final: #t)

(def (saga-phase-code->symbol (code : :integer)) => :symbol
  (match code
    (0 'compensable)
    (1 'pivoted)
    (2 'completed)
    (else 'aborted)))

(def (dual-sediment-event-code->symbol (code : :integer)) => :symbol
  (match code
    (0 'stage-symbolic-org)
    (1 'pivot-commit-org)
    (2 'seal-neural-l0-crystal)
    (3 'abort-compensate)
    (4 'dred-bump-preempt)
    (else 'idempotent-retry-seal)))

(def (dual-sediment-init (dred-epoch : :integer := 0) (cert-rank : :integer := 0))
  => dual-sediment-state
  (make-dual-sediment-state 'compensable 0 dred-epoch dred-epoch cert-rank #f #f #f #f))

;; Exact authorization guard matching `BusinessProtocols.dualSedimentAuth`.
(def (dual-sediment-auth? (st : dual-sediment-state) (event : :symbol)) => :boolean
  (match event
    ('stage-symbolic-org
     (and (eq? st.phase 'compensable)
          (not st.staged-org-index?)
          (not st.tainted?)))
    ('pivot-commit-org
     (and (eq? st.phase 'compensable)
          st.staged-org-index?
          (not st.tainted?)
          (= st.sedimented-dred-epoch st.dred-epoch)))
    ('seal-neural-l0-crystal
     (and (eq? st.phase 'pivoted)
          st.live-org-index?
          (not st.tainted?)
          (= st.sedimented-dred-epoch st.dred-epoch)
          (< st.cert-rank 2)))
    ((or 'abort-compensate 'dred-bump-preempt)
     (eq? st.phase 'compensable))
    ('idempotent-retry-seal
     (and (eq? st.phase 'completed) st.live-org-index?))
    (else #f)))

;; Returns updated `dual-sediment-state` or `#f` when suppressed by the monitor.
(def (dual-sediment-apply (st : dual-sediment-state) (event : :symbol))
  (if (not (dual-sediment-auth? st event))
    (begin (%dsl-tel! 4 1) #f)
    (match event
      ('stage-symbolic-org
       (%dsl-tel! 0 1)
       (make-dual-sediment-state
         st.phase (+ st.hist-epoch 1) st.dred-epoch st.dred-epoch
         st.cert-rank st.tainted? #t st.live-org-index? st.live-l0-crystal?))
      ('pivot-commit-org
       (%dsl-tel! 1 1)
       (make-dual-sediment-state
         'pivoted (+ st.hist-epoch 1) st.dred-epoch st.sedimented-dred-epoch
         st.cert-rank st.tainted? #f #t st.live-l0-crystal?))
      ('seal-neural-l0-crystal
       (%dsl-tel! 2 1)
       (make-dual-sediment-state
         'completed (+ st.hist-epoch 1) st.dred-epoch st.sedimented-dred-epoch
         st.cert-rank st.tainted? st.staged-org-index? st.live-org-index? #t))
      ('abort-compensate
       (%dsl-tel! 3 1)
       (make-dual-sediment-state
         'aborted (+ st.hist-epoch 1) st.dred-epoch st.sedimented-dred-epoch
         st.cert-rank st.tainted? #f #f #f))
      ('dred-bump-preempt
       (%dsl-tel! 3 1)
       (make-dual-sediment-state
         'aborted (+ st.hist-epoch 1) (+ st.dred-epoch 1) st.sedimented-dred-epoch
         st.cert-rank st.tainted? #f #f #f))
      ('idempotent-retry-seal
       (make-dual-sediment-state
         st.phase (+ st.hist-epoch 1) st.dred-epoch st.sedimented-dred-epoch
         st.cert-rank st.tainted? st.staged-org-index? st.live-org-index? st.live-l0-crystal?)))))

;; Certified suppression monitor: illegal events leave state unchanged (`st`).
(def (dual-sediment-monitor-step (st : dual-sediment-state) (event : :symbol))
  (let (next (dual-sediment-apply st event))
    (if next (values #t next) (values #f st))))

;; ── 3. Strict-Uncertainty Bitemporal `ContextTrunk` Lease (Law 181) ──────────

(defstruct bitemporal-lease-state
  ((local-knowledge-time : :integer)
   (auth-valid-time      : :integer)
   (dred-epoch           : :integer)
   (parent-grant-active? : :boolean)
   (active-sub-branches  : :integer))
  transparent: #t
  final: #t)

(def (bitemporal-lease-init (local-time : :integer := 0)
                            (auth-time : :integer := 0)
                            (dred-epoch : :integer := 0)
                            (parent-active? : :boolean := #t))
  => bitemporal-lease-state
  (make-bitemporal-lease-state local-time auth-time dred-epoch parent-active? 0))

;; Exact authorization guard matching `BusinessProtocols.bitemporalLeaseAuth`:
;;   event = `(advance-clocks dt-local dt-auth)` | `(execute-sub-branch exp grant-epoch)` |
;;           `'revoke-parent-and-bump-dred`
(def (bitemporal-lease-auth? (st : bitemporal-lease-state) event) => :boolean
  (match event
    (['advance-clocks dt-local dt-auth]
     (def nl (+ st.local-knowledge-time dt-local))
     (def na (+ st.auth-valid-time dt-auth))
     (and (<= nl (+ na +bitemporal-skew-bound+))
          (<= na (+ nl +bitemporal-skew-bound+))))
    (['execute-sub-branch exp grant-epoch]
     (and st.parent-grant-active?
          (<= (+ st.local-knowledge-time +bitemporal-skew-bound+) exp)
          (= grant-epoch st.dred-epoch)))
    ('revoke-parent-and-bump-dred #t)
    (else #f)))

(def (bitemporal-lease-apply (st : bitemporal-lease-state) event)
  (if (not (bitemporal-lease-auth? st event))
    (begin (%dsl-tel! 7 1) #f)
    (match event
      (['advance-clocks dt-local dt-auth]
       (make-bitemporal-lease-state
         (+ st.local-knowledge-time dt-local)
         (+ st.auth-valid-time dt-auth)
         st.dred-epoch st.parent-grant-active? st.active-sub-branches))
      (['execute-sub-branch _exp _grant-epoch]
       (%dsl-tel! 5 1)
       (make-bitemporal-lease-state
         st.local-knowledge-time st.auth-valid-time st.dred-epoch
         st.parent-grant-active? (+ st.active-sub-branches 1)))
      ('revoke-parent-and-bump-dred
       (%dsl-tel! 6 1)
       (make-bitemporal-lease-state
         st.local-knowledge-time st.auth-valid-time (+ st.dred-epoch 1)
         #f 0)))))

(def (bitemporal-lease-monitor-step (st : bitemporal-lease-state) event)
  (let (next (bitemporal-lease-apply st event))
    (if next (values #t next) (values #f st))))

;; ── 4. Open `:clan/poo` CLOS-MOP Prototypes ──────────────────────────────────

(.def (DualSedimentationSagaProto. self)
  feature-name:        'ics-dual-sedimentation-pivot-saga
  implementation-name: 'three-phase-atomic-org-index-and-l0-crystal-saga
  init:                dual-sediment-init
  authorized?:         dual-sediment-auth?
  apply-step:          dual-sediment-apply
  monitor-step:        dual-sediment-monitor-step)

(.def (BitemporalTrunkLeaseProto. self)
  feature-name:        'ics-bitemporal-context-trunk-lease
  implementation-name: 'strict-uncertainty-zero-zombie-delegation-lease
  skew-bound:          +bitemporal-skew-bound+
  init:                bitemporal-lease-init
  authorized?:         bitemporal-lease-auth?
  apply-step:          bitemporal-lease-apply
  monitor-step:        bitemporal-lease-monitor-step)

(force-object DualSedimentationSagaProto.)
(force-object BitemporalTrunkLeaseProto.)
