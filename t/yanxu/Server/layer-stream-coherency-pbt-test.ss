;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based, Complexity, Benchmark & Actor-Fanout Contention Verification
;;; for Layer Stream Coherency, Atomic Unified Memory Policy Closure,
;;; Unwind-Safe Low-Memory Energy Store, and Pressure-Coupled Thermal Lowering.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/algorithms/lowmem-energy-store
        :tao3k/kontinuum/std/algorithms/single-node-lowmem-energy-engine
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/runtime/residency/features/memory-governor-policy/policy
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/coherency
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline)

(export layer-stream-coherency-core-spec-test
        layer-stream-coherency-pbt-test)

(define-algorithm-spec LayerStreamCoherencySpec. [AlgorithmVerificationSpec.]
  (engine: LayerStreamCoherencyEngine.)
  (feature: 'layer-stream-coherency)

  (properties
    (property "policy-snapshot-watermarks-strictly-ordered" (spec)
      (trials: 180)
      (seed: 9501)
      ((b   (gen-fixnum-range 0 16384))
       (s   (gen-fixnum-range 10 120))
       (h   (gen-fixnum-range 10 120))
       (c   (gen-fixnum-range 10 120))
       (pms (gen-fixnum-range 1 10000))
       (rc  (gen-fixnum-range -4 32)))
      (let ((snap (make-sanitized-memory-policy-snapshot b s h c pms #t rc 0 1)))
        (and (memory-policy-snapshot-valid? snap)
             (fx>= (memory-envelope-snapshot-soft-pct snap) 50)
             (fx<  (memory-envelope-snapshot-soft-pct snap) (memory-envelope-snapshot-hard-pct snap))
             (fx<  (memory-envelope-snapshot-hard-pct snap) (memory-envelope-snapshot-crit-pct snap))
             (fx<= (memory-envelope-snapshot-crit-pct snap) 100))))

    (property "disjoint-spans-and-core-protection-sound" (spec)
      (trials: 180)
      (seed: 9502)
      ((a0 (gen-fixnum-range 0 48))
       (al (gen-fixnum-range 1 16))
       (b0 (gen-fixnum-range 0 48))
       (bl (gen-fixnum-range 1 16)))
      (let* ((a1 (fx+ a0 al))
             (b1 (fx+ b0 bl))
             (disj? (layer-spans-disjoint? a0 a1 b0 b1))
             (overlap? (and (fx< a0 b1) (fx< b0 a1))))
        (eq? disj? (not overlap?))))

    (property "pressure-thermal-coupling-antitone-and-blocks-cube" (spec)
      (trials: 180)
      (seed: 9503)
      ((p1 (gen-fixnum-range 0 3))
       (p2 (gen-fixnum-range 0 3)))
      (let* ((lo (fxmin p1 p2))
             (hi (fxmax p1 p2))
             (cap-lo (memory-governor-pressure->thermal-cap-mw lo))
             (cap-hi (memory-governor-pressure->thermal-cap-mw hi)))
        (and (fx>= cap-lo cap-hi)
             (fx>= cap-hi 4000)
             (fx<= cap-lo 35000)
             (or (fx< hi 2) (fx< cap-hi 32000))))))

  (complexity
    (complexity-law "span-and-policy-gates-are-O1" (spec)
      (class: 'O-const)
      (sizes: (32 64 128 256))
      (setup: (n)
        (let ((c (layer-stream-coord-create #f)))
          (let lp ((i 0))
            (when (fx< i n)
              (layer-stream-admit-slice-transition! c 0 8 8 16 16 24 32 48)
              (lp (fx+ i 1))))
          c))
      (op: (c n)
        (let ((st (layer-stream-coherency-coord-store c)))
          (let lp ((i 0) (acc 0))
            (if (fx>= i 128)
              acc
              (lp (fx+ i 1)
                  (fx+ acc
                       (if (layer-spans-disjoint? 0 8 48 56) 1 0)
                       (memory-governor-pressure->thermal-cap-mw (fxand i 3))
                       (lowmem-route-island-fast st 64)))))))
      (samples: 5)
      (max-slope: 0.40)))

  (benchmarks
    (benchmark "layer-stream-coherency-hot-path" (spec)
      (iters: 4000)
      (warmup: 300)
      (samples: 3)
      (max-us-per-op: 25.0)
      (setup: () (layer-stream-coord-create #f))
      (op: (c)
        (let ((st (layer-stream-coherency-coord-store c)))
          (and (layer-slice-prefetch-disjoint? 0 8 48 56)
               (layer-slice-evict-core-safe? 56 64 8 32)
               (fx>= (lowmem-route-island-fast st 64) 0)))))))

(define-algorithm-test-suite layer-stream-coherency-core-spec-test
  "LayerStreamCoherency Declarative PBT, Complexity & Microbenchmark Spec"
  LayerStreamCoherencySpec.)

(def layer-stream-coherency-pbt-test
  (test-suite "Layer Stream Coherency, Atomic Memory Policy & Thermal Lowering Closure"

    (test-case "1. Actor-Fanout 4-thread atomic memory policy hot-swap (zero torn watermark snapshots)"
      (reset-memory-governor!)
      (let* ((torn (make-atomic-fxbox 0))
             (done (make-atomic-fxbox 0))
             (env-a (make-memory-envelope-desc 'env-a 4096 75 88 96 100 #t 12))
             (env-b (make-memory-envelope-desc 'env-b 5120 82 93 99 200 #t 16))
             (w1 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 200)
                         (apply-memory-envelope-policy! (if (fx= (fxand i 1) 0) env-a env-b))
                         (lp (fx+ i 1)))))))
             (w2 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 200)
                         (configure-memory-governor! 6144 70 85 95 150)
                         (lp (fx+ i 1)))))))
             (r1 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 400)
                         (let ((snap (memory-governor-policy-snapshot)))
                           (unless (memory-policy-snapshot-valid? snap)
                             (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed))))
                         (lp (fx+ i 1))))
                     (atomic-fxbox-fetch-add! done 1 (memory-order release)))))
             (r2 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 400)
                         (let ((snap (memory-governor-policy-snapshot)))
                           (unless (memory-policy-snapshot-valid? snap)
                             (atomic-fxbox-fetch-add! torn 1 (memory-order relaxed))))
                         (lp (fx+ i 1))))
                     (atomic-fxbox-fetch-add! done 1 (memory-order release))))))
        (thread-join! w1)
        (thread-join! w2)
        (thread-join! r1)
        (thread-join! r2)
        (check (atomic-fxbox-ref torn (memory-order acquire)) => 0)
        (check (atomic-fxbox-ref done (memory-order acquire)) => 2)
        (check (fx>= (memory-governor-policy-epoch) 400) => #t)
        (check (memory-policy-snapshot-valid? (memory-governor-policy-snapshot)) => #t))
      (reset-memory-governor!))

    (test-case "2. Actor-Fanout 4-thread CAS monotonic-max cold credits (zero lost maximum updates)"
      (reset-memory-governor!)
      (apply-memory-envelope-policy! (make-memory-envelope-desc 'cas-max 4096 80 92 98 100 #t 12))
      (let* ((mib (* 1024 1024))
             (threads
              (map (lambda (tid)
                     (spawn
                       (lambda ()
                         (let lp ((i 1))
                           (when (fx<= i 120)
                             (let ((mb (fx+ (fx* tid 100) i)))
                               (memory-governor-record-reclaimable-cold-bytes! (* mb mib)))
                             (lp (fx+ i 1)))))))
                   '(0 1 2 3))))
        (for-each thread-join! threads)
        ;; Max across tid in 0..3 and i in 1..120 is 3*100 + 120 = 420 MiB.
        (check (memory-governor-reclaimable-cold-mb) => 420))
      (reset-memory-governor!))

    (test-case "3. Antitone pressure-to-thermal coupling blocks Matrix Cube under hard/critical distress"
      (reset-memory-governor!)
      (let ((st (lowmem-store-create)))
        (memory-governor-bind-lowmem-store! st)
        ;; Normal (0): 35000 mW -> dense kOps=512 routes cleanly to Matrix Cube (2)
        (check (memory-governor-apply-pressure-thermal! 0) => 35000)
        (check (lowmem-thermal-cap-fast st) => 35000)
        (check (lowmem-route-island-fast st 512) => 2)
        ;; Soft (1): 28000 mW -> Matrix Cube (32000 mW) blocked, falls back to Vector/SIMD (1)
        (check (memory-governor-apply-pressure-thermal! 1) => 28000)
        (check (lowmem-thermal-cap-fast st) => 28000)
        (check (lowmem-route-island-fast st 512) => 1)
        ;; Hard (2): 18000 mW -> Vector/SIMD (1), zero Cube wakeups
        (check (memory-governor-apply-pressure-thermal! 2) => 18000)
        (check (lowmem-thermal-cap-fast st) => 18000)
        (check (lowmem-route-island-fast st 512) => 1)
        ;; Critical (3): 12000 mW -> Vector/SIMD (1) / CPU (0) remain live, Cube blocked
        (check (memory-governor-apply-pressure-thermal! 3) => 12000)
        (check (lowmem-thermal-cap-fast st) => 12000)
        (check (lowmem-route-island-fast st 512) => 1)
        (check (lowmem-safe? st) => #t)
        ;; Exact-once close freezes both governor and bound lowmem store
        (check (memory-governor-close!) => #t)
        (check (memory-governor-close!) => #f)
        (check (memory-governor-closed?) => #t)
        (check (lowmem-closed? st) => #t)
        (check (lowmem-admit-step-fast! st 1 #f #f 7 40 4 2 64 0 1 128 1 1 65536 120 220)
               => +LOWMEM-STATUS-CLOSED+)
        (let-values (((ok? reason _ep) (lowmem-recalibrate-thermal! st 35000)))
          (check ok? => #f)
          (check reason => 'store-closed)))
      (reset-memory-governor!))

    (test-case "4. Disjoint prefetch, pinned-core eviction & ping-pong generation firewall (zero clobbers)"
      (let ((c (layer-stream-coord-create #f)))
        ;; Adversarial overlapping prefetch: active [0, 12), prefetch [8, 20)
        (let-values (((ok? r _v) (layer-stream-admit-slice-transition! c 0 12 8 20 48 56 8 32)))
          (check ok? => #f)
          (check r => 'prefetch-overlaps-active-slice))
        ;; Adversarial pinned-core eviction: evict [16, 24) overlapping pinned core [8, 32)
        (let-values (((ok? r _v) (layer-stream-admit-slice-transition! c 0 8 48 56 16 24 8 32)))
          (check ok? => #f)
          (check r => 'evict-overlaps-pinned-core))
        ;; Adversarial active-slot & stale-generation overwrite (slot 0 == readSlot, gen 0 == readGen)
        (let-values (((ok? r _v) (layer-stream-admit-slice-transition! c 0 8 48 56 56 64 8 32 0 0)))
          (check ok? => #f)
          (check r => 'pingpong-or-envelope-blocked))
        ;; Adversarial oversized layer slab (131072 KiB > 98304 KiB)
        (let-values (((ok? r _v) (layer-stream-admit-slice-transition! c 0 8 48 56 56 64 8 32 1 1 131072 120 220)))
          (check ok? => #f)
          (check r => 'pingpong-or-envelope-blocked))
        ;; Adversarial I/O stall (prefetchUs 300 > computeUs 220)
        (let-values (((ok? r _v) (layer-stream-admit-slice-transition! c 0 8 48 56 56 64 8 32 1 1 65536 300 220)))
          (check ok? => #f)
          (check r => 'pingpong-or-envelope-blocked))
        ;; Valid disjoint non-core transitions advance ping-pong slots & generations cleanly
        (let-values (((ok1? r1 _v1) (layer-stream-admit-slice-transition! c 0 8 48 56 56 64 8 32)))
          (check ok1? => #t)
          (check r1 => 'slice-admitted))
        (let-values (((ok2? r2 _v2) (layer-stream-admit-slice-transition! c 48 56 56 64 48 56 8 32)))
          (check ok2? => #t)
          (check r2 => 'slice-admitted))
        (let ((tm (layer-stream-coord-telemetry c)))
          (check (cdr (assq 'slices-admitted tm)) => 2)
          (check (cdr (assq 'prefetch-overlap-blocks tm)) => 1)
          (check (cdr (assq 'core-clobber-blocks tm)) => 1)
          (check (cdr (assq 'pingpong-fence-blocks tm)) => 3)
          (check (cdr (assq 'stream-layer-idx tm)) => 2)
          (check (fx= (fxand (cdr (assq 'seqlock-version tm)) 1) 0) => #t)
          (check (cdr (assq 'safe? tm)) => #t))
        ;; Exact-once close freezes subsequent slice admissions
        (check (layer-stream-close! c) => #t)
        (check (layer-stream-close! c) => #f)
        (let-values (((ok3? r3 _v3) (layer-stream-admit-slice-transition! c 0 8 48 56 56 64 8 32)))
          (check ok3? => #f)
          (check r3 => 'coord-closed))))

    (test-case "5. Actor-Fanout 4-thread ping-pong contention, synchronized backend registry & scheduler handoff close"
      (let* ((c (layer-stream-coord-create #f))
             (st (layer-stream-coherency-coord-store c))
             (unsafe-obs (make-atomic-fxbox 0))
             (t1 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 80)
                         (layer-stream-admit-slice-transition! c 0 8 48 56 56 64 8 32)
                         (lp (fx+ i 1)))))))
             (t2 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 80)
                         (layer-stream-admit-slice-transition! c 48 56 56 64 48 56 8 32)
                         (lp (fx+ i 1)))))))
             (t3 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 80)
                         (lowmem-recalibrate-thermal! st (if (fx= (fxand i 1) 0) 28000 18000))
                         (layer-stream-register-backend! (string-append "ascend-" (number->string (fxand i 7))))
                         (lp (fx+ i 1)))))))
             (t4 (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (fx< i 200)
                         (unless (lowmem-safe? st)
                           (atomic-fxbox-fetch-add! unsafe-obs 1 (memory-order relaxed)))
                         (layer-stream-backend-supported? "metal")
                         (lp (fx+ i 1))))))))
        (thread-join! t1)
        (thread-join! t2)
        (thread-join! t3)
        (thread-join! t4)
        (check (atomic-fxbox-ref unsafe-obs (memory-order acquire)) => 0)
        (check (fx= (fxand (lowmem-seqlock-version st) 1) 0) => #t)
        (check (layer-stream-backend-supported? "metal") => #t)
        (check (layer-stream-backend-supported? "ascend-0") => #t)
        ;; Scheduler swap closes previous scheduler deterministically
        (let ((s0 (layer-stream-scheduler-swaps))
              (c0 (layer-stream-replaced-schedulers-closed)))
          (layer-stream-swap-scheduler! 'test-swap-prompt)
          (check (layer-stream-scheduler-swaps) => (fx+ s0 1))
          (check (layer-stream-replaced-schedulers-closed) => (fx+ c0 1)))))

    (test-case "6. Twelve-engine backbone shutdown closes lowmem store + CLOS-MOP, Telemetry & Pipeline"
      (reset-memory-governor!)
      (let ((bb (epistemic-backbone-create)))
        (check (epistemic-backbone-all-engines-safe? bb) => #t)
        (check (lowmem-closed? (epistemic-execution-backbone-lowmem bb)) => #f)
        (check (epistemic-backbone-close! bb) => #t)
        (check (epistemic-backbone-close! bb) => #f)
        (check (epistemic-backbone-closed? bb) => #t)
        (check (lowmem-closed? (epistemic-execution-backbone-lowmem bb)) => #t))
      ;; CLOS-MOP engines, telemetry collectors & SRFI-226 pipeline
      (let* ((c    (layer-stream-coord-create #f))
             (mcol (.o (:: @ MemoryGovernorTelemetryCollector.)))
             (lcol (.o (:: @ LayerStreamTelemetryCollector.) coord: c))
             (res  (run-layer-stream-coherency-pipeline!
                     (list (cons 'coord c)
                           (cons 'slice-request '(0 8 48 56 56 64 8 32))))))
        (check (engine-contract-admissible? MemoryGovernorEngine. '()) => #t)
        (check (engine-contract-admissible? LayerStreamCoherencyEngine. (list (cons 'coord c))) => #t)
        (check (pair? (engine-capabilities MemoryGovernorEngine.)) => #t)
        (check (pair? (engine-capabilities LayerStreamCoherencyEngine.)) => #t)
        (check (pair? (engine-specialize MemoryGovernorEngine. ServingRegimeBase.)) => #t)
        (check (pair? (engine-specialize LayerStreamCoherencyEngine. ColdNoveltyServingRegime.)) => #t)
        (check (pair? (engine-specialize LayerStreamCoherencyEngine. RecurrentBarrierServingRegime.)) => #t)
        (check (pair? (telemetry-collect mcol)) => #t)
        (check (pair? (telemetry-collect lcol)) => #t)
        (check (pipeline-outcome? res) => #t)
        (check (pipeline-outcome-status res) => 'completed)
        (let ((sr (assq 'layer-stream-result (pipeline-outcome-value res))))
          (check (and sr (car (cdr sr))) => #t))))))
