;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: t/yanxu/Server
;;; Feature:   ActorRaceQuorumStreamProtocol
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Multi-Actor Concurrency Suite verifying
;;; `ActorRaceQuorumStreamProtocol` (`REQ-NARQS-1..6`):
;;;   - Lock-free zero-condvar `stream-race-arbiter` exact-once bitmask settlement,
;;;     linearizable winner publication & 16-shard `race-cancel-fence`
;;;     (`runtime/concurrency/race-coordinator.ss`).
;;;   - Completion-backed zero-condvar `calm-quorum-collector` replay rejection,
;;;     monotone early-wakeup & non-monotone full frontier closure.
;;;   - Lock-free 3-state `micro-stream-broker` `wake-comp-slot` Dekker exchange,
;;;     sticky wake-pending delivery & inline-atomic `two-queue-merger`
;;;     (`runtime/concurrency/micro-stream.ss`, `runtime/concurrency/ws-steal-pool.ss`).
;;;   - Zero-thread `DirectReplyPeer` callback dispatch & pipelined
;;;     `cluster-fanout-branches!` (`server/actor-protocol/cluster-router.ss`,
;;;     `server/actor-protocol/cluster-race-quorum-dispatch.ss`).

(export NativeActorRaceQuorumStreamSpec.
        actor-race-quorum-stream-protocol-pbt-test
        actor-race-quorum-stream-protocol-unit-test)

(import :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/actor/state
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/race-coordinator
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/server/actor-protocol/cluster-router)

(def (%al/narqs al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

(def %bench-race-fence (new-race-cancel-fence 64))
(def %bench-race-box   (race-acquire-fence-box! %bench-race-fence "narqs-bench"))

(.def (NativeActorRaceQuorumStreamEngine. @ [AlgorithmEngineBase.])
  feature-name: 'actor-race-quorum-stream-protocol
  execute: (lambda (_input)
             (not (race-box-cancelled-at-epoch? %bench-race-box 1))))

(define-algorithm-spec NativeActorRaceQuorumStreamSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorRaceQuorumStreamEngine.)
  (feature: 'actor-race-quorum-stream-protocol)

  (properties
    (property "stream-race-arbiter-exact-once-settlement-and-single-winner"
      (spec)
      (trials: 32)
      (seed: 911)
      ((n (gen-fixnum-range 1 12)))
      (let* ((wins (make-atomic-fxbox 0))
             (arb  (new-stream-race-arbiter
                     "narqs-pbt-race" 10 n
                     (lambda (_idx _pl)
                       (atomic-fxbox-fetch-add! wins 1 (memory-order relaxed))))))
        ;; Stale epoch proposal rejected
        (let ((stale? (stream-race-propose! arb 0 9 'stale)))
          ;; All shards propose; only the first succeeds
          (let lp ((i 0))
            (when (fx< i n)
              (stream-race-propose! arb i 10 (cons 'win i))
              ;; Intentional duplicate settlement per shard MUST be ignored!
              (stream-race-record-shard-done-once! arb i)
              (stream-race-record-shard-done-once! arb i)
              (lp (fx+ i 1))))
          (let-values (((st widx wpl _ep) (stream-race-await-winner! arb 0.1)))
            (let ((drained (stream-race-await-drained! arb 0.1)))
              (and (not stale?)
                   (eq? st 'won)
                   (fx= widx 0)
                   (equal? wpl '(win . 0))
                   (fx= (atomic-fxbox-ref wins (memory-order acquire)) 1)
                   (fx= drained n)
                   (fx= (%al/narqs (stream-race-stats arb) 'stale_proposal_rejects) 1)))))))

    (property "micro-stream-broker-three-state-wake-and-conservation"
      (spec)
      (trials: 24)
      (seed: 912)
      ((n (gen-fixnum-range 1 16)))
      (let ((brk (new-micro-stream-broker)))
        ;; Explicit wake BEFORE consumer waits sets sticky WAKE_PENDING token
        (micro-stream-wake! brk)
        (let-values (((r0 _e0) (micro-stream-wait-or-drain! brk 8 0.5)))
          ;; Enqueue `n` alternating rows and verify exact conservation
          (let lp ((i 0))
            (when (fx< i n)
              (let ((lane (if (fx= (fxand i 1) 0) 'watched 'peer)))
                (micro-stream-submit! brk (make-step-row (fx+ i 1) i #f 0 i lane #f)))
              (lp (fx+ i 1))))
          (let-values (((rows ep) (micro-stream-drain-batch! brk (fx+ n 4))))
            (and (null? r0)
                 (fx= (length rows) n)
                 (fx= ep 1)
                 (two-queue-empty? (micro-stream-broker-merger brk))
                 (fx= (%al/narqs (micro-stream-stats brk) 'imported_total) n))))))

    (property "calm-quorum-completion-replay-guard-and-closure"
      (spec)
      (trials: 24)
      (seed: 913)
      ((n (gen-fixnum-range 2 8)))
      (let* ((k    (fxmax 1 (fxquotient n 2)))
             (col  (new-calm-quorum-collector k n #t #f))
             (col2 (new-calm-quorum-collector k n #f #f)))
        ;; Duplicate issuer-0 replay must not satisfy quorum
        (calm-quorum-submit! col 'iss-0 'v0)
        (calm-quorum-submit! col 'iss-0 'v0-dup)
        (let lp ((i 1))
          (when (fx< i k)
            (calm-quorum-submit! col (string->symbol (string-append "iss-" (number->string i))) i)
            (lp (fx+ i 1))))
        (let-values (((st1 res1 _cl1) (calm-quorum-await! col 0.1)))
          ;; Non-monotone collector settles all `n` issuers cleanly
          (let lp2 ((i 0))
            (when (fx< i n)
              (if (fx< i k)
                (calm-quorum-submit! col2 i i)
                (calm-quorum-record-error! col2 i 'err))
              (lp2 (fx+ i 1))))
          (let-values (((st2 res2 cl2) (calm-quorum-await! col2 0.1)))
            (and (eq? st1 'quorum-met)
                 (fx= (length res1) k)
                 (fx= (%al/narqs (calm-quorum-stats col) 'duplicate_replays_rejected) 1)
                 (eq? st2 'quorum-met)
                 (fx= (length res2) k)
                 cl2))))))

  (complexity
    (law "inline-atomic-race-winner-read-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((arb (new-stream-race-arbiter "cx" 1 n #f)))
          (stream-race-propose! arb 0 1 'winner)
          arb))
      (op: (arb _sz)
        (stream-race-winner-idx arb))))

  (benchmarks
    (benchmark "lock-free-stream-race-arbiter-propose-and-settle"
      (spec)
      (iters: 8000)
      (warmup: 800)
      (samples: 3)
      (setup: () #f)
      (op: (_s)
        (let ((arb (new-stream-race-arbiter "b" 1 2 #f)))
          (stream-race-propose! arb 0 1 'ok)
          (stream-race-record-shard-done-once! arb 0)
          (stream-race-record-shard-done-once! arb 1)
          (stream-race-winner-idx arb))))

    (benchmark "lock-free-micro-stream-submit-and-drain"
      (spec)
      (iters: 10000)
      (warmup: 1000)
      (samples: 3)
      (setup: ()
        (cons (new-micro-stream-broker)
              (make-step-row 1 0 #f 0 7 'watched #f)))
      (op: (pr)
        (let ((brk (car pr)) (row (cdr pr)))
          (micro-stream-submit! brk row)
          (micro-stream-drain-batch! brk 4))))))

(define-algorithm-test-suite actor-race-quorum-stream-protocol-pbt-test
  "Native Actor Race, CALM Quorum & Micro-Stream Zero-Condvar PBT, O-const & Microbench"
  NativeActorRaceQuorumStreamSpec.)

(def (%spawn-mock-direct-worker (nid : :string) (win? : :boolean))
  (let ((th (spawn-actor
              (lambda ()
                (actor-local-state)
                (let lp ()
                  (<- protocol: proto:/kontinuum-engine
                      (['tree-repair-race-shard-epoch _rid _ep _req _p _mt _rx _dl _pm _br _md _mr]
                       (--> `((winner-idx . ,(if win? 0 -1))
                              (cancelled-by-coordinator . ,(not win?))
                              (branches . ,(if win?
                                             (list `((full-text . ,(string-append "direct:" nid))))
                                             '()))))
                       (lp))
                      (['cancel-tree-race-epoch _rid _ep]
                       (--> '((status . cancelled)))
                       (lp))
                      (['calm-fast val]
                       (--> (cons nid val))
                       (lp))
                      ('stop
                       (--> 'stopped)))))
              '() (string->symbol (string-append "narqs-w-" nid)) #f)))
    (LocalActor th)))

(def actor-race-quorum-stream-protocol-unit-test
  (test-suite "Native Actor Race, CALM, Micro-Stream & DirectReplyPeer Adversarial Suite"
    (test-case "micro-stream-broker-sticky-wake-and-concurrent-producers-zero-lost-wake"
      (let* ((brk   (new-micro-stream-broker))
             (total 256)
             (got   (make-atomic-fxbox 0))
             (stop  (make-atomic-fxbox 0))
             (cons-th
              (spawn-actor
                (lambda ()
                  (actor-local-state)
                  (let lp ()
                    (when (or (fx< (atomic-fxbox-ref got (memory-order acquire)) total)
                              (fx= (atomic-fxbox-ref stop (memory-order acquire)) 0))
                      (let-values (((rows _ep) (micro-stream-wait-or-drain! brk 16 0.2)))
                        (when (pair? rows)
                          (atomic-fxbox-fetch-add! got (length rows) (memory-order release)))
                        (lp)))))
                '() 'narqs-broker-cons #f)))
        (let ((prods
               (let mk ((p 0) (acc '()))
                 (if (fx>= p 8)
                   acc
                   (let ((th (spawn-actor
                               (lambda ()
                                 (let slp ((i 0))
                                   (when (fx< i 32)
                                     (let ((wk (micro-stream-next-wait-key! brk)))
                                       (micro-stream-submit! brk
                                         (make-step-row wk p #f i i (if (fx< p 4) 'watched 'peer) #f)))
                                     (slp (fx+ i 1)))))
                               '() (list 'narqs-prod p) #f)))
                     (mk (fx+ p 1) (cons th acc)))))))
          (for-each thread-join! prods)
          (atomic-fxbox-set! stop 1 (memory-order release))
          (micro-stream-wake! brk)
          (thread-join! cons-th)
          (check (atomic-fxbox-ref got (memory-order acquire)) => total)
          (check (two-queue-empty? (micro-stream-broker-merger brk)) => #t))))

    (test-case "direct-reply-zero-thread-cluster-race-calm-and-pipelined-fanout"
      (let* ((p0 (%spawn-mock-direct-worker "d0" #t))
             (p1 (%spawn-mock-direct-worker "d1" #f))
             (p2 (%spawn-mock-direct-worker "d2" #f))
             (router (start-cluster-router!)))
        (unwind-protect
          (begin
            (cluster-call router ['register-worker "d0" "did:d0" p0 "audit" #t])
            (cluster-call router ['register-worker "d1" "did:d1" p1 "audit" #t])
            (cluster-call router ['register-worker "d2" "did:d2" p2 "audit" #t])
            (let ((rres (cluster-call router
                          ['distributed-tree-race "narqs-direct-race" "p" ".*" #f 2
                           '((8 ()) (8 ()) (8 ())) 1 #t])))
              (check (%al/narqs rres 'winner-node-id) => "d0")
              (check (%al/narqs rres 'winner-json) => "direct:d0")
              (check (%al/narqs rres 'settled-shards) => 3)
              (check (%al/narqs rres 'cancel-broadcasts-sent) => 2))
            (let ((cres (cluster-call router
                          ['calm-quorum-dispatch 2 #t
                           '((calm-fast a) (calm-fast b) (calm-fast c))
                           5.0 #t "narqs-calm-cancel"])))
              (check (%al/narqs cres 'status) => 'quorum-met)
              (check (fx>= (length (%al/narqs cres 'results '())) 2) => #t))
            (let ((fres (cluster-fanout-branches! router '((linear-mode . "audit"))
                          '((cluster-stats) (credit-stats) (verify-route-epoch 2)))))
              (check (length fres) => 3)
              (check (list? (car fres)) => #t)))
          (begin
            (cluster-call router 'stop)
            (for-each (lambda (p) (engine-actor-call p 'stop)) (list p0 p1 p2))))))

    (test-case "empty-race-arbiter-preposted-zero-hang"
      (let ((arb (new-stream-race-arbiter "empty" 1 0 #f)))
        ;; Out-of-bounds proposal on 0-shard arbiter must be rejected!
        (check (stream-race-propose! arb 0 1 'oob) => #f)
        (check (stream-race-record-shard-done-once! arb 0) => #f)
        (let-values (((st widx _pl _ep) (stream-race-await-winner! arb 0.1)))
          (check st => 'no-winner)
          (check widx => -1)
          (check (stream-race-await-drained! arb 0.1) => 0))))

    (test-case "race-arbiter-oob-rejected-and-over-58-shards-exact-once"
      (let ((arb (new-stream-race-arbiter "wide-128" 5 128 #f)))
        (check (stream-race-propose! arb -1 5 'neg) => #f)
        (check (stream-race-propose! arb 128 5 'oob) => #f)
        (check (stream-race-propose! arb 127 5 'valid-127) => #t)
        (check (stream-race-winner-idx arb) => 127)
        (check (stream-race-record-shard-done-once! arb -1) => #f)
        (check (stream-race-record-shard-done-once! arb 128) => #f)
        ;; Verify exact-once across both inline (<58) and overflow (>=58) bitmask words
        (for-each
          (lambda (idx)
            (check (stream-race-record-shard-done-once! arb idx) => #t)
            (check (stream-race-record-shard-done-once! arb idx) => #f))
          '(0 57 58 59 115 116 127))
        (check (%al/narqs (stream-race-stats arb) 'settled_shards) => 7)
        (check (%al/narqs (stream-race-stats arb) 'stale_proposal_rejects) => 2)))

    (test-case "calm-quorum-closed-frontier-rejects-excess-issuers-and-counts-err-dups"
      (let ((col (new-calm-quorum-collector 2 3 #f #f)))
        (check (calm-quorum-record-error! col 'w0 'e0) => #t)
        (check (calm-quorum-record-error! col 'w0 'e0-dup) => #f)
        (check (calm-quorum-record-error! col 'w1 'e1) => #t)
        (check (calm-quorum-submit! col 'w2 'ok2) => #t)
        ;; Frontier is now closed (3/3 settled, only 1 ok < k=2 -> impossible).
        ;; Rogue 4th issuer MUST NOT overflow settled or flip impossible -> met!
        (check (calm-quorum-submit! col 'rogue-w3 'ok3) => #f)
        (check (calm-quorum-record-error! col 'rogue-w4 'e4) => #f)
        (let-values (((st res cl?) (calm-quorum-await! col 0.1)))
          (check st => 'quorum-impossible)
          (check cl? => #t)
          (check (length res) => 1)
          (check (%al/narqs (calm-quorum-stats col) 'duplicate_replays_rejected) => 3))))

    (test-case "micro-stream-piggybacking-consumer-wakes-on-primary-unwind-zero-deadlock"
      (let* ((brk (new-micro-stream-broker))
             (c1 (spawn-actor
                   (lambda ()
                     (micro-stream-wait-or-drain! brk 4 0.04))
                   '() 'narqs-c1 #f)))
        ;; Wait deterministically until C1 has installed its SLEEPING Completion
        (let spin ((n 0))
          (when (and (not (Completion? (micro-stream-broker-wake-comp-slot brk)))
                     (fx< n 500000))
            (thread-yield!)
            (spin (fx+ n 1))))
        ;; C2 piggybacks on C1's SLEEPING Completion with NO timeout (#f) and NO
        ;; external `micro-stream-wake!`: when C1's 40ms timed wait expires and
        ;; unwinds SLEEPING -> IDLE, C1 MUST post its Completion so C2 wakes cleanly!
        (let ((c2 (spawn-actor
                    (lambda ()
                      (let-values (((rows _ep) (micro-stream-wait-or-drain! brk 4 #f)))
                        (length rows)))
                    '() 'narqs-c2 #f)))
          (thread-join! c1 1.0 'c1-timeout)
          (let ((r2 (thread-join! c2 1.0 'c2-deadlock)))
            (check r2 => 0)))))

    (test-case "race-cancel-fence-duplicate-epoch-single-winner-and-clear-coherency"
      (let ((rf (new-race-cancel-fence 32)))
        (check (race-cancel-with-epoch! rf "r-coh" 5) => #t)
        (check (race-cancel-with-epoch! rf "r-coh" 5) => #f)
        (check (race-cancelled-at-epoch? rf "r-coh" 5) => #t)
        (check (race-cancelled-at-epoch? rf "r-coh" 6) => #f)
        ;; Clearing older epoch 4 must keep epoch 5 active
        (check (race-clear-fence! rf "r-coh" 4) => #f)
        (check (race-cancelled-at-epoch? rf "r-coh" 5) => #t)
        ;; Clearing epoch 5 cleans fence cleanly
        (check (race-clear-fence! rf "r-coh" 5) => #t)
        (check (race-cancelled-at-epoch? rf "r-coh" 5) => #f)
        (let ((st (race-fence-stats rf)))
          (check (%al/narqs st 'cancels_total) => 1)
          (check (%al/narqs st 'stale_cancels_ignored) => 1))))))
