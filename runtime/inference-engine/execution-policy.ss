;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Inference Engine Execution-Policy Facade & Tracked
;;; CLOS-MOP Coordinator (`runtime/inference-engine/execution-policy.ss`).
;;;
;;; Aligned with `docs/30-39-architecture/31.01-kontinuum-architecture-and-runtime.org`
;;; and `docs/40-49-specs/40.01-kontinuum-unified-design-and-specification.org`.
;;; Unifies refcounted execution-engine plan hot-swapping, owner-verified
;;; CAS-once async ticket settlement, wait-free atomic WBT/KDT/DAG/Plan policy
;;; dispatch, rollback-epoch-fenced Metal PSO certification, and exact-once
;;; atomic-swap refcounted BPE tokenizer lifecycle natively on Gerbil Actor
;;; and `:std/sync` under Yuanxu Feature `(inference-engine +execution-policy)`.
;;; Enforces strict `RUNTIME_IMPORTS_SERVER=0`, zero C/FFI imports, strict
;;; typed slots, and zero raw unguarded mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ .call object? force-object)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-attest-digest
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        :tao3k/kontinuum/std/protocols/objects
        "./execution-engine.ss"
        "./plan-policy.ss"
        "./device-evaluator.ss"
        "./bpe-tokenizer.ss")

(export InferenceExecutionCoordinator.
        InferenceExecutionPolicyContract.
        inference-execution-policy-sealed?
        inference-policy-require-zero-ulp
        inference-policy-select-kernel
        inference-policy-snapshot
        inference-coordinator-execute-pinned!
        inference-coordinator-submit-verified!
        inference-coordinator-await-verified!
        inference-coordinator-hotswap-verified!
        inference-coordinator-hotswap-certified!
        inference-coordinator-shannon-dispatch
        inference-coordinator-promote-pso!
        inference-coordinator-snapshot)

;; Regime-governed zero-ULP custody enforcement (matches formal
;; `coordinatorRequireZeroUlp`: cold-novelty always mandates exact zero-ULP).
(def (inference-policy-require-zero-ulp (regime-sym : :symbol)
                                        (explicit-req0 : :fixnum))
  => :fixnum
  (if (eq? regime-sym 'cold-novelty)
    1
    (if (fx= explicit-req0 0) 0 1)))

;; Wait-free kernel slot selection through the active atomic KDT registry.
(def (inference-policy-select-kernel (regime-sym : :symbol)
                                     (op-kind : :fixnum)
                                     (weight-dtype : :fixnum)
                                     (regime-code : :fixnum)
                                     (batch-size : :fixnum)
                                     (out-dim : :fixnum)
                                     (explicit-req0 : :fixnum)
                                     (fallback-slot : :fixnum))
  => :fixnum
  (let ((req0 (inference-policy-require-zero-ulp regime-sym explicit-req0)))
    (kdt-active-select op-kind weight-dtype regime-code
                       batch-size out-dim req0 fallback-slot)))

;; Wait-free snapshot of active policy registries and Metal PSO epoch state.
(def (inference-policy-snapshot) => :list
  (let ((wbt (wbt-active-get)))
    (list (cons 'wbt-valid? (if (wbt-validate? wbt) #t #f))
          (cons 'wbt-generation (wbt-table-generation wbt))
          (cons 'wbt-entry-count (wbt-table-entry-count wbt))
          (cons 'kdt-generation (kdt-active-generation))
          (cons 'kdt-rule-count (kdt-active-rule-count))
          (cons 'pso-generation (metal-pso-generation))
          (cons 'pso-rollback-epoch (metal-pso-rollback-epoch))
          (cons 'pso-promoted-count (metal-promoted-pso-count)))))

;; Execute a pinned synchronous batch under single-authority plan custody.
(def (inference-coordinator-execute-pinned! eng
                                            (bc : batch-context)
                                            (det : :fixnum)
                                            (compute-logits : :fixnum))
  => :fixnum
  (engine-batch-exec! eng bc det compute-logits))

;; Submit an owner-bound CAS-once async ticket pinning the active plan.
(def (inference-coordinator-submit-verified! eng
                                             (bc : batch-context)
                                             (det : :fixnum)
                                             (compute-logits : :fixnum))
  (engine-batch-submit-async! eng bc det compute-logits))

;; Settle an async ticket with strict owning-engine verification (`-1` on foreign).
(def (inference-coordinator-await-verified! eng
                                            (tk : exec-ticket)
                                            (bc : batch-context))
  => :fixnum
  (engine-batch-await! eng tk bc))

;; Regime-governed atomic plan hot-swap enforcing cold-novelty 0-ULP custody.
(def (inference-coordinator-hotswap-verified! eng
                                              (regime-sym : :symbol)
                                              (regime-code : :fixnum)
                                              (explicit-req0 : :fixnum))
  => :fixnum
  (let ((req0 (inference-policy-require-zero-ulp regime-sym explicit-req0)))
    (engine-hotswap-plan! eng regime-code req0)))

;; `SEEC-3`: Proof-carrying quiescent plan hot-swap gated by live `FormalProofKernelCap.`
;; (`LeanPoo` `attestDigest` + `1/5` `closePending`) + `inflight == 0` + sticky destroy fence.
(def (inference-coordinator-hotswap-certified! eng
                                               (regime-sym : :symbol)
                                               (regime-code : :fixnum)
                                               (explicit-req0 : :fixnum)
                                               (canonical-recipe : :string)
                                               (claimed-digest : :string)
                                               obl-table-or-masks
                                               (touched-mask : :fixnum)
                                               (discharged-mask : :fixnum)
                                               (full-mask : :fixnum := #b11111))
  => :list
  (let* ((cap-ok?  (and (active-formal-proof-kernel-capability) #t))
         (verified (if cap-ok? (formal-proof-kernel-attest-digest canonical-recipe) "")))
    (cond
      ((or (not (engine-instance? eng)) (engine-destroyed? eng))
       (list (cons 'admitted? #f) (cons 'reason 'engine-destroyed-rejected)
             (cons 'plan-id (engine-active-plan-id eng))))
      ((not (fx= (engine-inflight-slots eng) 0))
       (list (cons 'admitted? #f) (cons 'reason 'midwave-non-quiescent-rejected)
             (cons 'inflight (engine-inflight-slots eng))
             (cons 'plan-id (engine-active-plan-id eng))))
      ((or (not cap-ok?) (fx= (string-length verified) 0)
           (not (string=? verified claimed-digest)))
       (list (cons 'admitted? #f) (cons 'reason 'toctou-digest-rejected)
             (cons 'verified-digest verified)
             (cons 'plan-id (engine-active-plan-id eng))))
      (else
       (let* ((pend   (formal-proof-kernel-pending-mask obl-table-or-masks touched-mask))
              (recert (formal-proof-kernel-close-pending-mask
                        full-mask full-mask pend discharged-mask)))
         (if (not (fx= recert full-mask))
           (list (cons 'admitted? #f) (cons 'reason 'obligation-closure-failed)
                 (cons 'pending-mask pend) (cons 'cert-mask recert)
                 (cons 'plan-id (engine-active-plan-id eng)))
           (let ((ok (inference-coordinator-hotswap-verified!
                       eng regime-sym regime-code explicit-req0)))
             (list (cons 'admitted? (fx= ok 1))
                   (cons 'reason (if (fx= ok 1) 'certified-quiescent-hotswap-committed 'plan-install-rejected))
                   (cons 'pending-mask pend)
                   (cons 'cert-mask recert)
                   (cons 'verified-digest verified)
                   (cons 'plan-id (engine-active-plan-id eng))))))))))

;; `SEEC-4`: Direct POO Shannon Silicon Channel dispatch over `ExecutionEngineProto.`.
(def (inference-coordinator-shannon-dispatch eng (m-eff : :fixnum))
  (.call eng route-compute-channel (fxmax 1 m-eff)))

;; Rollback-epoch-fenced Metal PSO certification and promotion.
(def (inference-coordinator-promote-pso! (op : :string)
                                         (msl-source : :string)
                                         (fn-name : :string)
                                         (dim : :fixnum)
                                         (batch : :fixnum))
  => :fixnum
  (metal-promote-certified-pso! op msl-source fn-name dim batch))

;; Combined wait-free execution-engine + policy snapshot for observability
;; (direct `cons` chain without intermediate `list` + `append` copy).
(def (inference-coordinator-snapshot eng) => :list
  (cons (cons 'engine-destroyed? (engine-destroyed? eng))
        (cons (cons 'engine-active-plan-id (engine-active-plan-id eng))
              (cons (cons 'engine-inflight-slots (engine-inflight-slots eng))
                    (cons (cons 'engine-plans-created (engine-plans-created eng))
                          (cons (cons 'engine-plans-reclaimed (engine-plans-reclaimed eng))
                                (inference-policy-snapshot)))))))

;;; =========================================================================
;;; Tracked CLOS-MOP Single-Authority Inference Execution Coordinator
;;; =========================================================================

(.def (InferenceExecutionCoordinator. self [AlgorithmEngineBase.])
  feature-name:           'inference-engine-single-authority-execution-policy
  implementation-name:    'inference-engine-native-sync-execution-policy
  zero-ulp-exact?:        #t
  require-zero-ulp:       inference-policy-require-zero-ulp
  select-kernel:          inference-policy-select-kernel
  policy-snapshot:        inference-policy-snapshot
  execute-pinned!:        inference-coordinator-execute-pinned!
  submit-verified!:       inference-coordinator-submit-verified!
  await-verified!:        inference-coordinator-await-verified!
  hotswap-verified!:      inference-coordinator-hotswap-verified!
  hotswap-certified!:     inference-coordinator-hotswap-certified!
  shannon-dispatch:       inference-coordinator-shannon-dispatch
  promote-pso!:           inference-coordinator-promote-pso!
  snapshot:               inference-coordinator-snapshot
  (wbt-active-get :=         wbt-active-get)
  (wbt-validate? :=          wbt-validate?)
  (kdt-active-select :=      kdt-active-select)
  (dag-desc-validate? :=     dag-desc-validate?)
  (plan-program-validate? := plan-program-validate?)
  (tok-load :=               tok-load)
  (tok-destroy! :=           tok-destroy!)
  (tok-cache-refcount :=     tok-cache-refcount))

(defmethod/tracked (engine-contract-admissible?
                     (coord (prototype InferenceExecutionCoordinator.))
                     ctx)
  (qualifier contract-and)
  (let* ((eng-pair (and (list? ctx) (assq 'engine ctx)))
         (eng (and eng-pair (cdr eng-pair)))
         (wbt (wbt-active-get))
         (pso-gen (metal-pso-generation))
         (pso-cnt (metal-promoted-pso-count)))
    (and (wbt-validate? wbt)
         (fx>= pso-gen 0)
         (fx>= pso-cnt 0)
         (or (fx> pso-gen 0) (fx= pso-cnt 0))
         (fx<= pso-cnt pso-gen)
         (or (not eng)
             (and (engine-instance? eng)
                  (not (engine-destroyed? eng))
                  (fx>= (engine-inflight-slots eng) 0))))))

(defmethod/tracked (engine-capabilities (coord (prototype InferenceExecutionCoordinator.)))
  (qualifier policy-append)
  '(owner-verified-cas-once-async-tickets
    refcounted-atomic-plan-hotswap
    wait-free-atomic-wbt-kdt-policy-dispatch
    canonical-wire-self-validating-default-wbt
    rollback-epoch-fenced-metal-pso-certification
    strict-alphanumeric-shader-family-confinement
    exact-once-atomic-swap-bpe-tokenizer-cache))

(defmethod/tracked (engine-specialize
                     (coord (prototype InferenceExecutionCoordinator.))
                     (regime (prototype ColdNoveltyServingRegime.)))
  (list (cons 'mode 'strict-zero-ulp-cold-novelty-execution)
        (cons 'regime-key 'cold-novelty)
        (cons 'mandatory-zero-ulp? #t)
        (cons 'owner-verified-tickets? #t)
        (cons 'rollback-epoch-fenced-pso? #t)
        (cons 'wait-free-policy-dispatch? #t)))

(defmethod/tracked (engine-specialize
                     (coord (prototype InferenceExecutionCoordinator.))
                     (regime (prototype RecurrentBarrierServingRegime.)))
  (list (cons 'mode 'low-latency-recurrent-barrier-execution)
        (cons 'regime-key 'recurrent-barrier)
        (cons 'mandatory-zero-ulp? #f)
        (cons 'owner-verified-tickets? #t)
        (cons 'rollback-epoch-fenced-pso? #t)
        (cons 'wait-free-policy-dispatch? #t)))

(.def InferenceExecutionPolicyContract.
  identity: 'runtime/inference-engine/execution-policy-contract
  cold-novelty-mandates-zero-ulp?: #t
  owner-verified-async-tickets?: #t
  rollback-epoch-fenced-pso?: #t
  wait-free-policy-dispatch?: #t)

(for-each force-object
  (list InferenceExecutionCoordinator.
        InferenceExecutionPolicyContract.))

(def (inference-execution-policy-sealed?) => :boolean
  (if (and (object? InferenceExecutionCoordinator.)
           (object? InferenceExecutionPolicyContract.)
           (.@ InferenceExecutionCoordinator. zero-ulp-exact?)
           (.@ InferenceExecutionPolicyContract. cold-novelty-mandates-zero-ulp?))
    #t #f))
