;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.ActorServingPlaneProtocolPbt
;;; Feature:   ActorServingPlaneProtocol
;;;
;;; Fast zero-GPU declarative `Std.Testing` verification suite (PBT + O(1)
;;; complexity + microbenchmarks + adversarial multi-Actor unit tests) for
;;; native Gerbil-Actor zero-condvar serving-plane convergence (`REQ-NASPP-1..6`):
;;;   - Lock-free multi-waiter broadcast egress Completion gate & 128B inline
;;;     MOP atomics (`server/scheduler-plane/serve-egress-mailbox.ss`),
;;;   - Lock-free 3-state scheduler ingress wake gate & outside-lock wait
;;;     (`server/scheduler-plane/serve-ingress-lifecycle.ss` +
;;;      `server/scheduler-plane/scheduler-ingress-admit.ss`),
;;;   - Native `spawn-actor` eager-`ActorState` egress broker & zero-thread
;;;     static `DirectReplyPeer` speculative tree gather
;;;     (`runtime/residency/features/spec-egress-broker/broker.ss` +
;;;      `server/speculative-plane/spec-tree-actors.ss`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :gerbil/runtime/thread
        :std/test
        :std/actor
        :std/actor/state
        :std/sync/atomic
        :std/sync/completion
        :std/sync/mutex-guard
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/spec-egress-broker/broker
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors)

(export actor-serving-plane-protocol-spec-test
        actor-serving-plane-protocol-pbt-test)

(def (make-zero-condvar-mock-server (name : :string := "naspp-test"))
  (make-server-state
    name #f #f (vector) #f #f #f #f (radix-create 'naspp-arena 8)
    8 4096 32 4096 16 128
    (make-hash-table) (make-hash-table)
    (make-live-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'naspp-q) #f '()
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

(def (make-zero-condvar-mock-req (rid : :string) (stream? : :boolean := #t))
  (make-gen-req
    rid (vector 1 2 3 4) 4 54321 "1:0:1:4"
    16 #f '() #f '() #f #f #f 1 0 stream? #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 4 '() #f 0 #f #f 0.0 0 0 '() #f
    6 4 1500 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 0
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) (make-completion-fifo-gate 'naspp-finv) '() 0
    (make-completion-fifo-gate 'naspp-ev) #f '() #f
    (default-kv-scope "1:0:1:4") ""
    0 #f #f #f))

(def (make-zero-condvar-mock-fanout (n : :fixnum := 2))
  (make-fanout-group
    n 4 "naspp-leader" '() #f 0 0 #f #f (make-atomic-fxbox 0)
    (make-completion-fifo-gate 'naspp-mux) #f '()))

(.def (NativeActorServingPlaneEngine. self [AlgorithmEngineBase.])
  feature-name:        'actor-serving-plane-protocol
  namespace-name:      'server/scheduler-plane
  zero-ffi?:           #t
  zero-condvar?:       #t)

(define-algorithm-spec NativeActorServingPlaneSpec. [AlgorithmVerificationSpec.]
  (engine: NativeActorServingPlaneEngine.)
  (feature: 'actor-serving-plane-protocol)

  (properties
    (property "lock-free-multi-waiter-egress-dekker-close-and-reclaim" (spec)
      (trials: 50)
      (seed: 7701)
      ((pre-k  (gen-fixnum-range 0 10))
       (post-k (gen-fixnum-range 1 8)))
      (let ((r (make-zero-condvar-mock-req "naspp-egress")))
        (let lp1 ((i 0))
          (when (fx< i pre-k)
            (req-push-event! r (cons 'token (number->string i)))
            (lp1 (fx+ i 1))))
        (req-push-event! r (cons 'done 'stop))
        (let lp2 ((j 0))
          (when (fx< j post-k)
            (req-push-event! r (cons 'token "late"))
            (lp2 (fx+ j 1))))
        (req-push-event! r (cons 'done 'dup))
        (let ((w1 (req-try-claim-reclaim! r))
              (w2 (req-try-claim-reclaim! r)))
          (let drain ((cnt 0) (saw-done 0))
            (let ((ev (req-pop-event! r)))
              (if (not ev)
                (and w1
                     (not w2)
                     (req-reclaimed? r)
                     (req-egress-closed? r)
                     (fx= cnt (fx+ pre-k 1))
                     (fx= saw-done 1)
                     (fx= (req-egress-dropped-after-close r) (fx+ post-k 1))
                     (fx= (req-egress-waiter-count r) 0))
                (drain (fx+ cnt 1)
                       (if (eq? (car ev) 'done) (fx+ saw-done 1) saw-done))))))))

    (property "three-state-lock-free-ingress-wake-conservation-and-fast-skip" (spec)
      (trials: 40)
      (seed: 7702)
      ((n-reqs (gen-fixnum-range 1 12)))
      (reset-server-shutdown!)
      (let ((st (make-zero-condvar-mock-server "naspp-ing")))
        (unwind-protect
          (begin
            (let lp ((i 0))
              (when (fx< i n-reqs)
                (enqueue-request! st (make-zero-condvar-mock-req (string-append "r-" (number->string i)))
                                  (if (fx= (fxand i 1) 0) 'watched 'peer))
                (lp (fx+ i 1))))
            (let* ((woke-latched? (server-ingress-wait! st 0.001 (lambda () #f)))
                   (drained (drain-server-ingress! st 0))
                   (stats (server-ingress-stats st))
                   (skips (cdr (assq 'wake_skipped_active stats))))
              (and woke-latched?
                   (fx= drained n-reqs)
                   (not (server-ingress-pending? st))
                   (not (server-ingress-sleeping? st))
                   (fx>= skips n-reqs))))
          (server-ingress-detach! st))))

    (property "spec-tree-inline-atomic-frontier-topological-causality" (spec)
      (trials: 40)
      (seed: 7703)
      ((cap (gen-fixnum-range 4 24))
       (n-add (gen-fixnum-range 1 16)))
      (let ((f (create-spec-tree-frontier 42 cap)))
        (let lp ((i 0) (par 0))
          (when (fx< i n-add)
            (let ((nid (spec-tree-atomic-append! f par (fx+ 100 i))))
              (lp (fx+ i 1) (if (fx>= nid 0) nid par)))))
        (let* ((max-d (spec-tree-finalize! f))
               (cnt (spec-tree-frontier-node-count f))
               (ps (spec-tree-frontier-parents f))
               (ds (spec-tree-frontier-depths f)))
          (and (fx>= cnt 1)
               (fx<= cnt cap)
               (fx>= max-d 0)
               (let chk ((k 1))
                 (if (fx>= k cnt)
                   #t
                   (let ((p (:- (vector-ref ps k) :fixnum)))
                     (and (fx>= p 0)
                          (fx< p k)
                          (fx= (:- (vector-ref ds k) :fixnum)
                               (fx+ (:- (vector-ref ds p) :fixnum) 1))
                          (chk (fx+ k 1)))))))))))

  (complexity
    (law "inline-atomic-egress-and-ingress-status-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((r (make-zero-condvar-mock-req "naspp-oc")))
          (let lp ((i 0))
            (when (fx< i n)
              (req-push-event! r (cons 'token "t"))
              (lp (fx+ i 1))))
          r))
      (op: (r _sz)
        (and (not (req-egress-closed? r))
             (fx= (req-egress-waiter-count r) 0)))))

  (benchmarks
    (benchmark "lock-free-egress-push-pop-cycle"
      (spec)
      (iters: 8000)
      (warmup: 800)
      (samples: 3)
      (setup: ()
        (make-zero-condvar-mock-req "naspp-bench-eg"))
      (op: (r)
        (req-push-event! r (cons 'token "x"))
        (req-pop-event! r)))

    (benchmark "lock-free-ingress-enqueue-and-drain"
      (spec)
      (iters: 8000)
      (warmup: 800)
      (samples: 3)
      (setup: ()
        (reset-server-shutdown!)
        (cons (make-zero-condvar-mock-server "naspp-bench-ing")
              (make-zero-condvar-mock-req "naspp-bench-req")))
      (op: (ctx)
        (let ((st (car ctx))
              (r  (cdr ctx)))
          (enqueue-request! st r 'peer)
          (drain-server-ingress! st 1)
          (using (s st :- server-state)
            (set! s.pending-reqs '())))))))

(def actor-serving-plane-protocol-spec-test
  (test-suite "actor-serving-plane-protocol-spec"
    (test-case "multi-waiter shared-epoch broadcast wakes concurrent req & fanout actors with zero condvars"
      (let* ((r (make-zero-condvar-mock-req "naspp-mw"))
             (fg (make-zero-condvar-mock-fanout 2))
             (got1 (make-completion 'mw1))
             (got2 (make-completion 'mw2))
             (fg-got (make-completion 'fg1))
             (w1 (spawn-actor
                   (lambda ()
                     (actor-local-state)
                     (completion-try-post! got1 (req-pop-event! r)))
                   '() 'naspp-w1 #f))
             (w2 (spawn-actor
                   (lambda ()
                     (actor-local-state)
                     (completion-try-post! got2 (req-pop-event! r)))
                   '() 'naspp-w2 #f))
             (fw (spawn-actor
                   (lambda ()
                     (actor-local-state)
                     (completion-try-post! fg-got (fanout-pop-event-timeout! fg 2.0)))
                   '() 'naspp-fw #f)))
        ;; Wait until both request waiters are parked, then publish 2 tokens + done.
        (let wait-lp ((tries 0))
          (when (and (fx< (req-egress-waiter-count r) 2) (fx< tries 2000))
            (thread-yield!)
            (wait-lp (fx+ tries 1))))
        (req-push-event! r (cons 'token "a"))
        (req-push-event! r (cons 'token "b"))
        (req-push-event! r (cons 'done 'stop))
        (fanout-push-event! fg 1 (cons 'token "f1"))
        (let ((v1 (completion-wait! got1 2.0))
              (v2 (completion-wait! got2 2.0))
              (fv (completion-wait! fg-got 2.0)))
          (thread-join! w1)
          (thread-join! w2)
          (thread-join! fw)
          (check (pair? v1) => #t)
          (check (pair? v2) => #t)
          (check (car fv) => 1)
          (check (cdr fv) => (cons 'token "f1"))
          (check (req-egress-waiter-count r) => 0))))

    (test-case "outside-lock 3-state server-ingress-wait! wakes immediately even while s.q-mutex is held"
      (reset-server-shutdown!)
      (let* ((st (make-zero-condvar-mock-server "naspp-outlock"))
             (woke-comp (make-completion 'ing-woke))
             (sched-actor
              (spawn-actor
                (lambda ()
                  (actor-local-state)
                  (let ((w (server-ingress-wait! st 2.0 (lambda () (server-ingress-pending? st)))))
                    (completion-try-post! woke-comp w)))
                '() 'naspp-sched #f)))
        (unwind-protect
          (begin
            (let wait-lp ((tries 0))
              (when (and (not (server-ingress-sleeping? st)) (fx< tries 2000))
                (thread-yield!)
                (wait-lp (fx+ tries 1))))
            ;; Hold `s.q-mutex` while calling `enqueue-request!`: proves wakeup is 100% lock-free!
            (using (s st :- server-state)
              (with-completion-fifo-gate s.q-mutex
                (enqueue-request! st (make-zero-condvar-mock-req "naspp-wake-1") 'watched)
                (let ((w (completion-wait! woke-comp 2.0)))
                  (check w => #t))))
            (thread-join! sched-actor)
            (check (server-ingress-sleeping? st) => #f)
            (check (drain-server-ingress! st 0) => 1))
          (server-ingress-detach! st))))

    (test-case "zero-thread DirectReplyPeer build-spec-tree-parallel! & native spawn-actor post-worker lifecycle"
      (let* ((nw (spec-tree-default-worker-count))
             (pool (spawn-spec-tree-actor-pool! nw))
             (t0 (hash-ref (spec-tree-telemetry) "direct_reply_gathers" 0)))
        (unwind-protect
          (let-values (((f max-d)
                        (build-spec-tree-parallel!
                          pool 7 '((11 12 13) (21 22) (31 32 33 34) (41)) 24)))
            (let ((t1 (hash-ref (spec-tree-telemetry) "direct_reply_gathers" 0)))
              (check (fx>= nw 2) => #t)
              (check (fx<= nw 8) => #t)
              (check (spec-tree-frontier-node-count f) => 11)
              (check max-d => 4)
              (check (fx> t1 t0) => #t)))
          (stop-spec-tree-actor-pool! pool)))
      ;; Verify native spawn-actor post-egress broker clean start/stop lifecycle
      (let ((st (make-zero-condvar-mock-server "naspp-broker")))
        (unwind-protect
          (begin
            (start-fanout-post-worker! st)
            (check (fanout-post-worker-active? st) => #t)
            (stop-fanout-post-worker! st)
            (check (fanout-post-worker-active? st) => #f))
          (server-ingress-detach! st))))))

(define-algorithm-test-suite actor-serving-plane-protocol-pbt-test
  "Native Actor Serving-Plane Zero-Condvar PBT, O-const & Microbench"
  NativeActorServingPlaneSpec.)
