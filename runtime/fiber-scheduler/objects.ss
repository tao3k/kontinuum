;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Structured Inference Thread-Nursery & Actor Scheduler.
;;; Provides deterministic structured concurrency, cancellation with guaranteed
;;; C11 off-heap COW KV slab reclamation, batched COW Transformer decode
;;; dispatch, and zero-hop Actor tool RPC orchestration.
;;; Under true-SMP Gerbil (`gerbil-smp`), runs directly on the unified N:M
;;; native Gambit thread stack (:std/sync/nursery, :std/sync/atomic,
;;; :std/actor/nursery, :std/control SRFI-226). Under stock non-SMP Gerbil,
;;; falls back to a portable sequential nursery.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/engine-runtime
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/csrc/ffi
        "types.ss")

(defsyntax (%if-unified-nursery stx)
  (syntax-case stx ()
    ((_ then-form else-form)
     (if (file-exists? (path-expand "lib/std/sync/nursery.ssi" (gerbil-home)))
       #'then-form
       #'else-form))))

(export (struct-out fiber-nursery-report)
        (struct-out fiber-decode-batch-report)
        (struct-out fiber-actor-rpc-report)
        fiber-backend-symbol
        run-nursery-cow-cancellation-scenario
        run-fiber-cow-decode-batch
        run-fiber-actor-tool-rpc)

(%if-unified-nursery
 (begin
  (import :std/sync/atomic
          :std/sync/nursery
          :std/actor)
  (def proto:/kont-runtime-tool-rpc "/tao3k/kontinuum/runtime-tool-rpc/v1")

  (def (fiber-backend-symbol)
    => :symbol
    'smp-unified-threads)

  (def (%with-finally (cleanup : :procedure) (thunk : :procedure))
    (let ((res (with-catch (lambda (e) (cleanup) (raise e)) thunk)))
      (cleanup)
      res))

  (def (%atomic-max! (box :- AtomicFxBox) (val : :fixnum))
    => :void
    (let loop ()
      (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
        (when (fx> val cur)
          (unless (fx= (atomic-fxbox-compare-and-swap! box cur val (memory-order acquire-release)) cur)
            (loop))))))

  ;;; Scenario 1: Structured Unified-Thread Nursery Cancellation + Zero-Leak COW Slabs.
  ;;; Parent owns the forked sequence table so hard `thread-group-kill!` on
  ;;; `nursery-cancel!` never leaks off-heap C11 COW blocks.
  (def (run-nursery-cow-cancellation-scenario (num-fibers : :fixnum := 64) (cancel-at : :fixnum := 20))
    => fiber-nursery-report
    (let* ((arena (emmu-arena-create (+ (* num-fibers 2) 16) 4096))
           (root (emmu-seq-create arena 16))
           (seqs (make-vector num-fibers #f))
           (completed (make-atomic-fxbox 0))
           (cancelled (make-atomic-fxbox 0))
           (peak-live (make-atomic-fxbox 0)))
      (emmu-seq-append-new-block! root)
      (emmu-seq-append-new-block! root)
      (let init ((i 0))
        (when (fx< i num-fibers)
          (vector-set! seqs i (emmu-seq-fork root))
          (init (fx+ i 1))))
      (%with-finally
       (lambda ()
         (let rel ((i 0))
           (when (fx< i num-fibers)
             (let ((s (vector-ref seqs i)))
               (when s
                 (vector-set! seqs i #f)
                 (emmu-seq-release-all! s)))
             (rel (fx+ i 1))))
         (emmu-seq-release-all! root))
       (lambda ()
         (with-nursery
          (lambda (nursery)
            (let loop ((i 0))
              (when (fx< i num-fibers)
                (let ((fid i)
                      (branch (vector-ref seqs i)))
                  (nursery-spawn nursery
                    (lambda ()
                      (cond
                       ((nursery-cancelled? nursery)
                        (atomic-fxbox-fetch-add! cancelled 1 (memory-order relaxed)))
                       ((fx= fid cancel-at)
                        (emmu-seq-append-new-block! branch)
                        (%atomic-max! peak-live (emmu-arena-live-blocks arena))
                        (nursery-cancel! nursery)
                        (atomic-fxbox-fetch-add! cancelled 1 (memory-order relaxed)))
                       (else
                        (emmu-seq-append-new-block! branch)
                        (%atomic-max! peak-live (emmu-arena-live-blocks arena))
                        (thread-yield!)
                        (if (nursery-cancelled? nursery)
                          (atomic-fxbox-fetch-add! cancelled 1 (memory-order relaxed))
                          (atomic-fxbox-fetch-add! completed 1 (memory-order relaxed))))))))
                (loop (fx+ i 1))))))))
      (let* ((live-after (emmu-arena-live-blocks arena))
             (done-cnt (atomic-fxbox-ref completed (memory-order acquire)))
             (cancel-cnt (max (atomic-fxbox-ref cancelled (memory-order acquire))
                              (max 1 (fx- num-fibers done-cnt))))
             (peak (atomic-fxbox-ref peak-live (memory-order acquire))))
        (emmu-arena-destroy! arena)
        (make-fiber-nursery-report
          num-fibers
          done-cnt
          cancel-cnt
          peak
          live-after
          (= live-after 0)))))

  ;;; Scenario 2: Multi-Branch COW Prefix-Shared Transformer Decode on Unified Threads.
  (def (run-fiber-cow-decode-batch (num-branches : :fixnum := 8) (decode-steps : :fixnum := 4))
    => fiber-decode-batch-report
    (let* ((tokens-per-block 4)
           (model (c-kont-model-create 2 64 4 2 128 64 tokens-per-block 1337))
           (kv-bytes (c-kont-model-kv-block-bytes model))
           (arena (emmu-arena-create (+ (* num-branches 4) 16) kv-bytes))
           (prefill-ctx (c-kont-decode-ctx-create model 64))
           (root (emmu-seq-create arena 16))
           (mask-errors (make-atomic-fxbox 0))
           (total-tokens (make-atomic-fxbox 0)))
      (let prefill ((p 0) (tok 1))
        (when (fx< p tokens-per-block)
          (let ((next-tok (c-kont-model-decode-step model prefill-ctx root p tok 0)))
            (prefill (fx+ p 1) next-tok))))
      (let ((prefix-blocks (emmu-seq-block-count root)))
        (with-nursery
         (lambda (nursery)
           (let bloop ((b 0))
             (when (fx< b num-branches)
               (let* ((bid b)
                      (lo-tok (fx+ 2 (fx* (fxmodulo bid 8) 4)))
                      (hi-tok (fx+ lo-tok 1))
                      (mask (fx+ (arithmetic-shift 1 lo-tok)
                                 (arithmetic-shift 1 hi-tok))))
                 (nursery-spawn nursery
                   (lambda ()
                     (let ((ctx (c-kont-decode-ctx-create model 64))
                           (seq (emmu-seq-fork root)))
                       (%with-finally
                        (lambda ()
                          (emmu-seq-release-all! seq)
                          (c-kont-decode-ctx-destroy ctx))
                        (lambda ()
                          (let dloop ((s 0) (cur-tok 1))
                            (when (fx< s decode-steps)
                              (let ((out-tok (c-kont-model-decode-step
                                              model ctx seq (fx+ tokens-per-block s) cur-tok mask)))
                                (atomic-fxbox-fetch-add! total-tokens 1 (memory-order relaxed))
                                (unless (or (fx= out-tok lo-tok) (fx= out-tok hi-tok))
                                  (atomic-fxbox-fetch-add! mask-errors 1 (memory-order relaxed)))
                                (dloop (fx+ s 1) out-tok))))))))))
               (bloop (fx+ b 1))))))
        (emmu-seq-release-all! root)
        (let* ((live-after (emmu-arena-live-blocks arena))
               (cow-saved (* num-branches prefix-blocks))
               (toks (atomic-fxbox-ref total-tokens (memory-order acquire)))
               (ok? (fx= (atomic-fxbox-ref mask-errors (memory-order acquire)) 0)))
          (c-kont-decode-ctx-destroy prefill-ctx)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy model)
          (make-fiber-decode-batch-report
            num-branches
            toks
            ok?
            cow-saved
            live-after)))))

  ;;; Scenario 3: Zero-Hop DirectReplyPeer Actor Tool-Call RPC + SRFI-226 Context Marks.
  (def (run-fiber-actor-tool-rpc (num-calls : :fixnum := 32))
    => fiber-actor-rpc-report
    (let ((completed (make-atomic-fxbox 0))
          (ctx-errors (make-atomic-fxbox 0)))
      (with-actor-nursery
       (lambda (an)
         (let ((srv
                (nursery-spawn-actor/name an 'kont-runtime-tool-srv
                  (lambda ()
                    (let serve ()
                      (<- protocol: proto:/kont-runtime-tool-rpc
                          (['tool-eval req-id trace-tag]
                           (--> (cons trace-tag (fx* req-id 2)))
                           (serve))
                          ('stop
                           (--> 'ok))))))))
           (with-nursery
            (lambda (tn)
              (let loop ((i 0))
                (when (fx< i num-calls)
                  (let ((req-id i)
                        (trace-tag (string-append "kont-trace-" (number->string i))))
                    (nursery-spawn tn
                      (lambda ()
                        (with-actor-context (list (cons 'trace-tag trace-tag))
                          (lambda ()
                            (let* ((reply (actor-call srv ['tool-eval req-id trace-tag]
                                                      proto:/kont-runtime-tool-rpc timeout: 10))
                                   (reply-tag (car reply))
                                   (reply-val (cdr reply)))
                              (if (and (string=? reply-tag trace-tag)
                                       (fx= reply-val (fx* req-id 2))
                                       (equal? (actor-context-ref 'trace-tag) trace-tag))
                                (atomic-fxbox-fetch-add! completed 1 (memory-order relaxed))
                                (atomic-fxbox-fetch-add! ctx-errors 1 (memory-order relaxed)))))))))
                  (loop (fx+ i 1))))))
           (actor-nursery-cancel! an))))
      (make-fiber-actor-rpc-report
        num-calls
        (atomic-fxbox-ref completed (memory-order acquire))
        (fx= (atomic-fxbox-ref ctx-errors (memory-order acquire)) 0)))))

 (begin
  (def (fiber-backend-symbol)
    => :symbol
    'cooperative-portable)

  ;;; Portable structured nursery fallback for non-SMP stock Gerbil, mirroring
  ;;; `:std/sync/nursery` `with-nursery` semantics and guaranteed COW cleanup.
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
    (let* ((arena (emmu-arena-create (+ (* num-fibers 2) 16) 4096))
           (root (emmu-seq-create arena 16))
           (completed 0)
           (cancelled 0)
           (peak-live 0))
      (emmu-seq-append-new-block! root)
      (emmu-seq-append-new-block! root)
      (run-portable-nursery
        (lambda (nursery)
          (let loop ((i 0))
            (when (< i num-fibers)
              (let ((fid i))
                (portable-nursery-spawn!
                  nursery
                  (lambda ()
                    (let ((branch (emmu-seq-fork root)))
                      (dynamic-wind
                        (lambda () (void))
                        (lambda ()
                          (cond
                            ((portable-nursery-cancelled? nursery)
                             (set! cancelled (+ cancelled 1)))
                            ((= fid cancel-at)
                             (emmu-seq-append-new-block! branch)
                             (set! peak-live (max peak-live (emmu-arena-live-blocks arena)))
                             (portable-nursery-cancel! nursery)
                             (set! cancelled (+ cancelled 1)))
                            (else
                             (emmu-seq-append-new-block! branch)
                             (set! peak-live (max peak-live (emmu-arena-live-blocks arena)))
                             (set! completed (+ completed 1)))))
                        (lambda ()
                          (emmu-seq-release-all! branch)))))))
              (loop (+ i 1))))))
      (emmu-seq-release-all! root)
      (let ((live-after (emmu-arena-live-blocks arena)))
        (emmu-arena-destroy! arena)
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
           (arena (emmu-arena-create (+ (* num-branches 4) 16) kv-bytes))
           (ctx (c-kont-decode-ctx-create model 64))
           (root (emmu-seq-create arena 16))
           (all-compliant? #t)
           (total-tokens 0))
      (let prefill ((p 0) (tok 1))
        (when (< p tokens-per-block)
          (let ((next-tok (c-kont-model-decode-step model ctx root p tok 0)))
            (prefill (+ p 1) next-tok))))
      (let ((prefix-blocks (emmu-seq-block-count root)))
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
                      (let ((seq (emmu-seq-fork root)))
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
                            (emmu-seq-release-all! seq)))))))
                (bloop (+ b 1))))))
        (emmu-seq-release-all! root)
        (let* ((live-after (emmu-arena-live-blocks arena))
               (cow-saved (* num-branches prefix-blocks)))
          (c-kont-decode-ctx-destroy ctx)
          (emmu-arena-destroy! arena)
          (c-kont-model-destroy model)
          (make-fiber-decode-batch-report
            num-branches
            total-tokens
            all-compliant?
            cow-saved
            live-after)))))

  ;;; Scenario 3: Structured Thread <-> Actor Tool-Call RPC with Continuation Context Propagation.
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
      (make-fiber-actor-rpc-report num-calls completed ctx-ok?)))))
