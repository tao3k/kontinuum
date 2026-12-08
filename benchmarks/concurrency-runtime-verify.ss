;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Live 8-core True-SMP verification driver for Kontinuum's unified
;;; `Runtime.concurrency` (`atomic.ss`, `control.ss`, `nursery.ss`),
;;; `:std/actor` (`with-actor-nursery`, `DirectReplyPeer` `actor-call` /
;;; `actor-call-async`, `completion-try-abandon!`, `with-actor-context`,
;;; `actor-nursery-cancel!`), `:std/control` (`with-handler`, `tail:`,
;;; `resume-multishot`, `call/1cc`, `call-with-continuation-barrier`),
;;; and off-heap C11 COW KV arena slabs.

(import
        :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime :std/error
        :std/actor
        :std/sync/atomic
        :std/sync/completion
        :std/sync/nursery
        :std/sync/threads
        :gerbil/runtime/thread
        (prefix-in :std/control ctrl.)
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/runtime/concurrency/objects)
(export main)

(def proto:/kont-verify-rpc "/tao3k/kontinuum/verify-rpc/v1")

(def (assert-true label cond)
  (unless cond
    (error "Verification assertion failed" label)))

(def (verify-runtime-kinds)
  (let ((tk (thread-runtime-kind))
        (ck (control-runtime-kind)))
    (assert-true 'thread-runtime-kind (eq? tk 'unified-threads))
    (assert-true 'control-runtime-kind (eq? ck 'native-control))
    (displayln "RUNTIME_KINDS | thread=" tk " | control=" ck)))

(def (verify-oneshot-cas-and-barrier contenders cow-branches)
  (let ((winners (make-fx-counter 0))
        (rejected (make-fx-counter 0))
        (gate (make-sync-barrier contenders))
        (cell (make-oneshot-cell))
        (barrier-blocked? #f)
        (tail-count 0)
        (expanded-cow 0))
    ;; 1. Multi-core barrier-synchronized one-shot CAS race
    (with-thread-nursery
      (lambda (n)
        (let lp ((i 0))
          (when (fx< i contenders)
            (spawn-in-nursery n
              (lambda ()
                (sync-barrier-wait! gate)
                (if (oneshot-cell-claim! cell)
                  (fx-counter-add! winners 1)
                  (fx-counter-add! rejected 1))))
            (lp (fx+ i 1))))))
    (let ((w (fx-counter-ref winners))
          (r (fx-counter-ref rejected))
          (promo-blocked? (not (oneshot-cell-promote! cell)))
          (still-consumed? (eq? (oneshot-cell-state cell) 'consumed)))
      (assert-true 'oneshot-single-winner (fx= w 1))
      (assert-true 'oneshot-exact-rejects (fx= r (fx- contenders 1)))
      (assert-true 'consumed-is-absorbing (and promo-blocked? still-consumed?))
      ;; 2. Multishot promotion from fresh live cell
      (let ((c2 (make-oneshot-cell)))
        (assert-true 'promote-live (oneshot-cell-promote! c2))
        (assert-true 'state-multishot (eq? (oneshot-cell-state c2) 'multishot))
        (assert-true 'multishot-claim-1 (oneshot-cell-claim! c2))
        (assert-true 'multishot-claim-2 (oneshot-cell-claim! c2)))
      ;; 3. Continuation barrier blocks delimited capture
      (let ((tok (make-prompt-token 'barrier-fence)))
        (call-with-control-prompt
          tok
          (lambda ()
            (call-with-control-barrier
              (lambda ()
                (with-catch
                  (lambda (_e) (set! barrier-blocked? #t) 'blocked)
                  (lambda () (shift-to-control-prompt tok (lambda (k) (k 'bad))))))))
          values))
      (assert-true 'barrier-blocked-capture barrier-blocked?)
      ;; 4. Native `:std/control` direct-style algebraic effects (`tail:` + `resume-multishot`)
      ;;    paired with C11 COW KV slabs
      (let* ((eff-tail (ctrl.make-effect 'kont-tail))
             (eff-fork (ctrl.make-effect 'kont-fork))
             (arena (emmu-arena-create (+ (* cow-branches 4) 32) 256))
             (root (emmu-seq-create arena 16)))
        (emmu-seq-append-new-block! root)
        (emmu-seq-append-new-block! root)
        (with-cleanup
         (lambda () (emmu-seq-release-all! root))
         (lambda ()
           (ctrl.with-handler
             ((tail: (eff-tail x)
                (set! tail-count (fx+ tail-count 1))
                (fx* x 2))
              ((eff-fork k branches)
               (map (lambda (b)
                      (let ((child (emmu-seq-fork root)))
                        (with-cleanup
                         (lambda () (emmu-seq-release-all! child))
                         (lambda ()
                           (emmu-seq-append-new-block! child)
                           (set! expanded-cow (fx+ expanded-cow 1))
                           (ctrl.resume-multishot k b)))))
                    branches)))
             (let* ((bs (let lp ((i 0) (acc '())) (if (fx< i cow-branches) (lp (fx+ i 1) (cons i acc)) (reverse acc))))
                    (bid (ctrl.perform eff-fork bs))
                    (s1 (ctrl.perform eff-tail (fx+ bid 1)))
                    (s2 (ctrl.perform eff-tail (fx+ bid 2))))
               (fx+ s1 s2)))))
        (let ((live-after (emmu-arena-live-blocks arena)))
          (emmu-arena-destroy! arena)
          (assert-true 'cow-branches-expanded (fx= expanded-cow cow-branches))
          (assert-true 'tail-effects-exact (fx= tail-count (fx* cow-branches 2)))
          (assert-true 'cow-effects-zero-leak (fx= live-after 0))
          (displayln "CONTROL_ATOMIC_OK | contenders=" contenders
                     " | winners=" w " | rejected=" r
                     " | consumed_absorbing=" promo-blocked?
                     " | barrier_blocked=" barrier-blocked?
                     " | cow_branches=" expanded-cow
                     " | tail_effects=" tail-count
                     " | live_slabs=" live-after))))))

(def (verify-actor-nursery-storm num-actors rpc-count)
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
     (lambda ()
       (let rel ((i 0))
         (when (fx< i num-actors)
           (let ((s (vector-ref seqs i)))
             (when s (vector-set! seqs i #f) (emmu-seq-release-all! s)))
           (rel (fx+ i 1))))
       (emmu-seq-release-all! root))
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
                            (<- protocol: proto:/kont-verify-rpc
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
                           (<- protocol: proto:/kont-verify-rpc
                               ('never (--> 'unreachable))))))
                     (spawn-w (fx+ i 1))))
                 (with-nursery
                   (lambda (tn)
                     (let lp ((i 0))
                       (when (fx< i rpc-count)
                         (let ((rid i) (tag (string-append "trace-" (number->string i))))
                           (nursery-spawn tn
                             (lambda ()
                               (with-actor-context (list (cons 'trace tag) (cons 'rid rid))
                                 (lambda ()
                                   (let ((rep (actor-call srv ['eval rid (actor-context-ref 'trace)]
                                                          proto:/kont-verify-rpc timeout: 10)))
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
                                   (cons (cons i (actor-call-async srv ['inc i] proto:/kont-verify-rpc timeout: 10))
                                         acc))
                               acc)))
                       (bh-cs (let lp ((i 0) (acc '()))
                                (if (fx< i 8)
                                  (lp (fx+ i 1)
                                      (cons (actor-call-async srv 'blackhole proto:/kont-verify-rpc timeout: 5)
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
           (live-after (emmu-arena-live-blocks arena))
           (s-ok (atomic-fxbox-ref sync-ok (memory-order acquire)))
           (a-ok (atomic-fxbox-ref async-ok (memory-order acquire)))
           (aban (atomic-fxbox-ref abandoned (memory-order acquire)))
           (c-ok (fx= (atomic-fxbox-ref ctx-ok (memory-order acquire)) 1)))
      (emmu-arena-destroy! arena)
      (assert-true 'actor-sync-rpcs (fx= s-ok rpc-count))
      (assert-true 'actor-async-rpcs (fx= a-ok rpc-count))
      (assert-true 'actor-abandoned (fx= aban 8))
      (assert-true 'actor-ctx-preserved c-ok)
      (assert-true 'actor-zero-orphans (null? survivors))
      (assert-true 'actor-zero-leak (fx= live-after 0))
      (displayln "ACTOR_NURSERY_OK | actors=" num-actors
                 " | sync_rpcs=" s-ok " | async_rpcs=" a-ok
                 " | abandoned=" aban " | ctx_ok=" c-ok
                 " | orphans=" (length survivors)
                 " | live_slabs=" live-after))))

(def (verify-parallel-cow-scoring num-tasks)
  (let* ((arena (emmu-arena-create (+ (* num-tasks 2) 16) 4096))
         (root (emmu-seq-create arena 16))
         (seqs (make-vector num-tasks #f))
         (done (make-fx-counter 0))
         (sum (make-fx-counter 0)))
    (emmu-seq-append-new-block! root)
    (let lp ((i 0))
      (when (fx< i num-tasks)
        (vector-set! seqs i (emmu-seq-fork root))
        (lp (fx+ i 1))))
    (with-cleanup
     (lambda ()
       (let rel ((i 0))
         (when (fx< i num-tasks)
           (emmu-seq-release-all! (vector-ref seqs i))
           (rel (fx+ i 1))))
       (emmu-seq-release-all! root))
     (lambda ()
       (parallel-range 0 num-tasks
         (lambda (idx)
           (emmu-seq-append-new-block! (vector-ref seqs idx))
           (fx-counter-add! sum (fx+ idx 1))
           (fx-counter-add! done 1)))))
    (let ((live-after (emmu-arena-live-blocks arena))
          (d (fx-counter-ref done))
          (s (fx-counter-ref sum))
          (expected (fxquotient (fx* num-tasks (fx+ num-tasks 1)) 2)))
      (emmu-arena-destroy! arena)
      (assert-true 'parallel-done (fx= d num-tasks))
      (assert-true 'parallel-sum (fx= s expected))
      (assert-true 'parallel-zero-leak (fx= live-after 0))
      (displayln "PARALLEL_COW_OK | tasks=" d " | sum=" s " | live_slabs=" live-after))))

;;; Upstream conformance probe for Lean Phase C51 Theorem 4
;;; (`rejected_oneshot_preserves_live_state` in
;;; `Srfi226BarrierFullExtentAndOneshotPrecheckRefinement.lean`).
(def (probe-upstream-barrier-precheck)
  ;; Capture a one-shot continuation INSIDE a continuation barrier, return it
  ;; OUTSIDE the barrier, then invoke it from outside (attempting to ENTER the
  ;; barrier, which SRFI-226 MUST reject). Phase C51 Theorem 4 requires that a
  ;; rejected invocation leaves the live one-shot unconsumed.
  (let ((tag (ctrl.make-continuation-prompt-tag 'c51-probe))
        (captured-k #f)
        (raised? #f))
    (ctrl.call-with-continuation-prompt
      (lambda ()
        (ctrl.call-with-continuation-barrier
          (lambda ()
            (ctrl.call/1cc
              (lambda (k)
                (set! captured-k k)
                'captured-inside-barrier)
              tag)))
        (with-catch
          (lambda (_e) (set! raised? #t) 'blocked)
          (lambda () (captured-k 'illegal-entry-into-barrier))))
      tag
      values)
    (let* ((consumed? (and captured-k (ctrl.one-shot-continuation-consumed? captured-k)))
           (verdict (if (and raised? (not consumed?))
                      'preserves-live
                      'burned-before-barrier-check)))
      (displayln "UPSTREAM_PRECHECK_PROBE | barrier_raised=" raised?
                 " | consumed_after_fail=" consumed?
                 " | verdict=" verdict))))

(def (main . _args)
  (verify-runtime-kinds)
  (verify-oneshot-cas-and-barrier 64 16)
  (verify-actor-nursery-storm 32 128)
  (verify-parallel-cow-scoring 128)
  (probe-upstream-barrier-precheck)
  (displayln "CONCURRENCY_RUNTIME_VERIFY_OK"))
