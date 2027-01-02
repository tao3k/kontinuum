;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Server
;;; Feature:   ClusterTrafficGovernanceSyncPbt
;;;
;;; Zero-GPU, sub-second declarative `Std.Testing` property-based verification,
;;; O(1) complexity law, microbenchmark, and deterministic unit tests for
;;; modular Cluster Traffic Governance (`cluster-traffic-governance-{codec,state,routes}.ss`
;;; + facade): lossless bounded FIFO milli-token fairness with shared overflow
;;; fallback, zero token burn on priority load-shedding, epoch-fenced Bresenham
;;; canary scheduling, wait-free saturating inflight tracking, and fail-closed
;;; admin path/header/body firewalls.

(export cluster-traffic-governance-sync-pbt-test
        cluster-traffic-governance-extra-unit-test
        ClusterTrafficGovernanceSyncSpec.)

(import :std/sync/atomic :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o .@ .ref .call)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-membership-drain
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance)

(def (%make-mock-router max-buckets: (max-buckets 8))
  (let* ((b0 `((idx . 0) (node-id . "node-0") (url . "http://127.0.0.1:18100")))
         (b1 `((idx . 1) (node-id . "node-1") (url . "http://127.0.0.1:18101"))))
    (.o mtx:                    (make-mutex 'ctg-pbt-mock-router)
        backends-box:           (make-atomic-box (list b0 b1))
        draining-map:           (make-hash-table)
        drained-map:            (make-hash-table)
        membership-proto-box:   (make-atomic-box (cluster-membership-proto-default))
        health-rebalance-state: (make-cluster-health-rebalance-state)
        traffic-gov-state:      (make-cluster-traffic-governance-state max-buckets: max-buckets))))

(define-algorithm-spec ClusterTrafficGovernanceSyncSpec. [AlgorithmVerificationSpec.]
  (engine: ClusterTrafficGovernanceEngine.)
  (feature: 'cluster-traffic-governance-sync-safety)
  (properties
    (property "saturated-flood-never-evicts-throttled-tenant" (spec)
      (trials: 40) (seed: 901)
      ((cap     (gen-fixnum-range 2 6))
       (flood   (gen-fixnum-range 3 12)))
      (let* ((r    (%make-mock-router max-buckets: cap))
             (_f   (cluster-traffic-governance-set-fairness!
                     r "{\"tenant_cluster_burst\":1,\"tenant_cluster_max_rpm\":6,\"reset_buckets\":true}"))
             (t0   1000000))
        ;; Exhaust victim tenant (burst=1) at t0 -> now actively throttled (0 milli-tokens).
        (let ((v1 (traffic-governance-admit-token! r "victim-tok" #f now-ms: t0))
              (v2 (traffic-governance-admit-token! r "victim-tok" #f now-ms: t0)))
          ;; Saturate remaining slots + flood synthetic attacker tenants at same t0.
          (let lp ((i 0))
            (when (fx< i (fx+ cap flood))
              (traffic-governance-admit-token! r (string-append "atk-" (number->string i)) #f now-ms: t0)
              (lp (fx+ i 1))))
          ;; Victim MUST still be throttled (NOT evicted & reset to full burst) and table bounded.
          (let* ((v3   (traffic-governance-admit-token! r "victim-tok" #f now-ms: t0))
                 (snap (traffic-governance-telemetry-snapshot r)))
            (and (eq? v1 'admitted)
                 (eq? v2 'rate-limited)
                 (eq? v3 'rate-limited)
                 (<= (traffic-governance-alist-ref snap 'bucket-count 999) cap)
                 (> (traffic-governance-alist-ref snap 'overflow-hits 0) 0))))))

    (property "priority-shed-never-burns-tenant-tokens" (spec)
      (trials: 40) (seed: 902)
      ((shed-bursts (gen-fixnum-range 1 10)))
      (let* ((r  (%make-mock-router max-buckets: 8))
             (_f (cluster-traffic-governance-set-fairness!
                   r "{\"tenant_cluster_burst\":1,\"tenant_cluster_max_rpm\":6,\"reset_buckets\":true}"))
             (t0 2000000))
        ;; Fire N sheddable requests under overload (would-shed? = #t); all must return 'priority-shed
        ;; WITHOUT consuming the single token.
        (let ((all-shed?
                (let lp ((i 0))
                  (if (fx>= i shed-bursts)
                    #t
                    (and (eq? (traffic-governance-admit-token! r "ten-crit" #t now-ms: t0)
                              'priority-shed)
                         (lp (fx+ i 1)))))))
          ;; Immediately following critical request (would-shed? = #f) MUST still be admitted!
          (let ((crit-ok? (eq? (traffic-governance-admit-token! r "ten-crit" #f now-ms: t0) 'admitted))
                (next-rl? (eq? (traffic-governance-admit-token! r "ten-crit" #f now-ms: t0) 'rate-limited)))
            (and all-shed? crit-ok? next-rl?)))))

    (property "epoch-fenced-bresenham-exact-ratio-and-stale-abort" (spec)
      (trials: 40) (seed: 903)
      ((weight (gen-fixnum-range 0 100)))
      (let* ((r    (%make-mock-router))
             (tgt  (if (> weight 0) "node-1" ""))
             (snap (traffic-governance-install-canary! r tgt weight))
             (ep   (vector-ref snap 0))
             ;; Stale step from older epoch MUST abort without mutating accumulator!
             (st-res (traffic-governance-step-canary-bresenham! r (fx- ep 1)))
             (acc-after-stale (traffic-governance-canary-acc r)))
        ;; Run exact 100 steps at current epoch -> must pick canary exactly `weight` times!
        (let lp ((i 0) (hits 0) (in-bound? #t))
          (if (fx>= i 100)
            (and (eq? st-res 'stale-epoch)
                 (= acc-after-stale 0)
                 (= hits weight)
                 in-bound?)
            (let* ((res (traffic-governance-step-canary-bresenham! r ep))
                   (acc (traffic-governance-canary-acc r)))
              (lp (fx+ i 1)
                  (if (eq? res 'canary) (fx+ hits 1) hits)
                  (and in-bound? (>= acc 0) (< acc 100))))))))

    (property "wait-free-inflight-saturates-at-zero" (spec)
      (trials: 40) (seed: 904)
      ((enters (gen-fixnum-range 0 15))
       (leaves (gen-fixnum-range 0 25)))
      (let ((r (%make-mock-router)))
        (let lp ((i 0))
          (when (fx< i enters)
            (cluster-traffic-governance-enter-inflight! r)
            (lp (fx+ i 1))))
        (let lp ((i 0))
          (when (fx< i leaves)
            (cluster-traffic-governance-leave-inflight! r)
            (lp (fx+ i 1))))
        (let ((cur (traffic-governance-alist-ref (traffic-governance-telemetry-snapshot r) 'active-inflight -1)))
          (= cur (max 0 (- enters leaves)))))))

  (complexity
    (law "traffic-governance-telemetry-and-firewall-const-time" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((r (%make-mock-router max-buckets: 128)))
          (let lp ((i 0))
            (when (fx< i (min n 128))
              (traffic-governance-admit-token! r (string-append "k-" (number->string i)) #f now-ms: 1000)
              (lp (fx+ i 1))))
          r))
      (op: (r _sz)
        (let ((snap (traffic-governance-telemetry-snapshot r)))
          (and (cluster-traffic-governance-spec-admissible?
                 '((header-name . "X-Router-Traffic-Lane")
                   (endpoint . "/admin/cluster/traffic/canary")
                   (canary-target . "node-1")
                   (canary-weight . 50)))
               (> (traffic-governance-alist-ref snap 'proto-epoch 0) 0))))))

  (benchmarks
    (benchmark "traffic-governance-admit-and-bresenham-hotpath" (spec)
      (iters: 600)
      (warmup: 30)
      (samples: 3)
      (setup: ()
        (let ((r (%make-mock-router max-buckets: 64)))
          (traffic-governance-install-canary! r "node-1" 50)
          r))
      (op: (r)
        (let* ((csnap (traffic-governance-canary-snapshot r))
               (ep    (vector-ref csnap 0)))
          (traffic-governance-step-canary-bresenham! r ep))))))

(define-algorithm-test-suite cluster-traffic-governance-sync-pbt-test
  "Cluster Traffic Governance Native std/sync, Lossless Fairness & Epoch-Fenced Canary"
  ClusterTrafficGovernanceSyncSpec.)

(def cluster-traffic-governance-extra-unit-test
  (test-suite "Cluster Traffic Governance Deterministic Unit Checks"

  (test-case "Lossless reclamation reclaims fully refilled oldest bucket before overflow"
    (let* ((r  (%make-mock-router max-buckets: 2))
           (_f (cluster-traffic-governance-set-fairness!
                 r "{\"tenant_cluster_burst\":1,\"tenant_cluster_max_rpm\":60,\"reset_buckets\":true}"))
           (t0 5000000))
      ;; At 60 rpm = 1 token/sec = 1000 ms for full refill.
      (check (traffic-governance-admit-token! r "ten-a" #f now-ms: t0) => 'admitted)
      (check (traffic-governance-admit-token! r "ten-b" #f now-ms: t0) => 'admitted)
      ;; Advance 1000 ms -> ten-a has fully refilled to burst=1000 milli-tokens!
      ;; New tenant ten-c should losslessly reclaim ten-a without triggering overflow!
      (check (traffic-governance-admit-token! r "ten-c" #f now-ms: (+ t0 1000)) => 'admitted)
      (let ((snap (traffic-governance-telemetry-snapshot r)))
        (check (traffic-governance-alist-ref snap 'bucket-count 0) => 2)
        (check (traffic-governance-alist-ref snap 'overflow-hits 99) => 0))))

  (test-case "Admin path traversal, CR/LF header, oversized body & empty-target reload firewalls"
    (let ((r (%make-mock-router)))
      (check (traffic-governance-admin-path-safe? "../etc/passwd.json") => #f)
      (check (traffic-governance-admin-path-safe? "file:///tmp/a.json") => #f)
      (check (traffic-governance-admin-path-safe? "/tmp/policy.txt") => #f)
      (check (traffic-governance-admin-path-safe? "/tmp/valid_policy.json") => #t)
      (check (traffic-governance-header-safe? "X-Good-Header") => #t)
      (check (traffic-governance-header-safe? "X-Bad\r\nInject: 1") => #f)
      (check (traffic-governance-header-safe? "X-Bad:Colon") => #f)
      (check (traffic-governance-endpoint-safe? "/admin/cluster/traffic/canary") => #t)
      (check (traffic-governance-endpoint-safe? "/admin/../escape") => #f)
      ;; Oversized body rejected fail-closed without mutating epoch
      (let* ((big (make-string (+ +traffic-governance-max-control-bytes+ 64) #\a))
             (res (cluster-traffic-governance-set-canary! r big))
             (bad-p (cluster-traffic-governance-reload-proto! r path: "/tmp/../evil.json")))
        (check (traffic-governance-alist-ref res 'ok #t) => #f)
        (check (traffic-governance-alist-ref res 'status 0) => 400)
        (check (traffic-governance-alist-ref bad-p 'ok #t) => #f)
        (check (traffic-governance-alist-ref (traffic-governance-telemetry-snapshot r) 'proto-epoch 0) => 1))
      ;; Reload with canary-weight-percent > 0 while target is empty MUST NOT activate nonzero canary weight
      (let* ((h   (list->hash-table '(("canary-weight-percent" . 50))))
             (res (cluster-traffic-governance-reload-proto! r datum: h))
             (sn  (traffic-governance-telemetry-snapshot r)))
        (check (traffic-governance-alist-ref res 'ok #f) => #t)
        (check (traffic-governance-alist-ref sn 'proto-epoch 0) => 2)
        (check (traffic-governance-alist-ref sn 'canary-weight-percent 99) => 0))
      ;; After setting canary target, reload updating weight advances canary-epoch and resets acc
      (let* ((_c  (cluster-traffic-governance-set-canary! r "{\"canary_node_id\":\"node-1\",\"weight_percent\":50}"))
             (e1  (traffic-governance-alist-ref (traffic-governance-telemetry-snapshot r) 'canary-epoch 0))
             (_st (traffic-governance-step-canary-bresenham! r e1))
             (h2  (list->hash-table '(("canary-weight-percent" . 25))))
             (r2  (cluster-traffic-governance-reload-proto! r datum: h2))
             (sn2 (traffic-governance-telemetry-snapshot r)))
        (check (traffic-governance-alist-ref r2 'ok #f) => #t)
        (check (traffic-governance-alist-ref sn2 'canary-weight-percent 0) => 25)
        (check (> (traffic-governance-alist-ref sn2 'canary-epoch 0) e1) => #t)
        (check (traffic-governance-canary-acc r) => 0))))

  (test-case "Tracked CLOS-MOP Engine, TelemetryCollector, Metrics & Composed Pipeline"
    (let* ((r    (%make-mock-router))
           (caps (engine-capabilities ClusterTrafficGovernanceEngine.))
           (spec (engine-specialize ClusterTrafficGovernanceEngine. EpistemicServingRegime.))
           (good-ctx `((router . ,r)
                       (header-name . "X-Router-Traffic-Lane")
                       (endpoint . "/admin/cluster/traffic/canary")
                       (canary-target . "node-1")
                       (canary-weight . 50)
                       (admin-path . "/tmp/gov.json")))
           (bad-ctx  `((router . ,r)
                       (header-name . "X-Bad\r\nHeader")
                       (canary-target . "node-1")
                       (canary-weight . 50)))
           (ok-out  (.call ClusterTrafficGovernancePipeline. run good-ctx))
           (bad-out (.call ClusterTrafficGovernancePipeline. run bad-ctx))
           (tel     ((.@ ClusterTrafficGovernanceTelemetryCollector. collect) `((router . ,r))))
           (met     (cluster-traffic-governance-format-metrics r)))
      (check (and (pair? (memq 'lossless-bounded-fifo-milli-token-buckets caps)) #t) => #t)
      (check (and (pair? (memq 'epoch-fenced-bresenham-canary-scheduling caps)) #t) => #t)
      (check (traffic-governance-alist-ref spec 'raw-mutex-sites -1) => 0)
      (check (engine-contract-admissible? ClusterTrafficGovernanceEngine. good-ctx) => #t)
      (check (engine-contract-admissible? ClusterTrafficGovernanceEngine. bad-ctx) => #f)
      (check (pipeline-outcome-status ok-out) => 'completed)
      (check (not (eq? (pipeline-outcome-status bad-out) 'completed)) => #t)
      (check (traffic-governance-alist-ref tel 'proto-epoch 0) => 1)
      (check (and (string? met) (> (string-length met) 50)) => #t)))))
