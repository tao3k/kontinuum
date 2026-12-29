;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XV (ADR-0066): SRFI-226 Algebraic Effect Handlers & Zero-If-Else
;;; Control-Flow Verification Suite.
;;;
;;; Verifies:
;;;   1. Nested `with-effect-handlers` composition & transparent outer delegation.
;;;   2. Strict one-shot CAS guard (`resume-effect-k!` rejects double-resume with
;;;      `'already-settled`; `abort-effect-k!` permanently blocks late resume).
;;;   3. Declarative `'exec-batch` handler switching (`rolling-sliced` vs `sync`)
;;;      on real Apple Metal + CPU with literal 0-ULP FNV-64 parity.
;;;   4. Zero-`if/else` `run-cooperative-hot-cold-wave!` interleaving + 92%
;;;      hard-watermark preemption powered purely by algebraic effect handlers.

(import
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm-spec
        :std/sync/atomic)

(export algebraic-effect-continuation-test)

(def algebraic-effect-continuation-test
  (test-suite "Stage XV (ADR-0066): SRFI-226 Algebraic Effect Handlers & Zero-If-Else Dispatch"

    (test-case "1. Nested handler composition, outer delegation & strict one-shot CAS guard"
      (reset-effect-handler-metrics!)
      (let* ((captured-k #f)
             (outer-ht
             (make-effect-handler-table
               (cons 'outer-mul
                     (lambda (x ek)
                       (resume-effect-k! ek (* x 10))))))
            (inner-ht
             (make-effect-handler-table
               (cons 'inner-add
                     (lambda (x ek)
                       (set! captured-k ek)
                       (resume-effect-k! ek (+ x 3)))))))
        (let ((res
               (with-effect-handlers outer-ht
                 (lambda ()
                   (with-effect-handlers inner-ht
                     (lambda ()
                       (let* ((a (perform! 'inner-add 4))   ;; 7
                              (b (perform! 'outer-mul a)))  ;; 70 (delegated to outer!)
                         (+ b 1))))))))
          (check res => 71)
          ;; Double-resume on already-settled continuation MUST fail closed!
          (check (effect-continuation-state captured-k) => +EFFECT-K-RESUMED+)
          (check (resume-effect-k! captured-k 999) => 'already-settled)
          (check (abort-effect-k! captured-k) => #f)))

      ;; Abort prevents late resumption
      (let ((parked #f))
        (let ((out
               (with-effect-handlers
                 (make-effect-handler-table
                   (cons 'park
                         (lambda (tag ek)
                           (set! parked ek)
                           (list 'aborted tag))))
                 (lambda ()
                   (+ 1 (perform! 'park 'mem-hard))))))
          (check out => '(aborted mem-hard))
          (check (effect-continuation-state parked) => +EFFECT-K-PENDING+)
          (check (abort-effect-k! parked) => #t)
          (check (abort-effect-k! parked) => #f)
          (check (resume-effect-k! parked 42) => 'already-settled)))

      (let ((em (effect-handler-metrics)))
        (check (>= (hash-get em "prompts_installed") 3) => #t)
        (check (>= (hash-get em "effect_dispatches") 3) => #t)
        (check (>= (hash-get em "double_resume_rejected") 2) => #t)))

    (test-case "2. Declarative 'exec-batch effect handler & cooperative hot-cold wave (0-ULP)"
      (actor-exec-reset!)
      (reset-memory-governor!)
      (reset-layer-slice-continuation-metrics!)
      (let* ((m (c-kont-model-create 4 64 4 2 128 64 8 15065))
             (a (emmu-arena-create 64 (c-kont-model-kv-block-bytes m)))
             (eng (c-kont-engine-create "metal" m a 8 64))
             (bc-u (c-kont-batch-ctx-create m 8 64))
             (bc-s (c-kont-batch-ctx-create m 8 64))
             (bc-h (c-kont-batch-ctx-create m 8 64))
             (sq-u (emmu-seq-create a 8))
             (sq-s (emmu-seq-create a 8))
             (sq-h (emmu-seq-create a 8))
             (sched (create-kont-actor-scheduler 'stage15-coop)))
        (dynamic-wind
          void
          (lambda ()
            (emmu-seq-append-new-block! sq-u)
            (emmu-seq-append-new-block! sq-s)
            (emmu-seq-append-new-block! sq-h)
            (c-kont-batch-reset bc-u)
            (c-kont-batch-push-unmasked bc-u sq-u 0 7)
            (c-kont-batch-reset bc-s)
            (c-kont-batch-push-unmasked bc-s sq-s 0 7)

            ;; Unsliced via declarative `'exec-batch` effect handler
            (check (perform-wave-exec! m eng bc-u 1 1 'decode #f) => 1)
            (let ((ref-tok (c-kont-batch-result-token bc-u 0))
                  (ref-fnv (c-kont-engine-batch-logits-fnv64 eng 0)))
              ;; Enable rolling cold layers -> same `perform-wave-exec!` call switches
              ;; transparently to SRFI-226 rolling layer-slice effect handler!
              (apply-memory-envelope-policy!
                (make-memory-envelope-desc 'stage15-slice-2 4608 80 92 98 150 #t 2))
              (check (perform-wave-exec! m eng bc-s 1 1 'decode #f) => 1)
              (check (c-kont-batch-result-token bc-s 0) => ref-tok)
              (check (c-kont-engine-batch-logits-fnv64 eng 0) => ref-fnv)

              ;; Cooperative hot-cold interleaving + 92% hard-watermark preemption
              ;; powered purely by algebraic effect handlers (zero `cond` trampoline!)
              (let ((pbox (make-atomic-box 2))
                    (hot-fn
                     (lambda ()
                       (c-kont-batch-reset bc-h)
                       (c-kont-batch-push-unmasked bc-h sq-h 0 11)
                       (c-kont-engine-batch-exec eng bc-h 1 1))))
                (c-kont-batch-reset bc-s)
                (c-kont-batch-push-unmasked bc-s sq-s 1 13)
                (let-values (((cold-ran hot-outs interleaves preempts)
                              (run-cooperative-hot-cold-wave!
                                sched eng bc-s 4 '(2) (list hot-fn) pbox 1)))
                  (check cold-ran => 1)
                  (check hot-outs => '(1))
                  (check interleaves => 1)
                  (check preempts => 1)
                  (check (atomic-box-ref pbox) => 0)))))
          (lambda ()
            (reset-memory-governor!)
            (emmu-seq-release-all! sq-u)
            (emmu-seq-release-all! sq-s)
            (emmu-seq-release-all! sq-h)
            (check (emmu-arena-live-blocks a) => 0)
            (c-kont-batch-ctx-destroy bc-u)
            (c-kont-batch-ctx-destroy bc-s)
            (c-kont-batch-ctx-destroy bc-h)
            (c-kont-engine-destroy eng)
            (emmu-arena-destroy! a)
            (c-kont-model-destroy m)
            (actor-exec-shutdown!)))))

    (test-case "4. Stage XV-2: Unified checkpoint prompt & Continuation-VM fork effect convergence"
      (reset-effect-handler-metrics!)
      ;; 4a. Unified checkpoint prompt: normal return + `'checkpoint-abort` + transparent outer delegation
      (let* ((m (c-kont-model-create-hybrid-ssm 4 128 4 2 1 4 32 32 4 "SSSA" 4 2 96 64 128 4 4242))
             (a (emmu-arena-create 16 (c-kont-model-kv-block-bytes m)))
             (sq (emmu-seq-create a 8))
             (ckpt (capture-unified-checkpoint!
                     branch-id: "stage15-ckpt"
                     incarnation: 1
                     generation: 0
                     source-seq: sq
                     state-kind: 'ssm-snapshot
                     cut-policy: 'replay
                     materialized-kv-pos: 0
                     pending-input-tok: 1
                     prefix-ids: '(1)
                     prefix-text: "a"
                     dfa-state: 0
                     producer-digest: "stage15-test")))
        (dynamic-wind
          void
          (lambda ()
            ;; Normal return inside checkpoint prompt with outer effect delegation
            (let ((outer-ht (make-effect-handler-table
                              (cons 'audit-tag
                                    (lambda (x ek) (resume-effect-k! ek (list 'tagged x)))))))
              (let ((norm-res
                     (with-effect-handlers outer-ht
                       (lambda ()
                         (with-unified-checkpoint-prompt ckpt
                           (lambda () (perform! 'audit-tag 42))
                           (lambda (_p) 'unexpected-abort)))
                       'stage15-outer-audit)))
                (check norm-res => '(tagged 42))))
            ;; Abort path via `abort-unified-checkpoint-prompt` -> `'checkpoint-abort`
            (let ((abort-res
                   (with-unified-checkpoint-prompt ckpt
                     (lambda ()
                       (abort-unified-checkpoint-prompt ckpt '(dfa-dead 7))
                       'unreachable)
                     (lambda (payload)
                       (cons 'caught payload)))))
              (check abort-res => '(caught dfa-dead 7)))
            ;; 4b. `vm-continuation-fork-plan` uses `'vm-uncertainty-fork` algebraic effect
            (let ((pl-no-fork (vm-continuation-fork-plan
                                1 5 -0.1 (s32vector 10 11 12) (f64vector -0.1 -0.5 -0.9) 3 0))
                  (pl-fork    (vm-continuation-fork-plan
                                4 7 -0.4 (s32vector 7 10 11 12) (f64vector -0.4 -0.2 -0.3 -0.5) 4 0)))
              (check (map car pl-no-fork) => '(5))
              (check (map car pl-fork) => '(7 10 11 12))
              (let ((em (effect-handler-metrics)))
                (check (>= (hash-ref em "effect_dispatches") 3) => #t)
                (check (>= (hash-ref em "effect_resumes") 1) => #t)
                (check (>= (hash-ref em "effect_aborts") 2) => #t))))
          (lambda ()
            (release-unified-checkpoint! ckpt)
            (emmu-seq-release-all! sq)
            (check (emmu-arena-live-blocks a) => 0)
            (emmu-arena-destroy! a)
            (c-kont-model-destroy m)))))))
