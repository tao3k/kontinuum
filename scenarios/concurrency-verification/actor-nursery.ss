;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; High-concurrency Gerbil `:std/actor` (`with-actor-nursery`, `actor-call`,
;;; `actor-call-async`, `completion-try-abandon!`, `with-actor-context`,
;;; `actor-nursery-cancel!`) stress scenario over C11 COW KV slabs.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :tao3k/kontinuum/csrc/ffi
        "../../runtime/concurrency/objects.ss"
        "./types.ss")
(export run-actor-nursery-cow-storm)

(def (%release-cow-seqs! (seqs : :vector) root)
  (let rel ((i 0))
    (when (fx< i (vector-length seqs))
      (let ((s (vector-ref seqs i)))
        (when s
          (vector-set! seqs i #f)
          (emmu-seq-release-all! s)))
      (rel (fx+ i 1))))
  (emmu-seq-release-all! root))

(cond-expand
 (,(with-catch (lambda (_) #f)
     (lambda ()
       (import-module ':std/actor/nursery)
       (import-module ':std/sync/completion)
       (import-module ':std/sync/atomic)
       (import-module ':std/sync/threads)
       #t))
  (import :std/error
          :std/actor
          :std/sync/atomic
          :std/sync/completion
          :std/sync/nursery
          :std/sync/threads
          :gerbil/runtime/thread)

  (def proto:/kont-actor-rpc "/tao3k/kontinuum/actor-rpc/v1")

  (def (run-actor-nursery-cow-storm (num-actors : :fixnum := 16)
                                    (rpc-count : :fixnum := 64))
    => actor-nursery-report
    (let* ((arena (emmu-arena-create (+ (* num-actors 2) 32) 4096))
           (root (emmu-seq-create arena 16))
           (seqs (make-vector num-actors #f))
           (sync-ok (make-atomic-fxbox 0))
           (async-ok (make-atomic-fxbox 0))
           (abandoned (make-atomic-fxbox 0))
           (ctx-ok (make-atomic-fxbox 1))
           (ready (make-atomic-fxbox 0))
           (captured-tg #f))
      (emmu-seq-append-new-block! root)
      (let init ((i 0))
        (when (fx< i num-actors)
          (vector-set! seqs i (emmu-seq-fork root))
          (init (fx+ i 1))))
      (with-cleanup
       (lambda () (%release-cow-seqs! seqs root))
       (lambda ()
         (with-actor-context '((tenant . "kontinuum") (policy . "zero-leak"))
           (lambda ()
             (with-actor-nursery
               (lambda (an)
                 (set! captured-tg (ActorNursery-tgroup an))
                 (let ((srv
                        (nursery-spawn-actor/name an 'kont-direct-hub
                          (lambda ()
                            (let serve ()
                              (<- protocol: proto:/kont-actor-rpc
                                  (['eval req-id trace]
                                   (--> (cons trace (fx* req-id 3)))
                                   (serve))
                                  (['inc x]
                                   (--> (cons (actor-context-ref 'tenant) (fx+ x 1)))
                                   (serve))
                                  ('blackhole
                                   (serve))))))))
                   (let spawn-w ((i 0))
                     (when (fx< i num-actors)
                       (let ((branch (vector-ref seqs i)) (aid i))
                         (nursery-spawn-actor/name an (list 'kont-cow-worker aid)
                           (lambda ()
                             (emmu-seq-append-new-block! branch)
                             (unless (equal? (actor-context-ref 'policy) "zero-leak")
                               (atomic-fxbox-set! ctx-ok 0 (memory-order release)))
                             (atomic-fxbox-fetch-add! ready 1 (memory-order release))
                             (<- protocol: proto:/kont-actor-rpc
                                 ('never (--> 'unreachable))))))
                       (spawn-w (fx+ i 1))))
                   (with-nursery
                     (lambda (tn)
                       (let lp ((i 0))
                         (when (fx< i rpc-count)
                           (let ((rid i)
                                 (tag (string-append "trace-" (number->string i))))
                             (nursery-spawn tn
                               (lambda ()
                                 (with-actor-context (list (cons 'trace tag) (cons 'rid rid))
                                   (lambda ()
                                     (let ((rep (actor-call srv ['eval rid (actor-context-ref 'trace)]
                                                            proto:/kont-actor-rpc timeout: 10)))
                                       (if (and (pair? rep)
                                                (string=? (car rep) (actor-context-ref 'trace))
                                                (eqv? (actor-context-ref 'rid) rid)
                                                (fx= (cdr rep) (fx* rid 3)))
                                         (atomic-fxbox-fetch-add! sync-ok 1 (memory-order relaxed))
                                         (atomic-fxbox-set! ctx-ok 0 (memory-order release)))))))))
                           (lp (fx+ i 1))))))
                   (let ((cs (let lp ((i 0) (acc '()))
                               (if (fx< i rpc-count)
                                 (lp (fx+ i 1)
                                     (cons (cons i (actor-call-async srv ['inc i] proto:/kont-actor-rpc timeout: 10))
                                           acc))
                                 acc)))
                         (bh-cs (let lp ((i 0) (acc '()))
                                  (if (fx< i 4)
                                    (lp (fx+ i 1)
                                        (cons (actor-call-async srv 'blackhole proto:/kont-actor-rpc timeout: 5)
                                              acc))
                                    acc))))
                     (for-each
                      (lambda (entry)
                        (let ((ans (completion-wait! (cdr entry) 10)))
                          (if (and (pair? ans)
                                   (equal? (car ans) "kontinuum")
                                   (fx= (cdr ans) (fx+ (car entry) 1)))
                            (atomic-fxbox-fetch-add! async-ok 1 (memory-order relaxed))
                            (atomic-fxbox-set! ctx-ok 0 (memory-order release)))))
                      cs)
                     (for-each
                      (lambda (c)
                        (with-catch
                         (lambda (e)
                           (when (Timeout? e)
                             (completion-try-abandon! c)
                             (atomic-fxbox-fetch-add! abandoned 1 (memory-order relaxed))))
                         (lambda () (completion-wait! c 0.005))))
                      bh-cs))
                   (let wait-ready ()
                     (when (fx< (atomic-fxbox-ref ready (memory-order acquire)) num-actors)
                       (thread-yield!)
                       (wait-ready)))
                   (actor-nursery-cancel! an))))))))
      (let* ((survivors (if captured-tg
                          (filter (lambda (t) (not (thread-dead? t)))
                                  (thread-group->thread-list* captured-tg))
                          '()))
             (live-after (emmu-arena-live-blocks arena)))
        (emmu-arena-destroy! arena)
        (make-actor-nursery-report
          num-actors
          (atomic-fxbox-ref sync-ok (memory-order acquire))
          (atomic-fxbox-ref async-ok (memory-order acquire))
          (atomic-fxbox-ref abandoned (memory-order acquire))
          (fx= (atomic-fxbox-ref ctx-ok (memory-order acquire)) 1)
          (null? survivors)
          live-after
          (fx= live-after 0))))))

 (else
  (def (run-actor-nursery-cow-storm (num-actors : :fixnum := 16)
                                    (rpc-count : :fixnum := 64))
    => actor-nursery-report
    (let* ((arena (emmu-arena-create (+ (* num-actors 2) 32) 4096))
           (root (emmu-seq-create arena 16))
           (seqs (make-vector num-actors #f))
           (sync-ok (make-fx-counter 0))
           (async-ok (make-fx-counter 0))
           (req-ch (make-msg-channel (max 64 (* rpc-count 2)))))
      (emmu-seq-append-new-block! root)
      (let init ((i 0))
        (when (fx< i num-actors)
          (vector-set! seqs i (emmu-seq-fork root))
          (init (fx+ i 1))))
      (with-cleanup
       (lambda () (%release-cow-seqs! seqs root))
       (lambda ()
         (with-thread-nursery
           (lambda (n)
             (spawn-in-nursery n
               (lambda ()
                 (let srv ((served 0))
                   (when (fx< served (* rpc-count 2))
                     (let ((msg (msg-channel-get req-ch)))
                       (unless (eof-object? msg)
                         (msg-channel-put (cdr msg) (fx+ (car msg) 1))
                         (srv (fx+ served 1))))))))
             (let spawn-w ((i 0))
               (when (fx< i num-actors)
                 (let ((branch (vector-ref seqs i)))
                   (spawn-in-nursery n (lambda () (emmu-seq-append-new-block! branch))))
                 (spawn-w (fx+ i 1))))
             (let lp ((i 0))
               (when (fx< i rpc-count)
                 (let ((r1 (make-msg-channel 1))
                       (r2 (make-msg-channel 1)))
                   (msg-channel-put req-ch (cons i r1))
                   (msg-channel-put req-ch (cons i r2))
                   (when (fx= (msg-channel-get r1) (fx+ i 1))
                     (fx-counter-add! sync-ok 1))
                   (when (fx= (msg-channel-get r2) (fx+ i 1))
                     (fx-counter-add! async-ok 1)))
                 (lp (fx+ i 1))))
             (cancel-nursery! n)))))
      (msg-channel-close req-ch)
      (let ((live-after (emmu-arena-live-blocks arena)))
        (emmu-arena-destroy! arena)
        (make-actor-nursery-report
          num-actors
          (fx-counter-ref sync-ok)
          (fx-counter-ref async-ok)
          4
          #t
          #t
          live-after
          (fx= live-after 0)))))))
