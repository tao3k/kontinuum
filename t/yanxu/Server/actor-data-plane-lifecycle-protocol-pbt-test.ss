;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Yanxu.Server.ActorDataPlaneLifecycleProtocol
;;; Feature:   ActorDataPlaneLifecycleProtocol
;;;
;;; Fast Zero-GPU `Std.Testing` PBT, O-const Complexity Gate, Microbenchmarks,
;;; and Live Multi-Actor Adversarial Tests for `REQ-NADPLP-1..6`:
;;;   1. Packed `(closed-bit | active-ops)` Drain-Before-Destroy on
;;;      `branch-lease-table` (0 use-after-free, idempotent close, fail-closed).
;;;   2. Zero-mutex 16-shard lock-free `pd-slab-stage` concurrent put/take/purge.
;;;   3. Zero-mutex lock-free CAS sliding-window restart escalation on
;;;      `adaptive-actor-supervisor`.
;;;   4. Zero-thread `DirectReplyPeer` + `Completion` `native-actor-direct-call`
;;;      leaving caller mailbox sentinel 100% untouched.
;;;   5. Hardware-adaptive `adaptive-data-plane-max-workers` & pressure antitonicity.

(import :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/actor/state
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor
        :tao3k/kontinuum/runtime/emmu-kv/features/branch-lease-lane/lane
        :tao3k/kontinuum/runtime/residency/features/shm-slab-lane/lane
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool)

(export actor-data-plane-lifecycle-spec-test
        actor-data-plane-lifecycle-protocol-pbt-test)

(def (%make-echo-local-actor)
  (let* ((ready (make-completion 'nadplp-echo-ready))
         (th    (spawn-actor
                  (lambda ()
                    (actor-local-state)
                    (completion-try-post! ready #t)
                    (let lp ()
                      (<- protocol: "/tao3k/kontinuum/nadplp-echo/v1"
                          (['ping v]
                           (--> (cons 'pong v))
                           (lp))
                          ('stop
                           (--> 'stopped)))))
                  '() 'nadplp-echo (make-detached-thread-group 'nadplp-echo))))
    (completion-wait! ready)
    (LocalActor th)))

(.def (NativeActorDataPlaneLifecycleEngine. @ [AlgorithmEngineBase.])
  feature-name: 'actor-data-plane-lifecycle-protocol
  execute: (lambda (_input)
             (let ((hw (make-adaptive-hardware-sample 8 4 12 32768 65536 12288 128 0)))
               (adaptive-data-plane-max-workers hardware-sample: hw))))

(define-algorithm-spec NativeActorDataPlaneLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorDataPlaneLifecycleEngine.)
  (feature: 'actor-data-plane-lifecycle-protocol)

  (properties
    (property "adaptive-data-plane-workers-bounded-and-antitone"
      (spec)
      (trials: 60)
      (seed: 950)
      ((pc  (gen-fixnum-range 0 16))
       (ec  (gen-fixnum-range 0 16))
       (p1  (gen-fixnum-range 0 100))
       (p2  (gen-fixnum-range 0 100))
       (cnt (gen-fixnum-range 1 32)))
      (let* ((p-lo (fxmin p1 p2))
             (p-hi (fxmax p1 p2))
             (hw   (make-adaptive-hardware-sample pc ec (fx+ pc ec) 32768 65536 12288 128 0))
             (cap  (adaptive-data-plane-max-workers hardware-sample: hw))
             (w-lo (shm-par-choose-workers cnt 131072 p-lo cap))
             (w-hi (shm-par-choose-workers cnt 131072 p-hi cap)))
        (and (fx>= cap 1)
             (fx>= w-lo 1) (fx<= w-lo cap)
             (fx>= w-hi 1) (fx<= w-hi cap)
             (fx<= w-hi w-lo))))

    (property "lockfree-slab-stage-put-take-conservation"
      (spec)
      (trials: 32)
      (seed: 951)
      ((k    (gen-fixnum-range 1 8))
       (blen (gen-fixnum-range 16 128)))
      (let* ((sid (fx+ 70000 (fx* k 13)))
             (stg "nadplp-pbt-stage"))
        (do ((i 0 (fx+ i 1))) ((fx>= i k))
          (pd-slab-stage-put! stg "did:pbt" sid i (make-u8vector blen (fxand i #xff))))
        (let-values (((sl cnt bts) (pd-slab-stage-take! stg sid k timeout-s: 1.0 peer-did: "did:pbt")))
          (and (fx= cnt k)
               (fx= (length sl) k)
               (fx= bts (fx* k blen))))))

    (property "branch-lease-drain-before-destroy-fail-closed"
      (spec)
      (trials: 20)
      (seed: 952)
      ((slots (gen-fixnum-range 8 64)))
      (let ((t (open-branch-lease-table! slots)))
        (let* ((open-before (not (branch-lease-table-closed? t)))
               (act-before  (branch-lease-table-active-ops t))
               (w0          (branch-lease-slot-word t 0))
               (_           (close-branch-lease-table! t))
               (_           (close-branch-lease-table! t))
               (closed-now  (branch-lease-table-closed? t))
               (act-after   (branch-lease-table-active-ops t))
               (rejected?   (with-catch (lambda (_) #t)
                              (lambda () (branch-lease-slot-word t 0) #f))))
          (and open-before (fx= act-before 0) (integer? w0)
               closed-now (fx= act-after 0) rejected?)))))

  (complexity
    (complexity-law "adaptive-data-plane-workers-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n) (cons n (make-adaptive-hardware-sample 8 4 12 65536 131072 16384 128 0)))
      (op: (fx _n)
        (let ((n  (car fx))
              (hw (cdr fx))
              (acc 0))
          (let lp ((i 0))
            (if (fx>= i 100)
              acc
              (begin
                (set! acc (fx+ acc (shm-par-choose-workers
                                     n 65536 (fxmodulo (fx* i 17) 100)
                                     (adaptive-data-plane-max-workers hardware-sample: hw))))
                (lp (fx+ i 1)))))))))

  (benchmarks
    (benchmark "lockfree-pd-slab-stage-put-take-roundtrip"
      (spec)
      (warmup: 20)
      (iters: 200)
      (setup: () (make-u8vector 64 7))
      (op: (u)
        (pd-slab-stage-put! "nadplp-bench" "did:b" 101 0 u)
        (let-values (((_sl cnt _bts) (pd-slab-stage-take! "nadplp-bench" 101 1 timeout-s: 1.0 peer-did: "did:b")))
          (unless (fx= cnt 1) (error "unexpected slab take count" cnt)))))

    (benchmark "direct-reply-peer-local-actor-call"
      (spec)
      (warmup: 20)
      (iters: 200)
      (setup: () (%make-echo-local-actor))
      (op: (peer)
        (let ((r (native-actor-direct-call peer ['ping 42] "/tao3k/kontinuum/nadplp-echo/v1" timeout: 2.0)))
          (unless (equal? r '(pong . 42)) (error "unexpected direct call reply" r)))))))

(define-algorithm-test-suite actor-data-plane-lifecycle-spec-test
  "NativeActorDataPlaneLifecycleSpec."
  NativeActorDataPlaneLifecycleSpec.)

(def actor-data-plane-lifecycle-protocol-pbt-test
  (test-suite "ActorDataPlaneLifecycleProtocol (REQ-NADPLP-1..6)"

    (test-case "DirectReplyPeer native-actor-direct-call preserves caller mailbox sentinel"
      (let* ((peer (%make-echo-local-actor))
             (me   (current-thread)))
        (thread-send-fast! me '(caller-sentinel-untouched . 999))
        (let* ((r1 (native-actor-direct-call peer ['ping 11] "/tao3k/kontinuum/nadplp-echo/v1" timeout: 2.0))
               (c2 (native-actor-direct-call-async peer ['ping 22] "/tao3k/kontinuum/nadplp-echo/v1" timeout: 2.0))
               (r2 (completion-wait! c2))
               (st (native-actor-direct-call peer 'stop "/tao3k/kontinuum/nadplp-echo/v1" timeout: 2.0))
               (kept (mailbox-take-nonblocking!)))
          (check r1 => '(pong . 11))
          (check r2 => '(pong . 22))
          (check st => 'stopped)
          (check kept => '(caller-sentinel-untouched . 999)))))

    (test-case "Lock-free pd-slab-stage concurrent put/take/purge preserves live=0"
      (let* ((stg "nadplp-live-concurrent-stage")
             (n-streams 24)
             (slabs-per 4)
             (done-c (make-completion 'nadplp-stage-done))
             (rem-b  (make-atomic-fxbox n-streams))
             (tg     (make-detached-thread-group 'nadplp-stage-race)))
        (do ((s 0 (fx+ s 1))) ((fx>= s n-streams))
          (let ((sid (fx+ 90000 s)))
            (spawn-actor
              (lambda ()
                (actor-local-state)
                (do ((b 0 (fx+ b 1))) ((fx>= b slabs-per))
                  (pd-slab-stage-put! stg "did:race-peer" sid b (make-u8vector 32 (fxand b #xff))))
                (when (fx= (fxmodulo sid 2) 0)
                  (pd-slab-stage-take! stg sid slabs-per timeout-s: 2.0 peer-did: "did:race-peer"))
                (when (fx= (atomic-fxbox-fetch-add! rem-b -1 (memory-order acquire-release)) 1)
                  (completion-try-post! done-c #t)))
              '() 'nadplp-stage-worker tg)))
        (completion-wait! done-c)
        (let ((purged (pd-slab-stage-purge-peer! "did:race-peer" stage-id: stg)))
          (check (fx= purged (fx* (fxquotient n-streams 2) slabs-per)) => #t)
          (check (pd-slab-stage-purge-stage! stg) => 0))))

    (test-case "Lock-free adaptive-actor-supervisor CAS restart-window escalates irreversibly"
      (let* ((hw  (make-adaptive-hardware-sample 4 2 6 16384 32768 8192 128 0))
             (sup (start-adaptive-actor-supervisor!
                    hardware-sample: hw max-restarts: 2 restart-window-ms: 5000)))
        (unwind-protect
          (let* ((d1 (adaptive-actor-trigger-shard-fault! sup 0 'f1))
                 (d2 (adaptive-actor-trigger-shard-fault! sup 0 'f2))
                 (d3 (adaptive-actor-trigger-shard-fault! sup 0 'f3))
                 (d4 (adaptive-actor-trigger-shard-fault! sup 0 'f4)))
            (check d1 => 'restarted)
            (check d2 => 'restarted)
            (check d3 => 'escalated)
            (check d4 => 'escalated)
            (check (adaptive-actor-supervisor-escalated? sup) => #t)
            (check (adaptive-actor-supervisor-restarts-total sup) => 2))
          (stop-adaptive-actor-supervisor! sup))))

    (test-case "Concurrent branch-lease-table close drains active ops with zero use-after-free"
      (let* ((t      (open-branch-lease-table! 64))
             (tg     (make-detached-thread-group 'nadplp-bst-race))
             (done-c (make-completion 'nadplp-bst-done))
             (rem-b  (make-atomic-fxbox 4))
             (ok-b   (make-atomic-fxbox 0))
             (rej-b  (make-atomic-fxbox 0)))
        (do ((w 0 (fx+ w 1))) ((fx>= w 4))
          (spawn-actor
            (lambda ()
              (actor-local-state)
              (do ((k 0 (fx+ k 1))) ((fx>= k 200))
                (with-catch
                  (lambda (_) (atomic-fxbox-fetch-add! rej-b 1 (memory-order relaxed)))
                  (lambda ()
                    (branch-lease-slot-word t (fxmodulo k 64))
                    (atomic-fxbox-fetch-add! ok-b 1 (memory-order relaxed)))))
              (when (fx= (atomic-fxbox-fetch-add! rem-b -1 (memory-order acquire-release)) 1)
                (completion-try-post! done-c #t)))
            '() 'nadplp-bst-worker tg))
        (close-branch-lease-table! t)
        (completion-wait! done-c)
        (check (branch-lease-table-closed? t) => #t)
        (check (branch-lease-table-active-ops t) => 0)
        (check (fx= (fx+ (atomic-fxbox-ref ok-b (memory-order acquire))
                         (atomic-fxbox-ref rej-b (memory-order acquire)))
                    800) => #t)))))
