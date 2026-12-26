;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-fabric-governor
;;; Feature:   Epistemic Fabric Governor (+epistemic-fabric-governor)
;;; Modular POO Composition Umbrella over 3 orthogonal pure-Scheme submodules:
;;;   1. `epistemic-fabric-codec.ss`     — RFC-5869 HKDF-SHA256 & 284B graft wire codec
;;;   2. `epistemic-fabric-store.ss`     — Immortal still-slab burn-lease escrow & seqlock
;;;   3. `epistemic-fabric-admission.ss` — Replay firewall, graft admission & Sink-Tail certifier
;;; Plus safety audit, telemetry collector, SRFI-226 stage, and sealed `:clan/poo` MOP engine.
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO spin-wait loops.

(import :std/interface
        (only-in :clan/poo/object .def .o .cc .mix .@)
        (only-in :clan/poo/type define-type Type. Record Function. Bool List Object Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        "epistemic-governor.ss"
        "epistemic-fabric-codec.ss"
        "epistemic-fabric-store.ss"
        "epistemic-fabric-admission.ss")

(export
  +efg-compact-graft-bytes+
  +efg-graft-max-tree-len+
  +efg-graft-flag-aead+
  +efg-sink-tail-scale+
  +efg-sink-tail-ratio-floor+
  +efg-default-tenant-slots+
  +efg-replay-ring-cap+
  (struct-out efg-store)
  (struct-out efg-lease-snapshot)
  (struct-out efg-graft-receipt)
  (struct-out efg-sink-tail-receipt)
  efg-store-create
  efg-close!
  efg-closed?
  efg-rewind-epoch
  efg-advance-rewind-epoch!
  efg-derive-tenant-key
  efg-pack-graft-capsule
  efg-register-tenant-lease!
  efg-rotate-tenant-epoch!
  efg-revoke-tenant-lease!
  efg-lease-snapshot-fast
  efg-debit-lease-atomic!
  efg-admit-graft-capsule!
  efg-certify-sink-tail-paging!
  efg-record-channel-tx!
  efg-record-channel-close-drain!
  efg-all-safe?
  efg-telemetry
  efg-telemetry-hash
  default-efg-telemetry-sink
  EfgTelemetryCollector.
  efg-fabric-stage
  EpistemicFabricGovernorContract
  EpistemicFabricGovernorEngine.)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; Safety Audit, Telemetry, SRFI-226 Stage & Tracked CLOS-MOP Engine
;; ============================================================================

(def (efg-all-safe? (st : efg-store)) => :boolean
  (let ((a (efg-store-audit-slab st)))
    (and (= (u64vector-ref a +efg-a-channel-orphans+) 0)
         (= (u64vector-ref a +efg-a-coord-uaf+) 0)
         (= (u64vector-ref a +efg-a-lease-overdraws+) 0)
         (<= (u64vector-ref a +efg-a-close-count+) 1))))

(def (efg-telemetry (st : efg-store)) => :list
  (let ((a (efg-store-audit-slab st)))
    (list (cons 'closed?               (efg-closed? st))
          (cons 'rewind-epoch          (efg-rewind-epoch st))
          (cons 'grafts-admitted       (u64vector-ref a +efg-a-grafts-admitted+))
          (cons 'grafts-rejected       (u64vector-ref a +efg-a-grafts-rejected+))
          (cons 'replays-blocked       (u64vector-ref a +efg-a-replays-blocked+))
          (cons 'stale-epoch-blocked   (u64vector-ref a +efg-a-stale-epoch-blocked+))
          (cons 'overdraws-blocked     (u64vector-ref a +efg-a-overdraws-blocked+))
          (cons 'sink-tail-plans       (u64vector-ref a +efg-a-sink-tail-plans+))
          (cons 'sink-tail-certified   (u64vector-ref a +efg-a-sink-tail-certified+))
          (cons 'sink-tail-evicted     (u64vector-ref a +efg-a-sink-tail-evicted+))
          (cons 'avoided-wire-bytes    (u64vector-ref a +efg-a-avoided-wire-bytes+))
          (cons 'channel-tx-enqueued   (u64vector-ref a +efg-a-channel-tx-enqueued+))
          (cons 'channel-recycled      (u64vector-ref a +efg-a-channel-recycled+))
          (cons 'channel-orphans       (u64vector-ref a +efg-a-channel-orphans+))
          (cons 'coord-post-close-uaf  (u64vector-ref a +efg-a-coord-uaf+))
          (cons 'lease-overdraws       (u64vector-ref a +efg-a-lease-overdraws+))
          (cons 'all-safe?             (efg-all-safe? st)))))

(def (efg-telemetry-hash (st : efg-store))
  (let ((a (efg-store-audit-slab st)))
    (hash ("efg_closed"               (efg-closed? st))
          ("efg_rewind_epoch"         (efg-rewind-epoch st))
          ("efg_grafts_admitted"      (u64vector-ref a +efg-a-grafts-admitted+))
          ("efg_grafts_rejected"      (u64vector-ref a +efg-a-grafts-rejected+))
          ("efg_replays_blocked"      (u64vector-ref a +efg-a-replays-blocked+))
          ("efg_stale_epoch_blocked"  (u64vector-ref a +efg-a-stale-epoch-blocked+))
          ("efg_overdraws_blocked"    (u64vector-ref a +efg-a-overdraws-blocked+))
          ("efg_sink_tail_certified"  (u64vector-ref a +efg-a-sink-tail-certified+))
          ("efg_sink_tail_evicted"    (u64vector-ref a +efg-a-sink-tail-evicted+))
          ("efg_avoided_wire_bytes"   (u64vector-ref a +efg-a-avoided-wire-bytes+))
          ("efg_channel_tx_enqueued"  (u64vector-ref a +efg-a-channel-tx-enqueued+))
          ("efg_channel_recycled"     (u64vector-ref a +efg-a-channel-recycled+))
          ("efg_all_safe"             (efg-all-safe? st)))))

(def (default-efg-telemetry-sink)
  (make-still-telemetry-sink
    5
    '(efg-grafts-admitted efg-replays-blocked efg-stale-epoch-blocked
      efg-avoided-wire-bytes efg-sink-tail-evicted)))

(def EfgTelemetryCollector.
  (.mix (.o collector-id: 'epistemic-fabric-governor store: #f) TelemetryCollectorBase.))

(.defmethod (telemetry-collect (col (prototype EfgTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ col store)))
    (if (efg-store? st)
      (let* ((a  (efg-store-audit-slab st))
             (ga (u64vector-ref a +efg-a-grafts-admitted+))
             (rb (u64vector-ref a +efg-a-replays-blocked+))
             (sb (u64vector-ref a +efg-a-stale-epoch-blocked+))
             (ab (u64vector-ref a +efg-a-avoided-wire-bytes+))
             (se (u64vector-ref a +efg-a-sink-tail-evicted+)))
        (list (make-metric-entry 'efg.grafts-admitted ga ga ga ga)
              (make-metric-entry 'efg.replays-blocked rb rb rb rb)
              (make-metric-entry 'efg.stale-epoch-blocked sb sb sb sb)
              (make-metric-entry 'efg.avoided-wire-bytes ab ab ab ab)
              (make-metric-entry 'efg.sink-tail-evicted se se se se)))
      '())))

;; Composable SRFI-226 Std.Pipelines stage for compact graft & Sink-Tail governance.
(defstruct efg-stage-impl
  ((store : efg-store))
  final: #t)

(defmethod {stage-name efg-stage-impl}
  (lambda (self) 'epistemic-fabric-governor-stage))

(defmethod {stage-run efg-stage-impl}
  (lambda (self ctx)
    (let* ((st     (efg-stage-impl-store self))
           (total  (let ((p (and (list? ctx) (assq 'total-pages ctx)))) (if p (cdr p) 128)))
           (pbytes (let ((p (and (list? ctx) (assq 'page-bytes ctx)))) (if p (cdr p) 4096)))
           (rcpt   (efg-certify-sink-tail-paging! st total 4 24 4 pbytes)))
      (cons (cons 'efg-sink-tail-receipt rcpt)
            (cons (cons 'efg-all-safe? (efg-all-safe? st))
                  (if (list? ctx) ctx '()))))))

(def (efg-fabric-stage (st : efg-store))
  (make-efg-stage-impl st))

(define-type EfgStoreType (.mix Type. (.o identity: 'std/efg-store .element?: efg-store?)))
(define-type EfgAlistType (.mix Type. (.o identity: 'std/efg-alist .element?: list?)))

;; Sealed Record Contract (Zero `Any`)
(define-type EpistemicFabricGovernorContract
  (.cc (.mix (Record feature-name: [(Exactly 'epistemic-fabric-governor)]
                     implementation-name: [(Exactly 'still-slab-conserved-burn-lease-and-replay-fabric)]
                     complexity-class: [(Exactly 'O-const)]
                     zero-ffi?: [(Exactly #t)]
                     zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [EfgAlistType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [ProtocolContextType] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [List])]
                     diagnostics: [(.cc Function. inputs: [ProtocolContextType] outputs: [List])]
                     execute: [(.cc Function. inputs: [ProtocolContextType] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [List])]
                     compact-graft-bytes: [Integer]
                     sink-tail-ratio-floor: [Integer])
             EngineProtocolContract)
       identity: 'std/algorithms/epistemic-fabric-governor-contract sealed: #t))

(def EpistemicFabricGovernorEngine.
  (.mix
    (.o feature-name: 'epistemic-fabric-governor
        implementation-name: 'still-slab-conserved-burn-lease-and-replay-fabric
        complexity-class: 'O-const
        zero-ffi?: #t
        zero-ulp-exact?: #t
        compact-graft-bytes: +efg-compact-graft-bytes+
        sink-tail-ratio-floor: +efg-sink-tail-ratio-floor+)
    AlgorithmEngineBase.))

(def (%efg-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype EpistemicFabricGovernorEngine.)) ctx)
  (qualifier contract-and)
  (let ((wire-b (%efg-ctx-get ctx 'compact-graft-bytes +efg-compact-graft-bytes+))
        (dom    (%efg-ctx-get ctx 'domain-tag 1))
        (aead?  (%efg-ctx-get ctx 'require-aead? #t))
        (closed (%efg-ctx-get ctx 'fabric-closed? #f)))
    (and (fixnum? wire-b) (fx= wire-b +efg-compact-graft-bytes+)
         (fixnum? dom) (fx> dom 0)
         (boolean? aead?) aead?
         (boolean? closed) (not closed))))

(defmethod/tracked (engine-capabilities (eng (prototype EpistemicFabricGovernorEngine.)))
  (qualifier policy-append)
  '(still-slab-conserved-burn-lease-escrow
    arm64-seqlock-wait-free-lease-snapshot
    rewind-epoch-and-replay-digest-firewall
    wire-exact-compact-graft-admission
    exact-integer-sink-tail-paging-certification
    zero-orphan-ensemble-channel-teardown))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicFabricGovernorEngine.))
                                      (regime (prototype ServingRegimeBase.)))
  '((strategy . compact-graft-and-sink-tail-fabric)
    (enforce-replay-ring? . #t)
    (enforce-rewind-epoch? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicFabricGovernorEngine.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . sink-tail-certified-long-context-paging)
    (enforce-replay-ring? . #t)
    (enforce-rewind-epoch? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype EpistemicFabricGovernorEngine.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . epoch-fenced-compact-graft-and-burn-escrow)
    (enforce-replay-ring? . #t)
    (enforce-rewind-epoch? . #t)))
