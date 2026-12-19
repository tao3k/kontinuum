;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/types
;;; Feature:   `(decode +mcone-stratum)` Contracts, Platform-Agnostic
;;;            `:std/interface` Vtables, and Typed `final: #t` Structural-DAG
;;;            Hole-Stratum Records.
;;;
;;; Strictly ZERO server imports (`RUNTIME_IMPORTS_SERVER = 0`), ZERO vendor
;;; names, ZERO C/FFI imports, ZERO `Any`, ZERO raw locks.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  ;; Hardware concurrency caps
  +mcone-gdn-zero-blit-cap+
  +mcone-pure-attn-cap+

  ;; Platform-agnostic `:std/interface` contracts
  (interface-out StratumWaveActuatorIface)
  (interface-out MconeStratumSchedulerIface)

  ;; Typed `final: #t` hole-DAG, policy, stratum, certificate & execution records
  (struct-out typed-hole-spec)
  (struct-out mcone-hole-dag)
  (struct-out mcone-dep-edge)
  (struct-out mcone-execution-policy)
  (struct-out mcone-stratum-layer)
  (struct-out mcone-stratum-certificate)
  (struct-out mcone-stratum-plan)
  (struct-out mcone-stratum-exec-state)
  (struct-out mcone-stratum-hole-task)
  (struct-out mcone-stratum-run-receipt)

  ;; Closure adapter for `StratumWaveActuatorIface`
  (struct-out closure-stratum-wave-actuator)
  make-closure-stratum-wave-actuator-iface

  ;; Yuanxu Feature scope contract
  DecodeMconeStratumFeatureContract)

;; ============================================================================
;; 1. Hardware Concurrency Caps
;; ============================================================================

(def +mcone-gdn-zero-blit-cap+ 8)
(def +mcone-pure-attn-cap+     16)

;; ============================================================================
;; 2. Platform-Agnostic `:std/interface` Contracts
;; ============================================================================

;; Any compute backend implements these 5 minimal operations:
;;   - `has-recurrent-state?`  -> `#t` for hybrid recurrent (GDN/SSM), `#f` for pure attention
;;   - `max-parallel-holes`    -> hardware concurrency cap (`<= 8` recurrent, `<= 16` pure-attn)
;;   - `exec-sequential-step!` -> `(cons next-tok nan-flag)` exact single-token step
;;   - `exec-parallel-wave!`   -> `#(per-hole-results-vec wave-bytes)` where each entry
;;                                has `next-tok` at slot 1 (`-1` on error)
;;   - `reconcile-canonical-span!` -> `#(ok? next-tok chunks-run)` advancing canonical
;;                                KV/recurrent state across `toks-s32[0..n-toks)`
(interface StratumWaveActuatorIface
  (has-recurrent-state?) => :boolean
  (max-parallel-holes) => :fixnum
  (exec-sequential-step! in-tok step-seed) => :t
  (exec-parallel-wave! seed-tok hole-state hole-ids batch-n) => :vector
  (reconcile-canonical-span! toks-s32 n-toks run-final-lmhead?) => :vector)

;; Unified runtime contract for Stratified Structural-DAG M-Cone scheduling,
;; independence certification, speedup conservation checks, multi-stratum wave
;; execution, and telemetry snapshots.
(interface MconeStratumSchedulerIface
  (compile-plan n-holes edges policy holes-opt) => :t
  (certify-independence n-holes edges stratum-of-hole holes-opt) => :t
  (beats-sequential? h t-len t-b1 t-batch t-reconcile) => :boolean
  (exec-dag! actuator eos-ids initial-seed-tok tasks dep-edges policy) => :t
  (metrics-hash) => :t)

;; ============================================================================
;; 3. Typed `final: #t` Hole-DAG, Policy, Stratum & Execution Records
;; ============================================================================

(defstruct typed-hole-spec
  ((id             : :fixnum)
   (name           : :string)
   (contract-kind  : :symbol)   ;; 'identifier | 'json-value | 'sexp-body | 'code-block | 'non-empty
   (read-cone      : :fixnum)   ;; 52-bit read cone mask
   (write-cone     : :fixnum)   ;; 52-bit non-zero disjoint write cone mask
   (seed-tok       : :fixnum)
   (max-tokens     : :fixnum)
   (span-oracle    : :t)        ;; `SpanOracleIface`
   (span-drafter   : :t)        ;; `SpanDrafterIface`
   (skeleton-after : :string))  ;; deterministic 0-DRAM skeleton emitted right after this hole
  transparent: #t
  final: #t)

(defstruct mcone-hole-dag
  ((regime-name        : :symbol)
   (skeleton-prefix    : :string)
   (skeleton-tokens    : :fixnum)
   (holes              : :vector)   ;; vector of `typed-hole-spec`
   (non-interfering?   : :boolean)
   (compile-dred-epoch : :fixnum)
   (union-read-cone    : :fixnum)
   (union-write-cone   : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-dep-edge
  ((from-hole : :fixnum)
   (to-hole   : :fixnum)
   (kind      : :symbol))  ;; 'symbol-def | 'type-sig | 'cone-hazard | 'explicit
  transparent: #t
  final: #t)

(defstruct mcone-execution-policy
  ((mode                 : :symbol)   ;; 'strict-sequential-zero-ulp | 'spec-parallelizable
   (spec-parallelizable? : :boolean)
   (has-recurrent?       : :boolean)
   (max-parallel-holes   : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-layer
  ((index              : :fixnum)
   (hole-ids           : :s32vector)
   (is-terminal?       : :boolean)
   (requires-reconcile? : :boolean)
   (parallel-admitted? : :boolean))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-certificate
  ((acyclic?                   : :boolean)
   (topo-sound?                : :boolean)
   (intra-stratum-independent? : :boolean)
   (cone-disjoint?             : :boolean)
   (reachability-matrix        : :vector)   ;; vector of n boolean vectors of length n
   (stratum-of-hole            : :s32vector)
   (reason                     : :symbol))  ;; 'certified | 'cyclic | 'invalid-edge | 'topo-violation | 'dependent-stratum | 'cone-interference
  transparent: #t
  final: #t)

(defstruct mcone-stratum-plan
  ((n-holes                   : :fixnum)
   (edges                     : :list)
   (policy                    : mcone-execution-policy)
   (strata                    : :vector)   ;; vector of `mcone-stratum-layer`
   (certificate               : mcone-stratum-certificate)
   (parallel-strata-count     : :fixnum)
   (reconcile-barriers-needed : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-exec-state
  ((plan                           : mcone-stratum-plan)
   (current-stratum                : :fixnum)
   (gdn-reconcile-pending?         : :boolean)
   (parallel-strata-completed      : :fixnum)
   (reconciles-completed           : :fixnum)
   (dependent-launch-rejections    : :fixnum)
   (unreconciled-launch-rejections : :fixnum)
   (seq-policy-rejections          : :fixnum))
  transparent: #t
  final: #t)

(defstruct mcone-stratum-hole-task
  ((id                  : :fixnum)
   (max-steps           : :fixnum)
   (prefix-toks         : :list)    ;; optional per-hole syntactic starter tokens
   (skeleton-after-toks : :list))   ;; deterministic token IDs emitted after this hole
  transparent: #t
  final: #t)

(defstruct mcone-stratum-run-receipt
  ((status                 : :symbol)   ;; 'ok | 'residency-breaker-open | 'dag-rejected | 'barrier-rejected | 'reconcile-failed | 'wave-failed
   (policy-mode            : :symbol)
   (certified?             : :boolean)
   (strata-executed        : :fixnum)
   (parallel-strata-ran    : :fixnum)
   (reconciles-executed    : :fixnum)
   (gdn-reconcile-pending? : :boolean)
   (total-waves            : :fixnum)
   (max-parallel-holes     : :fixnum)
   (per-hole-tokens        : :vector)   ;; vector of lists of generated token IDs per hole
   (canonical-tokens       : :list)     ;; flattened canonical topological token sequence
   (next-seed-tok          : :fixnum)
   (wall-ms                : :flonum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 4. Closure Adapter for `StratumWaveActuatorIface`
;; ============================================================================

(defstruct closure-stratum-wave-actuator
  ((recurrent?   : :boolean)
   (max-holes    : :fixnum)
   (seq-step-fn  : :procedure)
   (par-wave-fn  : :procedure)
   (reconcile-fn : :procedure))
  final: #t)

(implement StratumWaveActuatorIface closure-stratum-wave-actuator
  (has-recurrent-state?
    (lambda (self) (:- (closure-stratum-wave-actuator-recurrent? self) :boolean)))
  (max-parallel-holes
    (lambda (self) (:- (closure-stratum-wave-actuator-max-holes self) :fixnum)))
  (exec-sequential-step!
    (lambda (self in-tok step-seed)
      ((closure-stratum-wave-actuator-seq-step-fn self) in-tok step-seed)))
  (exec-parallel-wave!
    (lambda (self seed-tok hole-state hole-ids batch-n)
      (:- ((closure-stratum-wave-actuator-par-wave-fn self)
           seed-tok hole-state hole-ids batch-n)
          :vector)))
  (reconcile-canonical-span!
    (lambda (self toks-s32 n-toks run-final-lmhead?)
      (:- ((closure-stratum-wave-actuator-reconcile-fn self)
           toks-s32 n-toks run-final-lmhead?)
          :vector))))

(def (make-closure-stratum-wave-actuator-iface (recurrent? : :boolean)
                                               (max-holes : :fixnum)
                                               (seq-step-fn : :procedure)
                                               (par-wave-fn : :procedure)
                                               (reconcile-fn : :procedure))
  (StratumWaveActuatorIface
    (make-closure-stratum-wave-actuator
      recurrent? max-holes seq-step-fn par-wave-fn reconcile-fn)))

;; ============================================================================
;; 5. Yuanxu Feature Scope Contract
;; ============================================================================

(def DecodeMconeStratumFeatureContract
  (make-feature-scope-contract
    'decode/mcone-stratum-feature
    'mcone-stratum
    'structural-dag-mcone-stratum
    'stratified-topological-hole-dag-scheduler-and-driver
    required-export-slot: 'scheduler))
