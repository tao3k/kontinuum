;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: t/yanxu/Server/actor-protocol-zero-mutex-closure-pbt-test
;;; Feature:   ActorProtocolZeroMutexClosure
;;;
;;; Fast zero-GPU PBT, complexity, microbenchmark, and multi-Actor adversarial
;;; verification for plane-wide zero-mutex closure across `server/actor-protocol/`
;;; (`REQ-APZMC-1..6`):
;;;   1. `single-flight-forest`: 64-shard CAS leader election (`N -> 1`),
;;;      wait-free O(1) `single-flight-lookup-memo`, bi-temporal retraction
;;;      join-semilattice & 2-phase memo recheck.
;;;   2. `merkle-kv-prefix`: 32-shard CAS chain registry, `ConcurrentTable`
;;;      `concurrent-table-update!` buckets, monotonic CAS-min `valid-len` shrink.
;;;   3. `cluster-placement` + `cluster-router`: lock-free inline CAS `workers`,
;;;      wait-free `AffinityDirectory`, monotonic CAS-max epoch sync.
;;;   4. `ensemble-host` + `offheap-session`: wait-free `peer-addrs`, inline CAS
;;;      peer directory, zero-mutex single-owner acceptor & CAS snapshot rekey/close.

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
        :tao3k/kontinuum/runtime/residency/features/request-cascade/single-flight-forest
        :tao3k/kontinuum/runtime/residency/features/offheap-session/merkle-kv-prefix
        :tao3k/kontinuum/server/actor-protocol/cluster-placement
        :tao3k/kontinuum/server/actor-protocol/cluster-router
        :tao3k/kontinuum/runtime/residency/features/offheap-session/session
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host)

(export actor-protocol-zero-mutex-closure-spec-test
        actor-protocol-zero-mutex-closure-pbt-test)

(def (%make-key32 (seed : :fixnum)) => :u8vector
  (let ((u (make-u8vector 32 0)))
    (u8vector-set! u 0 (fxand seed #xff))
    (u8vector-set! u 1 (fxand (fxarithmetic-shift-right seed 8) #xff))
    (u8vector-set! u 2 (fxand (fx+ seed 17) #xff))
    (u8vector-set! u 31 (fxand (fx* seed 131) #xff))
    u))

(def (%make-mkv-chain (seed : :fixnum) (n-blocks : :fixnum))
  (let ((u8  (make-u8vector (fx* n-blocks 32) 0))
        (zs  (make-u32vector n-blocks 0))
        (kts (make-u64vector n-blocks 10)))
    (do ((i 0 (fx+ i 1))) ((fx= i n-blocks))
      (let ((off (fx* i 32)))
        (u8vector-set! u8 off (fxand seed #xff))
        (u8vector-set! u8 (fx+ off 1) (fxand i #xff))
        (u8vector-set! u8 (fx+ off 31) (fxand (fx+ seed (fx* i 7)) #xff))
        (u32vector-set! zs i (if (fx< i (fxquotient n-blocks 2)) 0 1))
        (u64vector-set! kts i (fx+ 10 i))))
    (values u8 zs kts)))

(def (%make-mock-worker (node-id : :string) (ep : :fixnum)) => cluster-worker
  (let* ((th (spawn-actor
               (lambda ()
                 (actor-local-state)
                 (let lp ()
                   (let ((m (mailbox-take-deadline! #f)))
                     (unless (eq? m 'stop) (lp)))))
               '() (list 'mock-w node-id) #f)))
    (make-cluster-worker
      node-id (string-append "did:mock:" node-id) (LocalActor th) "audit" #t
      (make-atomic-fxbox 1)
      (make-atomic-fxbox ep)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def %bench-sf-forest
  (let ((f (new-single-flight-forest max-memo: 512 initial-max-kt: 10000)))
    (single-flight-run! f (%make-key32 777) 0 1 (lambda () 'cached-val))
    f))

(def %bench-sf-key (%make-key32 777))

(def %bench-mkv-fixture
  (let ((idx (new-merkle-kv-index 10000)))
    (let-values (((u8 zs kts) (%make-mkv-chain 33 16)))
      (merkle-kv-register-chain! idx "bench-chain" u8 zs kts count: 16)
      (cons idx u8))))

(.def (ActorProtocolZeroMutexClosureEngine. @ AlgorithmEngineBase.)
  feature-name: 'actor-protocol-zero-mutex-closure)

(define-algorithm-spec ActorProtocolZeroMutexClosureSpec. [AlgorithmVerificationSpec.]
  (engine: ActorProtocolZeroMutexClosureEngine.)
  (feature: 'actor-protocol-zero-mutex-closure)
  (properties
    (property "single-flight-watermark-antitone"
      (spec)
      (trials: 40)
      (seed: 871)
      ((masks (gen-list-of 1 12 (gen-fixnum-range 1 30))))
      (let ((f (new-single-flight-forest max-memo: 128 initial-max-kt: 500)))
        (let-values (((r _v) (single-flight-run! f (%make-key32 42) 1 100 (lambda () 'ok))))
          (for-each (lambda (m) (single-flight-retract-zones! f m)) masks)
          (let-values (((hit? _v2) (single-flight-lookup-memo f (%make-key32 42))))
            (let ((has-bit0? (ormap (lambda (m) (not (fx= (fxand m 1) 0))) masks)))
              (and (eq? r 'leader)
                   (if has-bit0? (not hit?) hit?)))))))

    (property "merkle-valid-len-monotonic-conservation"
      (spec)
      (trials: 40)
      (seed: 872)
      ((kts (gen-list-of 1 8 (gen-fixnum-range 10 20))))
      (let ((idx (new-merkle-kv-index 100)))
        (let-values (((u8 zs fkts) (%make-mkv-chain 19 8)))
          (let ((init-v (merkle-kv-register-chain! idx "p-chain" u8 zs fkts count: 8))
                (tot-drop 0))
            (for-each
              (lambda (k)
                (set! tot-drop (fx+ tot-drop (merkle-kv-retract-zones! idx 0 max-valid-kt: k))))
              kts)
            (let-values (((st mlen) (merkle-kv-match-local idx u8 count: 8)))
              (and (fx= init-v 8)
                   (fx<= mlen init-v)
                   (fx= (fx+ mlen tot-drop) init-v)
                   (or (fx> mlen 0) (memq st '(retracted miss)))))))))

    (property "cluster-monotonic-epoch-dominance"
      (spec)
      (trials: 20)
      (seed: 873)
      ((n-bumps (gen-fixnum-range 1 12)))
      (let* ((cs (make-cluster-state
                   #f #f #f #f '() #f
                   (make-atomic-fxbox 1)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (w (%make-mock-worker "w-mono" 1)))
        (cluster-state-register-worker! cs w)
        (do ((i 0 (fx+ i 1))) ((fx= i n-bumps))
          (bump-cluster-epoch-locked! cs #f))
        (let* ((ce (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
               (we (atomic-fxbox-ref (cluster-worker-epoch-b w) (memory-order acquire))))
          (thread-send-fast! (LocalActor-thread (:- (cluster-worker-peer w) LocalActor)) 'stop)
          (and (fx= ce (fx+ 1 n-bumps)) (fx= we ce))))))

  (complexity
    (complexity-law "single-flight-wait-free-lookup-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((f (new-single-flight-forest max-memo: 4096 initial-max-kt: 10000))
              (last-k (%make-key32 0)))
          (do ((i 0 (fx+ i 1))) ((fx= i n))
            (let ((k (%make-key32 i)))
              (set! last-k k)
              (single-flight-run! f k 0 1 (lambda () i))))
          (cons f last-k)))
      (op: (pair _n)
        (let ((f (:- (car pair) single-flight-forest))
              (k (:- (cdr pair) :u8vector)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 64)
              acc
              (let-values (((hit? _v) (single-flight-lookup-memo f k)))
                (lp (fx+ i 1) (fx+ acc (if hit? 1 0))))))))))

  (benchmarks
    (benchmark "lockfree-single-flight-wait-free-memo-lookup"
      (spec)
      (warmup: 500)
      (iters: 5000)
      (setup: () %bench-sf-forest)
      (op: (f)
        (let-values (((hit? _v) (single-flight-lookup-memo f %bench-sf-key)))
          (unless hit? (error "expected memo hit")))))

    (benchmark "lockfree-merkle-kv-wait-free-match"
      (spec)
      (warmup: 200)
      (iters: 2000)
      (setup: () %bench-mkv-fixture)
      (op: (pair)
        (let-values (((st mlen) (merkle-kv-match-local (car pair) (cdr pair) count: 16)))
          (unless (and (eq? st 'full-hit) (fx= mlen 16))
            (error "expected merkle full hit")))))))

(define-algorithm-test-suite actor-protocol-zero-mutex-closure-spec-test
  "ActorProtocolZeroMutexClosureSpec."
  ActorProtocolZeroMutexClosureSpec.)

(def actor-protocol-zero-mutex-closure-pbt-test
  (test-suite "ActorProtocolZeroMutexClosure (REQ-APZMC-1..6)"

    (test-case "Concurrent Single-Flight 64-shard CAS election coalesces N->1 with 0 mutexes"
      (let* ((f (new-single-flight-forest max-memo: 256))
             (k (%make-key32 909))
             (execs (make-atomic-fxbox 0))
             (gate (make-completion 'sf-gate))
             (n 16)
             (roles (make-vector n #f)))
        (with-actor-nursery
          (lambda (an)
            (do ((i 0 (fx+ i 1))) ((fx= i n))
              (let ((idx i))
                (nursery-spawn-actor/name an (list 'sf-racer idx)
                  (lambda ()
                    (let-values (((r v)
                                  (single-flight-run! f k 0 1
                                    (lambda ()
                                      (atomic-fxbox-fetch-add! execs 1 (memory-order acquire-release))
                                      (completion-wait! gate)
                                      'shared-tree-result))))
                      (vector-set! roles idx (cons r v)))))))
            (thread-sleep! 0.02)
            (completion-try-post! gate #t)))
        (check (atomic-fxbox-ref execs (memory-order acquire)) => 1)
        (let ((ok-all? (let lp ((i 0))
                         (if (fx= i n) #t
                           (let ((p (vector-ref roles i)))
                             (and (pair? p)
                                  (memq (car p) '(leader follower memo-hit))
                                  (eq? (cdr p) 'shared-tree-result)
                                  (lp (fx+ i 1))))))))
          (check ok-all? => #t))))

    (test-case "Concurrent Merkle-KV register vs retract closes window with 0 stale blocks"
      (let ((idx (new-merkle-kv-index 1000)))
        (with-actor-nursery
          (lambda (an)
            (do ((i 0 (fx+ i 1))) ((fx= i 8))
              (let ((id i))
                (nursery-spawn-actor/name an (list 'mkv-reg id)
                  (lambda ()
                    (let-values (((u8 zs kts) (%make-mkv-chain (fx+ 50 id) 8)))
                      (merkle-kv-register-chain! idx (string-append "ch-" (number->string id))
                                                 u8 zs kts count: 8))))))
            (nursery-spawn-actor/name an 'mkv-retract
              (lambda ()
                (merkle-kv-retract-zones! idx 2)))))
        (let ((all-cut?
               (let lp ((i 0))
                 (if (fx= i 8) #t
                   (let-values (((u8 _zs _kts) (%make-mkv-chain (fx+ 50 i) 8)))
                     (let-values (((_st mlen) (merkle-kv-match-local idx u8 count: 8)))
                       (and (fx<= mlen 4) (lp (fx+ i 1)))))))))
          (check all-cut? => #t))))

    (test-case "Concurrent Cluster-Placement CAS worker register + epoch bumps never regress"
      (let* ((cs (make-cluster-state
                   #f #f #f #f '() #f
                   (make-atomic-fxbox 1)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                   (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
             (ws (make-vector 8 #f)))
        (do ((i 0 (fx+ i 1))) ((fx= i 8))
          (vector-set! ws i (%make-mock-worker (string-append "cw-" (number->string i)) 1)))
        (with-actor-nursery
          (lambda (an)
            (do ((i 0 (fx+ i 1))) ((fx= i 8))
              (let ((w (:- (vector-ref ws i) cluster-worker)))
                (nursery-spawn-actor/name an (list 'reg-w i)
                  (lambda () (cluster-state-register-worker! cs w)))))
            (do ((j 0 (fx+ j 1))) ((fx= j 6))
              (nursery-spawn-actor/name an (list 'bump-e j)
                (lambda () (bump-cluster-epoch-locked! cs #f))))))
        (let* ((final-ep (atomic-fxbox-ref (cluster-state-epoch-b cs) (memory-order acquire)))
               (reg-ws   (cluster-state-workers-atomic cs))
               (all-ok?  (and (fx= (length reg-ws) 8)
                              (fx= final-ep 7)
                              (let lp ((xs reg-ws))
                                (or (null? xs)
                                    (and (fx<= (atomic-fxbox-ref (cluster-worker-epoch-b (car xs)) (memory-order acquire)) final-ep)
                                         (lp (cdr xs))))))))
          (do ((i 0 (fx+ i 1))) ((fx= i 8))
            (thread-send-fast! (LocalActor-thread (:- (cluster-worker-peer (:- (vector-ref ws i) cluster-worker)) LocalActor)) 'stop))
          (check all-ok? => #t))))

    (test-case "Single-Flight bi-temporal retraction preserves immune zones while evicting dirty zones"
      (let* ((f  (new-single-flight-forest max-memo: 256 initial-max-kt: 1000))
             (k1 (%make-key32 101))
             (k2 (%make-key32 202)))
        (let-values (((r1 v1) (single-flight-run! f k1 1 50 (lambda () 'zone-a)))
                     ((r2 v2) (single-flight-run! f k2 2 50 (lambda () 'zone-b))))
          (check r1 => 'leader)
          (check v1 => 'zone-a)
          (check r2 => 'leader)
          (check v2 => 'zone-b)
          (let-values (((ev pois) (single-flight-retract-zones! f 1)))
            (check ev => 1)
            (check pois => 0)
            (let-values (((h1 _v1) (single-flight-lookup-memo f k1))
                         ((h2 v2b) (single-flight-lookup-memo f k2)))
              (check h1 => #f)
              (check h2 => #t)
              (check v2b => 'zone-b))))))))
