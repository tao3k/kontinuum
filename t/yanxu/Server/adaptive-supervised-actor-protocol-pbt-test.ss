;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: server/actor-protocol
;;; Feature:   adaptive-supervised-actor-protocol
;;;
;;; Fast zero-GPU `Std.Testing` property, O-const complexity, microbenchmark,
;;; and adversarial unit verification for Kontinuum's Native Scheme
;;; Hardware-Adaptive Supervised `:std/actor` & Delimited-Effect Protocol
;;; (`REQ-ASAP-1..6`).

(export AdaptiveSupervisedActorSpec.
        adaptive-supervised-actor-protocol-pbt-test
        adaptive-supervised-actor-protocol-unit-test)

(import :std/test
        :std/actor
        :std/control
        :std/encoding/json
        :std/sync/atomic
        :std/sync/completion
        (only-in :clan/poo/object .def .o .@ .mix)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/profiles/config/objects
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        :tao3k/kontinuum/runtime/concurrency/features/topic-directory/types
        :tao3k/kontinuum/runtime/concurrency/actor-coordination
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/http-sse)

(def %asap-bench-hw (probe-adaptive-actor-hardware))
(def %asap-bench-sup (start-adaptive-actor-supervisor! hardware-sample: %asap-bench-hw))

(.def (AdaptiveSupervisedActorEngine. @ [AlgorithmEngineBase.])
  feature-name: 'adaptive-supervised-actor-protocol
  execute: (lambda (_input)
             (let ((pl (adaptive-actor-supervisor-plan %asap-bench-sup)))
               (and (adaptive-actor-plan? pl)
                    (fx>= (adaptive-actor-plan-shard-count pl) 1)
                    (fx>= (adaptive-actor-plan-mailbox-capacity pl) 1)))))

(define-algorithm-spec AdaptiveSupervisedActorSpec. [AlgorithmVerificationSpec.]
  (engine: AdaptiveSupervisedActorEngine.)
  (feature: 'adaptive-supervised-actor-protocol)

  (properties
    (property "hardware-adaptive-sizing-positive-and-pressure-anti-monotone"
      (spec)
      (trials: 24)
      (seed: 731)
      ((pcores (gen-fixnum-range 1 32))
       (ecores (gen-fixnum-range 0 16))
       (avail  (gen-fixnum-range 512 65536))
       (cache  (gen-fixnum-range 256 32768)))
      (let ((p-nom  (compute-adaptive-actor-plan pcores ecores avail cache 0))
            (p-warn (compute-adaptive-actor-plan pcores ecores avail cache 1))
            (p-crit (compute-adaptive-actor-plan pcores ecores avail cache 2)))
        (and (fx>= (adaptive-actor-plan-shard-count p-crit) 1)
             (fx>= (adaptive-actor-plan-mailbox-capacity p-crit) 1)
             (fx>= (adaptive-actor-plan-reduction-quantum p-crit) 1)
             (fx<= (adaptive-actor-plan-shard-count p-crit)
                   (adaptive-actor-plan-shard-count p-warn))
             (fx<= (adaptive-actor-plan-shard-count p-warn)
                   (adaptive-actor-plan-shard-count p-nom))
             (fx<= (adaptive-actor-plan-mailbox-capacity p-crit)
                   (adaptive-actor-plan-mailbox-capacity p-warn))
             (fx<= (adaptive-actor-plan-mailbox-capacity p-warn)
                   (adaptive-actor-plan-mailbox-capacity p-nom))
             (fx<= (adaptive-actor-plan-reduction-quantum p-crit)
                   (adaptive-actor-plan-reduction-quantum p-warn))
             (fx<= (adaptive-actor-plan-reduction-quantum p-warn)
                   (adaptive-actor-plan-reduction-quantum p-nom))
             (= (adaptive-actor-plan-max-inflight p-nom)
                (* (adaptive-actor-plan-shard-count p-nom)
                   (adaptive-actor-plan-mailbox-capacity p-nom))))))

    (property "hardware-adaptive-sizing-monotone-in-ram-and-cache"
      (spec)
      (trials: 20)
      (seed: 739)
      ((pcores (gen-fixnum-range 2 16))
       (avail-lo (gen-fixnum-range 512 8192))
       (avail-hi (gen-fixnum-range 8192 65536))
       (cache-lo (gen-fixnum-range 256 4096))
       (cache-hi (gen-fixnum-range 4096 32768)))
      (let ((p-lo (compute-adaptive-actor-plan pcores 4 avail-lo cache-lo 0))
            (p-hi (compute-adaptive-actor-plan pcores 4 avail-hi cache-hi 0)))
        (and (fx<= (adaptive-actor-plan-mailbox-capacity p-lo)
                   (adaptive-actor-plan-mailbox-capacity p-hi))
             (fx<= (adaptive-actor-plan-max-inflight p-lo)
                   (adaptive-actor-plan-max-inflight p-hi)))))

    (property "tail-resumptive-reduction-budget-yields-exact-quotient"
      (spec)
      (trials: 16)
      (seed: 743)
      ((quantum (gen-fixnum-range 2 12))
       (steps   (gen-fixnum-range 1 40)))
      (let* ((y0 (adaptive-actor-supervisor-yields-total %asap-bench-sup))
             (_  (with-adaptive-actor-effects
                   %asap-bench-sup
                   (lambda ()
                     (do ((i 0 (fx+ i 1))) ((fx>= i steps))
                       (actor-reduce-step! 1)))
                   quantum: quantum))
             (y1 (adaptive-actor-supervisor-yields-total %asap-bench-sup)))
        (= (- y1 y0) (quotient steps quantum)))))

  (complexity
    (law "wait-free-adaptive-plan-lookup-O-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (let ((pl (adaptive-actor-supervisor-plan %asap-bench-sup)))
          (fx+ (adaptive-actor-plan-shard-count pl)
               (adaptive-actor-plan-mailbox-capacity pl))))))

  (benchmarks
    (benchmark "tail-resumptive-reduction-and-plan-read-hot-path"
      (spec)
      (iters: 20000)
      (warmup: 1000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (with-adaptive-actor-effects
          %asap-bench-sup
          (lambda ()
            (actor-reduce-step! 1)
            (actor-reduce-step! 1)
            (adaptive-actor-plan-shard-count
              (adaptive-actor-supervisor-plan %asap-bench-sup)))
          quantum: 64)))))

(define-algorithm-test-suite adaptive-supervised-actor-protocol-pbt-test
  "Server.actor-protocol hardware-adaptive supervised Actor & delimited-effect convergence"
  AdaptiveSupervisedActorSpec.)

(def (%json-opts)
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def (%http-get-json port path)
  (let ((c (open-tcp-client (list server-address: "127.0.0.1"
                                  port-number: port
                                  coalesce: #f))))
    (try
      (let ((req (string->utf8
                   (string-append "GET " path " HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n"))))
        (write-subu8vector req 0 (u8vector-length req) c)
        (force-output c))
      (let ((chunks '())
            (buf (make-u8vector 4096 0)))
        (let lp ()
          (let ((k (read-subu8vector buf 0 4096 c)))
            (if (and (fixnum? k) (fx> k 0))
              (begin (set! chunks (cons (subu8vector buf 0 k) chunks)) (lp))
              (let* ((raw (utf8->string (apply u8vector-append (reverse chunks))))
                     (n   (string-length raw))
                     (sep (let flp ((i 0))
                            (cond
                             ((fx> (fx+ i 4) n) #f)
                             ((string=? (substring raw i (fx+ i 4)) "\r\n\r\n") i)
                             (else (flp (fx+ i 1))))))
                     (bdy (if sep (substring raw (fx+ sep 4) n) "")))
                (string->json bdy (%json-opts)))))))
      (finally (with-catch void (lambda () (close-port c)))))))

(def adaptive-supervised-actor-protocol-unit-test
  (test-suite "AdaptiveSupervisedActorProtocol Adversarial Unit Tests"
    (test-case "supervised-one-for-one-fault-isolation-and-fail-fast-reply"
      (let* ((hw  (make-adaptive-hardware-sample 2 0 2 4096 8192 4096 64 0))
             (sup (start-adaptive-actor-supervisor!
                    hardware-sample: hw
                    strategy: 'one-for-one
                    max-restarts: 4
                    restart-window-ms: 5000)))
        (try
          ;; Normal RPC + SRFI-226 actor-context propagation
          (let ((r (adaptive-actor-dispatch-call!
                     sup
                     (lambda ()
                       (actor-reduce-step! 1)
                       (list 'ctx (actor-context-ref 'trace-id #f)))
                     context: '((trace-id . "asap-trace-alpha")))))
            (check r => '(ctx "asap-trace-alpha")))
          ;; Faulting task MUST return typed actor-fault-reply immediately (zero hang!)
          ;; and heal shard via one-for-one restart without escalating.
          (let ((fault-r (adaptive-actor-dispatch-call!
                           sup
                           (lambda () (error "synthetic-worker-crash")))))
            (check (actor-fault-reply? fault-r) => #t)
            (check (adaptive-actor-supervisor-escalated? sup) => #f))
          ;; Subsequent RPC succeeds cleanly on healed pool; inflight returns to 0
          (let ((ok-after (adaptive-actor-dispatch-call! sup (lambda () 'healed-ok))))
            (check ok-after => 'healed-ok))
          (let ((st (adaptive-actor-supervisor-stats sup)))
            (check (cdr (assq 'inflight st)) => 0)
            (check (fx>= (cdr (assq 'restarts-total st)) 1) => #t)
            (check (fx>= (cdr (assq 'fault-replies st)) 1) => #t))
          (finally (stop-adaptive-actor-supervisor! sup)))))

    (test-case "rest-for-one-downstream-restart-and-crash-storm-escalation"
      (let* ((hw  (make-adaptive-hardware-sample 2 0 2 4096 8192 4096 64 0))
             (sup (start-adaptive-actor-supervisor!
                    hardware-sample: hw
                    strategy: 'rest-for-one
                    max-restarts: 2
                    restart-window-ms: 5000)))
        (try
          ;; Trigger fault on shard 1 -> rest-for-one restarts shards 1..N-1, leaves shard 0 at epoch 1
          (check (adaptive-actor-trigger-shard-fault! sup 1 'downstream-drill) => 'restarted)
          (let* ((st1 (adaptive-actor-supervisor-stats sup))
                 (eps (cdr (assq 'shard-epochs st1))))
            (check (car eps) => 1)
            (check (cadr eps) => 2))
          ;; Second restart within budget, third exceeds max-restarts=2 -> escalates fail-closed!
          (check (adaptive-actor-trigger-shard-fault! sup 0 'drill-two) => 'restarted)
          (check (adaptive-actor-trigger-shard-fault! sup 0 'drill-storm) => 'escalated)
          (check (adaptive-actor-supervisor-escalated? sup) => #t)
          (let ((shed (adaptive-actor-dispatch-call! sup (lambda () 'should-not-run))))
            (check (actor-backpressure-shed? shed) => #t)
            (check (actor-backpressure-shed-reason shed) => 'escalated))
          (finally (stop-adaptive-actor-supervisor! sup)))))

    (test-case "delimited-continuation-escape-conserves-inflight-credit-and-replies"
      (let* ((hw  (make-adaptive-hardware-sample 2 0 2 4096 8192 4096 64 0))
             (sup (start-adaptive-actor-supervisor! hardware-sample: hw)))
        (try
          ;; Escape via SRFI-226 continuation prompt inside dispatched task
          (let ((res (adaptive-actor-dispatch-task!
                       sup
                       (lambda ()
                         (let ((tag (make-continuation-prompt-tag 'escape-drill)))
                           (call-with-continuation-prompt
                             (lambda ()
                               (abort-current-continuation tag 'escaped-cleanly))
                             tag
                             (lambda (v) v)))))))
            (check res => 'escaped-cleanly))
          ;; Live pressure rescaling bumps plan-gen atomically & shrinks bounds monotonically
          (let* ((p0 (adaptive-actor-supervisor-plan sup))
                 (p1 (adaptive-actor-reconfigure-from-metrics! sup 2 0 4096 4096 2)))
            (check (fx> (adaptive-actor-plan-gen p1) (adaptive-actor-plan-gen p0)) => #t)
            (check (fx<= (adaptive-actor-plan-shard-count p1) (adaptive-actor-plan-shard-count p0)) => #t)
            (check (fx<= (adaptive-actor-plan-mailbox-capacity p1) (adaptive-actor-plan-mailbox-capacity p0)) => #t))
          ;; Zero-orphan nursery fan-out across hardware-adaptive waves
          (let* ((items (let lp ((i 0) (acc '())) (if (fx>= i 128) (reverse acc) (lp (fx+ i 1) (cons i acc)))))
                 (out   (adaptive-actor-nursery-fanout!
                          sup items
                          (lambda (x) (actor-reduce-step! 1) (fx* x x)))))
            (check (vector-length out) => 128)
            (check (vector-ref out 0) => 0)
            (check (vector-ref out 11) => 121)
            (check (vector-ref out 127) => 16129))
          (check (cdr (assq 'inflight (adaptive-actor-supervisor-stats sup))) => 0)
          (finally (stop-adaptive-actor-supervisor! sup)))))

    (test-case "live-production-planes-span-kernel-and-openai-gateway-converged"
      ;; 1. Live span-serving-actor embeds hardware-adaptive supervisor with zero hardcoded slot cap
      (let ((span-sup (start-span-kernel-supervisor!)))
        (try
          (let* ((h   (span-kernel-call span-sup ['health]))
                 (ap  (cdr (assq 'adaptive-actor-pool h)))
                 (pl  (cdr (assq 'plan ap))))
            (check (cdr (assq 'status h)) => "ok")
            (check (fx>= (cdr (assq 'shard-count pl)) 1) => #t)
            (check (fx>= (cdr (assq 'mailbox-capacity pl)) 1) => #t)
            (check (fx>= (cdr (assq 'max-inflight pl)) 1) => #t))
          (finally (stop-span-kernel-supervisor! span-sup))))
      ;; 2. Live delimited-control OpenAI SSE gateway serves /health via supervised adaptive pool
      (let* ((port 19735)
             (gw   (make-openai-sse-gateway port #f #f #f #f
                     dynamic-config: (make-dynamic-config-runtime DefaultConfigInterface.))))
        (start-openai-sse-gateway! gw)
        (try
          (let* ((health (let lp ((tries 0))
                           (with-catch
                             (lambda (_e)
                               (if (fx< tries 10)
                                 (begin (thread-sleep! 0.05) (lp (fx+ tries 1)))
                                 (error "health endpoint unreachable")))
                             (lambda () (%http-get-json port "/health")))))
                 (ap (hash-ref health "adaptive_actor_pool")))
            (check (hash-ref ap "active") => #t)
            (check (hash-ref ap "escalated") => #f)
            (check (fx>= (hash-ref ap "shard_count") 1) => #t)
            (check (fx>= (hash-ref ap "mailbox_capacity") 1) => #t)
            (check (fx>= (hash-ref ap "max_inflight") 1) => #t)
            (check (string=? (hash-ref ap "protocol") proto:/kontinuum-adaptive-actor-pool) => #t))
          (finally (stop-openai-sse-gateway! gw)))))

    (test-case "control-plane fault accounting and eager POO materialization invariants"
      ;; 1. Telemetry probe fault is accounted atomically while preserving conservative positive bounds
      (let* ((before-probe (cdr (assq 'telemetry-probe-faults (adaptive-actor-telemetry-snapshot))))
             (base (make-hermetic-host-os-probe-port 'faulty-probe-test))
             (bad  (.mix (.o telemetry-u64!: (lambda (_u) (error "injected-probe-fault"))) base)))
        (with-host-os-probe-port-capability bad
          (lambda ()
            (let ((hw (probe-adaptive-actor-hardware)))
              (check (fx>= (adaptive-hardware-sample-cacheline-bytes hw) 64) => #t)
              (check (fx>= (adaptive-hardware-sample-cache-kb hw) 256) => #t))))
        (let ((after-probe (cdr (assq 'telemetry-probe-faults (adaptive-actor-telemetry-snapshot)))))
          (check (fx= after-probe (fx+ before-probe 1)) => #t)))
      ;; 2. %msg-release-and-reply-once! releases credit BEFORE reply and accounts malformed reply exact-once
      (let* ((before-rf (cdr (assq 'reply-delivery-faults (adaptive-actor-telemetry-snapshot))))
             (sh        (make-adaptive-actor-shard 0 #f 1 1 0 16 0 0 0 0 0 0 0 0 0 0))
             (m         (make-actor-pool-msg 'exec-call void sh #f #f 0)))
        (%msg-release-and-reply-once! m 'ok 'not-an-envelope)
        (%msg-release-and-reply-once! m 'ok 'not-an-envelope)
        (check (adaptive-actor-shard-depth sh) => 0)
        (let ((after-rf (cdr (assq 'reply-delivery-faults (adaptive-actor-telemetry-snapshot)))))
          (check (fx= after-rf (fx+ before-rf 1)) => #t)))
      ;; 3. Serving convergence telemetry snapshot exposes shutdown-faults
      (check (pair? (assq 'shutdown-faults (serving-convergence-telemetry-snapshot))) => #t)
      ;; 4. Concurrent 8-thread reads across all materialized concurrency/actor-protocol POO prototypes
      (let* ((errs (make-atomic-fxbox 0))
             (ths  (map (lambda (_i)
                          (spawn
                            (lambda ()
                              (let lp ((k 0))
                                (when (fx< k 60)
                                  (unless (and (eq? (.@ AdaptiveActorPolicy. scheduler-tier) 'p-core-optimal)
                                               (eq? (.@ AdaptiveActorTelemetryCollector. feature-name)
                                                    'adaptive-supervised-actor-protocol-telemetry)
                                               (fx= (.@ ServingSupervisorPolicy. max-coordinator-shards) 64)
                                               (eq? (.@ TopicDirectoryPolicyBase. feature-name) 'topic-directory)
                                               (eq? (.@ LockFreeCowTopicDirectoryPolicy. policy-id)
                                                    'lock-free-cow-topic-directory)
                                               (eq? (.@ ActorConcurrencyCoordinator. feature-name)
                                                    'concurrency-single-authority-actor-coordination)
                                               (eq? (.@ ActorWorkerPoolCoordinator. feature-name)
                                                    'thread-scheduler-single-authority-actor-worker-pool)
                                               (eq? (.@ ComputePlaneExecutorEngine. feature-name)
                                                    'compute-plane-three-lane-executor)
                                               (eq? (.@ ComputePlaneExecutorTelemetryCollector. feature-name)
                                                    'compute-plane-executor-telemetry)
                                               (eq? (.@ ServingConvergenceActorCollector. feature-name)
                                                    'serving-convergence-actor-telemetry))
                                    (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release)))
                                  (lp (fx+ k 1)))))))
                        '(0 1 2 3 4 5 6 7))))
        (for-each thread-join! ths)
        (check (atomic-fxbox-ref errs (memory-order acquire)) => 0)))))
