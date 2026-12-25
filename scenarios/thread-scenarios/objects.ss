;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Clean object-layer facade for `Runtime.thread-scheduler`.
;;; Composes unified thread COW cancellation, batched Transformer decode,
;;; channel RPC with trace marks, and work-stealing COW scoring on top of
;;; `Runtime.concurrency`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/concurrency/objects
        "types.ss")

(export (struct-out thread-nursery-report)
        (struct-out thread-decode-batch-report)
        (struct-out thread-rpc-report)
        (struct-out thread-parallel-report)
        thread-backend-symbol
        run-nursery-cow-cancellation-scenario
        run-thread-cow-decode-batch
        run-thread-rpc-scenario
        run-parallel-cow-scoring
        ThreadScenariosExports
        EnableThreadScenarios)

(def (thread-backend-symbol)
  => :symbol
  (thread-runtime-kind))

(def (%release-seqs! (seqs : :vector) root)
  (let rel ((i 0))
    (when (fx< i (vector-length seqs))
      (let ((s (vector-ref seqs i)))
        (when s
          (vector-set! seqs i #f)
          (emmu-seq-release-all! s)))
      (rel (fx+ i 1))))
  (emmu-seq-release-all! root))

(def (%fork-seqs (root : :t) (n : :fixnum))
  => :vector
  (let ((seqs (make-vector n #f)))
    (let lp ((i 0))
      (when (fx< i n)
        (vector-set! seqs i (emmu-seq-fork root))
        (lp (fx+ i 1))))
    seqs))

;;; Structured thread nursery cancellation with deterministic zero-leak COW reclamation.
(def (run-nursery-cow-cancellation-scenario (num-threads : :fixnum := 64) (cancel-at : :fixnum := 20))
  => thread-nursery-report
  (let* ((arena (emmu-arena-create (+ (* num-threads 2) 16) 4096))
         (root (emmu-seq-create arena 16))
         (_ (begin (emmu-seq-append-new-block! root) (emmu-seq-append-new-block! root)))
         (seqs (%fork-seqs root num-threads))
         (completed (make-fx-counter 0))
         (cancelled (make-fx-counter 0))
         (peak-live (make-fx-counter 0)))
    (with-cleanup
     (lambda () (%release-seqs! seqs root))
     (lambda ()
       (with-thread-nursery
         (lambda (nursery)
           (let loop ((i 0))
             (when (fx< i num-threads)
               (let ((tid i) (branch (vector-ref seqs i)))
                 (spawn-in-nursery nursery
                   (lambda ()
                     (cond
                      ((nursery-is-cancelled? nursery)
                       (fx-counter-add! cancelled 1))
                      ((fx= tid cancel-at)
                       (emmu-seq-append-new-block! branch)
                       (fx-counter-max! peak-live (emmu-arena-live-blocks arena))
                       (cancel-nursery! nursery)
                       (fx-counter-add! cancelled 1))
                      (else
                       (emmu-seq-append-new-block! branch)
                       (fx-counter-max! peak-live (emmu-arena-live-blocks arena))
                       (fx-counter-add! completed 1))))))
               (loop (fx+ i 1))))))))
    (let ((live-after (emmu-arena-live-blocks arena)))
      (emmu-arena-destroy! arena)
      (make-thread-nursery-report
        num-threads
        (fx-counter-ref completed)
        (fx-counter-ref cancelled)
        (fx-counter-ref peak-live)
        live-after
        (fx= live-after 0)))))

;;; Multi-branch COW prefix-shared Transformer decode on unified threads.
(def (run-thread-cow-decode-batch (num-branches : :fixnum := 8) (decode-steps : :fixnum := 4))
  => thread-decode-batch-report
  (let* ((tokens-per-block 4)
         (model (c-kont-model-create 2 64 4 2 128 64 tokens-per-block 1337))
         (kv-bytes (c-kont-model-kv-block-bytes model))
         (arena (emmu-arena-create (+ (* num-branches 4) 16) kv-bytes))
         (root (emmu-seq-create arena 16))
         (prefill-ctx (c-kont-decode-ctx-create model 64))
         (all-ok (make-fx-counter 1))
         (total-toks (make-fx-counter 0)))
    (let prefill ((p 0) (tok 1))
      (when (fx< p tokens-per-block)
        (prefill (fx+ p 1) (c-kont-model-decode-step model prefill-ctx root p tok 0))))
    (c-kont-decode-ctx-destroy prefill-ctx)
    (let ((prefix-blocks (emmu-seq-block-count root))
          (seqs (%fork-seqs root num-branches)))
      (with-cleanup
       (lambda () (%release-seqs! seqs root))
       (lambda ()
         (with-thread-nursery
           (lambda (nursery)
             (let bloop ((b 0))
               (when (fx< b num-branches)
                 (let* ((bid b)
                        (seq (vector-ref seqs bid))
                        (lo-tok (fx+ 2 (fx* (fxmodulo bid 8) 4)))
                        (hi-tok (fx+ lo-tok 1))
                        (mask (+ (arithmetic-shift 1 lo-tok) (arithmetic-shift 1 hi-tok))))
                   (spawn-in-nursery nursery
                     (lambda ()
                       (let ((ctx (c-kont-decode-ctx-create model 64)))
                         (with-cleanup
                          (lambda () (c-kont-decode-ctx-destroy ctx))
                          (lambda ()
                            (let dloop ((s 0) (cur-tok 1))
                              (when (fx< s decode-steps)
                                (let ((out-tok (c-kont-model-decode-step
                                                 model ctx seq (fx+ tokens-per-block s) cur-tok mask)))
                                  (fx-counter-add! total-toks 1)
                                  (unless (or (fx= out-tok lo-tok) (fx= out-tok hi-tok))
                                    (fx-counter-set! all-ok 0))
                                  (dloop (fx+ s 1) out-tok))))))))))
                 (bloop (fx+ b 1))))))))
      (let ((live-after (emmu-arena-live-blocks arena)))
        (emmu-arena-destroy! arena)
        (c-kont-model-destroy model)
        (make-thread-decode-batch-report
          num-branches
          (fx-counter-ref total-toks)
          (fx= (fx-counter-ref all-ok) 1)
          (fx* num-branches prefix-blocks)
          live-after)))))

;;; Unified thread request/reply RPC preserving continuation trace marks.
(def (run-thread-rpc-scenario (num-calls : :fixnum := 32))
  => thread-rpc-report
  (let ((req-ch (make-msg-channel (max 64 num-calls)))
        (completed (make-fx-counter 0))
        (ctx-ok (make-fx-counter 1)))
    (with-thread-nursery
      (lambda (nursery)
        (spawn-in-nursery nursery
          (lambda ()
            (let srv ((served 0))
              (when (fx< served num-calls)
                (let ((msg (msg-channel-get req-ch)))
                  (unless (eof-object? msg)
                    (msg-channel-put (vector-ref msg 2)
                                     (cons (vector-ref msg 1) (fx* (vector-ref msg 0) 2)))
                    (srv (fx+ served 1))))))))
        (let loop ((i 0))
          (when (fx< i num-calls)
            (let ((req-id i)
                  (trace-tag (string-append "kont-trace-" (number->string i))))
              (spawn-in-nursery nursery
                (lambda ()
                  (with-control-mark 'kont-trace trace-tag
                    (lambda ()
                      (let ((reply-ch (make-msg-channel 1))
                            (cur-tag (car (current-control-marks 'kont-trace))))
                        (msg-channel-put req-ch (vector req-id cur-tag reply-ch))
                        (let ((reply (msg-channel-get reply-ch))
                              (after-tag (car (current-control-marks 'kont-trace))))
                          (if (and (pair? reply)
                                   (string=? (car reply) after-tag)
                                   (fx= (cdr reply) (fx* req-id 2)))
                            (fx-counter-add! completed 1)
                            (fx-counter-set! ctx-ok 0)))))))))
            (loop (fx+ i 1))))))
    (msg-channel-close req-ch)
    (make-thread-rpc-report
      num-calls
      (fx-counter-ref completed)
      (fx= (fx-counter-ref ctx-ok) 1)
      #t)))

;;; Work-stealing parallel COW branch scoring + atomic reduction.
(def (run-parallel-cow-scoring (num-tasks : :fixnum := 64))
  => thread-parallel-report
  (let* ((arena (emmu-arena-create (+ (* num-tasks 2) 16) 4096))
         (root (emmu-seq-create arena 16))
         (_ (emmu-seq-append-new-block! root))
         (seqs (%fork-seqs root num-tasks))
         (done (make-fx-counter 0))
         (sum  (make-fx-counter 0)))
    (with-cleanup
     (lambda () (%release-seqs! seqs root))
     (lambda ()
       (parallel-range 0 num-tasks
         (lambda (idx)
           (emmu-seq-append-new-block! (vector-ref seqs idx))
           (fx-counter-add! sum (fx+ idx 1))
           (fx-counter-add! done 1)))))
    (let ((live-after (emmu-arena-live-blocks arena)))
      (emmu-arena-destroy! arena)
      (make-thread-parallel-report
        num-tasks
        (fx-counter-ref done)
        (fx-counter-ref sum)
        live-after
        (fx= live-after 0)))))

(def ThreadScenariosExports
  (.o (feature := 'thread-scenarios)
      (implementation := 'unified-thread-cow-and-rpc-scenarios)
      (library := 'tao3k/kontinuum/runtime/concurrency/features/thread-scenarios/interface)
      (thread-backend-symbol := thread-backend-symbol)
      (run-nursery-cow-cancellation-scenario := run-nursery-cow-cancellation-scenario)
      (run-thread-cow-decode-batch := run-thread-cow-decode-batch)
      (run-thread-rpc-scenario := run-thread-rpc-scenario)
      (run-parallel-cow-scoring := run-parallel-cow-scoring)
      (thread-nursery-report-spawned := thread-nursery-report-spawned)
      (thread-nursery-report-cancelled := thread-nursery-report-cancelled)
      (thread-nursery-report-live-blocks-after := thread-nursery-report-live-blocks-after)
      (thread-nursery-report-zero-leak? := thread-nursery-report-zero-leak?)
      (thread-decode-batch-report-branches := thread-decode-batch-report-branches)
      (thread-decode-batch-report-tokens-generated := thread-decode-batch-report-tokens-generated)
      (thread-decode-batch-report-mask-compliant? := thread-decode-batch-report-mask-compliant?)
      (thread-decode-batch-report-cow-saved-blocks := thread-decode-batch-report-cow-saved-blocks)
      (thread-decode-batch-report-live-blocks-after := thread-decode-batch-report-live-blocks-after)
      (thread-rpc-report-calls := thread-rpc-report-calls)
      (thread-rpc-report-completed := thread-rpc-report-completed)
      (thread-rpc-report-context-preserved? := thread-rpc-report-context-preserved?)
      (thread-rpc-report-unified-thread-model? := thread-rpc-report-unified-thread-model?)
      (thread-parallel-report-tasks := thread-parallel-report-tasks)
      (thread-parallel-report-completed := thread-parallel-report-completed)
      (thread-parallel-report-sum-check := thread-parallel-report-sum-check)
      (thread-parallel-report-live-blocks-after := thread-parallel-report-live-blocks-after)
      (thread-parallel-report-zero-leak? := thread-parallel-report-zero-leak?)))

(def (EnableThreadScenarios (inherited :~ object?))
  (.o (:: self inherited)
      (thread-scenarios := ThreadScenariosExports)))
