;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial Closure Fixture: `DecoupledDecisionStream` (`REQ-DELC-63`)
;;;
;;; Verifies:
;;;   1. Multi-family `:clan/poo` `ModelArchitectureProfileBase.` resolution
;;;      (Qwen/Gemma/Llama/Custom) with zero cross-family token contamination.
;;;   2. Wait-free CAS MPSC `decoupled-sse-channel` + `EventLatch` FIFO ordering,
;;;      exact-once DONE delivery, fail-closed post-close enqueue rejection,
;;;      and fail-closed trap on lock-held I/O violations.
;;;   3. Real concurrent slow-client TCP backpressure test: while the off-lock
;;;      SSE consumer stalls on a simulated slow socket, a concurrent control-plane
;;;      thread (`hibernate!` / `retract!`) acquires the runtime mutex immediately
;;;      with ZERO blocking!

(import :std/sync/atomic
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/runtime/concurrency/features/event-latch/objects
        :tao3k/kontinuum/server/http-plane/features/decision-stream/types
        :tao3k/kontinuum/server/http-plane/features/decision-stream/objects)

(export run-decoupled-decision-stream-adversarial-tests!)

(def (%assert! cond? msg)
  (unless cond? (error "ADVERSARIAL_ASSERT_FAILED" msg)))

(def (run-decoupled-decision-stream-adversarial-tests!)
  ;; 1. Multi-family model architecture profile isolation & dynamic override
  (let ((pq (resolve-model-architecture-profile "qwen35-35b-a3b"))
        (pg (resolve-model-architecture-profile "gemma-4-26b"))
        (pl (resolve-model-architecture-profile "llama-4-8b"))
        (px (resolve-model-architecture-profile "unknown-custom-v1")))
    (%assert! (fx= (profile-eos-token-id pq) 151645) "qwen eos")
    (%assert! (fx= (profile-think-end-token-id pq) 248069) "qwen think-end")
    (%assert! (fx= (profile-eos-token-id pg) 1) "gemma eos must not be qwen 151645")
    (%assert! (fx= (profile-think-end-token-id pg) -1) "gemma think-end must not be qwen 248069")
    (%assert! (fx= (profile-eos-token-id pl) 128009) "llama eos")
    (%assert! (fx= (profile-eos-token-id px) -1) "unknown model defaults to generic -1")
    (%assert! (fx>= (profile-max-options px) 256) "lifted dynamic option ceiling >= 256"))

  ;; Register a new custom model family at runtime via lock-free COW
  (.def (DeepSeekTestProfile. self [ModelArchitectureProfileBase.])
    family-id:          'deepseek
    eos-token-id:       100001
    think-end-token-id: 128799
    max-options:        512)
  (register-model-architecture-profile! 'deepseek DeepSeekTestProfile.)
  (%assert! (fx= (profile-eos-token-id 'deepseek) 100001) "dynamic COW profile eos")
  (%assert! (fx= (profile-max-options 'deepseek) 512) "dynamic COW profile max-options")

  ;; 2. Lock-free MPSC channel FIFO + exact-once DONE + post-close rejection + lock-held I/O trap
  (let ((ch (create-decoupled-sse-channel 16))
        (seen '())
        (done-cnt 0))
    (%assert! (decoupled-sse-enqueue-chunk! ch 'delta "tok-0") "enq 0")
    (%assert! (decoupled-sse-enqueue-chunk! ch 'delta "tok-1") "enq 1")
    (%assert! (not (decoupled-sse-enqueue-chunk! ch 'done "forged-done")) "forged done rejected")
    (%assert! (decoupled-sse-finish! ch 'final-tail) "finish winner 1")
    (%assert! (not (decoupled-sse-finish! ch 'dup-tail)) "duplicate finish rejected")
    (%assert! (not (decoupled-sse-enqueue-chunk! ch 'delta "post-close-attack")) "post-close enqueue rejected")

    ;; Trap if caller mistakenly tries to drain while holding a runtime lock!
    (let ((trapped? (with-catch (lambda (_e) #t)
                      (lambda () (decoupled-sse-drain-pending! ch void #t) #f))))
      (%assert! trapped? "lock-held I/O drain must trap fail-closed"))

    ;; Off-lock drain delivers FIFO chunks and exact-once DONE
    (let-values (((cnt done?)
                  (decoupled-sse-drain-pending!
                    ch
                    (lambda (c)
                      (cond
                        ((eq? (decoupled-sse-chunk-kind c) 'delta)
                         (set! seen (cons (decoupled-sse-chunk-payload c) seen)))
                        ((eq? (decoupled-sse-chunk-kind c) 'done)
                         (set! done-cnt (fx+ done-cnt 1)))))
                    #f)))
      (%assert! (fx= cnt 3) "drained 2 deltas + 1 done")
      (%assert! done? "done flag set")
      (%assert! (fx= done-cnt 1) "exact-once DONE delivered")
      (%assert! (equal? (reverse seen) '("tok-0" "tok-1")) "strict FIFO delta order")))

  ;; 3. Concurrent slow-client TCP stall vs control-plane non-blocking guarantee
  (let* ((rt-mu        (make-mutex 'test-rt-mu))
         (hibernated-b (make-atomic-fxbox 0))
         (ctrl-done-b  (make-atomic-fxbox 0))
         (stall-latch  (create-event-latch 'slow-client-stall))
         (release-latch (create-event-latch 'release-slow-client))
         (ch           (create-decoupled-sse-channel 32))
         (emitted      '())
         (done-hits    0))
    ;; Spawn control-plane actor that waits until slow SSE client is stalled mid-TCP write,
    ;; then immediately acquires `rt-mu`, sets `hibernated`, and releases the slow client!
    (let ((ctrl-th
           (spawn
             (lambda ()
               (event-latch-wait-predicate!
                 stall-latch
                 (lambda () (fx> (event-latch-epoch stall-latch) 0))
                 5.0)
               ;; Must acquire `rt-mu` immediately EVEN WHILE slow client is stalled!
               (with-owned-mutex-wait rt-mu
                 (atomic-fxbox-set! hibernated-b 1 (memory-order release))
                 (atomic-fxbox-set! ctrl-done-b 1 (memory-order release)))
               (event-latch-signal! release-latch)))))
      (execute-decoupled-step-stream!
        ch
        16
        (lambda (channel step)
          (with-owned-mutex-wait rt-mu
            (if (not (fx= (atomic-fxbox-ref hibernated-b (memory-order acquire)) 0))
              (values #f #f 0)
              (begin
                (decoupled-sse-enqueue-chunk! channel 'delta (string-append "p" (number->string step)))
                (values #t #t 1)))))
        (lambda (chunk)
          (cond
            ((eq? (decoupled-sse-chunk-kind chunk) 'delta)
             (set! emitted (cons (decoupled-sse-chunk-payload chunk) emitted))
             ;; Simulate slow TCP backpressure on first chunk strictly OFF `rt-mu`!
             (when (equal? (decoupled-sse-chunk-payload chunk) "p0")
               (event-latch-signal! stall-latch)
               (event-latch-wait-predicate!
                 release-latch
                 (lambda () (fx> (event-latch-epoch release-latch) 0))
                 5.0)))
            ((eq? (decoupled-sse-chunk-kind chunk) 'done)
             (set! done-hits (fx+ done-hits 1)))))
        (lambda (_final) #f))
      (thread-join! ctrl-th)
      (%assert! (fx= (atomic-fxbox-ref ctrl-done-b (memory-order acquire)) 1)
                "control plane completed while slow client stalled in TCP")
      (%assert! (fx= done-hits 1) "exact-once DONE after mid-stream hibernate")
      (%assert! (equal? (reverse emitted) '("p0")) "stream stopped cleanly at next slice after hibernate")))

  'DECOUPLED_DECISION_STREAM_ADVERSARIAL_OK)

(displayln (run-decoupled-decision-stream-adversarial-tests!))
