;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Inference Engine Execution-Policy & Zero-Raw-Mutex
;;; Convergence Verification Suite
;;; (`t/yanxu/Runtime/inference-engine/execution-policy-single-authority-convergence-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/dtype-bridge
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/device-evaluator
        :tao3k/kontinuum/runtime/inference-engine/bpe-tokenizer
        :tao3k/kontinuum/runtime/inference-engine/execution-policy
        :tao3k/kontinuum/runtime/inference-engine/types
        :tao3k/kontinuum/runtime/inference-engine/interface
        :tao3k/kontinuum/runtime/inference-engine/features/execution-policy/types
        :tao3k/kontinuum/runtime/inference-engine/features/execution-policy/objects
        :tao3k/kontinuum/runtime/inference-engine/features/execution-policy/interface)

(export execution-policy-single-authority-convergence-pbt-test)

(def (%engine-conserved? eng)
  (let* ((active  (if (and (not (engine-destroyed? eng))
                           (fx> (engine-active-plan-id eng) 0))
                    1 0))
         (retired (engine-retired-pinned-plans eng))
         (created (engine-plans-created eng))
         (recl    (engine-plans-reclaimed eng)))
    (and (fx>= retired 0)
         (fx>= (engine-inflight-slots eng) 0)
         (fx= created (fx+ active retired recl)))))

(def (%make-valid-kdt-u32 (slot-id : :fixnum) (req0 : :fixnum) (gen : :fixnum))
  (let* ((w0 (bitwise-ior 1 (arithmetic-shift 1 16))) ;; op=1, dtype=1
         (w1 (bitwise-ior 2 (arithmetic-shift 1 8)))  ;; regime=2, audit-0ulp-ok=1
         (words (u32vector w0 w1 1 64 1 8192 4096 slot-id))
         (r (make-kdt-rule 1 1 2 1 1 64 1 8192 4096 slot-id))
         (probe (make-kdt-table #x4B4B4454 1 1 65536 gen req0 1 (vector r)))
         (dig (kdt-digest-fnv64 probe)))
    (values words dig)))

(def (%write-temp-hf-tokenizer! path)
  (call-with-output-file path
    (lambda (p)
      (display
        "{\"model\":{\"vocab\":{\"a\":0,\"b\":1,\"ab\":2,\"<|im_end|>\":3},\"merges\":[\"a b\"]},\"added_tokens\":[{\"id\":3,\"content\":\"<|im_end|>\"}]}"
        p))))

(define-algorithm-spec InferenceExecutionPolicyConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: InferenceExecutionCoordinator.)
  (feature: 'inference-engine-single-authority-execution-policy)
  (properties
    (property "owner-verified-async-tickets-and-foreign-rejection-preserve-conservation" (spec)
      (trials: 80)
      (seed: 20261210)
      ((n-steps (gen-fixnum-range 4 16))
       (seed-op (gen-fixnum-range 1 500)))
      (let* ((arena (emmu-arena-create 8 4096))
             (mdl   (model-create 1 16 2 2 32 32 16 42))
             (eng-a (engine-create "cpu" mdl arena 4 32))
             (eng-b (engine-create "cpu" mdl arena 4 32))
             (bc    (batch-ctx-create mdl 4 32))
             (tks   '())
             (ok?   #t))
        (batch-reset! bc)
        (let lp ((i 0) (st seed-op))
          (when (and ok? (fx< i n-steps))
            (let ((act (fxmodulo (fx+ st (fx* i 11)) 4)))
              (cond
                ((fx= act 0)
                 (let ((tk (inference-coordinator-submit-verified! eng-a bc 1 0)))
                   (if (exec-ticket? tk)
                     (set! tks (cons tk tks))
                     (set! ok? #f))))
                ((fx= act 1)
                 (when (pair? tks)
                   ;; Foreign await against eng-b MUST fail closed (-1) without mutating either engine!
                   (let ((res (inference-coordinator-await-verified! eng-b (car tks) bc)))
                     (unless (and (fx= res -1)
                                  (fx= (engine-inflight-slots eng-b) 0)
                                  (fx= (engine-plans-reclaimed eng-b) 0))
                       (set! ok? #f)))))
                ((fx= act 2)
                 (inference-coordinator-hotswap-verified! eng-a 'cold-novelty 2 0))
                (else
                 (when (pair? tks)
                   (let* ((tk (car tks))
                          (r1 (inference-coordinator-await-verified! eng-a tk bc))
                          (r2 (inference-coordinator-await-verified! eng-a tk bc)))
                     (set! tks (cdr tks))
                     (unless (and (fx>= r1 0) (fx= r1 r2))
                       (set! ok? #f))))))
              (unless (and (%engine-conserved? eng-a) (%engine-conserved? eng-b))
                (set! ok? #f))
              (lp (fx+ i 1) (fxand (fx+ (fx* st 13) 7) #xFFFF)))))
        (engine-destroy! eng-a)
        (for-each (lambda (tk)
                    (unless (fx= (inference-coordinator-await-verified! eng-b tk bc) -1)
                      (set! ok? #f))
                    (inference-coordinator-await-verified! eng-a tk bc))
                  tks)
        (engine-destroy! eng-b)
        (let ((final-ok?
                (and ok?
                     (fx= (engine-inflight-slots eng-a) 0)
                     (fx= (engine-inflight-slots eng-b) 0)
                     (fx= (engine-plans-reclaimed eng-a) (engine-plans-created eng-a))
                     (fx= (engine-plans-reclaimed eng-b) (engine-plans-created eng-b))
                     (%engine-conserved? eng-a)
                     (%engine-conserved? eng-b))))
          (batch-ctx-destroy! bc)
          (model-destroy! mdl)
          (emmu-arena-destroy! arena)
          final-ok?)))

    (property "canonical-default-wbt-self-validates-and-negative-fields-fail-closed" (spec)
      (trials: 60)
      (seed: 20261211)
      ((neg-v (gen-fixnum-range -50 -1)))
      (let* ((wbt0 (wbt-active-get))
             (bad-wbt-entry (make-wbt-entry neg-v 0 0 0 "blk.0.attn_q.weight" ""))
             (bad-wbt (make-wbt-table #x4B574254 1 1 1 0 1 (vector bad-wbt-entry)))
             (bad-kdt-rule (make-kdt-rule neg-v 0 0 1 1 8 1 64 1024 7))
             (bad-kdt (make-kdt-table #x4B4B4454 1 1 65536 1 1 1 (vector bad-kdt-rule)))
             (d0 (dag-desc-default 1))
             (bad-dag (dag-desc-make 1 (dag-desc-flags d0) neg-v 0 0 16 512 8 16 48 32 1))
             (bad-op (make-plan-op neg-v 0 255 1 1 #xFFFF 0 0))
             (bad-prog (make-plan-program #x4B504C4E 1 1 4 1 1 1 1 0 0 0 1 (vector bad-op))))
        (and (wbt-validate? wbt0)
             (not (wbt-validate? bad-wbt))
             (not (kdt-validate? bad-kdt 1))
             (not (dag-desc-validate? bad-dag 1))
             (not (plan-program-validate? bad-prog 1)))))

    (property "rollback-epoch-fencing-and-shader-family-path-confinement" (spec)
      (trials: 40)
      (seed: 20261212)
      ((dim (gen-fixnum-range 64 256)))
      (metal-rollback-psos!)
      (let* ((ep0 (metal-pso-rollback-epoch))
             (_   (metal-rollback-psos!))
             (stale-rc (metal-commit-certified-pso-for-epoch!
                         "rmsnorm_f32" "fn_stale" "kernel void fn_stale() {}" dim 2 ep0))
             (ep1 (metal-pso-rollback-epoch))
             (fresh-rc (metal-commit-certified-pso-for-epoch!
                         "rmsnorm_f32" "fn_fresh" "kernel void fn_fresh() {}" dim 2 ep1))
             (gen1 (metal-pso-generation))
             (cnt1 (metal-promoted-pso-count))
             (trav1 (metal-generated-shader-digest "../etc/passwd"))
             (trav2 (metal-generated-shader-digest "gemm/../../secret"))
             (trav3 (metal-generated-shader-digest "")))
        (metal-rollback-psos!)
        (and (fx= stale-rc -4)
             (fx= fresh-rc 1)
             (fx= gen1 1)
             (fx= cnt1 1)
             (fx= (metal-pso-generation) 0)
             (fx= (metal-promoted-pso-count) 0)
             (fx= trav1 0)
             (fx= trav2 0)
             (fx= trav3 0))))

    (property "cold-novelty-always-mandates-zero-ulp-custody" (spec)
      (trials: 50)
      (seed: 20261213)
      ((req (gen-fixnum-range 0 1)))
      (and (fx= (inference-policy-require-zero-ulp 'cold-novelty req) 1)
           (fx= (inference-policy-require-zero-ulp 'recurrent-barrier req) req))))

  (complexity
    (law "wait-free-atomic-policy-and-engine-snapshot-o-const" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let* ((arena (emmu-arena-create 4 4096))
               (mdl   (model-create 1 16 2 2 32 32 16 42))
               (eng   (engine-create "cpu" mdl arena 4 32)))
          (let lp ((i 0))
            (when (fx< i n)
              (engine-hotswap-plan! eng 2 1)
              (lp (fx+ i 1))))
          eng))
      (op: (eng _n)
        (fx+ (engine-active-plan-id eng)
             (wbt-active-entry-count)
             (kdt-active-rule-count)
             (metal-pso-generation)))))

  (benchmarks
    (benchmark "wait-free-active-plan-and-policy-dispatch-hot" (spec)
      (iters: 5000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: ()
        (let* ((arena (emmu-arena-create 4 4096))
               (mdl   (model-create 1 16 2 2 32 32 16 42))
               (eng   (engine-create "cpu" mdl arena 4 32)))
          (let-values (((words dig) (%make-valid-kdt-u32 42 1 3)))
            (kdt-install-u32! words 1 65536 1 3 dig))
          eng))
      (op: (eng)
        (fx+ (inference-policy-select-kernel 'cold-novelty 1 1 2 8 1024 0 99)
             (engine-active-plan-id eng)
             (wbt-active-entry-count))))))

(def execution-policy-single-authority-convergence-pbt-test
  (test-suite "Single-Authority Inference Engine Execution-Policy & Zero-Raw-Mutex Convergence"

    (test-case "Yuanxu feature contract, sealed InferenceEngineScopeType, and tracked CLOS-MOP regimes"
      (let* ((base-exports (.@ InferenceEngine core exports))
             (refined (EnableInferenceExecutionPolicy base-exports)))
        (validate InferenceEngineScopeType refined)
        (validate InferenceExecutionPolicyFeatureContract refined)
        (check (eq? (.@ Feature contract) InferenceExecutionPolicyFeatureContract) => #t)
        (check (engine-contract-admissible? InferenceExecutionCoordinator. '()) => #t)
        (let ((caps (engine-capabilities InferenceExecutionCoordinator.))
              (cold-plan (engine-specialize InferenceExecutionCoordinator. ColdNoveltyServingRegime.))
              (rec-plan  (engine-specialize InferenceExecutionCoordinator. RecurrentBarrierServingRegime.)))
          (check (and (memq 'owner-verified-cas-once-async-tickets caps)
                      (memq 'wait-free-atomic-wbt-kdt-policy-dispatch caps)
                      (memq 'rollback-epoch-fenced-metal-pso-certification caps)
                      (memq 'exact-once-atomic-swap-bpe-tokenizer-cache caps) #t)
                 => #t)
          (check (cdr (assq 'mandatory-zero-ulp? cold-plan)) => #t)
          (check (cdr (assq 'mandatory-zero-ulp? rec-plan)) => #f)
          (check (fx> (clos-current-epoch 'engine-contract-admissible?) 0) => #t)
          (check (fx> (clos-current-epoch 'engine-specialize) 0) => #t))))

    (test-case "6-actor concurrent foreign ticket spoof, hotswap, and synchronized weak-index stress"
      (let* ((arena (emmu-arena-create 16 4096))
             (mdl   (model-create 1 16 2 2 32 32 16 42))
             (eng-a (engine-create "cpu" mdl arena 4 32))
             (eng-b (engine-create "cpu" mdl arena 4 32))
             (bc    (batch-ctx-create mdl 4 32))
             (err-b (make-atomic-fxbox 0)))
        (batch-reset! bc)
        (let lp ((r 0))
          (when (fx< r 40)
            (let* ((tk (inference-coordinator-submit-verified! eng-a bc 1 0))
                   (go (make-atomic-fxbox 0))
                   (t1 (spawn (lambda ()
                                (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                                (when (not (fx= (engine-batch-await! eng-b tk bc) -1))
                                  (atomic-fxbox-fetch-add! err-b 1)))))
                   (t2 (spawn (lambda ()
                                (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                                (when (not (fx= (engine-batch-await! eng-b tk bc) -1))
                                  (atomic-fxbox-fetch-add! err-b 1)))))
                   (t3 (spawn (lambda ()
                                (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                                (engine-batch-await! eng-a tk bc))))
                   (t4 (spawn (lambda ()
                                (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                                (engine-batch-await! eng-a tk bc))))
                   (t5 (spawn (lambda ()
                                (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                                (engine-hotswap-plan! eng-a 2 1))))
                   (t6 (spawn (lambda ()
                                (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                                (let ((e-tmp (engine-create "cpu" mdl arena 2 16)))
                                  (when (or (not (engine-instance? e-tmp)) (engine-destroyed? e-tmp))
                                    (atomic-fxbox-fetch-add! err-b 1))
                                  (engine-destroy! e-tmp))))))
              (atomic-fxbox-set! go 1 (memory-order release))
              (for-each thread-join! (list t1 t2 t3 t4 t5 t6))
              (unless (and (fx= (engine-inflight-slots eng-a) 0)
                           (fx= (engine-inflight-slots eng-b) 0)
                           (%engine-conserved? eng-a)
                           (%engine-conserved? eng-b))
                (atomic-fxbox-fetch-add! err-b 1))
              (lp (fx+ r 1)))))
        (check (atomic-fxbox-ref err-b) => 0)
        (engine-destroy! eng-a)
        (engine-destroy! eng-b)
        (check (engine-plans-reclaimed eng-a) => (engine-plans-created eng-a))
        (check (engine-plans-reclaimed eng-b) => (engine-plans-created eng-b))
        (batch-ctx-destroy! bc)
        (model-destroy! mdl)
        (emmu-arena-destroy! arena)))

    (test-case "6-actor concurrent Metal PSO rollback-epoch fencing and capability bounds guards"
      (metal-rollback-psos!)
      (let ((viol-b (make-atomic-fxbox 0))
            (go     (make-atomic-fxbox 0)))
        (let ((workers
               (list
                 (spawn (lambda ()
                          (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                          (let lp ((i 0))
                            (when (fx< i 80)
                              (let ((ep (metal-pso-rollback-epoch)))
                                (metal-commit-certified-pso-for-epoch!
                                  "rmsnorm_f32" "f_a" "kernel void f_a(){}" 64 2 ep))
                              (lp (fx+ i 1))))))
                 (spawn (lambda ()
                          (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                          (let lp ((i 0))
                            (when (fx< i 80)
                              (let ((ep (metal-pso-rollback-epoch)))
                                (metal-commit-certified-pso-for-epoch!
                                  "gemm_q4_0" "f_b" "kernel void f_b(){}" 64 2 ep))
                              (lp (fx+ i 1))))))
                 (spawn (lambda ()
                          (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                          (let lp ((i 0))
                            (when (fx< i 40)
                              (metal-rollback-psos!)
                              (lp (fx+ i 1))))))
                 (spawn (lambda ()
                          (let w () (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0) (thread-yield!) (w)))
                          (let lp ((i 0))
                            (when (fx< i 120)
                              (let ((g (metal-pso-generation))
                                    (c (metal-promoted-pso-count)))
                                (when (or (fx< g 0) (fx< c 0) (and (fx= g 0) (fx> c 0)))
                                  (atomic-fxbox-fetch-add! viol-b 1)))
                              (lp (fx+ i 1)))))))))
          (atomic-fxbox-set! go 1 (memory-order release))
          (for-each thread-join! workers))
        (check (atomic-fxbox-ref viol-b) => 0)
        (metal-rollback-psos!)
        ;; Out-of-bounds capability calls MUST fail closed without deadlocking cap-mu!
        (let ((bad-ops (make-u32vector 32 0)))
          (u32vector-set! bad-ops 1 13) ;; nb=13 > 12 overflow!
          (u32vector-set! bad-ops 3 1) (u32vector-set! bad-ops 4 1) (u32vector-set! bad-ops 5 1)
          (u32vector-set! bad-ops 6 1) (u32vector-set! bad-ops 7 1) (u32vector-set! bad-ops 8 1)
          (check (mtl-cap-cb-dispatch-batch! bad-ops 1 1) => 0)
          (u32vector-set! bad-ops 1 1)
          (u32vector-set! bad-ops 2 11) ;; ns-c=11 > 10 overflow!
          (check (mtl-cap-cb-dispatch-batch! bad-ops 1 1) => 0)
          (check (mtl-cap-buf-xfer! 0 -1 (make-u8vector 4 0) 4 1) => -1)
          (check (mtl-cap-buf-xfer! 0 0 (make-u8vector 4 0) 0 1) => -1))))

    (test-case "8-actor concurrent BPE tokenizer double-destroy and cell-generation isolation stress"
      (let ((tmp-path (string-append "/tmp/kontinuum_tok_atomic_stress_"
                                     (number->string (inexact->exact (floor (* (real-time) 1000000.0))))
                                     ".json")))
        (unwind-protect
          (begin
            (%write-temp-hf-tokenizer! tmp-path)
            (let* ((t1 (tok-load tmp-path))
                   (t2 (tok-load tmp-path))
                   (go (make-atomic-fxbox 0)))
              (check (bpe-tokenizer? t1) => #t)
              (check (bpe-tokenizer? t2) => #t)
              (check (tok-cache-refcount tmp-path) => 2)
              ;; 8 actors concurrently call tok-destroy! on t1 -> MUST decrement refcount strictly ONCE (2 -> 1)!
              (let ((ts (let mk ((k 0) (acc '()))
                          (if (fx>= k 8)
                            acc
                            (mk (fx+ k 1)
                                (cons (spawn (lambda ()
                                               (let w ()
                                                 (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                                                   (thread-yield!) (w)))
                                               (tok-destroy! t1)))
                                      acc))))))
                (atomic-fxbox-set! go 1 (memory-order release))
                (for-each thread-join! ts))
              (check (tok-vocab-size t1) => 0)
              (check (tok-vocab-size t2) => 4)
              (check (tok-cache-refcount tmp-path) => 1)
              ;; Now destroy t2 -> cache refcount drops cleanly to 0 and evicts
              (tok-destroy! t2)
              (check (tok-cache-refcount tmp-path) => 0)
              ;; Reload new generation cell t3, re-destroy stale t1/t2 -> t3 cell MUST stay intact (rc == 1)!
              (let ((t3 (tok-load tmp-path)))
                (check (tok-cache-refcount tmp-path) => 1)
                (tok-destroy! t1)
                (tok-destroy! t2)
                (check (tok-cache-refcount tmp-path) => 1)
                (check (tok-vocab-size t3) => 4)
                (tok-destroy! t3)
                (check (tok-cache-refcount tmp-path) => 0))))
          (when (file-exists? tmp-path)
            (delete-file tmp-path)))))

    (verify-spec-in-test-suite! InferenceExecutionPolicyConvergenceSpec.)))
