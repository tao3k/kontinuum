;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Kontinuum.Tests.Server.ServeTypesRecordsSyncLifecyclePbt
;;; Feature:   Zero-GPU sub-second declarative `Std.Testing` verification suite
;;;            (PBT + O(1) complexity + microbenchmark + deterministic unit
;;;            tests + tracked CLOS-MOP & pipeline audit) for modular
;;;            `Server.scheduler-plane` `serve-types-records` converged onto
;;;            native `:std/sync/atomic` and `:std/sync/mutex-guard`.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
        :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/records-surface)

(export serve-types-records-sync-lifecycle-spec-test
        serve-types-records-sync-lifecycle-pbt-test)

(def (make-mock-server-state (name : :string := "serve-records-test"))
  (make-server-state
    name #f #f (vector) #f #f #f #f (radix-create 'mock-serve-arena 8)
    8 4096 32 4096 16 128
    (make-hash-table) (make-hash-table)
    (make-live-fact-store) (create-graph-kv-store) #f
    (make-completion-fifo-gate 'mock-q) #f '()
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

(def (make-mock-req (rid : :string) (stream? : :boolean := #t))
  (make-gen-req
    rid (vector 1 2 3 4) 4 12345 "1:0:1:4"
    16 #f '() #f '() #f #f #f 1 0 stream? #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f -1 -1 '() 0 0 4 '() #f 0 #f #f 0.0 0 0 '() #f
    6 4 1500 #f #f
    0 0 0 0 0 2000 0 0 0.0 0 0
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) (make-mutex 'mock-finv) '() 0
    (make-completion-fifo-gate 'mock-ev) #f '() #f
    (default-kv-scope "1:0:1:4") ""
    0 #f #f #f))

(def (make-mock-fanout (n : :fixnum := 2))
  (make-fanout-group
    n 4 "leader-0" '() #f 0 0 #f #f (make-atomic-fxbox 0)
    (make-completion-fifo-gate 'mock-mux) #f '()))

(define-algorithm-spec ServeRecordsSyncLifecycleSpec. [AlgorithmVerificationSpec.]
  (engine: ServeRecordsEngine.)
  (feature: 'serve-types-records-sync-lifecycle)

  (properties
    (property "egress-exact-once-close-and-post-close-rejection" (spec)
      (trials: 60)
      (seed: 701)
      ((pre-k  (gen-fixnum-range 0 8))
       (post-k (gen-fixnum-range 1 8)))
      (let ((r (make-mock-req "pbt-egress")))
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
        (let drain ((cnt 0) (saw-done 0))
          (let ((ev (req-pop-event! r)))
            (if (not ev)
              (and (req-egress-closed? r)
                   (fx= cnt (fx+ pre-k 1))
                   (fx= saw-done 1)
                   (fx= (req-egress-dropped-after-close r) (fx+ post-k 1))
                   (fx= (req-egress-waiter-count r) 0))
              (drain (fx+ cnt 1)
                     (if (eq? (car ev) 'done) (fx+ saw-done 1) saw-done)))))))

    (property "exact-once-reclaim-claim-across-repeated-attempts" (spec)
      (trials: 60)
      (seed: 702)
      ((attempts (gen-fixnum-range 2 12)))
      (let ((r (make-mock-req "pbt-reclaim")))
        (let lp ((i 0) (wins 0))
          (if (fx>= i attempts)
            (and (fx= wins 1) (req-reclaimed? r))
            (lp (fx+ i 1)
                (if (req-try-claim-reclaim! r) (fx+ wins 1) wins))))))

    (property "coalescing-fact-invalidation-preserves-all-distinct-bans-up-to-limit" (spec)
      (trials: 50)
      (seed: 703)
      ((n-facts (gen-fixnum-range 1 10))
       (limit   (gen-fixnum-range 1 6)))
      (let ((prev-cap (req-fact-inv-configure-max-bans! limit))
            (r (make-mock-req "pbt-fact")))
        (with-unwind-protect
          (lambda ()
            (let lp ((i 0))
              (when (fx< i n-facts)
                (req-record-fact-invalidation! r (string-append "fact-" (number->string i)) #f '())
                (lp (fx+ i 1))))
            (let* ((inv (req-consume-fact-invalidation! r))
                   (bans (if (pair? inv) (cdr (assq 'bans inv)) '()))
                   (expected (fxmin n-facts limit)))
              (and (pair? inv)
                   (fx= (length bans) expected)
                   (not (req-consume-fact-invalidation! r)))))
          (lambda ()
            (req-fact-inv-configure-max-bans! +serve-fact-inv-default-max-bans+)))))

    (property "bounded-fifo-ingress-registry-never-exceeds-limit" (spec)
      (trials: 25)
      (seed: 704)
      ((cap     (gen-fixnum-range 2 6))
       (n-servs (gen-fixnum-range 3 12)))
      (with-unwind-protect
        (lambda ()
          (reset-server-shutdown!)
          (server-ingress-configure-max-entries! cap)
          (let lp ((i 0) (ok? #t))
            (if (fx>= i n-servs)
              (and ok? (fx<= (server-ingress-registry-size) cap))
              (let ((st (make-mock-server-state (string-append "srv-" (number->string i)))))
                (server-ingress-set-sleeping! st #f)
                (lp (fx+ i 1) (and ok? (fx<= (server-ingress-registry-size) cap)))))))
        (lambda ()
          (server-ingress-configure-max-entries! +serve-ingress-default-max-entries+)))))

  (complexity
    (law "wait-free egress and lifecycle telemetry snapshot is O(1)" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (let ((r (make-mock-req "cmp-req")))
          (let lp ((i 0))
            (when (fx< i n)
              (req-push-event! r (cons 'token "t"))
              (lp (fx+ i 1))))
          r))
      (op: (r _sz)
        (let lp ((i 0))
          (when (fx< i 32)
            (req-egress-closed? r)
            (req-egress-waiter-count r)
            (req-egress-telemetry-snapshot)
            (req-lifecycle-telemetry-snapshot)
            (lp (fx+ i 1)))))))

  (benchmarks
    (benchmark "hot-path wait-free egress push/pop and telemetry step" (spec)
      (iters: 600)
      (warmup: 30)
      (samples: 3)
      (setup: () (make-mock-req "bench-req"))
      (op: (r)
        (req-push-event! r (cons 'token "x"))
        (req-pop-event! r)
        (req-egress-telemetry-snapshot)))))

(define-algorithm-test-suite serve-types-records-sync-lifecycle-spec-test
  "Server.scheduler-plane Serve-Types-Records Native std/sync Spec"
  ServeRecordsSyncLifecycleSpec.)

(def serve-types-records-sync-lifecycle-pbt-test
  (test-suite "Server.scheduler-plane serve-types-records native std/sync & lifecycle"
    (test-case "fail-closed shutdown gate rejects late enqueue without inflating queued-reqs"
      (reset-server-shutdown!)
      (let ((st (make-mock-server-state "sd-gate"))
            (r1 (make-mock-req "r-open"))
            (r2 (make-mock-req "r-late")))
        (with-unwind-protect
          (lambda ()
            (enqueue-request! st r1 'peer)
            (check (server-ingress-pending? st) => #t)
            (check (atomic-fxbox-ref (server-state-queued-reqs st) (memory-order acquire)) => 1)
            (request-server-shutdown! st)
            (check (server-shutting-down?) => #t)
            (enqueue-request! st r2 'peer)
            (check (atomic-fxbox-ref (server-state-queued-reqs st) (memory-order acquire)) => 1)
            (check (drain-server-ingress! st) => 1)
            (check (length (server-state-pending-reqs st)) => 1)
            (let ((stats (server-ingress-stats st)))
              (check (cdr (assq 'rejected_shutdown stats)) => 1))
            (check (server-ingress-detach! st) => #t)
            (check (server-ingress-detach! st) => #f))
          (lambda ()
            (reset-server-shutdown!)
            (server-ingress-detach! st)))))

    (test-case "coalescing fact invalidation preserves rule priority and merges bans"
      (let ((r (make-mock-req "fact-coalesce")))
        (req-record-fact-invalidation! r "fact-budget-a" #t '((q . 1)))
        (req-record-fact-invalidation! r "fact-invalid-b" #f '((q . 2)))
        (req-record-fact-invalidation! r "fact-budget-a" #t '((q . 3)))
        (let ((inv (req-consume-fact-invalidation! r)))
          (check (pair? inv) => #t)
          (check (cdr (assq 'rule inv)) => "live_fact_invalidated")
          (check (cdr (assq 'bans inv)) => '("fact-budget-a" "fact-invalid-b"))
          (check (cdr (assq 'valid-quotes inv)) => '((q . 3)))
          (check (req-consume-fact-invalidation! r) => #f))))

    (test-case "exact-once reclaim-req-resources! and fanout timeout return cleanly"
      (let ((r (make-mock-req "reclaim-idemp"))
            (fg (make-mock-fanout 2)))
        (reclaim-req-resources! r)
        (reclaim-req-resources! r)
        (check (req-reclaimed? r) => #t)
        (let ((to-ev (fanout-pop-event-timeout! fg 0.005)))
          (check (car to-ev) => -1)
          (check (cadr to-ev) => 'timeout))
        (fanout-push-event! fg 1 (cons 'token "hi"))
        (let ((ev (fanout-pop-event-timeout! fg 0.05)))
          (check (car ev) => 1)
          (check (cdr ev) => (cons 'token "hi")))))

    (test-case "flush-sse-buf! and discard-sse-buf! preserve accounting"
      (let ((st (make-mock-server-state "sse-buf"))
            (r (make-mock-req "sse-req" #t)))
        (set! (gen-req-sse-buf r) '("world" "hello "))
        (flush-sse-buf! r)
        (let ((ev (req-pop-event! r)))
          (check ev => (cons 'token "hello world")))
        (set! (gen-req-sse-buf r) '("drop2" "drop1"))
        (discard-sse-buf! st r)
        (check (gen-req-sse-discarded r) => 2)
        (check (atomic-fxbox-ref (server-state-sse-discarded-t st) (memory-order acquire)) => 2)))

    (test-case "eager POO protocol, tracked CLOS-MOP engine & ServeRecordsPipeline."
      (reset-server-shutdown!)
      (check (.@ SchedulerServeRecordsProtocol. native-sync-convergence?) => #t)
      (check (.@ SchedulerServeRecordsProtocol. raw-mutex-sites) => 0)
      (check (.@ SchedulerServeRecordsProtocol. zero-ffi?) => #t)
      (let ((caps (engine-capabilities ServeRecordsEngine.))
            (spec (engine-specialize ServeRecordsEngine. EpistemicServingRegime.))
            (col  ((.@ ServeRecordsTelemetryCollector. collect) '()))
            (res  (.call ServeRecordsPipeline. run '((lane . peer) (max-items . 16)))))
        (check (and (memq 'native-sync-owned-mutex-guard caps) #t) => #t)
        (check (and (memq 'multi-waiter-atomic-egress-wakeup caps) #t) => #t)
        (check (and (memq 'exact-once-resource-reclaim-cas caps) #t) => #t)
        (check (cdr (assq 'raw-mutex-sites spec)) => 0)
        (check (and (assq 'egress col) (assq 'ingress col) (assq 'lifecycle col) #t) => #t)
        (check (pipeline-outcome-status res) => 'completed)
        (check (cdr (assq 'admitted (pipeline-outcome-value res))) => #t)))))
