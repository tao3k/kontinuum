;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/t/yanxu/Server/server-core-planes-zero-mutex-closure-pbt-test
;;; Feature:   ServerCorePlanesZeroMutexClosure
;;;
;;; Fast zero-GPU PBT, O(1) complexity, microbenchmark, POO projection, and
;;; multi-Actor Actor-Fanout verification suite for zero-mutex closure across
;;; `runtime/emmu-kv/features/kv-tiering-projection/`, `server/scheduler-plane/features/continuation-session/`,
;;; `server/scheduler-plane/features/speculative-cascade/`, per-request egress/invalidation lifecycle,
;;; and `server/http-plane/features/delimited-gateway/`.

(import :std/test
        :gerbil/runtime/thread
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/actor
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/emmu-kv-server-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/types
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-tiering-projection/objects
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/coherency
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-wave-cascade
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/records
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/egress-mailbox
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/req-lifecycle
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/proof-ledger
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-dag
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/session-timeline-store
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(export server-core-planes-zero-mutex-core-spec-test
        server-core-planes-zero-mutex-closure-pbt-test)

(.def (ServerCorePlanesZeroMutexEngine. @ AlgorithmEngineBase.)
  feature-name: 'server-core-planes-zero-mutex-closure)

(def (%make-synth-req (id : :string)) => gen-req
  (make-gen-req
    id '#(1 2 3 4) 4 101 "1:0:1:16" 8 #f '() #f '() #f #f #f 1 0 #t #f
    (make-atomic-fxbox 0)
    #f #f #f #f #f 0 0 '() 0 0 0 '() #f 0 #f #f 0.0 0 0 '() #f
    0 1 0 #f #f 0 0 0 0 0 2000 0 0 0.0 0 0
    0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0 0.0 0.0 0.0 0
    #f #f 'keep 0 0 0 '() 0 '() 0 '() #t #f 0.0 0.0 0.0 0.0 0.0 0 0 0
    '() 0 (make-atomic-fxbox 0) #f '() 0
    #f #f '() #f
    (default-kv-scope "1:0:1:16") ""
    0 #f #f #f
    #f 0 #f 0 #f '#() 0 #f))

(define-algorithm-spec ServerCorePlanesZeroMutexSpec. [AlgorithmVerificationSpec.]
  (engine: ServerCorePlanesZeroMutexEngine.)
  (feature: 'server-core-planes-zero-mutex-closure)
  (properties
    (property "emmu-kv-server-plane-poo-policy-override-preserves-contract"
      (spec)
      (trials: 80)
      (seed: 8801)
      ((pick (gen-fixnum-range 0 2)))
      (let* ((pol (case pick
                    ((0) DelcSplitMerkleHybridPolicy.)
                    ((1) DelcSymbolicEscapePolicy.)
                    (else DelcSuperpositionJtmsPolicy.)))
             (pl  (server-emmu-kv-plane-with-policy pol)))
        (and (server-emmu-kv-plane-valid? pl)
             (eq? (.@ pl kv-authority) 'emmu-kv)
             (not (.@ pl uses-1d-radix-prefix?))
             (equal? (.@ pl policy-name) (.@ pol policy-name)))))
    (property "lockfree-fact-invalidation-coalescing-preserves-monotonic-rule-and-bans"
      (spec)
      (trials: 120)
      (seed: 8802)
      ((n (gen-fixnum-range 1 6))
       (inv-idx (gen-fixnum-range 0 5)))
      (let ((req (%make-synth-req "pbt-req")))
        (let lp ((i 0))
          (when (fx< i n)
            (req-record-fact-invalidation!
              req
              (string-append "fact-" (number->string i))
              (not (fx= i (fxmodulo inv-idx n)))
              '())
            (lp (fx+ i 1))))
        (let ((pl (req-consume-fact-invalidation! req))
              (pl2 (req-consume-fact-invalidation! req)))
          (and (pair? pl)
               (eq? pl2 #f)
               (string=? (cdr (assq 'rule pl)) "live_fact_invalidated")
               (fx= (length (cdr (assq 'bans pl))) n))))))
  (complexity
    (complexity-law "lockfree-proof-cache-and-timeline-lookup-are-O1"
      (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let* ((pc (make-proof-oracle-cache))
               (vfn (wrap-verifier-with-proof-cache
                      pc "sysml" 1
                      (lambda (_b _s _m _r)
                        '((passed . #t) (oracle-bin . "sysml") (proof-cert . "cert-ok"))))))
          (let lp ((i 0))
            (when (fx< i n)
              (vfn "b" i "m" `((total-tokens . ,i) (total-ple-lookups . 4) (total-nan-inf . 0)))
              (lp (fx+ i 1))))
          (cons pc vfn)))
      (op: (ctx n)
        (let ((vfn (cdr ctx)))
          (let lp ((i 0))
            (when (fx< i 64)
              (vfn "b" (fxmodulo i n) "m"
                   `((total-tokens . ,(fxmodulo i n)) (total-ple-lookups . 4) (total-nan-inf . 0)))
              (lp (fx+ i 1))))))
      (samples: 5)
      (max-slope: 0.45)))
  (benchmarks
    (benchmark "lockfree-clh-fifo-admission-gate-uncontended"
      (spec)
      (iters: 2000)
      (warmup: 200)
      (samples: 3)
      (max-us-per-op: 40.0)
      (setup: ()
        (make-openai-sse-gateway 18888 #f #f #f #f))
      (op: (gw)
        (delimited-gateway-with-serialized-admission! gw (lambda () 42))))))

(define-algorithm-test-suite server-core-planes-zero-mutex-core-spec-test
  "Server Core Planes Zero-Mutex Core Spec (PBT + O(1) + Bench)"
  ServerCorePlanesZeroMutexSpec.)

(def server-core-planes-zero-mutex-closure-pbt-test
  (test-suite "Server Core Planes Zero-Mutex Closure & EMMU-KV POO Projection"
    (test-case "ServerEmmuKvPlane POO projection composes all five runtime/emmu-kv features cleanly"
      (check (server-emmu-kv-plane-valid? ServerEmmuKvPlane.) => #t)
      (let* ((scoped (EnableFeature (.o (tag := 'server-emmu-kv-base))))
             (proj   (.@ scoped emmu-kv-projection)))
        (check (element? FeatureContract scoped) => #t)
        (check (.@ proj kv-authority) => 'emmu-kv)
        (check (length (.@ proj emmu-kv-features)) => 5))
      (let ((tbl (.call ServerEmmuKvPlane. .install-strata! 2 8 2 4096)))
        (try
          (check (moe-strata-table? tbl) => #t)
          (let ((rec (.call ServerEmmuKvPlane. .strata-begin-wave! tbl 5)))
            (check (vector? rec) => #t)
            (.call ServerEmmuKvPlane. .strata-end-wave! tbl rec #f))
          (check (.call ServerEmmuKvPlane. .strata-wave-step! 0 2) => #t)
          (let ((tel (.call ServerEmmuKvPlane. .strata-telemetry #f)))
            (check (hash-ref tel "wired") => #t))
          (finally
            (check (.call ServerEmmuKvPlane. .shutdown-strata!) => 'stopped)))))

    (test-case "Cascade slab pool CAS singleton and self-spec actor pool lifecycle are lock-free"
      (let* ((n 8)
             (results (make-vector n #f))
             (done (make-vector n #f)))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (make-completion 'slab-race)))
              (vector-set! done i c)
              (spawn-actor
                (lambda ()
                  (vector-set! results i (ensure-cascade-slab-pool!))
                  (completion-try-post! c #t))
                '() 'slab-race-actor #f))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n)
            (completion-wait! (:- (vector-ref done i) Completion))
            (lp (fx+ i 1))))
        (let ((first (vector-ref results 0)))
          (let lp ((i 1))
            (when (fx< i n)
              (check (eq? (vector-ref results i) first) => #t)
              (lp (fx+ i 1))))))
      (let ((peers (ensure-spec-actor-pool! 2)))
        (check (vector? peers) => #t)
        (check (fx>= (vector-length peers) 2) => #t)
        (shutdown-spec-actor-pool!)))

    (test-case "Per-request lock-free egress mailbox and fact-invalidation coalescing under concurrency"
      (let* ((req (%make-synth-req "egress-race"))
             (n 8)
             (done (make-vector n #f)))
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (make-completion 'finv-race)))
              (vector-set! done i c)
              (spawn-actor
                (lambda ()
                  (req-push-event! req (cons 'tok i))
                  (req-record-fact-invalidation! req (string-append "f-" (number->string i)) #f '())
                  (completion-try-post! c #t))
                '() 'req-race-actor #f))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n)
            (completion-wait! (:- (vector-ref done i) Completion))
            (lp (fx+ i 1))))
        (req-push-event! req (cons 'done #f))
        (let ((cnt 0))
          (let drain ()
            (let ((ev (req-pop-event-timeout! req 1.0)))
              (when (and (pair? ev) (eq? (car ev) 'tok))
                (set! cnt (fx+ cnt 1))
                (drain))))
          (check cnt => n))
        (let ((pl (req-consume-fact-invalidation! req)))
          (check (pair? pl) => #t)
          (check (length (cdr (assq 'bans pl))) => n))))

    (test-case "Delimited-control lock-free CLH FIFO admission gate enforces max_in_flight <= 1 and escape safety"
      (let* ((gw (make-openai-sse-gateway 18889 #f #f #f #f))
             (n 12)
             (iters 8)
             (done (make-vector n #f))
             (ok-box (make-atomic-fxbox 0)))
        ;; Exception escape must release the FIFO gate cleanly
        (check
          (with-catch (lambda (_e) 'caught)
            (lambda ()
              (delimited-gateway-with-serialized-admission! gw
                (lambda () (error "synthetic escape")))))
          => 'caught)
        (let lp ((i 0))
          (when (fx< i n)
            (let ((c (make-completion 'admit-race)))
              (vector-set! done i c)
              (spawn-actor
                (lambda ()
                  (let rlp ((k 0))
                    (when (fx< k iters)
                      (delimited-gateway-with-serialized-admission! gw
                        (lambda ()
                          (atomic-fxbox-fetch-add! ok-box 1 (memory-order relaxed))))
                      (rlp (fx+ k 1))))
                  (completion-try-post! c #t))
                '() 'admit-race-actor #f))
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i n)
            (completion-wait! (:- (vector-ref done i) Completion))
            (lp (fx+ i 1))))
        (check (atomic-fxbox-ref ok-box (memory-order acquire)) => (fx* n iters))
        (check (atomic-fxbox-ref (.@ gw in-flight-atomic) (memory-order acquire)) => 0)
        (check (atomic-fxbox-ref (.@ gw max-in-flight-atomic) (memory-order acquire)) => 1)))

    (test-case "SessionTimelineStore lock-free ConcurrentTable commits and exact-once close fence"
      (let* ((st (make-session-timeline-store))
             (e1 (timeline-make-cut-entry 1 0 "qwen" 11 4 2 101))
             (e2 (timeline-make-cut-entry 2 0 "qwen" 22 8 4 102))
             (sig0 (timeline-branch-head-signature (timeline-make-branch-rec "" 0 '()))))
        (check (timeline-store-commit-step-entry! st "s1" "main" sig0 e1) => #t)
        ;; Stale expected-sig must fail closed with TOCTOU conflict
        (check (timeline-store-commit-step-entry! st "s1" "main" sig0 e2) => #f)
        (let* ((dag (timeline-dag-snapshot st "s1"))
               (sig1 (timeline-branch-head-signature (timeline-dag-get-branch dag "main"))))
          (check (timeline-store-commit-step-entry! st "s1" "main" sig1 e2) => #t))
        (check (timeline-session-count st) => 1)
        (check (length (timeline-list-summary st)) => 1)
        (check (timeline-store-close! st) => #t)
        (check (timeline-store-close! st) => #f)
        (check (timeline-store-closed? st) => #t)))))
