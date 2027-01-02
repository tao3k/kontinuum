;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed Contracts & `:std/interface` Boundaries for
;;; `(decode +plan-repair-verifier)`
;;; (`runtime/epistemic-collapse/features/plan-repair-verifier/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract)
        :tao3k/kontinuum/compiler/contract-decoder/plan-validator
        :tao3k/kontinuum/compiler/program-ir/core)

(export
  (struct-out plan-contract)
  (interface-out PlanRepairIface)
  (interface-out CandidateParallelExecutorIface)
  (interface-out ProgramVerifierIface)
  DecodePlanRepairVerifierFeatureContract)

(interface PlanRepairIface
  (apply-bans! (tok : :t) (bs : :t) (ban-strings : :list)) => :fixnum
  (build-digit-table (tok : :t) (vocab-size : :fixnum)) => :vector
  (apply-contextual-digit-mask! (step-bs : :t) (base-bs :? :t)
                                (digit-table : :vector) (mask-spec : :list)) => :t
  (build-receipt-obj (info : :list)))

;; Platform-agnostic parallel range executor injected by serving adapters
;; so the runtime verifier plane stays 100% decoupled from server worker pools.
(interface CandidateParallelExecutorIface
  (pool-workers) => :fixnum
  (adaptive-worker-count (n : :fixnum) (min-per-worker : :fixnum) (max-workers : :fixnum)) => :fixnum
  (parallel-range! (tag : :symbol) (n : :fixnum) work-fn
                   (min-per-worker : :fixnum) (workers : :fixnum)) => :boolean)

(interface ProgramVerifierIface
  (external-allowed?) => :boolean
  (verify-single (vspec : verifier-spec) (text : :string)) => :vector
  (verify-batch! (vspec : verifier-spec) (texts-vec : :vector)
                 (max-workers : :fixnum) (executor :? CandidateParallelExecutorIface)) => :vector
  (metrics)
  (reset-metrics!) => :void)

(def DecodePlanRepairVerifierFeatureContract
  (make-feature-scope-contract
    'decode/plan-repair-verifier-feature
    'plan-repair-verifier
    'decode-plan-repair-verifier
    'contextual-bitset-plan-repair-and-parallel-program-verifier
    required-export-slot: 'program-verifier-iface))
