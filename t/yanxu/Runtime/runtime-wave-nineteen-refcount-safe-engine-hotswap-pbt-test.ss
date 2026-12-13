;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-19 (Ceiling XXXVII, Defects M36a-M36e) Comprehensive Verification Suite:
;;; Refcount-Safe Pin-Once Execution-Engine Plan Hot-Swap, CAS-Once Async Ticket
;;; Lifecycle, Sticky Destroy-Fence, Zero-Lost-Update DAG/Bytecode Merge,
;;; Typed SRFI-230 Atomic Engine State, `defmethod/tracked` CLOS-MOP & Zero-`Any`
;;; Sealed Scope (`t/yanxu/Runtime/runtime-wave-nineteen-refcount-safe-engine-hotswap-pbt-test.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type validate element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/dtype-bridge
        :tao3k/kontinuum/runtime/inference-engine/plan-policy
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/types
        :tao3k/kontinuum/runtime/inference-engine/interface)

(export runtime-wave-nineteen-refcount-safe-engine-hotswap-pbt-test)

;; Helper: construct a valid 1-op Scheme plan bytecode `(words, digest)` for
;; `n-layers` with `req0 = 1` (`flags = 1` = 0-ULP exact, `li = 0xFFFF` per-iter).
(def (%make-valid-plan-bytecode-u32 (n-layers : :fixnum) (regime : :fixnum) (gen : :fixnum) (param0 : :fixnum))
  (let* ((oc 0)      ;; opcode 0 (RMSNorm)
         (sa 0)      ;; scratch src-a
         (sb #xFF)   ;; scratch none
         (ds 1)      ;; scratch dst (distinct from sa)
         (fl 1)      ;; bit 0 = 0-ULP exact
         (li #xFFFF) ;; per-iter layer
         (w0 (bitwise-ior oc (arithmetic-shift sa 16) (arithmetic-shift sb 24)))
         (w1 (bitwise-ior ds (arithmetic-shift fl 8)  (arithmetic-shift li 16)))
         (w2 param0)
         (w3 0)
         (words (u32vector w0 w1 w2 w3))
         (op    (make-plan-op oc sa sb ds fl li w2 w3))
         (probe (make-plan-program #x4B504C4E 1 1 n-layers regime gen 1 1 0 0 0 1 (vector op)))
         (dig   (plan-program-compute-digest probe)))
    (values words dig)))

;; Helper: construct a valid Scheme DAG descriptor with given generation.
(def (%make-valid-dag-args (gen : :fixnum))
  (let* ((d0  (dag-desc-default 1))
         (fl  (dag-desc-flags d0))
         (cg  (dag-desc-cpu-gqa-min-ops d0))
         (cm  (dag-desc-cpu-mla-min-ops d0))
         (cs  (dag-desc-cpu-ssm-min-ops d0))
         (m4b (dag-desc-metal-moe-4sg-min-batch d0))
         (m4d (dag-desc-metal-moe-4sg-min-dim d0))
         (mrb (dag-desc-metal-moe-rms-min-batch d0))
         (swb (dag-desc-metal-fused-swiglu-max-b d0))
         (mpb (dag-desc-metal-multi-proj-max-b d0))
         (cgb (dag-desc-cuda-graph-max-batch d0))
         (d1  (dag-desc-make 1 fl cg cm cs m4b m4d mrb swb mpb cgb gen))
         (dig (dag-desc-compute-digest d1)))
    (list dig fl cg cm cs m4b m4d mrb swb mpb cgb gen)))

(def (%assert-three-way-conservation eng)
  (let* ((active  (if (and (not (engine-destroyed? eng))
                           (fx> (engine-active-plan-id eng) 0))
                    1 0))
         (retired (engine-retired-pinned-plans eng))
         (created (engine-plans-created eng))
         (recl    (engine-plans-reclaimed eng)))
    (and (fx>= retired 0)
         (fx>= (engine-inflight-slots eng) 0)
         (fx= created (fx+ active retired recl)))))

;; Declarative `Std.Testing` PBT, O-const complexity & hot microbench spec.
(define-algorithm-spec RefcountSafeEngineLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: CpuExecutionEngineProto.)
  (feature: 'execution-engine)
  (properties
    ;; M36a + M36b + M36c: 120 randomized lifecycle sequences verify exact 3-way
    ;; plan conservation, zero premature reclamation while pinned, idempotent
    ;; competing awaits, and strict zero-leak reclamation after destroy + drain!
    (property "three-way-plan-conservation-and-zero-leak-after-drain" (spec)
      (trials: 120)
      (seed: 20261209)
      ((n-ops   (gen-fixnum-range 6 24))
       (seed-op (gen-fixnum-range 1 999)))
      (let* ((arena   (emmu-arena-create 8 4096))
             (mdl     (model-create 1 16 2 2 32 32 16 42))
             (eng     (engine-create "cpu" mdl arena 4 32))
             (bc      (batch-ctx-create mdl 4 32))
             (tickets '())
             (ok?     #t))
        (batch-reset! bc)
        (let lp ((i 0) (st seed-op))
          (when (and ok? (fx< i n-ops))
            (let ((act (fxmodulo (fx+ st (fx* i 13)) 5)))
              (cond
                ;; 0: Submit async ticket (pins active plan atomically)
                ((fx= act 0)
                 (let ((tk (engine-batch-submit-async! eng bc 1 0)))
                   (when (exec-ticket? tk)
                     (let ((p (exec-ticket-plan-ref tk)))
                       (when (or (exec-plan-reclaimed? p)
                                 (fx< (atomic-fxbox-ref (exec-plan-refcount-box p)) 1))
                         (set! ok? #f)))
                     (set! tickets (cons tk tickets)))))
                ;; 1: Hot-swap plan while tickets may be in-flight
                ((fx= act 1)
                 (engine-hotswap-plan! eng 2 1))
                ;; 2: Await oldest ticket TWICE (CAS-once idempotence check!)
                ((and (fx= act 2) (pair? tickets))
                 (let ((tk (car tickets)))
                   (set! tickets (cdr tickets))
                   (let ((r1 (engine-batch-await! eng tk bc))
                         (r2 (engine-batch-await! eng tk bc)))
                     (unless (and (fx>= r1 0) (fx= r1 r2))
                       (set! ok? #f)))))
                ;; 3: Sync pinned batch exec
                ((fx= act 3)
                 (let ((r (engine-batch-exec! eng bc 1 0)))
                   (unless (fx>= r 0) (set! ok? #f))))
                ;; 4: Atomic DAG install preserving bytecode
                (else
                 (let ((dargs (%make-valid-dag-args (fx+ i 2))))
                   (apply engine-install-scheme-dag! eng 2 1 dargs))))
              (unless (%assert-three-way-conservation eng)
                (set! ok? #f))
              ;; Every unawaited ticket's pinned plan MUST still be unreclaimed!
              (for-each
                (lambda (tk)
                  (let ((p (exec-ticket-plan-ref tk)))
                    (when (or (exec-plan-reclaimed? p)
                              (fx< (atomic-fxbox-ref (exec-plan-refcount-box p)) 1))
                      (set! ok? #f))))
                tickets)
              (lp (fx+ i 1) (fxand (fx+ (fx* st 17) 3) #xFFFFF)))))
        ;; Destroy engine while remaining tickets are still in-flight!
        (engine-destroy! eng)
        (unless (and (engine-destroyed? eng)
                     (not (engine-contract-admissible? eng '()))
                     (fx= (engine-hotswap-plan! eng 2 1) 0)
                     (eq? (engine-batch-submit-async! eng bc 1 0) #f)
                     (fx= (engine-batch-exec! eng bc 1 0) -1)
                     (%assert-three-way-conservation eng))
          (set! ok? #f))
        ;; Drain all remaining tickets (awaiting each TWICE) -> 100% reclaimed!
        (for-each
          (lambda (tk)
            (engine-batch-await! eng tk bc)
            (engine-batch-await! eng tk bc))
          tickets)
        ;; Second idempotent destroy must remain a no-op
        (engine-destroy! eng)
        (let ((final-ok?
                (and ok?
                     (fx= (engine-inflight-slots eng) 0)
                     (fx= (engine-retired-pinned-plans eng) 0)
                     (fx= (engine-plans-reclaimed eng) (engine-plans-created eng))
                     (%assert-three-way-conservation eng))))
          (batch-ctx-destroy! bc)
          (model-destroy! mdl)
          (emmu-arena-destroy! arena)
          final-ok?))))

  (complexity
    ;; M36d: Wait-free SRFI-230 atomic engine lifecycle queries remain O(1)
    ;; regardless of how many plan hot-swap generations have occurred!
    (complexity-law "wait-free-atomic-engine-queries-const-time" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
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
        (fx+ (engine-plans-created eng)
             (engine-plans-reclaimed eng)
             (engine-inflight-slots eng)
             (if (engine-destroyed? eng) 1 0)))))

  (benchmarks
    (benchmark "pin-once-plan-acquire-release-and-atomic-stats-hot" (spec)
      (iters: 3000)
      (warmup: 300)
      (samples: 5)
      (max-us-per-op: 15.0)
      (setup: ()
        (let* ((arena (emmu-arena-create 4 4096))
               (mdl   (model-create 1 16 2 2 32 32 16 42))
               (eng   (engine-create "cpu" mdl arena 4 32)))
          eng))
      (op: (eng)
        (engine-with-pinned-plan!
          eng
          (lambda (p)
            (fx+ (exec-plan-plan-id p)
                 (engine-plans-created eng)
                 (engine-plans-reclaimed eng))))))))

(def runtime-wave-nineteen-refcount-safe-engine-hotswap-pbt-test
  (test-suite "Wave-19 Ceiling XXXVII: Refcount-Safe Engine Hotswap, CAS-Once Tickets & Atomic State"

    (test-case "M36e: Zero-Any sealed InferenceEngineScopeType & defmethod/tracked CLOS-MOP"
      (validate InferenceEngineScopeType (.@ InferenceEngine core exports))
      (check (element? ExecutionEngineProtoRecord ExecutionEngineProto.) => #t)
      (check (element? ExecutionEngineProtoRecord CpuExecutionEngineProto.) => #t)
      (check (element? ExecutionEngineProtoRecord MetalExecutionEngineProto.) => #t)
      (let ((caps (engine-capabilities CpuExecutionEngineProto.)))
        (check (and (memq 'pin-once-cas-ticket-lifecycle caps)
                    (memq 'refcounted-plan-hotswap caps)
                    (memq 'fanout-cpu-evaluator caps) #t)
               => #t))
      (check (fx> (clos-current-epoch 'engine-contract-admissible?) 0) => #t)
      (check (fx> (clos-current-epoch 'engine-capabilities) 0) => #t)
      (check (fx> (clos-current-epoch 'engine-specialize) 0) => #t))

    (test-case "M36a+M36c: Sticky destroy fence & post-destroy zombie resurrection blocked"
      (let* ((arena (emmu-arena-create 8 4096))
             (mdl   (model-create 1 16 2 2 32 32 16 42))
             (eng   (engine-create "cpu" mdl arena 4 32))
             (bc    (batch-ctx-create mdl 4 32)))
        (batch-reset! bc)
        (check (engine-destroyed? eng) => #f)
        (check (engine-plans-created eng) => 1)
        (check (engine-plans-reclaimed eng) => 0)
        ;; Submit ticket pinning plan #1, then destroy engine!
        (let* ((tk (engine-batch-submit-async! eng bc 1 0))
               (p1 (exec-ticket-plan-ref tk)))
          (check (exec-ticket? tk) => #t)
          (check (engine-inflight-slots eng) => 1)
          (check (atomic-fxbox-ref (exec-plan-refcount-box p1)) => 2)
          (engine-destroy! eng)
          (check (engine-destroyed? eng) => #t)
          (check (engine-contract-admissible? eng '()) => #f)
          (check (engine-active-plan-id eng) => 0)
          (check (engine-active-plan-refcount eng) => 0)
          ;; Plan #1 MUST STILL BE ALIVE (rc=1, not reclaimed) while ticket is unawaited!
          (check (exec-plan-reclaimed? p1) => #f)
          (check (atomic-fxbox-ref (exec-plan-refcount-box p1)) => 1)
          (check (engine-retired-pinned-plans eng) => 1)
          ;; Post-destroy mutation/exec attempts MUST fail closed!
          (check (engine-hotswap-plan! eng 2 1) => 0)
          (check (apply engine-install-scheme-dag! eng 2 1 (%make-valid-dag-args 9)) => 0)
          (let-values (((words dig) (%make-valid-plan-bytecode-u32 1 2 9 77)))
            (check (engine-install-plan-bytecode-u32! eng 2 1 words 1 1 9 0 dig) => 0))
          (check (engine-batch-exec! eng bc 1 0) => -1)
          (check (engine-batch-submit-async! eng bc 1 0) => #f)
          (check (engine-with-pinned-plan! eng (lambda (_p) 'live) 'destroyed-fallback) => 'destroyed-fallback)
          ;; Second destroy is strictly idempotent
          (engine-destroy! eng)
          (check (atomic-fxbox-ref (exec-plan-refcount-box p1)) => 1)
          ;; Now await ticket twice -> plan #1 reclaims strictly ONCE!
          (check (engine-batch-await! eng tk bc) => 0)
          (check (engine-batch-await! eng tk bc) => 0)
          (check (exec-plan-reclaimed? p1) => #t)
          (check (atomic-fxbox-ref (exec-plan-refcount-box p1)) => 0)
          (check (engine-inflight-slots eng) => 0)
          (check (engine-retired-pinned-plans eng) => 0)
          (check (engine-plans-reclaimed eng) => (engine-plans-created eng)))
        (batch-ctx-destroy! bc)
        (model-destroy! mdl)
        (emmu-arena-destroy! arena)))

    (test-case "M36b+M36c+M36d: Actor-Fanout competing double-await, concurrent DAG+bytecode swap & atomic counters"
      (let* ((arena (emmu-arena-create 16 4096))
             (mdl   (model-create 1 16 2 2 32 32 16 42))
             (eng   (engine-create "cpu" mdl arena 4 32))
             (uaf-b (make-atomic-fxbox 0))
             (neg-b (make-atomic-fxbox 0)))
        ;; Part A: 4 competing Actors race to await the SAME ticket across 120 rounds!
        (let ((bc0 (batch-ctx-create mdl 4 32)))
          (batch-reset! bc0)
          (let lp ((r 0))
            (when (fx< r 120)
              (let* ((tk (engine-batch-submit-async! eng bc0 1 0))
                     (go (make-atomic-fxbox 0))
                     (ts (let mk ((k 0) (acc '()))
                           (if (fx>= k 4)
                             acc
                             (mk (fx+ k 1)
                                 (cons (spawn
                                         (lambda ()
                                           (let wait ()
                                             (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                                               (thread-yield!)
                                               (wait)))
                                           (engine-batch-await! eng tk bc0)
                                           (when (fx< (engine-inflight-slots eng) 0)
                                             (atomic-fxbox-fetch-add! neg-b 1 (memory-order relaxed)))))
                                       acc))))))
                (atomic-fxbox-set! go 1 (memory-order release))
                (for-each thread-join! ts)
                (when (not (fx= (engine-inflight-slots eng) 0))
                  (atomic-fxbox-fetch-add! neg-b 1 (memory-order relaxed)))
                (lp (fx+ r 1)))))
          (batch-ctx-destroy! bc0))
        (check (atomic-fxbox-ref neg-b) => 0)
        (check (engine-inflight-slots eng) => 0)

        ;; Part B: Concurrent DAG installer vs Bytecode installer vs 2 Submit/Await Actors!
        (let* ((go (make-atomic-fxbox 0))
               (dag-args (%make-valid-dag-args 77))
               (t-dag
                (spawn
                  (lambda ()
                    (let wait ()
                      (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                        (thread-yield!)
                        (wait)))
                    (let lp ((i 0))
                      (when (fx< i 60)
                        (apply engine-install-scheme-dag! eng 2 1 dag-args)
                        (lp (fx+ i 1)))))))
               (t-bc
                (spawn
                  (lambda ()
                    (let wait ()
                      (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                        (thread-yield!)
                        (wait)))
                    (let-values (((words dig) (%make-valid-plan-bytecode-u32 1 2 88 999)))
                      (let lp ((i 0))
                        (when (fx< i 60)
                          (engine-install-plan-bytecode-u32! eng 2 1 words 1 1 88 0 dig)
                          (lp (fx+ i 1))))))))
               (mk-worker
                (lambda ()
                  (spawn
                    (lambda ()
                      (let ((bc (batch-ctx-create mdl 4 32)))
                        (batch-reset! bc)
                        (let wait ()
                          (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                            (thread-yield!)
                            (wait)))
                        (let lp ((i 0))
                          (when (fx< i 80)
                            (let ((tk (engine-batch-submit-async! eng bc 1 0)))
                              (when (exec-ticket? tk)
                                (let ((p (exec-ticket-plan-ref tk)))
                                  (when (or (exec-plan-reclaimed? p)
                                            (fx< (atomic-fxbox-ref (exec-plan-refcount-box p)) 1))
                                    (atomic-fxbox-fetch-add! uaf-b 1 (memory-order relaxed))))
                                (engine-batch-await! eng tk bc)))
                            (lp (fx+ i 1))))
                        (batch-ctx-destroy! bc))))))
               (w1 (mk-worker))
               (w2 (mk-worker)))
          (atomic-fxbox-set! go 1 (memory-order release))
          (thread-join! t-dag)
          (thread-join! t-bc)
          (thread-join! w1)
          (thread-join! w2))

        ;; Zero UAF, BOTH DAG (gen=77) AND Bytecode (op-count=1, digest>0) preserved (0 lost updates!),
        ;; exact GPU cmd count = 120 + 80 + 80 = 280!
        (check (atomic-fxbox-ref uaf-b) => 0)
        (check (engine-active-dag-generation eng) => 77)
        (check (engine-active-plan-op-count eng) => 1)
        (check (> (engine-active-plan-digest eng) 0) => #t)
        (check (engine-gpu-cmd-count eng) => 280)
        (check (%assert-three-way-conservation eng) => #t)
        (engine-destroy! eng)
        (check (engine-inflight-slots eng) => 0)
        (check (engine-retired-pinned-plans eng) => 0)
        (check (engine-plans-reclaimed eng) => (engine-plans-created eng))
        (model-destroy! mdl)
        (emmu-arena-destroy! arena)))

    (test-case "Fused submit/inflight & in-gate retired-plan release keep conservation exact under concurrent destroy"
      (let* ((arena (emmu-arena-create 8 4096))
             (mdl   (model-create 1 16 2 2 32 32 16 42))
             (eng   (engine-create "cpu" mdl arena 4 32))
             (go    (make-atomic-fxbox 0))
             (done  (make-atomic-fxbox 0))
             (viol  (make-atomic-fxbox 0)))
        (let ((t-swap
               (spawn
                 (lambda ()
                   (let wait ()
                     (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                       (thread-yield!) (wait)))
                   (let lp ((i 0))
                     (when (fx< i 80)
                       (engine-hotswap-plan! eng 2 1)
                       (lp (fx+ i 1)))))))
              (t-sub
               (spawn
                 (lambda ()
                   (let ((bc (batch-ctx-create mdl 4 32)))
                     (batch-reset! bc)
                     (let wait ()
                       (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                         (thread-yield!) (wait)))
                     (let lp ((i 0))
                       (when (fx< i 80)
                         (let ((tk (engine-batch-submit-async! eng bc 1 0)))
                           (when (exec-ticket? tk)
                             (engine-batch-await! eng tk bc)))
                         (lp (fx+ i 1))))
                     (batch-ctx-destroy! bc)))))
              (t-obs
               (spawn
                 (lambda ()
                   (let wait ()
                     (when (fx= (atomic-fxbox-ref go (memory-order acquire)) 0)
                       (thread-yield!) (wait)))
                   (let lp ()
                     (when (fx= (atomic-fxbox-ref done (memory-order acquire)) 0)
                       (let* ((des? (engine-destroyed? eng))
                              (inf  (engine-inflight-slots eng))
                              (ret  (engine-retired-pinned-plans eng)))
                         (when (or (fx< inf 0)
                                   (fx< ret 0)
                                   (and des? (fx= inf 0)
                                        (not (fx= (engine-plans-reclaimed eng)
                                                  (engine-plans-created eng)))))
                           (atomic-fxbox-fetch-add! viol 1 (memory-order relaxed))))
                       (thread-yield!)
                       (lp)))))))
          (atomic-fxbox-set! go 1 (memory-order release))
          (thread-join! t-swap)
          (thread-join! t-sub)
          (engine-destroy! eng)
          (atomic-fxbox-set! done 1 (memory-order release))
          (thread-join! t-obs))
        (check (atomic-fxbox-ref viol) => 0)
        (check (engine-destroyed? eng) => #t)
        (check (engine-inflight-slots eng) => 0)
        (check (engine-retired-pinned-plans eng) => 0)
        (check (engine-plans-reclaimed eng) => (engine-plans-created eng))
        (model-destroy! mdl)
        (emmu-arena-destroy! arena)))

    (verify-spec-in-test-suite! RefcountSafeEngineLifecycleSpec.)))
