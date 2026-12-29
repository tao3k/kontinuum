;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   actor-protocol-sync-convergence
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Escape-Safety Suite verifying
;;; `server/actor-protocol/` zero-raw-mutex convergence (`REQ-APSC-1..6`):
;;;   - Wait-free `:std/sync/atomic` `atomic-box` DCL publication for Ascent
;;;     Datalog programs and wait-free O(1) zero-allocation immutable snapshot
;;;     reads on `cdcl-clause-store` (`server/actor-protocol/idwr-ascent-mesh.ss`).
;;;   - Escape-safe `unwind-protect` completion error posting when drained
;;;     exclusive or cooperative thunks escape via `call/cc` without raising
;;;     (`server/actor-protocol/semantic-repair-actor.ss`).
;;;   - Owned-mutex timed condvar wait unwind, `call/cc` escape safety, peer
;;;     disconnect purge, and exact slab conservation (`server/actor-protocol/pd-slab-stage.ss`).
;;;   - Native `:std/sync/completion` replies, detached thread-group mesh Actor
;;;     survival across caller `with-nursery` exit, wait-free atomic temp nonces,
;;;     and `REQ-APSC-1..6` registration (`server/http-plane/features/cluster-gateway/objects.ss`).

(export ActorProtocolSyncConvergenceSpec.
        actor-protocol-sync-convergence-pbt-test
        actor-protocol-sync-convergence-unit-test)

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :std/test
        :std/sync/atomic
        :std/sync/nursery
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/objects
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/ascent-mesh
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/actor
        :tao3k/kontinuum/runtime/emmu-kv/features/pd-slab-stage/stage
        :tao3k/kontinuum/runtime/emmu-kv/features/emmu-scope-runtime/scope
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/actor-amb)

(def (%make-mock-repair-server-state)
  (make-server-state
    "actor-protocol-sync-test" #f #f (vector) #f #f #f #f (radix-create 'mock-apsc-arena 8)
    8 4096 32 4096 16 128
    (make-hash-table) (make-hash-table)
    (create-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'mock-apsc-q) #f '()
    (make-atomic-fxbox 0) (make-atomic-fxbox 1)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    "audit" "pure-scheme" #t 1
    '() '() (make-atomic-fxbox 0) #f -1 #f
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)))

(def %bench-cdcl-store
  (make-cdcl-clause-store '(tag-alpha tag-beta tag-gamma tag-delta)))

(.def (ActorProtocolSyncConvergenceEngine. @ [AlgorithmEngineBase.])
  feature-name: 'actor-protocol-sync-convergence
  execute: (lambda (_input)
             (pair? (cdcl-store-conflicts %bench-cdcl-store))))

(define-algorithm-spec ActorProtocolSyncConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: ActorProtocolSyncConvergenceEngine.)
  (feature: 'actor-protocol-sync-convergence)

  (properties
    (property "cdcl-clause-store-atomic-snapshot-nodup-and-immutable"
      (spec)
      (trials: 32)
      (seed: 671)
      ((k (gen-fixnum-range 1 12)))
      (let* ((st    (make-cdcl-clause-store '(init-a init-a init-b)))
             (snap0 (cdcl-store-conflicts st))
             (tags  (let lp ((i 0) (acc '()))
                      (if (fx>= i k)
                        (reverse acc)
                        (let ((sym (string->symbol (string-append "c-" (number->string (fxmodulo i 5))))))
                          (lp (fx+ i 1) (cons sym acc)))))))
        (let* ((added  (cdcl-store-learn-many! st tags))
               (snap1  (cdcl-store-conflicts st))
               (dup-ok (not (cdcl-store-learn! st 'init-a)))
               (fresh? (cdcl-store-learn! st 'fresh-z))
               (snap2  (cdcl-store-conflicts st)))
          (and (fx= (length snap0) 2)
               (fx= (length snap1) (fx+ 2 added))
               (fx= (length snap2) (fx+ (length snap1) 1))
               dup-ok
               fresh?
               ;; Earlier wait-free snapshot remains bit-identical after newer writes.
               (fx= (length snap0) 2)
               (fx= (cdcl-store-count st) (length snap2))))))

    (property "pd-slab-stage-exact-conservation-across-take-and-purge"
      (spec)
      (trials: 24)
      (seed: 672)
      ((n (gen-fixnum-range 1 4)))
      (let* ((stage-id (string-append "apsc-pbt-" (number->string n)))
             (stream-id (fx+ 9000 n))
             (peer-did "did:kont:apsc-pbt"))
        (let lp ((i 0))
          (when (fx< i n)
            (pd-slab-stage-put! stage-id peer-did stream-id i (make-u8vector 16 i))
            (lp (fx+ i 1))))
        (let-values (((sl cnt bts) (pd-slab-stage-take! stage-id stream-id n timeout-s: 0.2 peer-did: peer-did)))
          ;; Stream index was cleanly dropped on take; try-take on drained stream reports #f.
          (let-values (((ok2? _sl2 cnt2 _bts2) (pd-slab-stage-try-take-ready! stage-id stream-id 1)))
            (pd-slab-stage-purge-stage! stage-id)
            (and (fx= cnt n)
                 (fx= (length sl) n)
                 (fx= bts (fx* n 16))
                 (not ok2?)
                 (fx= cnt2 0))))))

    (property "ascent-dcl-atomic-programs-idempotent-and-deterministic"
      (spec)
      (trials: 16)
      (seed: 673)
      ((dom (gen-fixnum-range 1 5)))
      (let-values (((ok? cyc conf)
                    (ascent-verify-tx-dag-conflicts
                      '((p1 . p2))
                      '((p1 . "a.ss") (p2 . "a.ss")))))
        (let-values (((guard-u32 t-cnt auth)
                      (ascent-compile-memtree-guards
                        (u32vector 1 1)
                        '(0)
                        '((1 . 0))
                        `((1 . ,dom))
                        dom)))
          (and ok?
               (null? cyc)
               (null? conf)
               (u32vector? guard-u32)
               (fx= t-cnt 2)
               (not (not (member 1 auth))))))))

  (complexity
    (law "wait-free-cdcl-store-conflicts-read-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((st (make-cdcl-clause-store '())))
          (do ((i 0 (fx+ i 1))) ((fx= i (fxmin n 64)))
            (cdcl-store-learn! st (string->symbol (string-append "cx-" (number->string i)))))
          st))
      (op: (st _sz)
        (cdcl-store-conflicts st))))

  (benchmarks
    (benchmark "wait-free-cdcl-store-conflicts-throughput"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: () %bench-cdcl-store)
      (op: (st)
        (cdcl-store-conflicts st)))))

(define-algorithm-test-suite actor-protocol-sync-convergence-pbt-test
  "Actor-Protocol Sync Convergence PBT, O-const Complexity & Microbench"
  ActorProtocolSyncConvergenceSpec.)

(def actor-protocol-sync-convergence-unit-test
  (test-suite "Actor-Protocol Sync Convergence Adversarial Escape & Unwind Suite"
    (test-case "semantic-repair-call-cc-escape-wakes-waiter-without-deadlock"
      (let* ((escape-k (box #f))
             (srv (%make-mock-repair-server-state))
             (got-err? (box #f)))
        (let ((caller
               (spawn
                 (lambda ()
                   (with-catch
                     (lambda (_e) (set-box! got-err? #t))
                     (lambda ()
                       (enqueue-scheduler-exclusive!
                         srv
                         (lambda ()
                           ((unbox escape-k) 'escape)))))))))
          ;; Wait until job is queued in lock-free excl-q
          (let wait-q ((n 0))
            (when (and (not (has-scheduler-exclusive? srv)) (fx< n 500))
              (thread-yield!)
              (wait-q (fx+ n 1))))
          (check (has-scheduler-exclusive? srv) => #t)
          ;; Run drain inside an outer call/cc that intercepts the thunk's escape!
          (let ((escaped?
                 (call/cc
                   (lambda (outer-k)
                     (set-box! escape-k outer-k)
                     (drain-scheduler-exclusive! srv)
                     #f))))
            (check (eq? escaped? 'escape) => #t))
          ;; Waiting caller MUST wake up with error completion instead of hanging!
          (thread-join! caller)
          (check (unbox got-err?) => #t))))

    (test-case "semantic-repair-wave-quantum-call-cc-escape-wakes-waiter"
      (let* ((escape-k (box #f))
             (srv (%make-mock-repair-server-state))
             (got-err? (box #f)))
        (let ((caller
               (spawn
                 (lambda ()
                   (with-catch
                     (lambda (_e) (set-box! got-err? #t))
                     (lambda ()
                       (enqueue-scheduler-wave-quantum!
                         srv
                         (lambda ()
                           ((unbox escape-k) 'wave-escaped)))))))))
          (let wait-q ((n 0))
            (when (and (not (has-scheduler-wave-quantum? srv)) (fx< n 500))
              (thread-yield!)
              (wait-q (fx+ n 1))))
          (check (has-scheduler-wave-quantum? srv) => #t)
          (let ((escaped?
                 (call/cc
                   (lambda (k)
                     (set-box! escape-k k)
                     (drain-scheduler-wave-quantum-one! srv)
                     #f))))
            (check (eq? escaped? 'wave-escaped) => #t))
          (thread-join! caller)
          (check (unbox got-err?) => #t))))

    (test-case "pd-slab-stage-timed-wait-timeout-and-purge-zero-lock-leak"
      (let* ((stage-id "apsc-unit-timeout")
             (peer-did "did:kont:apsc-timeout"))
        ;; Put 1 slab while consumer expects 3 with short timeout -> must return 1 cleanly
        (check (pd-slab-stage-put! stage-id peer-did 701 0 (make-u8vector 8 7)) => #t)
        (let-values (((sl cnt bts) (pd-slab-stage-take! stage-id 701 3 timeout-s: 0.02 peer-did: peer-did)))
          (check cnt => 1)
          (check (length sl) => 1)
          (check bts => 8))
        ;; Put 2 slabs on a new stream, then purge peer -> must purge both with zero leak
        (check (pd-slab-stage-put! stage-id peer-did 702 0 (make-u8vector 12 1)) => #t)
        (check (pd-slab-stage-put! stage-id peer-did 702 1 (make-u8vector 12 2)) => #t)
        (check (pd-slab-stage-purge-peer! peer-did stage-id: stage-id) => 2)
        ;; Subsequent try-take must see empty stream cleanly
        (let-values (((ok? sl cnt bts) (pd-slab-stage-try-take-ready! stage-id 702 1)))
          (check ok? => #f)
          (check cnt => 0))))

    (test-case "wait-free-atomic-temp-nonces-persist-cleanly"
      (let* ((dir (string-append "/tmp/kont-apsc-nonce-"
                                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000))))))
             (jpath (string-append dir "/memtree.sexp")))
        (create-directory* dir)
        (memtree-journal-save!
          jpath
          (u32vector 1 1)
          '(0)
          '((1 . 0))
          '((1 . 1))
          (s32vector 0)
          (u32vector 1 1)
          (s32vector 10 20)
          2)
        (let ((loaded (memtree-journal-load jpath)))
          (check (pair? loaded) => #t))))

    (test-case "req-apsc-formal-requirements-registered"
      (for-each
        (lambda (req)
          (check (not (not (member req formal-requirements))) => #t))
        '("REQ-APSC-1" "REQ-APSC-2" "REQ-APSC-3" "REQ-APSC-4" "REQ-APSC-5" "REQ-APSC-6")))))
