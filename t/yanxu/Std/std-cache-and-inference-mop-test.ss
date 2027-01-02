;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Comprehensive Runtime, Sealed-Record, CLOS-MOP, Zero-Leak, PBT & Benchmark
;;; Suite for `Std.Cache`, Zero-`Any` Algebraic `Std` Scopes, `radix-prefix-cache`,
;;; `runtime/inference-engine` CLOS-MOP/Telemetry & `metrics-routes` Unified
;;; Prometheus Telemetry (`t/yanxu/Std/std-cache-and-inference-mop-test.ss`).

(import :std/test
        :std/iter
        (only-in :clan/poo/object .@ .call)
        (only-in :clan/poo/type validate element?)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/types/types
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/types/interface
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/interface
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/ops/types
        :tao3k/kontinuum/std/ops/interface
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/telemetry/interface
        :tao3k/kontinuum/std/cache/types
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/cache/interface
        :tao3k/kontinuum/std/pipelines/types
        :tao3k/kontinuum/std/pipelines/interface
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/testing/interface
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/runtime/inference-engine/tensor-wire-codec
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/types
        :tao3k/kontinuum/runtime/inference-engine/interface
        :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/cache
        :tao3k/kontinuum/server/http-plane/metrics-routes)

(export std-cache-and-inference-mop-test)

;; Runtime-registered custom eviction policy (zero edits to `std/cache/`).
(define-poo-engine ScopeBiasEvictionPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'runtime-extended-scope-bias-eviction-policy)
  (slots:
    policy-kind: 'scope-bias
    protected-scope: "system"))

(defmethod/tracked (cache-entry-evictable? (p (prototype ScopeBiasEvictionPolicy.)) entry _now-ms)
  (qualifier (contract-and))
  (not (string=? (cache-entry-scope-tag entry) (.@ p protected-scope))))

;; Declarative cache domain compiled via hygienic `define-cache-domain` macro.
(define-cache-domain TestPrefixDomain. ()
  (feature: 'test-prefix-cache-domain)
  (implementation: 'declarative-ttl-first-prefix-cache)
  (capacity: 8)
  (ttl-ms: 5000)
  (policy: TtlFirstLruEvictionPolicy.))

;; Declarative `Std.Testing` PBT, asymptotic complexity & microbench spec.
(define-algorithm-spec StdCacheDomainSpec. [AlgorithmVerificationSpec.]
  (engine: BoundedCacheStoreBase.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (properties
    (property "bounded-capacity-and-zero-leak-conservation" (spec)
      (trials: 120)
      (seed: 20261208)
      ((cap   (gen-fixnum-range 2 10))
       (ops   (gen-fixnum-range 8 40))
       (fence (gen-fixnum-range 1 4)))
      (let* ((retained 0)
             (released 0)
             (st (make-bounded-cache-store
                   cap
                   policy: TtlFirstLruEvictionPolicy.
                   auto-evict?: #t
                   on-evict!: (lambda (_k _e) (set! released (fx+ released 1))))))
        (let lp ((i 0))
          (when (fx< i ops)
            (let* ((k  (fxmodulo (fx* i 7) (fx* cap 2)))
                   (ep (fxmodulo i 5)))
              (cache-store-insert!
                st k "pbt" i (fx* i 10) 0 ep
                on-admit: (lambda () (set! retained (fx+ retained 1)) #t)))
            (lp (fx+ i 1))))
        (let ((live-mid (cache-store-live-count st)))
          (and (fx<= live-mid cap)
               (fx= retained (fx+ released live-mid))
               (begin
                 (cache-store-invalidate-epoch! st fence)
                 (let ((live-post (cache-store-live-count st)))
                   (and (fx<= live-post live-mid)
                        (fx= retained (fx+ released live-post))
                        (begin
                          (cache-store-close! st)
                          (and (cache-store-closed? st)
                               (fx= (cache-store-live-count st) 0)
                               (fx= retained released))))))))))

    (property "pin-and-ttl-protection-soundness" (spec)
      (trials: 120)
      (seed: 20261209)
      ((now-ms (gen-fixnum-range 100 5000))
       (ttl-ms (gen-fixnum-range 50 1000)))
      (let ((st (make-bounded-cache-store 4 policy: PinProtectedLruPolicy. auto-evict?: #f)))
        (cache-store-insert! st 1 "s" 10 now-ms 0 0)
        (cache-store-insert! st 2 "s" 20 now-ms 0 0)
        (cache-store-pin! st 1)
        (cache-store-pin-ttl! st 2 now-ms ttl-ms)
        ;; Neither pinned entry nor active-TTL entry may be evicted at `now-ms + ttl-ms - 1`.
        (let* ((ev-before (cache-store-evict-lru! st (+ now-ms ttl-ms -1) 4))
               ;; Once TTL expires, key 2 becomes evictable while key 1 stays ref-pinned.
               (ev-after  (cache-store-evict-lru! st (+ now-ms ttl-ms) 4)))
          (and (fx= ev-before 0)
               (fx= ev-after 1)
               (fx= (cache-store-live-count st) 1)
               (fx= (cache-store-lookup! st 1 (+ now-ms ttl-ms)) 10)
               (eq? (cache-store-lookup! st 2 (+ now-ms ttl-ms)) #f)))))

    (property "causal-epoch-fence-eliminates-all-stale-entries" (spec)
      (trials: 120)
      (seed: 20261210)
      ((n-items (gen-fixnum-range 4 20))
       (fence   (gen-fixnum-range 1 6)))
      (let ((st (make-bounded-cache-store 32 policy: EpochWatermarkEvictionPolicy. auto-evict?: #t)))
        (let lp ((i 0))
          (when (fx< i n-items)
            (cache-store-insert! st i "ep" i (fx* i 5) 0 (fxmodulo i 8))
            (lp (fx+ i 1))))
        (cache-store-invalidate-epoch! st fence)
        (let ((all-fresh? #t))
          (for ((e st))
            (when (fx< (cache-entry-epoch e) fence)
              (set! all-fresh? #f)))
          all-fresh?))))

  (complexity
    (complexity-law "cache-lookup-const-time-across-table-size" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (setup: (n)
        (let ((st (make-bounded-cache-store n policy: LruEvictionPolicy. auto-evict?: #t)))
          (let lp ((i 0))
            (when (fx< i n)
              (cache-store-insert! st i "bench" i i 0 0)
              (lp (fx+ i 1))))
          (cons st (fxquotient n 2))))
      (op: (pair _n)
        (cache-store-lookup! (car pair) (cdr pair) 99999))))

  (benchmarks
    (benchmark "cache-lookup-and-still-stat-read-hot" (spec)
      (iters: 3000)
      (warmup: 300)
      (samples: 5)
      (max-us-per-op: 15.0)
      (setup: ()
        (let ((st (make-bounded-cache-store 16 policy: LruEvictionPolicy. auto-evict?: #t)))
          (cache-store-insert! st 42 "hot" 1337 100 0 1)
          st))
      (op: (st)
        (let ((v (cache-store-lookup! st 42 200)))
          (let-values (((h _m _ins _ev _inv) (cache-store-read-stats st)))
            (fx+ v h)))))))

(def std-cache-and-inference-mop-test
  (test-suite "Std.Cache, Zero-Any Algebraic Records, Live Radix/Inference MOP & Telemetry"
    (test-case "All 8 sealed Record scope contracts validate cleanly with zero Any"
      (validate StdTypesScopeType        (.@ Types core exports))
      (validate StdContractsScopeType    (.@ Contracts core exports))
      (validate StdOpsScopeType          (.@ Ops core exports))
      (validate StdTelemetryScopeType    (.@ Telemetry core exports))
      (validate StdCacheScopeType        (.@ Cache core exports))
      (validate StdPipelinesScopeType    (.@ Pipelines core exports))
      (validate StdTestingScopeType      (.@ Testing core exports))
      (validate InferenceEngineScopeType (.@ InferenceEngine core exports))
      (check (element? CachePolicyRecord LruEvictionPolicy.) => #t)
      (check (element? CachePolicyRecord TtlFirstLruEvictionPolicy.) => #t)
      (check (element? CachePolicyRecord PinProtectedLruPolicy.) => #t)
      (check (element? CachePolicyRecord EpochWatermarkEvictionPolicy.) => #t)
      (check (element? CachePolicyRecord ScopeBiasEvictionPolicy.) => #t)
      (check (element? CacheStoreDomainRecord TestPrefixDomain.) => #t)
      (check (element? ExecutionEngineProtoRecord ExecutionEngineProto.) => #t)
      (check (element? ExecutionEngineProtoRecord CpuExecutionEngineProto.) => #t)
      (check (element? ExecutionEngineProtoRecord MetalExecutionEngineProto.) => #t))

    (test-case "Std.Cache policies, runtime CLOS extension, CacheStoreIface & Iterable"
      (let* ((st (.call TestPrefixDomain. make-store 3))
             (iface (cast CacheStoreIface st)))
        (check (is-CacheStoreIface? st) => #t)
        (check (CacheStoreIface-capacity iface) => 3)
        (check (CacheStoreIface-insert! iface 'k1 "a" 101 100 200 1) => #t)
        (check (CacheStoreIface-insert! iface 'k2 "a" 202 150 5000 1) => #t)
        (check (CacheStoreIface-insert! iface 'k3 "b" 303 180 5000 2) => #t)
        ;; At now=250, k1 is expired (250 >= 200); TtlFirstLru must evict k1 first.
        (check (CacheStoreIface-insert! iface 'k4 "b" 404 250 5000 2) => #t)
        (check (CacheStoreIface-lookup! iface 'k1 260) => #f)
        (check (CacheStoreIface-lookup! iface 'k2 260) => 202)
        ;; Native `:std/iter` `Iterable` protocol works directly on `bounded-cache-store`.
        (let ((keys '()))
          (for ((e st))
            (set! keys (cons (cache-entry-key e) keys)))
          (check (length keys) => 3))
        ;; Scope invalidation drops only scope "b".
        (check (CacheStoreIface-invalidate-scope! iface "b") => 2)
        (check (CacheStoreIface-live-count iface) => 1)
        ;; `Std.Telemetry` collector emits structured `metric-entry` + Prometheus lines.
        (let* ((col   (make-cache-telemetry-collector st "test_prefix"))
               (lines (telemetry-prometheus-lines col)))
          (check (> (length lines) 0) => #t))
        ;; Runtime-extended CLOS eviction policy protects "system" scope fail-closed.
        (let ((sb (make-bounded-cache-store 2 policy: ScopeBiasEvictionPolicy. auto-evict?: #t)))
          (cache-store-insert! sb 'sys "system" 1 10 0 1)
          (cache-store-insert! sb 'usr "tenant" 2 50 0 1)
          ;; Even though 'sys is older (10 < 50), ScopeBiasEvictionPolicy protects "system".
          (cache-store-insert! sb 'usr2 "tenant" 3 60 0 1)
          (check (cache-store-lookup! sb 'sys 70) => 1)
          (check (cache-store-lookup! sb 'usr 70) => #f)
          (check (cache-store-lookup! sb 'usr2 70) => 3))
        ;; ReactiveConfigLensMixin causal-cone integration.
        (check (cache-causal-cone-invalidates? LruEvictionPolicy. '(weights-epoch)) => #t)
        (check (cache-causal-cone-invalidates? LruEvictionPolicy. '(unrelated-slot)) => #f)))

    (test-case "Live radix-prefix-cache.ss on Std.Cache preserves zero-leak arena refcounts"
      (let* ((arena (emmu-arena-create 16 4096))
             (b0    (emmu-slab-alloc! arena))
             (b1    (emmu-slab-alloc! arena))
             (rc    (radix-create arena 2)))
        (check (radix-cache? rc) => #t)
        (check (radix-insert! rc 1001 b0 100) => 1)
        (check (radix-insert! rc 1002 b1 200) => 1)
        ;; Release caller's initial references so only radix cache holds them.
        (emmu-slab-release! arena b0)
        (emmu-slab-release! arena b1)
        (check (emmu-arena-live-blocks arena) => 2)
        ;; Pin key 1001 until t=600 -> LRU eviction at t=300 must evict 1002 instead.
        (check (radix-pin-ttl! rc 1001 100 500) => 1)
        (check (radix-evict-lru! rc 300 1) => 1)
        (check (radix-lookup rc 1001 350) => b0)
        (check (radix-lookup rc 1002 350) => -1)
        (check (emmu-arena-live-blocks arena) => 1)
        ;; Stats & telemetry collector work cleanly off compiled 128B `still` slab.
        (let* ((stats (radix-cache-stats rc))
               (col   (radix-cache-telemetry-collector rc)))
          (check (cdr (assq 'evictions stats)) => 1)
          (check (> (length (telemetry-collect col)) 0) => #t))
        ;; Destroy releases every remaining slab block cleanly (ZERO leaks).
        (radix-destroy! rc)
        (check (radix-cache-destroyed? rc) => #t)
        (check (radix-live-entries rc) => 0)
        (check (emmu-arena-live-blocks arena) => 0)
        (emmu-arena-destroy! arena)))

    (test-case "Live runtime/inference-engine CLOS-MOP multi-dispatch & Std.Telemetry"
      (check (eq? (.@ (dtype-int->proto +dtype-f32+) dtype-name) 'f32) => #t)
      (check (eq? (.@ (dtype-int->proto +dtype-ptq1-0+) dtype-name) 'ptq1_0) => #t)
      ;; `policy-append` accumulates base + specialized capabilities along C4 chain.
      (let ((cpu-caps (engine-capabilities CpuExecutionEngineProto.))
            (mtl-caps (engine-capabilities MetalExecutionEngineProto.)))
        (check (and (memq 'pure-scheme-poo-engine cpu-caps)
                    (memq 'fanout-cpu-evaluator cpu-caps) #t) => #t)
        (check (and (memq 'pure-scheme-poo-engine mtl-caps)
                    (memq 'metal-blind-actuator mtl-caps) #t) => #t))
      ;; 2-arg CLOS multi-dispatch over `(ExecutionEngineProto., ServingRegimeBase.)`.
      (let ((spec-cpu (engine-specialize CpuExecutionEngineProto. EpistemicServingRegime.))
            (spec-mtl (engine-specialize MetalExecutionEngineProto. EpistemicServingRegime.))
            (spec-cld (engine-specialize MetalExecutionEngineProto. ColdNoveltyServingRegime.)))
        (check (cdr (assq 'dispatch spec-cpu)) => 'forced-first-cpu-deterministic)
        (check (cdr (assq 'dispatch spec-mtl)) => 'forced-first-metal-blind-actuator)
        (check (cdr (assq 'dram-bypass? spec-cld)) => #f))
      ;; Live CPU engine instance lifecycle, `contract-and` admissibility & `still` telemetry.
      (let* ((arena (emmu-arena-create 8 4096))
             (mdl   (model-create 1 16 2 2 32 32 16 42))
             (eng   (engine-create "cpu" mdl arena 4 32)))
        (check (engine-instance? eng) => #t)
        (check (engine-contract-admissible? eng '()) => #t)
        (check (engine-hotswap-plan! eng 2 1) => 1)
        (engine-reclaim-idle-gpu-mem! eng)
        (let* ((col   (make-execution-engine-telemetry-collector eng))
               (lines (telemetry-prometheus-lines col))
               (entries (telemetry-collect col)))
          (check (> (length entries) 0) => #t)
          (check (> (length lines) 0) => #t))
        ;; Destroyed engine fails closed under `contract-and`.
        (engine-destroy! eng)
        (check (engine-contract-admissible? eng '()) => #f)
        (model-destroy! mdl)
        (emmu-arena-destroy! arena)))

    (test-case "Live server metrics-routes.ss unified Std.Telemetry Prometheus export"
      (record-ascent-admission-stats! 3 1)
      (let ((m (ascent-scheduler-metrics))
            (prom (build-std-telemetry-prometheus-metrics)))
        (check (>= (hash-ref m "admission_passes" 0) 1) => #t)
        (check (>= (hash-ref m "plas_reorders" 0) 3) => #t)
        (check (>= (hash-ref m "sla_urgent_admissions" 0) 1) => #t)
        (check (> (length prom) 0) => #t)
        (check (element? TelemetryCollectorRecord SubblockPrefixCacheCollector.) => #t)
        (check (element? TelemetryCollectorRecord AscentSchedulerTelemetryCollector.) => #t)))

    (verify-spec-in-test-suite! StdCacheDomainSpec.)))
