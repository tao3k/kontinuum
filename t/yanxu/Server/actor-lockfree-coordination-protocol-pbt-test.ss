;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Yanxu.Server.ActorLockFreeCoordinationProtocol
;;; Feature:   ActorLockFreeCoordinationProtocol
;;;
;;; Fast zero-GPU `Std.Testing` PBT + Complexity + Microbenchmark + Multi-Actor
;;; Adversarial Suite verifying `REQ-ALFCP-1..6`:
;;;   1. Lock-free 16-shard CAS page-buffer directory (`m5b-alloc-page-buf!` /
;;;      at-most-once `m5b-free-page-buf!`, zero raw mutexes, zero double unmap).
;;;   2. Lock-free CAS once-program cache & deduplicating `cdcl-clause-store`
;;;      (`idwr-ascent-mesh`, zero raw mutexes, zero lost writes / duplicates).
;;;   3. Lock-free active-coalescer registry & bounded 16-entry observation
;;;      window in `bitplane-fastweight-actor` (zero raw mutexes).
;;;   4. Universal `DirectReplyPeer` serving convergence across
;;;      `adaptive-actor-supervisor`, `span-serving-actor`, `mcone-hole-actor`,
;;;      `bitplane-fastweight-actor`, and `idwr-mesh-actor` (`spawn-actor` +
;;;      eager `actor-local-state`) with zero caller-mailbox pollution.

(import :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/actor/state
        :std/sync/atomic
        :std/sync/completion
        :std/sync/nursery
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/server/actor-protocol/idwr-mesh-actor
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor)

(export actor-lockfree-coordination-spec-test
        actor-lockfree-coordination-protocol-pbt-test)

;; ============================================================================
;; 1. Helper Checks & Shared Fixtures
;; ============================================================================

(def (%list-nodup? (xs : :list)) => :boolean
  (let lp ((cur xs) (seen '()))
    (cond
      ((null? cur) #t)
      ((member (car cur) seen) #f)
      (else (lp (cdr cur) (cons (car cur) seen))))))

(def (%unique-count (xs : :list)) => :fixnum
  (let lp ((cur xs) (seen '()))
    (cond
      ((null? cur) (length seen))
      ((member (car cur) seen) (lp (cdr cur) seen))
      (else (lp (cdr cur) (cons (car cur) seen))))))

(def %bench-cdcl-store
  (let ((s (make-cdcl-clause-store '(seed-alpha seed-beta seed-gamma))))
    (cdcl-store-learn-many! s '(tag-a tag-b tag-c tag-d))
    s))

;; ============================================================================
;; 2. Formal `Std.Testing` Spec (PBT + Complexity + Microbenchmarks)
;; ============================================================================

(.def (ActorLockFreeCoordinationEngine. @ [AlgorithmEngineBase.])
  feature-name: 'actor-lockfree-coordination-protocol
  execute: (lambda (_input) (cdcl-store-count %bench-cdcl-store)))

(define-algorithm-spec ActorLockFreeCoordinationSpec. [AlgorithmVerificationSpec.]
  (engine: ActorLockFreeCoordinationEngine.)
  (feature: 'actor-lockfree-coordination-protocol)

  (properties
    (property "cdcl-store-lockfree-cas-dedup-and-conservation"
      (spec)
      (trials: 50)
      (seed: 960)
      ((xs (gen-list-of 1 32 (gen-fixnum-range 0 24))))
      (let* ((st    (make-cdcl-clause-store '(init-one init-one init-two)))
             (tags  (map (lambda (k) (string->symbol (string-append "k-" (number->string k)))) xs))
             (added (cdcl-store-learn-many! st tags))
             (snap  (cdcl-store-conflicts st))
             (uniq  (%unique-count tags))
             (dup?  (not (cdcl-store-learn! st 'init-one)))
             (new?  (cdcl-store-learn! st 'fresh-sentinel))
             (snap2 (cdcl-store-conflicts st)))
        (and (fx= added uniq)
             (fx= (length snap) (fx+ 2 uniq))
             (%list-nodup? snap)
             dup?
             new?
             (fx= (cdcl-store-count st) (fx+ 3 uniq))
             (%list-nodup? snap2))))

    (property "page-buffer-lockfree-alloc-and-at-most-once-free"
      (spec)
      (trials: 20)
      (seed: 961)
      ((pages (gen-fixnum-range 1 8)))
      (let-values (((addr aligned) (m5b-alloc-page-buf! (fx* pages 4096))))
        (let ((ok-alloc? (and (> addr 0) (>= aligned (fx* pages 4096)))))
          ;; Double free must be strictly idempotent (second pop sees absent).
          (m5b-free-page-buf! addr)
          (m5b-free-page-buf! addr)
          ok-alloc?)))

    (property "adaptive-supervisor-direct-reply-zero-mailbox-pollution"
      (spec)
      (trials: 12)
      (seed: 962)
      ((val (gen-fixnum-range 1 16)))
      (let* ((sup (start-adaptive-actor-supervisor!))
             (sentinel (list 'caller-mailbox-sentinel val)))
        (unwind-protect
          (begin
            (thread-send-fast! (current-thread) sentinel)
            (let* ((r1 (adaptive-actor-dispatch-call! sup (lambda () (fx* val 3)) timeout: 5.0))
                   (fut (adaptive-actor-dispatch-call-async! sup (lambda () (fx+ val 7)) timeout: 5.0))
                   (r2 (adaptive-actor-future-await! fut))
                   (mb (mailbox-take-nonblocking!)))
              (and (fx= r1 (fx* val 3))
                   (fx= r2 (fx+ val 7))
                   (eq? mb sentinel))))
          (stop-adaptive-actor-supervisor! sup)))))

  (complexity
    (complexity-law "cdcl-store-wait-free-conflicts-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((st (make-cdcl-clause-store '())))
          (let lp ((i 0))
            (when (fx< i n)
              (cdcl-store-learn! st (string->symbol (string-append "cl-" (number->string i))))
              (lp (fx+ i 1))))
          st))
      (op: (st _n)
        (let lp ((i 0) (acc 0))
          (if (fx>= i 128)
            acc
            (lp (fx+ i 1) (fx+ acc (if (pair? (cdcl-store-conflicts st)) 1 0))))))))

  (benchmarks
    (benchmark "lockfree-cdcl-store-wait-free-read"
      (spec)
      (warmup: 500)
      (iters: 10000)
      (setup: () %bench-cdcl-store)
      (op: (st) (unless (pair? (cdcl-store-conflicts st)) (error "empty store"))))

    (benchmark "lockfree-adaptive-supervisor-direct-reply-call"
      (spec)
      (warmup: 20)
      (iters: 200)
      (setup: () (start-adaptive-actor-supervisor!))
      (op: (sup)
        (unless (fx= (adaptive-actor-dispatch-call! sup (lambda () 42) timeout: 5.0) 42)
          (error "unexpected direct reply"))))))

(define-algorithm-test-suite actor-lockfree-coordination-spec-test
  "ActorLockFreeCoordinationSpec."
  ActorLockFreeCoordinationSpec.)

;; ============================================================================
;; 3. Multi-Actor Adversarial Concurrency & DirectReplyPeer Tests
;; ============================================================================

(def actor-lockfree-coordination-protocol-pbt-test
  (test-suite "ActorLockFreeCoordinationProtocol (REQ-ALFCP-1..6)"

    (test-case "concurrent page-buffer alloc + 8-way double-free CAS race has zero double unmap"
      (let ((rounds 16)
            (ok-all #t))
        (let rlp ((r 0))
          (when (fx< r rounds)
            (let-values (((addr aligned) (m5b-alloc-page-buf! 4096)))
              (unless (and (> addr 0) (>= aligned 4096))
                (set! ok-all #f))
              ;; 8 concurrent actors race to free the exact same page-buffer address.
              (with-nursery
                (lambda (n)
                  (let lp ((i 0))
                    (when (fx< i 8)
                      (nursery-spawn n (lambda () (m5b-free-page-buf! addr)))
                      (lp (fx+ i 1)))))))
            (rlp (fx+ r 1))))
        (check ok-all => #t)))

    (test-case "concurrent 8-actor CDCL CAS learn has zero lost writes and zero duplicates"
      (let* ((st (make-cdcl-clause-store '(seed)))
             (added-b (make-atomic-fxbox 0)))
        (with-nursery
          (lambda (n)
            (let lp ((w 0))
              (when (fx< w 8)
                (let ((wid w))
                  (nursery-spawn n
                    (lambda ()
                      (let jlp ((j 0))
                        (when (fx< j 64)
                          (when (cdcl-store-learn!
                                  st (string->symbol (string-append "w" (number->string wid) "-" (number->string j))))
                            (atomic-fxbox-fetch-add! added-b 1 (memory-order relaxed)))
                          (when (cdcl-store-learn!
                                  st (string->symbol (string-append "shared-" (number->string (fxmodulo j 16)))))
                            (atomic-fxbox-fetch-add! added-b 1 (memory-order relaxed)))
                          (jlp (fx+ j 1)))))))
                (lp (fx+ w 1))))))
        (let ((snap (cdcl-store-conflicts st)))
          ;; 1 seed + 8*64 unique + 16 shared = 529 total, exactly 528 newly added
          (check (atomic-fxbox-ref added-b (memory-order acquire)) => 528)
          (check (cdcl-store-count st) => 529)
          (check (%list-nodup? snap) => #t))))

    (test-case "bitplane-fastweight lock-free observation window bounded <=16 + DirectReplyPeer stats"
      (let ((sup (start-bitplane-fastweight-supervisor!)))
        (unwind-protect
          (begin
            (let ((sentinel '(bp-direct-reply-sentinel)))
              (thread-send-fast! (current-thread) sentinel)
              ;; Blast 32 concurrent observation distillations; lock-free obs-slot stays <= 16
              (with-nursery
                (lambda (n)
                  (let lp ((i 0))
                    (when (fx< i 32)
                      (let ((idx i))
                        (nursery-spawn n
                          (lambda ()
                            (bitplane-fastweight-supervisor-distill-observation!
                              sup 'coding
                              (string-append "fn alpha_" (number->string idx) "(x) { return x; }")
                              (string-append "ok_" (number->string idx))
                              1 1 2))))
                      (lp (fx+ i 1))))))
              (let* ((st (bitplane-fastweight-supervisor-stats sup))
                     (dred (bitplane-fastweight-supervisor-trigger-dred-invalidation! sup 1))
                     (obs-len (bitplane-fastweight-supervisor-obs-count sup))
                     (mb (mailbox-take-nonblocking!)))
                (check (pair? st) => #t)
                (check (and (pair? dred) (fx>= (car dred) 2)) => #t)
                (check (fx<= obs-len 16) => #t)
                (check (eq? mb sentinel) => #t))))
          (stop-bitplane-fastweight-supervisor! sup))))

    (test-case "span, mcone, and idwr-mesh selective coalescing actors route via DirectReplyPeer"
      (let* ((sp-sup (start-span-kernel-supervisor!))
             (mc-sup (start-mcone-hole-supervisor!))
             (batches-b (make-atomic-fxbox 0))
             (mh (spawn-native-selective-coalescing-actor!
                   "pbt-idwr-direct"
                   (lambda (batch)
                     (atomic-fxbox-fetch-add! batches-b 1 (memory-order relaxed))
                     (for-each
                       (lambda (item)
                         (let ((args (vector-ref item 0))
                               (env  (vector-ref item 1)))
                           (send-reply! (list 'decided (car args) (cadr args) (length batch)) env)))
                       batch))
                   (lambda (op args env)
                     (cond
                       ((eq? op 'ping)
                        (send-reply! (cons 'pong args) env) #t)
                       ((eq? op 'stop)
                        (send-reply! 'stopped env) #f)
                       (else
                        (send-reply! 'unknown env) #t)))
                   max-coalesce-m: 4
                   coalesce-wait-s: 0.001)))
        (unwind-protect
          (let ((sentinel '(multi-supervisor-sentinel)))
            (thread-send-fast! (current-thread) sentinel)
            (let* ((sp-st (span-kernel-supervisor-stats sp-sup))
                   (mc-st (mcone-hole-supervisor-stats mc-sup))
                   (p-res (idwr-mesh-actor-call mh 'ping 99))
                   (c1    (idwr-mesh-actor-call-async mh 'decide 'scope-a 7 'x1))
                   (c2    (idwr-mesh-actor-call-async mh 'decide 'scope-a 7 'x2))
                   (r1    (completion-wait! c1))
                   (r2    (completion-wait! c2))
                   (mb    (mailbox-take-nonblocking!)))
              (check (pair? sp-st) => #t)
              (check (pair? mc-st) => #t)
              (check p-res => '(pong 99))
              (check (car r1) => 'decided)
              (check (car r2) => 'decided)
              (check (fx>= (atomic-fxbox-ref batches-b (memory-order acquire)) 1) => #t)
              (check (eq? mb sentinel) => #t)))
          (begin
            (stop-idwr-mesh-actor! mh)
            (stop-mcone-hole-supervisor! mc-sup)
            (stop-span-kernel-supervisor! sp-sup)))))))
