;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/types
;;; Feature:   Typed `:std/interface` contracts and `final: #t` structs for
;;;            `(decode +mcone-hole-mop)` (space-like Curry-Howard hole-filling
;;;            MOP, batched wave actuator, bit-plane interval oracle, and
;;;            executable refinement trace verifier).

(import :std/interface
        (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Exactly)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/types)

(export
  (interface-out HoleDecomposerIface)
  (interface-out BatchedWaveActuatorIface)
  (interface-out BitPlaneIntervalOracleIface)
  (interface-out MconeHoleRegimeIface)

  (struct-out typed-hole-spec)
  (struct-out mcone-hole-dag)
  (struct-out mcone-batch-admission-req)
  (struct-out closure-batched-wave-actuator)
  (struct-out msb-bitplane-interval-oracle)
  (struct-out template-hole-decomposer)
  (struct-out mcone-trace-event)
  (struct-out mcone-trace-recorder)
  (struct-out mcone-hole-regime-adapter)

  DecodeMconeHoleMopFeatureContract)

;; Decomposes a structured prompt / tool schema into a typed Curry-Howard Hole-DAG.
(interface HoleDecomposerIface
  (decompose-holes prompt-str regime-name dred-epoch) => :t)

;; Executes one coalesced device wave across `batch-n` parked space-like holes.
(interface BatchedWaveActuatorIface
  (exec-batched-mcone-wave! hole-ids sync-vecs sync-lens draft-vecs draft-lens
                            cone-masks batch-n mcde-flags) => :vector)

;; Progressive Bit-Plane 0-ULP Interval Exactness Oracle (MSB-only argmax proof).
(interface BitPlaneIntervalOracleIface
  (certify-msb-argmax? msb-top1 msb-top2 err-bound) => :boolean)

;; High-level `:std/interface` facade for the M-Cone Hole MOP engine.
(interface MconeHoleRegimeIface
  (parse-template template regime-name dred-epoch max-hole-toks) => mcone-hole-dag
  (certify-non-interference? holes) => :boolean
  (verify-hole-contract regime hspec txt) => :boolean
  (admit-batch? ledger req) => :boolean
  (telemetry-snapshot) => :list)

(defstruct mcone-batch-admission-req
  ((batch-size          : :fixnum)
   (non-interfering?    : :boolean)
   (compile-dred-epoch  : :fixnum)
   (current-dred-epoch  : :fixnum)
   (backbone-safe?      : :boolean)
   (uma-mib             : :fixnum)
   (vsync-us            : :fixnum)
   (thermal-mw          : :fixnum)
   (slots               : :fixnum))
  final: #t)

(defstruct closure-batched-wave-actuator
  ((fn : :procedure))
  final: #t)

(defstruct msb-bitplane-interval-oracle
  ((tag : :symbol))
  final: #t)

(defstruct template-hole-decomposer
  ((max-hole-tokens : :fixnum))
  final: #t)

(defstruct mcone-trace-event
  ((kind      : :symbol)
   (arg-a     : :fixnum)
   (arg-b     : :fixnum)
   (flag-ok?  : :boolean))
  transparent: #t
  final: #t)

(defstruct mcone-trace-recorder
  ((mu          : :t)
   (event-count : :fixnum)
   (events-rev  : :list))
  final: #t)

(defstruct mcone-hole-regime-adapter
  ((engine : :t)
   (policy : :t))
  final: #t)

(define-type (MconeHoleProcType @ Type.)
  identity: 'decode-mcone-hole-mop/procedure
  .element?: procedure?)

(define-type (MconeHoleProtoType @ Type.)
  identity: 'decode-mcone-hole-mop/prototype
  .element?: (lambda (x) (and x #t)))

(define-type DecodeMconeHoleMopFeatureContract
  (.cc (Record feature: [(Exactly 'mcone-hole-mop)]
               make-mcone-hole-regime-iface: [MconeHoleProcType]
               parse-template-into-hole-dag: [MconeHoleProcType]
               certify-mcone-non-interference?: [MconeHoleProcType]
               verify-hole-type-contract-fast: [MconeHoleProcType]
               admit-mcone-parallel-batch?-fast: [MconeHoleProcType]
               default-engine: [MconeHoleProtoType]
               telemetry-collector: [MconeHoleProtoType])
       identity: 'decode-mcone-hole-mop/feature-contract))
