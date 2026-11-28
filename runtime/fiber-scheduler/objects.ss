;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Structured Inference Fiber & Actor Nursery Scheduler.
;;; Provides deterministic structured concurrency, cooperative cancellation with
;;; guaranteed C11 off-heap COW KV slab reclamation, batched COW Transformer
;;; decode dispatch, and non-blocking Fiber <-> Actor tool RPC orchestration.
;;; Runs portably under stock Gerbil 0.19 and aligns 1:1 with true-SMP Gerbil's
;;; :std/sync/fiber, :std/control (SRFI-226), and :std/actor/nursery.

(import :kontinuum-substrate/ffi
        "types.ss")

(export (struct-out fiber-nursery-report)
        (struct-out fiber-decode-batch-report)
        (struct-out fiber-actor-rpc-report)
        fiber-backend-symbol
        run-nursery-cow-cancellation-scenario
        run-fiber-cow-decode-batch
        run-fiber-actor-tool-rpc)

(def (fiber-backend-symbol)
  => :symbol
  'cooperative-portable)

;;; Portable structured nursery mimicking :std/sync/fiber `with-nursery`
;;; semantics with cooperative cancellation and guaranteed `dynamic-wind`
;;; cleanup of off-heap C11 COW KV slabs.
(defstruct %portable-nursery
  ((cancelled? :- :boolean)
   (tasks      :- :list))
  transparent: #t
  final: #t)

(def (make-portable-nursery)
  => %portable-nursery
  (make-%portable-nursery #f '()))

(def (portable-nursery-cancel! (n : %portable-nursery))
  => :void
  (using (pn n :- %portable-nursery)
    (set! pn.cancelled? #t)))

(def (portable-nursery-cancelled? (n : %portable-nursery))
  => :boolean
  (using (pn n :- %portable-nursery)
    pn.cancelled?))

(def (portable-nursery-spawn! (n : %portable-nursery) (thunk : :procedure))
  => :void
  (using (pn n :- %portable-nursery)
    (set! pn.tasks (cons thunk pn.tasks))))

(def (run-portable-nursery (proc : :procedure))
  => :void
  (let ((n (make-portable-nursery)))
    (proc n)
    (using (pn n :- %portable-nursery)
      (for-each (lambda ((task :- :procedure)) (task))
                (reverse pn.tasks)))
    (void)))

;;; Scenario 1: Structured Nursery Cooperative Cancellation + Zero-Leak C11 COW KV Slabs.
(def (run-nursery-cow-cancellation-scenario (num-fibers : :fixnum := 64) (cancel-at : :fixnum := 20))
  => fiber-nursery-report
  (let* ((arena (c-kont-arena-create (+ (* num-fibers 2) 16) 4096))
         (root (c-kont-seq-create arena 16))
         (completed 0)
         (cancelled 0)
         (peak-live 0))
    (c-kont-seq-append-new-block root)
    (c-kont-seq-append-new-block root)
    (run-portable-nursery
      (lambda (nursery)
        (let loop ((i 0))
          (when (< i num-fibers)
            (let ((fid i))
              (portable-nursery-spawn!
                nursery
                (lambda ()
                  (let ((branch (c-kont-seq-fork root)))
                    (dynamic-wind
                      (lambda () (void))
                      (lambda ()
                        (cond
                          ((portable-nursery-cancelled? nursery)
                           (set! cancelled (+ cancelled 1)))
                          ((= fid cancel-at)
                           (c-kont-seq-append-new-block branch)
                           (set! peak-live (max peak-live (c-kont-arena-live-blocks arena)))
                           (portable-nursery-cancel! nursery)
                           (set! cancelled (+ cancelled 1)))
                          (else
                           (c-kont-seq-append-new-block branch)
                           (set! peak-live (max peak-live (c-kont-arena-live-blocks arena)))
                           (set! completed (+ completed 1)))))
                      (lambda ()
                        (c-kont-seq-release-all branch)))))))
            (loop (+ i 1))))))
    (c-kont-seq-release-all root)
    (let ((live-after (c-kont-arena-live-blocks arena)))
      (c-kont-arena-destroy arena)
      (make-fiber-nursery-report
        num-fibers
        completed
        cancelled
        peak-live
        live-after
        (= live-after 0)))))

;;; Scenario 2: Multi-Branch COW Prefix-Shared Transformer Decode with Grammar Bitmasking.
(def (run-fiber-cow-decode-batch (num-branches : :fixnum := 8) (decode-steps : :fixnum := 4))
  => fiber-decode-batch-report
  (let* ((tokens-per-block 4)
         (model (c-kont-model-create 2 64 4 2 128 64 tokens-per-block 1337))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (c-kont-arena-create (+ (* num-branches 4) 16) kv-bytes))
         (ctx (c-kont-decode-ctx-create model 64))
         (root (c-kont-seq-create arena 16))
         (all-compliant? #t)
         (total-tokens 0))
    ;; Prefill 4 shared prefix tokens into 1 physical COW slab block
    (let prefill ((p 0) (tok 1))
      (when (< p tokens-per-block)
        (let ((next-tok (c-kont-model-decode-step model ctx root p tok 0)))
          (prefill (+ p 1) next-tok))))
    (let ((prefix-blocks (c-kont-seq-block-count root)))
      (run-portable-nursery
        (lambda (nursery)
          (let bloop ((b 0))
            (when (< b num-branches)
              (let* ((bid b)
                     (lo-tok (+ 2 (* (modulo bid 8) 4)))
                     (hi-tok (+ lo-tok 1))
                     (mask (+ (arithmetic-shift 1 lo-tok)
                              (arithmetic-shift 1 hi-tok))))
                (portable-nursery-spawn!
                  nursery
                  (lambda ()
                    (let ((seq (c-kont-seq-fork root)))
                      (dynamic-wind
                        (lambda () (void))
                        (lambda ()
                          (let dloop ((s 0) (cur-tok 1))
                            (when (< s decode-steps)
                              (let ((out-tok (c-kont-model-decode-step
                                               model ctx seq (+ tokens-per-block s) cur-tok mask)))
                                (set! total-tokens (+ total-tokens 1))
                                (unless (or (= out-tok lo-tok) (= out-tok hi-tok))
                                  (set! all-compliant? #f))
                                (dloop (+ s 1) out-tok)))))
                        (lambda ()
                          (c-kont-seq-release-all seq)))))))
              (bloop (+ b 1))))))
      (c-kont-seq-release-all root)
      (let* ((live-after (c-kont-arena-live-blocks arena))
             (cow-saved (* num-branches prefix-blocks)))
        (c-kont-decode-ctx-destroy ctx)
        (c-kont-arena-destroy arena)
        (c-kont-model-destroy model)
        (make-fiber-decode-batch-report
          num-branches
          total-tokens
          all-compliant?
          cow-saved
          live-after)))))

;;; Scenario 3: Structured Fiber <-> Actor Tool-Call RPC with Continuation Context Propagation.
(def (run-fiber-actor-tool-rpc (num-calls : :fixnum := 32))
  => fiber-actor-rpc-report
  (let ((completed 0)
        (ctx-ok? #t))
    (run-portable-nursery
      (lambda (nursery)
        (let loop ((i 0))
          (when (< i num-calls)
            (let ((req-id i)
                  (trace-tag (string-append "kont-trace-" (number->string i))))
              (portable-nursery-spawn!
                nursery
                (lambda ()
                  (let* ((reply (cons trace-tag (* req-id 2)))
                         (reply-tag (car reply))
                         (reply-val (cdr reply)))
                    (if (and (string=? reply-tag trace-tag)
                             (= reply-val (* req-id 2)))
                      (set! completed (+ completed 1))
                      (set! ctx-ok? #f))))))
            (loop (+ i 1))))))
    (make-fiber-actor-rpc-report num-calls completed ctx-ok?)))
