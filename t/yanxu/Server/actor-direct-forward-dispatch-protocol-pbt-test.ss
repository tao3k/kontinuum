;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: t/yanxu/Server
;;; Feature:   ActorDirectForwardDispatchProtocol
;;;
;;; Fast zero-GPU `Std.Testing` Property-Based Testing, O-const Complexity,
;;; Microbenchmark & Adversarial Multi-Actor Concurrency Suite verifying
;;; `ActorDirectForwardDispatchProtocol` (`REQ-NADFDP-1..6`):
;;;   - Hardware-adaptive dispatch worker sizing (`compute-adaptive-dispatch-workers`,
;;;     `resolve-adaptive-dispatch-workers`) bounds & pressure antitonicity.
;;;   - Persistent native `spawn-actor` dispatch pool packed lock-free admission,
;;;     exception-safe exact-once reply settlement, closed fail-closed rejection,
;;;     and strict 4-step Drain-Before-Stop close (`actor-dispatch-pool.ss`).
;;;   - Zero-thread `DirectReplyPeer` single-hop proxy forwarding exact-once
;;;     settlement, duplicate suppression, stale-seqno rejection, and end-to-end
;;;     `cluster-router` single-hop `LocalActor` forwarding (`cluster-router.ss`).

(export ActorDirectForwardDispatchSpec.
        actor-direct-forward-dispatch-protocol-pbt-test
        actor-direct-forward-dispatch-protocol-unit-test)

(import :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/actor-protocol/engine-actor
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/server/actor-protocol/cluster-router
        (only-in :tao3k/kontinuum/server/actor-protocol/idwr-triplane-tx
                 GpuModelProposerEngine.
                 RemoteFastRpcEvaluatorEngine.
                 make-remote-fastrpc-evaluator-engine)
        (only-in :tao3k/kontinuum/server/actor-protocol/idwr-markov-moe-mesh
                 MarkovExpertTrajectoryPredictor.
                 ZeroCopyMetalMoeActuator.
                 SlidingWindowMoeScheduler.
                 make-markov-expert-predictor
                 markov-predictor-observe-wave!
                 markov-predictor-predict-layer
                 markov-predictor-stats
                 make-zero-copy-metal-moe-actuator
                 metal-moe-actuator-close!
                 make-sliding-window-moe-scheduler
                 sliding-moe-close!)
        (only-in :tao3k/kontinuum/server/actor-protocol/serve-ensemble
                 serve-ensemble-teardown-fault-count
                 reset-serve-ensemble-teardown-fault-count!
                 stop-serve-ensemble-listener!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
                 actor-worker-pool-teardown-fault-count
                 reset-actor-worker-pool-teardown-fault-count!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 ws-steal-pool-teardown-fault-count
                 reset-ws-steal-pool-teardown-fault-count!)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops
                 cont-word-pack
                 +CONT-STATE-PENDING+
                 +CONT-MODE-ONE-SHOT+)
        (only-in :tao3k/kontinuum/runtime/concurrency/continuation-core
                 make-continuation-resource
                 make-frame-demand-descriptor)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 +ACTOR-CONT-PENDING+
                 make-suspended-actor
                 suspended-actor-state
                 create-kont-actor-scheduler
                 actor-exec-clone-actor!
                 actor-exec-lane-c-rollback-drop-faults
                 actor-exec-continuation-metrics-alist
                 actor-exec-continuation-scheduler-close!)
        (only-in :tao3k/kontinuum/server/actor-protocol/engine-direct-lanes
                 engine-companion-teardown-fault-count
                 reset-engine-companion-teardown-fault-count!
                 stop-engine-companion-thread!)
        (only-in :tao3k/kontinuum/server/actor-protocol/cluster-race-quorum-dispatch
                 cluster-waiter-cancel-fault-count
                 reset-cluster-waiter-cancel-fault-count!)
        (only-in :tao3k/kontinuum/server/actor-protocol/idwr-mesh-actor
                 idwr-mesh-actor-teardown-fault-count
                 reset-idwr-mesh-actor-teardown-fault-count!)
        (only-in :tao3k/kontinuum/server/actor-protocol/idwr-formal-oracles
                 idwr-tcp-teardown-fault-count
                 reset-idwr-tcp-teardown-fault-count!))

(def (%al/nadfdp al k (defval #f))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) defval)))

;; Pure O(1) engine for `Std.Testing` complexity harness.
(.def (ActorDirectForwardDispatchEngine. @ [AlgorithmEngineBase.])
  feature-name: 'actor-direct-forward-dispatch-protocol
  execute: (lambda (_input)
             (compute-adaptive-dispatch-workers 8 4 0 32 #f)))

;; Helper: lightweight native `spawn-actor` mock worker implementing
;; `proto:/kontinuum-engine` for zero-GPU end-to-end cluster-router tests.
(def (%spawn-mock-engine-actor! (node-tag : :string))
  (let ((th (spawn-actor
              (lambda ()
                (actor-local-state)
                (let lp ()
                  (<- protocol: proto:/kontinuum-engine
                      (['generate-repairable req-id _pr _mt _rx _cd _ps _fb _rf _mr]
                       (--> `((accepted . #t)
                              (req-id . ,req-id)
                              (worker-tag . ,node-tag)
                              (direct-forward . #t)))
                       (lp))
                      (['tree-repair-race req-id _pr _mt _rx _cd _ps _bs _rm _mr]
                       (--> `((winner-idx . 0)
                              (req-id . ,req-id)
                              (worker-tag . ,node-tag)
                              (direct-forward . #t)))
                       (lp))
                      (['release-sessions sids]
                       (--> (length sids))
                       (lp))
                      ('stop
                       (--> 'stopped)))))
              '() (list 'mock-eng node-tag) #f)))
    (LocalActor th)))

(define-algorithm-spec ActorDirectForwardDispatchSpec. [AlgorithmVerificationSpec.]
  (engine: ActorDirectForwardDispatchEngine.)
  (feature: 'actor-direct-forward-dispatch-protocol)

  (properties
    (property "hardware-adaptive-dispatch-workers-bounded-and-antitone-in-pressure"
      (spec)
      (trials: 60)
      (seed: 979)
      ((pcores  (gen-fixnum-range 1 64))
       (ecores  (gen-fixnum-range 0 32))
       (max-cap (gen-fixnum-range 1 64))
       (het-i   (gen-fixnum-range 0 1)))
      (let* ((het? (fx= het-i 1))
             (w0   (compute-adaptive-dispatch-workers pcores ecores 0 max-cap het?))
             (w1   (compute-adaptive-dispatch-workers pcores ecores 1 max-cap het?))
             (w2   (compute-adaptive-dispatch-workers pcores ecores 2 max-cap het?)))
        (and (fx>= w0 1) (fx<= w0 max-cap)
             (fx>= w1 1) (fx<= w1 max-cap)
             (fx>= w2 1) (fx<= w2 max-cap)
             (fx>= w0 w1)
             (fx>= w1 w2))))

    (property "persistent-dispatch-pool-exact-once-conservation-and-drain-before-stop"
      (spec)
      (trials: 16)
      (seed: 980)
      ((n-reqs   (gen-fixnum-range 4 24))
       (n-faults (gen-fixnum-range 0 5)))
      (let* ((pool (start-actor-dispatch-pool! 'pbt-pool workers: 4))
             (compls (make-vector n-reqs #f))
             (eff-f (fxmin n-faults n-reqs)))
        (let lp ((i 0))
          (when (fx< i n-reqs)
            (let* ((idx i)
                   (c (make-completion 'pbt-reply))
                   (fault? (fx< idx eff-f)))
              (vector-set! compls idx c)
              (actor-dispatch-pool-submit-reply!
                pool #f
                (lambda ()
                  (if fault?
                    (begin
                      (completion-try-post! c 'faulted)
                      (error "synthetic-worker-fault"))
                    (begin
                      (completion-try-post! c (fx* idx 3))
                      (fx* idx 3))))))
            (lp (fx+ i 1))))
        (actor-dispatch-pool-close! pool)
        ;; Post-close admission must fail-closed.
        (let* ((rej? (not (actor-dispatch-pool-submit-reply!
                            pool #f (lambda () 'late))))
               (st   (actor-dispatch-pool-stats pool))
               (ok?  (let vlp ((i 0))
                       (if (fx>= i n-reqs)
                         #t
                         (let ((v (completion-wait! (:- (vector-ref compls i) Completion))))
                           (if (if (fx< i eff-f) (eq? v 'faulted) (equal? v (fx* i 3)))
                             (vlp (fx+ i 1))
                             #f))))))
          (and ok?
               rej?
               (%al/nadfdp st 'closed #f)
               (fx= (%al/nadfdp st 'in-flight -1) 0)
               (fx= (%al/nadfdp st 'admitted -1) n-reqs)
               (fx= (%al/nadfdp st 'settled-ok -1) (fx- n-reqs eff-f))
               (fx= (%al/nadfdp st 'settled-err -1) eff-f)
               (fx= (%al/nadfdp st 'rejected-closed -1) 1)))))

    (property "direct-forward-target-exact-once-under-stale-and-duplicate-storms"
      (spec)
      (trials: 48)
      (seed: 981)
      ((expected-seq (gen-fixnum-range 1 10000))
       (stale-n      (gen-fixnum-range 1 8))
       (dup-n        (gen-fixnum-range 1 8)))
      (let* ((delivered (make-atomic-fxbox 0))
             (tgt (make-direct-forward-target-record
                    #f expected-seq
                    transform: (lambda (m)
                                 (atomic-fxbox-fetch-add! delivered 1 (memory-order relaxed))
                                 m))))
        ;; Inject stale seqno arrivals first
        (let slp ((i 0))
          (when (fx< i stale-n)
            (direct-forward-invoke-callback! tgt (fx+ expected-seq i 1) 'stale)
            (slp (fx+ i 1))))
        ;; Deliver first matching reply + duplicate storms
        (direct-forward-invoke-callback! tgt expected-seq 'real-reply)
        (let dlp ((i 0))
          (when (fx< i dup-n)
            (direct-forward-invoke-callback! tgt expected-seq 'dup-reply)
            (dlp (fx+ i 1))))
        (let ((st (direct-forward-target-stats tgt)))
          (and (fx= (atomic-fxbox-ref delivered (memory-order acquire)) 1)
               (%al/nadfdp st 'handled #f)
               (fx= (%al/nadfdp st 'rejected-stale -1) stale-n)
               (fx= (%al/nadfdp st 'suppressed-dup -1) dup-n))))))

  (complexity
    (law "hardware-adaptive-worker-sizing-and-pool-stats-O1"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((tgt (make-direct-forward-target-record #f n)))
          (cons n tgt)))
      (op: (pr _sz)
        (let ((n (car pr)) (tgt (cdr pr)))
          (compute-adaptive-dispatch-workers n 4 0 32 #f)
          (direct-forward-target-stats tgt)))))

  (benchmarks
    (benchmark "persistent-spawn-actor-dispatch-pool-hot-roundtrip"
      (spec)
      (iters: 2000)
      (warmup: 200)
      (samples: 3)
      (setup: ()
        (start-actor-dispatch-pool! 'bench-hot-pool workers: 4))
      (op: (pool)
        (let ((c (make-completion 'bench-hot-done)))
          (actor-dispatch-pool-submit-reply!
            pool #f (lambda () (completion-try-post! c 42) 42))
          (completion-wait! c))))

    (benchmark "zero-thread-direct-forward-cluster-router-hot-rpc"
      (spec)
      (iters: 1500)
      (warmup: 150)
      (samples: 3)
      (setup: ()
        (let* ((eng (%spawn-mock-engine-actor! "bench-hot"))
               (router (start-cluster-router!)))
          (cluster-call router ['register-worker "b0" "did:b0" eng "audit" #t])
          router))
      (op: (router)
        (cluster-call router ['generate-repairable "r-hot" "hi" 4 ".*" #f 2 #f #f 0 #t])))))

(define-algorithm-test-suite actor-direct-forward-dispatch-protocol-pbt-test
  "Native Actor Direct-Forward & Persistent Dispatch Pool PBT, O-const & Microbench"
  ActorDirectForwardDispatchSpec.)

(def actor-direct-forward-dispatch-protocol-unit-test
  (test-suite "ActorDirectForwardDispatchProtocol adversarial unit tests"
    (test-case "concurrent drain-before-stop never drops in-flight replies and rejects post-close submits"
      (let* ((pool    (start-actor-dispatch-pool! 'adv-drain workers: 4))
             (gate    (make-completion 'adv-release-gate))
             (entered (make-atomic-fxbox 0))
             (done-c  (make-vector 8 #f)))
        (let lp ((i 0))
          (when (fx< i 8)
            (let ((idx i)
                  (c (make-completion 'adv-item)))
              (vector-set! done-c idx c)
              (check (actor-dispatch-pool-submit-reply!
                       pool #f
                       (lambda ()
                         (atomic-fxbox-fetch-add! entered 1 (memory-order release))
                         (completion-wait! gate)
                         (completion-try-post! c (fx+ idx 100))
                         idx))
                     => #t))
            (lp (fx+ i 1))))
        ;; Wait until at least 1 worker has entered before starting concurrent close
        (let wlp ()
          (when (fx= (atomic-fxbox-ref entered (memory-order acquire)) 0)
            (thread-yield!)
            (wlp)))
        (let* ((close-done (make-completion 'adv-close-done))
               (closer (spawn-actor
                         (lambda ()
                           (actor-dispatch-pool-close! pool)
                           (completion-try-post! close-done #t))
                         '() 'adv-closer #f)))
          ;; Wait until closed bit is visible while work is still in flight
          (let clp ()
            (unless (actor-dispatch-pool-closed? pool)
              (thread-yield!)
              (clp)))
          (check (actor-dispatch-pool-submit-reply! pool #f (lambda () 'late)) => #f)
          ;; Release the gate; all 8 in-flight tasks must settle BEFORE close finishes
          (completion-try-post! gate #t)
          (completion-wait! close-done)
          (thread-join! closer)
          (let vlp ((i 0))
            (when (fx< i 8)
              (check (completion-wait! (:- (vector-ref done-c i) Completion)) => (fx+ i 100))
              (vlp (fx+ i 1))))
          (let ((st (actor-dispatch-pool-stats pool)))
            (check (%al/nadfdp st 'closed #f) => #t)
            (check (%al/nadfdp st 'in-flight -1) => 0)
            (check (%al/nadfdp st 'admitted -1) => 8)
            (check (%al/nadfdp st 'settled-ok -1) => 8)
            (check (%al/nadfdp st 'rejected-closed -1) => 1)))))

    (test-case "cluster-router zero-thread DirectReplyPeer single-hop forward and pool Drain-Before-Stop"
      (let* ((w0     (%spawn-mock-engine-actor! "worker-zero"))
             (w1     (%spawn-mock-engine-actor! "worker-one"))
             (router (start-cluster-router!)))
        (cluster-call router ['register-worker "w0" "did:w0" w0 "audit" #t])
        (cluster-call router ['register-worker "w1" "did:w1" w1 "audit" #t])
        ;; Zero-thread DirectReplyPeer forwarded generate-repairable & tree-repair-race
        (let ((r1 (cluster-call router ['generate-repairable "req-rep" "p" 8 ".*" #f 2 #f #f 0 #t]))
              (r2 (cluster-call router ['tree-repair-race "req-tree" "p" 8 ".*" #f 2 '() 'race-first-valid 0 #t]))
              (r3 (cluster-call router ['release-sessions '("s1" "s2")])))
          (check (%al/nadfdp r1 'accepted #f) => #t)
          (check (%al/nadfdp r1 'direct-forward #f) => #t)
          (check (string? (%al/nadfdp r1 'node-id #f)) => #t)
          (check (%al/nadfdp r2 'winner-idx -1) => 0)
          (check (%al/nadfdp r2 'direct-forward #f) => #t)
          (check (string? (%al/nadfdp r2 'node-id #f)) => #t)
          (check (list? r3) => #t))
        ;; Clean Drain-Before-Stop on router stop
        (check (cluster-call router 'stop) => 'stopped)
        (check (actor-call w0 'stop proto:/kontinuum-engine) => 'stopped)
        (check (actor-call w1 'stop proto:/kontinuum-engine) => 'stopped)))

    (test-case "resolve-adaptive-dispatch-workers derives hardware-bounded positive cardinality"
      (let ((nw (resolve-adaptive-dispatch-workers)))
        (check (fx>= nw 1) => #t)
        (check (fx<= nw 32) => #t)))

    (test-case "dispatch-pool and direct-forward account reply delivery faults atomically under malformed envelopes"
      (let ((pool (start-actor-dispatch-pool! 'fault-acct-pool workers: 2)))
        (unwind-protect
          (begin
            ;; 1. Worker reply failure on malformed envelope increments reply-faults while draining inflight
            (check (actor-dispatch-pool-submit-reply! pool 'not-an-envelope (lambda () 'ok)) => #t)
            (let lp ((tries 0))
              (when (and (fx< tries 200)
                         (fx< (%al/nadfdp (actor-dispatch-pool-stats pool) 'reply-faults 0) 1))
                (thread-yield!)
                (lp (fx+ tries 1))))
            (let ((st1 (actor-dispatch-pool-stats pool)))
              (check (%al/nadfdp st1 'settled-ok -1) => 1)
              (check (%al/nadfdp st1 'reply-faults -1) => 1)
              (check (%al/nadfdp st1 'in-flight -1) => 0))
            ;; 2. Closed pool rejection with malformed envelope accounts both rejected-closed and reply-faults
            (actor-dispatch-pool-close! pool)
            (check (actor-dispatch-pool-submit-reply! pool 'not-an-envelope (lambda () 'late)) => #f)
            (let ((st2 (actor-dispatch-pool-stats pool)))
              (check (%al/nadfdp st2 'rejected-closed -1) => 1)
              (check (%al/nadfdp st2 'reply-faults -1) => 2)
              (check (%al/nadfdp st2 'shutdown-faults -1) => 0)))
          (actor-dispatch-pool-close! pool)))
      ;; 3. Direct-forward target accounts malformed-envelope reply fault exact-once & disconnect hook fault
      (let ((tgt (make-direct-forward-target-record 'not-an-envelope 99)))
        (direct-forward-invoke-callback! tgt 99 'reply-payload)
        (direct-forward-invoke-callback! tgt 99 'duplicate-payload)
        (let ((st (direct-forward-target-stats tgt)))
          (check (%al/nadfdp st 'handled #f) => #t)
          (check (%al/nadfdp st 'suppressed-dup -1) => 1)
          (check (%al/nadfdp st 'reply-faults -1) => 1)))
      (let ((tgt2 (make-direct-forward-target-record
                    #f 101
                    on-disconnect: (lambda (_m) (error "boom-disconnect")))))
        (direct-forward-invoke-callback! tgt2 101 '(__kont_peer_disconnected peer-lost))
        (let ((st2 (direct-forward-target-stats tgt2)))
          (check (%al/nadfdp st2 'handled #f) => #t)
          (check (%al/nadfdp st2 'reply-faults -1) => 1)))
      ;; 4. Materialized ActorDispatchPolicy. is safe under concurrent reads
      (let* ((errs (make-atomic-fxbox 0))
             (ths  (map (lambda (_i)
                          (spawn
                            (lambda ()
                              (let lp ((k 0))
                                (when (fx< k 100)
                                  (unless (and (eq? (.@ ActorDispatchPolicy. scheduler-tier) 'p-core-optimal)
                                               (fx= (.@ ActorDispatchPolicy. max-workers-cap) 32))
                                    (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                  (lp (fx+ k 1)))))))
                        '(0 1 2 3 4 5 6 7))))
        (for-each thread-join! ths)
        (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)))

    (test-case "atomic RPC sequencer monotonicity, eager server actor POO materialization, and ensemble teardown accounting"
      ;; 1. RemoteFastRpcEvaluatorEngine. and factory instances use lock-free atomic-fxbox seq-box
      (let* ((proto-sb (.@ RemoteFastRpcEvaluatorEngine. seq-box))
             (inst     (make-remote-fastrpc-evaluator-engine 'rpc-eval-test 19421))
             (inst-sb  (.@ inst seq-box))
             (seen     (make-vector 200 0))
             (ths      (map (lambda (tid)
                              (spawn
                                (lambda ()
                                  (let lp ((k 0))
                                    (when (fx< k 25)
                                      (let ((s (atomic-fxbox-fetch-add! inst-sb 1 (memory-order acquire-release))))
                                        (vector-set! seen (fx+ (fx* tid 25) k) s))
                                      (lp (fx+ k 1)))))))
                            '(0 1 2 3 4 5 6 7))))
        (check (atomic-fxbox? proto-sb) => #t)
        (check (atomic-fxbox? inst-sb) => #t)
        (for-each thread-join! ths)
        ;; Every issued sequence in [2000, 2200) must appear exactly once (zero lost updates)
        (let ((ht (make-hash-table)))
          (let lp ((i 0))
            (when (fx< i 200)
              (let ((v (vector-ref seen i)))
                (check (and (fx>= v 2000) (fx< v 2200)) => #t)
                (hash-put! ht v #t))
              (lp (fx+ i 1))))
          (check (hash-length ht) => 200))
        (check (atomic-fxbox-ref inst-sb (memory-order acquire)) => 2200))
      ;; 2. Eagerly materialized server actor-protocol POO prototypes survive concurrent reads
      (let* ((errs (make-atomic-fxbox 0))
             (ths  (map (lambda (_i)
                          (spawn
                            (lambda ()
                              (let lp ((k 0))
                                (when (fx< k 100)
                                  (unless (and (eq? (.@ GpuModelProposerEngine. role) 'proposer)
                                               (eq? (.@ RemoteFastRpcEvaluatorEngine. role) 'evaluator)
                                               (eq? (.@ ZeroCopyMetalMoeActuator. role) 'metal-moe-actuator)
                                               (eq? (.@ SlidingWindowMoeScheduler. role) 'full-depth-moe-scheduler)
                                               (flonum? (.@ MarkovExpertTrajectoryPredictor. decay)))
                                    (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                  (lp (fx+ k 1)))))))
                        '(0 1 2 3 4 5 6 7))))
        (for-each thread-join! ths)
        (check (atomic-fxbox-ref errs (memory-order acquire)) => 0))
      ;; 3. Ensemble listener teardown fault counter resets cleanly and stays zero on benign null stop
      (reset-serve-ensemble-teardown-fault-count!)
      (stop-serve-ensemble-listener! #f)
      (check (serve-ensemble-teardown-fault-count) => 0))

    (test-case "concurrency pool, fiber clone rollback, and actor-protocol atomic teardown and state invariants"
      ;; 1. Resettable atomic teardown fault counters across concurrency pools & actor-protocol
      (reset-actor-worker-pool-teardown-fault-count!)
      (reset-ws-steal-pool-teardown-fault-count!)
      (reset-engine-companion-teardown-fault-count!)
      (reset-cluster-waiter-cancel-fault-count!)
      (reset-idwr-mesh-actor-teardown-fault-count!)
      (reset-idwr-tcp-teardown-fault-count!)
      (check (actor-worker-pool-teardown-fault-count) => 0)
      (check (ws-steal-pool-teardown-fault-count) => 0)
      (check (cluster-waiter-cancel-fault-count) => 0)
      (check (idwr-mesh-actor-teardown-fault-count) => 0)
      (check (idwr-tcp-teardown-fault-count) => 0)
      ;; Passing a malformed thread target to `stop-engine-companion-thread!` accounts teardown faults (no silent swallow)
      (stop-engine-companion-thread! 'not-a-thread)
      (check (fx>= (engine-companion-teardown-fault-count) 1) => #t)
      (reset-engine-companion-teardown-fault-count!)
      ;; 2. Fiber clone rollback drop fault accounts telemetry AND still restores fiber header to PENDING
      (let* ((sched (create-kont-actor-scheduler 'rollback-fault-test 8))
             (before (actor-exec-lane-c-rollback-drop-faults))
             (bad-res (make-continuation-resource
                        'bad-drop-res 'h
                        (lambda (_h) (void))
                        (lambda (_h) (error "boom-rollback-drop"))))
             (hdr (cont-word-pack +CONT-STATE-PENDING+ +CONT-MODE-ONE-SHOT+ #f 0 1))
             (fb  (make-suspended-actor
                    999 0 'test-yield #f hdr
                    (lambda (_v) (void))
                    (lambda () (error "boom-promote"))
                    (list bad-res)
                    (make-frame-demand-descriptor '() #f 0 0 0 "" 0 '() '()))))
        (unwind-protect
          (begin
            (check-exception (actor-exec-clone-actor! sched fb) true)
            (check (suspended-actor-state fb) => +ACTOR-CONT-PENDING+)
            (check (fx= (actor-exec-lane-c-rollback-drop-faults) (fx+ before 1)) => #t)
            (check (fx>= (cdr (assoc "lane_c_rollback_drop_faults" (actor-exec-continuation-metrics-alist)))
                         (fx+ before 1))
                   => #t))
          (actor-exec-continuation-scheduler-close! sched)))
      ;; 3. Markov predictor atomic obs/pred counters & actuator/scheduler idempotent atomic-swap close
      (let* ((pred (make-markov-expert-predictor 0.85))
             (ths  (map (lambda (_tid)
                          (spawn
                            (lambda ()
                              (let lp ((k 0))
                                (when (fx< k 20)
                                  (markov-predictor-predict-layer pred 'code 0 4)
                                  (lp (fx+ k 1)))))))
                        '(0 1 2 3 4 5 6 7))))
        (for-each thread-join! ths)
        (markov-predictor-observe-wave! pred 'code '((0 1 2 3)))
        (let ((st (markov-predictor-stats pred)))
          (check (%al/nadfdp st 'observations -1) => 1)
          (check (%al/nadfdp st 'predictions -1) => 160)))
      (let ((act (make-zero-copy-metal-moe-actuator "t-act" "" ""))
            (sc  (make-sliding-window-moe-scheduler "t-sc" "" "" 4 64)))
        (metal-moe-actuator-close! act)
        (metal-moe-actuator-close! act)
        (sliding-moe-close! sc)
        (sliding-moe-close! sc)
        (check (atomic-fxbox-ref (.@ act active-big-box) (memory-order acquire)) => 0)
        (check (atomic-box-ref (.@ act exec-box) (memory-order acquire)) => #f)
        (check (atomic-box-ref (.@ sc sched-box) (memory-order acquire)) => #f)))))
