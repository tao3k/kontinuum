;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Tests.Yanxu.Server
;;; Feature:   CausalIrServingBridgeSyncLifecyclePbt
;;;
;;; Declarative `Std.Testing` PBT + O(1) complexity law + benchmark + unit
;;; verification suite for the modular Bi-Temporal Causal IR Live Serving
;;; Bridge (`server/http-plane/causal-ir-serving-{codec,state,metal,bridge}.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@ .call .o)
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/server/http-plane/causal-ir-serving-handler)

(export causal-ir-serving-bridge-sync-lifecycle-spec-test
        causal-ir-serving-bridge-sync-lifecycle-pbt-test)

(def (%make-dummy-facts (n : :fixnum) (vs : :fixnum) (ve : :fixnum))
  (let lp ((i 0) (acc '()))
    (if (fx>= i n)
      acc
      (lp (fx+ i 1)
          (cons (hash ("subject" "us-east")
                      ("pred" "wal-ok")
                      ("val" "true")
                      ("vt_start" vs)
                      ("vt_end" ve))
                acc)))))

(def (%make-valid-cir)
  (hash ("vt" 1000)
        ("egress_cap" 10.0)
        ("facts" (list (hash ("subject" "us-east") ("pred" "wal-ok") ("val" "true")
                             ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))
                       (hash ("subject" "eu-west") ("pred" "gdpr-ok") ("val" "true")
                             ("vt_start" 950) ("vt_end" 1020) ("authority" "system-telemetry"))))
        ("resources" (hash ("hsm-active" 3) ("west-lag-ms" 180)))
        ("actions"
         (list (hash ("id" "read-only-circuit-breaker")
                     ("label" "Enter read-only circuit breaker")
                     ("read_facts" (list (list "us-east" "wal-ok")))
                     ("write_facts" (list (list "us-east" "ledger-write")))
                     ("preconds" '())
                     ("egress_cost" 1.0)
                     ("cost" 2.0))
               (hash ("id" "async-failover-west")
                     ("label" "Unsafe async failover under lag")
                     ("read_facts" (list (list "us-west" "replica-lag")))
                     ("write_facts" (list (list "us-east" "ledger-write")))
                     ("preconds" (list (hash ("kind" "resource=") ("resource" "west-lag-ms") ("val" 0))))
                     ("egress_cost" 4.0)
                     ("cost" 1.0))))))

(define-algorithm-spec CausalIrServingBridgeSyncLifecycleSpec.
  [AlgorithmVerificationSpec.]
  (engine: CausalIrServingBridgeEngine.)
  (feature: 'causal-ir-serving-bridge-sync-lifecycle)

  (properties
    (property "payload-bounds-firewall-rejects-oversized-and-inverted-intervals" (spec)
      (trials: 60)
      (seed: 5501)
      ((n-facts (gen-fixnum-range 0 12))
       (vs      (gen-fixnum-range 0 500))
       (delta   (gen-fixnum-range -200 200))
       (eg-int  (gen-fixnum-range -50 100)))
      (let* ((ve  (fx+ vs delta))
             (cir (hash ("vt" 1000)
                        ("egress_cap" (exact->inexact eg-int))
                        ("facts" (%make-dummy-facts n-facts vs ve)))))
        (let-values (((ok? _reason) (causal-ir-validate-request-bounds cir "short prose")))
          (let ((expected? (and (>= eg-int 0) (or (fx= n-facts 0) (<= vs ve)))))
            (eq? ok? expected?)))))

    (property "bounded-fifo-runtime-registry-enforces-capacity-and-counts-evictions" (spec)
      (trials: 24)
      (seed: 5502)
      ((cap   (gen-fixnum-range 2 8))
       (extra (gen-fixnum-range 1 10)))
      (let ((orig-cap (causal-ir-registry-capacity))
            (rts '()))
        (unwind-protect
          (begin
            (causal-ir-registry-set-capacity! cap)
            (let* ((total (fx+ cap extra))
                   (ev-before (cdr (assq 'registry-evictions (causal-ir-bridge-telemetry-snapshot)))))
              (let lp ((i 0))
                (when (fx< i total)
                  (let ((rt (list 'dummy-rt i)))
                    (set! rts (cons rt rts))
                    (causal-ir-world-for-runtime rt))
                  (lp (fx+ i 1))))
              (let ((sz       (causal-ir-registry-size))
                    (ev-after (cdr (assq 'registry-evictions (causal-ir-bridge-telemetry-snapshot)))))
                (and (fx<= sz cap)
                     (fx>= (fx- ev-after ev-before) extra)))))
          (begin
            (for-each (lambda (rt) (causal-ir-shutdown-runtime! rt)) rts)
            (causal-ir-registry-set-capacity! orig-cap)))))

    (property "reset-world-strictly-increments-generation-and-preserves-active-lifecycle" (spec)
      (trials: 30)
      (seed: 5503)
      ((n-resets (gen-fixnum-range 1 8)))
      (let ((rt (list 'gen-rt)))
        (unwind-protect
          (begin
            (causal-ir-world-for-runtime rt)
            (let ((g0 (causal-ir-runtime-generation rt)))
              (let lp ((i 0) (prev g0) (ok? #t))
                (if (fx>= i n-resets)
                  (and ok?
                       (fx= (causal-ir-runtime-generation rt) (fx+ g0 n-resets))
                       (fx= (causal-ir-runtime-lifecycle rt) +cir-lifecycle-active+))
                  (begin
                    (causal-ir-reset-world-for-runtime! rt)
                    (let ((cur (causal-ir-runtime-generation rt)))
                      (lp (fx+ i 1) cur (and ok? (fx= cur (fx+ prev 1))))))))))
          (causal-ir-shutdown-runtime! rt))))

    (property "render-token-clamp-and-kv-extraction-invariants" (spec)
      (trials: 60)
      (seed: 5504)
      ((raw-toks (gen-fixnum-range -100 500))
       (hsm      (gen-fixnum-range 0 9))
       (lag      (gen-fixnum-range 0 999)))
      (let* ((clamped (cir-clamp-render-tokens raw-toks))
             (line    (string-append "WAL=ok HSM=" (number->string hsm) " LAG=" (number->string lag) " EU=ok")))
        (and (fx>= clamped +cir-min-render-tokens+)
             (fx<= clamped +cir-max-render-tokens+)
             (equal? (cir-extract-kv-int line "HSM=") hsm)
             (equal? (cir-extract-kv-int line "LAG=") lag)))))

  (complexity
    (law "wait-free-telemetry-and-bounds-validation-is-O1" (spec)
      (class: 'O-const)
      (sizes: (8 32 128 512))
      (setup: (n)
        (cons n (%make-valid-cir)))
      (op: (pair _sz)
        (let ((cir (cdr pair)))
          (let lp ((i 0))
            (when (fx< i 64)
              (causal-ir-validate-request-bounds cir "incident telemetry")
              (causal-ir-record-request-served!)
              (lp (fx+ i 1))))))))

  (benchmarks
    (benchmark "hot-path-bounds-validation-and-telemetry-step" (spec)
      (iters: 3000)
      (warmup: 200)
      (samples: 3)
      (setup: () (%make-valid-cir))
      (op: (cir)
        (causal-ir-validate-request-bounds cir "incident telemetry")
        (causal-ir-record-request-served!)))))

(define-algorithm-test-suite causal-ir-serving-bridge-sync-lifecycle-spec-test
  "CausalIrServingBridgeSyncLifecycleSpec"
  CausalIrServingBridgeSyncLifecycleSpec.)

(def causal-ir-serving-bridge-sync-lifecycle-pbt-test
  (test-suite "Causal IR Serving Bridge Native Sync, Exact-Once Lifecycle & Bounds Firewall"

    (test-case "Exact-once shutdown & slot-release CAS prevents double release"
      (let* ((rt    (list 'exact-once-rt))
             (hooks (make-atomic-fxbox 0))
             (hook  (lambda (_mc) (atomic-fxbox-fetch-add! hooks 1 'relaxed))))
        (causal-ir-world-for-runtime rt)
        (let ((mc (causal-ir-device-cache-for-runtime rt #f)))
          (check (cir-device-cache-active? mc) => #t)
          (check (causal-ir-runtime-lifecycle rt) => +cir-lifecycle-active+)
          (cir-device-cache-record-root-hit! mc 42)
          (check (cir-device-cache-root-hits mc) => 1)
          (check (cir-device-cache-root-saved mc) => 42)
          (causal-ir-shutdown-runtime! rt #f hook)
          (causal-ir-shutdown-runtime! rt #f hook)
          (check (cir-device-cache-release-once! mc #f hook) => #f)
          (check (atomic-fxbox-ref hooks 'acquire) => 1)
          (check (cir-device-cache-active? mc) => #f)
          (check (cir-device-cache-lifecycle mc) => +cir-lifecycle-closed+)
          (check (causal-ir-runtime-lifecycle rt) => +cir-lifecycle-closed+))))

    (test-case "Fail-closed bounds firewall rejects NaN, Inf, negative egress, oversized lists and prose"
      (let-values (((ok-nan _r1) (causal-ir-validate-request-bounds (hash ("egress_cap" +nan.0)) "")))
        (check ok-nan => #f))
      (let-values (((ok-inf _r2) (causal-ir-validate-request-bounds (hash ("egress_cap" +inf.0)) "")))
        (check ok-inf => #f))
      (let-values (((ok-neg _r3) (causal-ir-validate-request-bounds (hash ("egress_cap" -0.1)) "")))
        (check ok-neg => #f))
      (let-values (((ok-prose _r4)
                    (causal-ir-validate-request-bounds
                      (hash ("vt" 1000))
                      (make-string (fx+ +cir-max-prose-chars+ 1) #\a))))
        (check ok-prose => #f))
      (let-values (((ok-facts _r5)
                    (causal-ir-validate-request-bounds
                      (hash ("facts" (%make-dummy-facts (fx+ +cir-max-facts+ 1) 0 10)))
                      "")))
        (check ok-facts => #f))
      (let-values (((ok-inv _r6)
                    (causal-ir-validate-request-bounds
                      (hash ("retractions" (list (hash ("subject" "us-east") ("pred" "wal-ok")
                                                       ("vt_start" 500) ("vt_end" 100)))))
                      "")))
        (check ok-inv => #f)))

    (test-case "Tracked CLOS-MOP CausalIrServingBridgeEngine, TelemetryCollector, and Composed Pipeline"
      (let* ((rt  (list 'pipe-rt))
             (w   (causal-ir-reset-world-for-runtime! rt))
             (cir (%make-valid-cir))
             (ctx (list (cons 'cir cir) (cons 'user-prose "steady state") (cons 'world w))))
        (unwind-protect
          (begin
            (check (engine-contract-admissible? CausalIrServingBridgeEngine. ctx) => #t)
            (check (engine-contract-admissible? CausalIrServingBridgeEngine.
                     (list (cons 'cir (hash ("egress_cap" -1.0))) (cons 'user-prose "")))
                   => #f)
            (let ((caps (engine-capabilities CausalIrServingBridgeEngine.)))
              (check (and (memq 'native-sync-owned-mutex-guard caps) #t) => #t)
              (check (and (memq 'exact-once-atomic-lifecycle-and-slot-release caps) #t) => #t)
              (check (and (memq 'bounded-fifo-runtime-registry caps) #t) => #t))
            (let ((pb (engine-specialize CausalIrServingBridgeEngine. EpistemicServingRegime.))
                  (cn (engine-specialize CausalIrServingBridgeEngine. ColdNoveltyServingRegime.)))
              (check (cdr (assq 'raw-mutex-sites pb)) => 0)
              (check (cdr (assq 'native-sync-convergence? pb)) => #t)
              (check (cdr (assq 'mode cn)) => 'cold-novelty-causal-ir-serving-bridge))
            (let ((snap ((.@ CausalIrServingTelemetryCollector. collect) #f)))
              (check (integer? (cdr (assq 'requests-served snap))) => #t)
              (check (integer? (cdr (assq 'registry-evictions snap))) => #t))
            (let ((out (.call CausalIrServingPipeline. run ctx)))
              (check (pipeline-outcome-status out) => 'completed)
              (let ((val (pipeline-outcome-value out)))
                (check (cdr (assq 'plan-status val)) => 'certified-dag)
                (check (cdr (assq 'pruned-unsat-count val)) => 1)))
            (let ((rej (.call CausalIrServingPipeline. run
                         (list (cons 'cir (hash ("egress_cap" -5.0)))
                               (cons 'user-prose "")
                               (cons 'world w)))))
              (check (pipeline-outcome-status rej) => 'rejected))
            (let ((derived (derive-causal-ir-serving-bridge (.o bridge-id: 'custom-causal-ir-bridge))))
              (check (.@ derived bridge-id) => 'custom-causal-ir-bridge)
              (check (.@ derived zero-ffi?) => #t)))
          (causal-ir-shutdown-runtime! rt))))))
