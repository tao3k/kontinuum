;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/inference-engine/execution-policy.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/execution-policy)

(include "conformance-funflow-runner.ss")

(.def (RuntimeInferenceExecutionPolicySafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-inference-execution-policy-safety"
  source-path:          "runtime/inference-engine/execution-policy.ss"
  boundary-probe-id:    "runtime-inference-execution-policy-safety:bounds"
  concurrency-probe-id: "runtime-inference-execution-policy-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & zero CyclicSlot regression across all coordinator slots
    (cf-assert-true! "sealed"     (inference-execution-policy-sealed?))
    (cf-assert-true! "coord-obj"  (object? InferenceExecutionCoordinator.))
    (cf-assert-true! "ctrt-obj"   (object? InferenceExecutionPolicyContract.))
    (cf-assert-true! "slot-wbt"   (procedure? (.@ InferenceExecutionCoordinator. wbt-active-get)))
    (cf-assert-true! "slot-wbtv"  (procedure? (.@ InferenceExecutionCoordinator. wbt-validate?)))
    (cf-assert-true! "slot-kdt"   (procedure? (.@ InferenceExecutionCoordinator. kdt-active-select)))
    (cf-assert-true! "slot-dag"   (procedure? (.@ InferenceExecutionCoordinator. dag-desc-validate?)))
    (cf-assert-true! "slot-plan"  (procedure? (.@ InferenceExecutionCoordinator. plan-program-validate?)))
    (cf-assert-true! "slot-tokl"  (procedure? (.@ InferenceExecutionCoordinator. tok-load)))
    (cf-assert-true! "slot-tokd"  (procedure? (.@ InferenceExecutionCoordinator. tok-destroy!)))
    (cf-assert-true! "slot-tokr"  (procedure? (.@ InferenceExecutionCoordinator. tok-cache-refcount)))

    ;; 2. Cold-novelty unconditionally forces 0-ULP (`1`); other regimes honor explicit-req0
    (cf-assert-eq! "cn-0"  (inference-policy-require-zero-ulp 'cold-novelty 0) 1)
    (cf-assert-eq! "cn-1"  (inference-policy-require-zero-ulp 'cold-novelty 1) 1)
    (cf-assert-eq! "rb-0"  (inference-policy-require-zero-ulp 'recurrent-barrier 0) 0)
    (cf-assert-eq! "rb-1"  (inference-policy-require-zero-ulp 'recurrent-barrier 1) 1)
    (cf-assert-eq! "rb-2"  (inference-policy-require-zero-ulp 'recurrent-barrier 2) 1)

    ;; 3. Wait-free kernel selection returns a valid fixnum slot
    (let ((s1 (inference-policy-select-kernel 'cold-novelty 1 1 0 1 1024 0 7))
          (s2 (inference-policy-select-kernel 'recurrent-barrier 1 1 0 1 1024 0 9)))
      (cf-assert-true! "sel1-fx" (fixnum? s1))
      (cf-assert-true! "sel2-fx" (fixnum? s2)))

    ;; 4. Wait-free policy snapshot invariants (8 keys, valid WBT, PSO count <= gen)
    (let ((snap (inference-policy-snapshot)))
      (cf-assert-eq!   "snap-len" (length snap) 8)
      (cf-assert-true! "snap-wbt" (cdr (assq 'wbt-valid? snap)))
      (let ((pgen (cdr (assq 'pso-generation snap)))
            (pcnt (cdr (assq 'pso-promoted-count snap))))
        (cf-assert-true! "pso-ge0"  (and (fx>= pgen 0) (fx>= pcnt 0)))
        (cf-assert-true! "pso-le"   (fx<= pcnt pgen))))

    ;; 5. CLOS-MOP contract admissibility, capabilities, and regime specialization
    (cf-assert-true! "mop-adm" (engine-contract-admissible? InferenceExecutionCoordinator. '()))
    (let ((caps (engine-capabilities InferenceExecutionCoordinator.))
          (cn   (engine-specialize InferenceExecutionCoordinator. ColdNoveltyServingRegime.))
          (rb   (engine-specialize InferenceExecutionCoordinator. RecurrentBarrierServingRegime.)))
      (cf-assert-true!  "caps-nonempty" (pair? caps))
      (cf-assert-true!  "caps-member"   (if (memq 'owner-verified-cas-once-async-tickets caps) #t #f))
      (cf-assert-eq!    "cn-key"        (cdr (assq 'regime-key cn)) 'cold-novelty)
      (cf-assert-true!  "cn-0ulp"       (cdr (assq 'mandatory-zero-ulp? cn)))
      (cf-assert-eq!    "rb-key"        (cdr (assq 'regime-key rb)) 'recurrent-barrier)
      (cf-assert-false! "rb-0ulp"       (cdr (assq 'mandatory-zero-ulp? rb))))

    ;; 6. Live CPU engine admissibility, snapshot, hotswap & destroyed fail-closed check
    (let* ((arena (emmu-arena-create 8 4096))
           (mdl   (model-create 1 16 2 2 32 32 16 42))
           (eng   (engine-create "cpu" mdl arena 4 32)))
      (cf-assert-true!  "eng-live"     (engine-instance? eng))
      (cf-assert-true!  "mop-adm-eng"  (engine-contract-admissible? InferenceExecutionCoordinator. (list (cons 'engine eng))))
      (cf-assert-eq!    "coord-snap"   (length (inference-coordinator-snapshot eng)) 13)
      (cf-assert-true!  "hotswap-cn"   (fx> (inference-coordinator-hotswap-verified! eng 'cold-novelty 2 0) 0))
      (engine-destroy! eng)
      (cf-assert-false! "mop-adm-dead" (engine-contract-admissible? InferenceExecutionCoordinator. (list (cons 'engine eng))))
      (model-destroy! mdl)
      (emmu-arena-destroy! arena)))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (cf-assert-true! "p8-seal" (inference-execution-policy-sealed?))
    (cf-assert-eq!   "p8-cn"   (inference-policy-require-zero-ulp 'cold-novelty 0) 1)
    (cf-assert-true! "p8-slot" (procedure? (.@ InferenceExecutionCoordinator. wbt-active-get)))
    (let ((snap (inference-policy-snapshot)))
      (cf-assert-eq! "p8-len" (length snap) 8)))

  check-state!:
  (lambda (st tag)
    (let ((req0   (cf-st-get st "coldNoveltyReq0" 0))
          (pprom  (cf-st-get st "psoPromoted" 0))
          (pgen   (cf-st-get st "psoGeneration" 0))
          (cyc    (cf-st-get st "cyclicSlotObserved" #t))
          (down   (cf-st-get st "zeroUlpDowngradeBypass" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-eq!    (string-append tag ":req0")   req0 1)
      (cf-assert-true!  (string-append tag ":pso")    (and (fixnum? pprom) (fixnum? pgen) (fx>= pprom 0) (fx>= pgen pprom)))
      (cf-assert-false! (string-append tag ":cyc")    cyc)
      (cf-assert-false! (string-append tag ":down")   down)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (cf-assert-eq!    (string-append tag ":live")   (inference-policy-require-zero-ulp 'cold-novelty 0) req0))))

(def (main . args)
  (conformance-funflow-main! RuntimeInferenceExecutionPolicySafetySpec. args))
