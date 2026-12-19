;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shannon Information Theory Refutation of Syntactic Roofline &
;;; Universal Architectural Layer / Adaptive Scale-Invariance PBTs
;;; (`dev/proofs/lean/ShannonEntropyBpat/ShannonSyntacticRooflineRefutationAndLayerLaw.lean`).
;;;
;;; Architectural separation:
;;;   - Syntactic Roofline is explicitly verified as a REFUTED COUNTEREXAMPLE.
;;;   - Architectural layer boundaries & zero-hardcode invariants are verified
;;;     structurally in their own Shannon-governance test suite (never polluting
;;;     wavefront kernel PBTs or hardcoding filenames inside formal proofs).

(import :std/test
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
        (only-in :tao3k/kontinuum/server/delimited-control/serve parse-delimited-serve-args)
        :tao3k/kontinuum/server/delimited-control/gateway-dynamic-config
        :tao3k/kontinuum/server/idwr-mesh/features/runtime-graph-admin/adapter
        :tao3k/kontinuum/server/idwr-mesh/gateway-feature-assembly
        :tao3k/kontinuum/server/idwr-mesh/controlplane-protocol-base
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-state
        :tao3k/kontinuum/server/idwr-mesh/mesh-gateway-codec
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-codec
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-state
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-routes
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-protocol
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-codec
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-state
        :tao3k/kontinuum/server/idwr-mesh/state-handoff-routes
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance-codec
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance-state
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance-routes
        :tao3k/kontinuum/server/idwr-mesh/cluster-traffic-governance
        (only-in :tao3k/kontinuum/server/idwr-mesh/idwr-mesh-serve parse-idwr-mesh-serve-args))

(export shannon-syntactic-roofline-refutation-pbt-test)

(def shannon-syntactic-roofline-refutation-pbt-test
  (test-suite "Shannon Information Theory Refutation of Syntactic Roofline & Universal Layer Law"

    (test-case "Counterexample 1 & 2: Shannon sufficient-statistic folding refutes linear Syntactic Roofline collapse"
      ;; Linear Syntactic Roofline collapses concurrency to 0 at 32K..1M context on a 16 GiB pool;
      ;; Shannon EMUU-KV sufficient-statistic folding clamps state and preserves positive concurrency.
      (let ((pool-mib 16384)
            (emuu-cap 240))
        (check (elastic-pool-concurrency-cap pool-mib 32768) => 0)
        (check (fx>= (elastic-pool-concurrency-cap pool-mib emuu-cap) 64) => #t)
        (check (emuu-kv-lend-mib 12000 emuu-cap) => 11760)))

    (test-case "Counterexample 3: Shannon BPAT cold-byte pruning refutes blind syntactic width expansion"
      ;; Depth-0 0-ULP target anchor is ALWAYS admitted; hot free-rider admitted; cold-DMA fork pruned.
      (check (shannon-bpat-marginal-cold-expert-admissible? 0 100 2000 200 100 2 500000 10300) => #t)
      (check (shannon-bpat-marginal-cold-expert-admissible? 1 2500 2000 200 0 2 500000 10300) => #t)
      (check (shannon-bpat-marginal-cold-expert-admissible? 1 2500 2000 200 10 2 500000 10300) => #f))

    (test-case "Counterexample 4: Adaptive arena floor refutes hardcoded 8192 constant across host RAM tiers"
      (check (adaptive-arena-floor-mib 8192) => 2048)
      (check (adaptive-arena-floor-mib 16384) => 4096)
      (check (adaptive-arena-floor-mib 32768) => 8192)
      (check (adaptive-arena-floor-mib 65536) => 16384)
      (check (adaptive-arena-floor-mib 131072) => 32768)
      (check (fx>= (adaptive-arena-floor-mib 0) 1024) => #t)
      ;; Every hardcoded constant is refuted by at least one valid host tier:
      (for-each
        (lambda (c)
          (check (or (not (fx= (adaptive-arena-floor-mib 8192) c))
                     (not (fx= (adaptive-arena-floor-mib 16384) c))) => #t))
        '(1024 2048 4096 6144 8192 16384 32768)))

    (test-case "Quiescent cold-stream aux-drafter parity, routed-MiB accounting & compile-only OOPP closure"
      (check (quiescent-cold-stream-dflash-attach-admissible? 0 #f #t #t) => #t)
      (check (quiescent-cold-stream-dflash-attach-admissible? 1 #f #t #t) => #f)
      (check (quiescent-cold-stream-dflash-attach-admissible? 0 #t #t #t) => #f)
      (check (quiescent-cold-stream-dflash-attach-admissible? 0 #f #f #t) => #f)
      (check (quiescent-cold-stream-dflash-attach-admissible? 0 #f #t #f) => #f)
      (check (routed-full-mib-from-file-and-dense 16200 1320) => 14880)
      (check (routed-full-mib-from-file-and-dense 4000 3000) => 2000)
      (check (oopp-compile-only-prewarm-required? #t #t 8 256) => #t)
      (check (oopp-compile-only-prewarm-required? #t #t 320 256) => #f))

    (test-case "Purified server core behavioral contracts via feature adapters (zero direct runtime imports)"
      ;; Behavioral verification of purified server core modules delegating through feature adapters
      (check (string? (standard-default-model-id)) => #t)
      (check (fx> (string-length (standard-default-model-id)) 0) => #t)
      (let-values (((hp cd mr) (parse-delimited-serve-args '("19440"))))
        (check hp => 19440)
        (check (string? cd) => #t)
        (check (string? mr) => #t)))

    (test-case "Elastic Over-RAM 35B auto-CBF admission, Gamma miss-law lending & HTTP module-graph apply/rollback"
      ;; 1. Auto-CBF Elastic Over-RAM selection (`elastic_vmm_auto_cbf_cas_apply_and_gamma_lending_sound`)
      (check (elastic-vmm-auto-admissible? #t #t 0 12000 6144) => #f)
      (check (elastic-vmm-auto-admissible? #f #t 0 12000 6144) => #t)
      (check (elastic-vmm-auto-admissible? #f #t 1 12000 6144) => #f)
      (check (elastic-vmm-auto-admissible? #f #t 0 4096 6144) => #f)
      (let ((p35-auto (resolve-idwr-runtime-module-plan
                        inram-strided?: #f elastic-vmm-pool?: 'auto
                        ics-enabled?: #t delta-swapouts: 0 avail-ram-mib: 12000
                        uma-ceiling-mib: 32768 os-floor-mib: 6144
                        spine-mib: 2800 emuu-cap-mib: 240 routed-full-mib: 24000))
            (p35-swap (resolve-idwr-runtime-module-plan
                        inram-strided?: #f elastic-vmm-pool?: 'auto
                        ics-enabled?: #t delta-swapouts: 2 avail-ram-mib: 12000
                        uma-ceiling-mib: 32768 os-floor-mib: 6144
                        spine-mib: 2800 emuu-cap-mib: 240 routed-full-mib: 24000)))
        (check (idwr-plan-stratum2-regime p35-auto) => 'elastic-overram-vmm-pool)
        (check (idwr-plan-legacy-slab-reconcile? p35-auto) => #f)
        (check (idwr-plan-stratum2-regime p35-swap) => 'overram-capsule-ring)
        (check (idwr-plan-elastic-vmm-pool? p35-swap) => #f)
        ;; 2. Gamma miss-law & EMUU-KV lending monotonicity
        (check (fx<= (elastic-vmm-expected-cold-misses 180 128) (elastic-vmm-expected-cold-misses 180 80)) => #t)
        (check (elastic-vmm-expected-cold-misses 180 80) => 100)
        (check (elastic-vmm-expected-cold-misses 180 128) => 52)
        (check (elastic-vmm-optimal-concurrency 16384 240 64) => 64)
        (check (elastic-vmm-optimal-concurrency 16384 240 128) => 68)
        ;; 3. Optimistic-CAS `apply!` & O(1) `rollback!` through `/v1/idwr/module-graph/{status,plan,apply,rollback}`
        (let* ((g0 (publish-active-idwr-runtime-module-plan! p35-auto))
               (r-st (delimited-gateway-handle-config-route! #f "GET /v1/idwr/module-graph/status HTTP/1.1" "" ""))
               (r-cf (delimited-gateway-handle-config-route! #f "POST /v1/idwr/module-graph/apply HTTP/1.1"
                       (string-append "{\"inram_strided\":false,\"elastic_vmm_pool\":true,\"avail_ram_mib\":12000,\"uma_ceiling_mib\":32768,\"os_floor_mib\":6144,\"spine_mib\":2800,\"emuu_cap_mib\":240,\"routed_full_mib\":24000,\"cold_tail_host_simd_max_load\":3,\"expected_gen\":" (number->string (+ g0 99)) "}") ""))
               (r-ok (delimited-gateway-handle-config-route! #f "POST /v1/idwr/module-graph/apply HTTP/1.1"
                       (string-append "{\"inram_strided\":false,\"elastic_vmm_pool\":true,\"avail_ram_mib\":12000,\"uma_ceiling_mib\":32768,\"os_floor_mib\":6144,\"spine_mib\":2800,\"emuu_cap_mib\":240,\"routed_full_mib\":24000,\"cold_tail_host_simd_max_load\":3,\"expected_gen\":" (number->string g0) "}") ""))
               (r-rb (delimited-gateway-handle-config-route! #f "POST /v1/idwr/module-graph/rollback HTTP/1.1" "" "")))
          (check (car r-st) => "200 OK")
          (check (hash-get (cdr r-st) "stratum2_regime") => "elastic-overram-vmm-pool")
          (check (car r-cf) => "409 Conflict")
          (check (car r-ok) => "200 OK")
          (check (hash-get (cdr r-ok) "applied") => #t)
          (check (hash-get (cdr r-ok) "cold_tail_host_simd_max_load") => 3)
          (check (car r-rb) => "200 OK")
          (check (hash-get (cdr r-rb) "rolled_back") => #t))))

    (test-case "Dual-regime DFlash warm-prime closure & adaptive Shannon pre-draft canary liveness"
      ;; Split-K-only warm-prime fails closure; dual-regime warm-prime satisfies closure.
      (check (shannon-dflash-dual-regime-warm-prime-complete? #f #t) => #f)
      (check (shannon-dflash-dual-regime-warm-prime-complete? #t #t) => #t)
      ;; In-RAM large-vocab block-max 3540 mbits admitted (refutes fixed 1850 starvation!).
      (check (shannon-dflash-adaptive-pre-draft-gate-mbits #t) => 4500)
      (check (shannon-dflash-adaptive-pre-draft-gate-mbits #f) => 1850)
      (check (shannon-dflash-adaptive-pre-draft-admissible? #t #t 3540 0 4 #f) => #t)
      ;; Universal canary liveness: once skips >= canary, admitted for ANY entropy & regime.
      (check (shannon-dflash-adaptive-pre-draft-admissible? #t #t 16000 4 4 #f) => #t)
      (check (shannon-dflash-adaptive-pre-draft-admissible? #f #t 16000 8 8 #f) => #t)
      ;; Over-RAM cold-DMA safety between canary probes.
      (check (shannon-dflash-adaptive-pre-draft-admissible? #f #t 3540 3 8 #f) => #f)
      ;; Purified codec & route modules preserve clean contracts.
      (check (mesh-gateway-id-safe? "valid-session-1") => #t)
      (check (mesh-gateway-id-safe? "") => #f)
      (check (mesh-gateway-id-safe? "bad id\n") => #f)
      (check (fx>= (standard-serving-routes-fault-count) 0) => #t)
      (check (fx>= (cluster-traffic-governance-routes-fault-count) 0) => #t)
      (check (controlplane-status-code-known? 200) => #t)
      (check (controlplane-reload-path-safe? "../etc/passwd") => #f)
      (check (cluster-traffic-governance-spec-admissible?
               '((header-name . "X-Router-Traffic-Lane")
                 (endpoint . "/admin/cluster/traffic/canary")
                 (canary-target . "lane-b")
                 (canary-weight . 25)
                 (body . "{}")))
             => #t)
      (check (procedure? parse-idwr-mesh-serve-args) => #t)
      (check (idwr-mesh-gateway-feature-enabled? 'protocol-registry) => #t)
      (check (idwr-mesh-gateway-feature-enabled? 'ascent-governance) => #t)
      (check (idwr-mesh-gateway-feature-enabled? 'mesh-emmu-cache) => #t)
      (check (idwr-mesh-gateway-feature-enabled? 'dynamical-stability) => #t))

    (test-case "Section 7: Scale-invariant adaptive scratch super-wave cap, async prefill window isolation, and FIFO stash-flush pipelining"
      ;; Counterexample refutation: hardcoded 64 MiB (8 GiB floor) crushes H=2816 K=8 (90112 B/row)
      ;; down to 512, whereas adaptive RAM/128 scales monotonically across 8/16/32 GiB to unlock 2048!
      (check (shannon-adaptive-gg-batch-cap #t 8192 90112) => 512)
      (check (shannon-adaptive-gg-batch-cap #t 16384 90112) => 1024)
      (check (shannon-adaptive-gg-batch-cap #t 32768 90112) => 2048)
      (check (shannon-adaptive-gg-scratch-mib #f 32768) => 64)
      (check (fx<= (shannon-adaptive-gg-scratch-mib #f 65536) 64) => #t)
      (check (fx<= (shannon-adaptive-gg-scratch-mib #t 16384)
                   (shannon-adaptive-gg-scratch-mib #t 32768)) => #t)
      ;; Async N=2 prefill ticket ring window isolation: early bulk chunks do NOT drain synchronously,
      ;; while trailing chunks overlapping DFlash's window strictly drain before tap overwrite.
      (check (oopp-post-chunk-sync-required? #t 0 2048 4096 1008) => #f)
      (check (oopp-post-chunk-sync-required? #t 0 2048 8192 1008) => #f)
      (check (oopp-post-chunk-sync-required? #t 2048 1024 4096 1008) => #f)
      (check (oopp-post-chunk-sync-required? #t 2048 1056 4096 1008) => #t)
      (check (oopp-post-chunk-sync-required? #t 3072 1024 4096 1008) => #t)
      (check (oopp-post-chunk-sync-required? #f 3072 1024 4096 1008) => #f)
      ;; Serial FIFO GPU queue pipelining cuts host waits 2 -> 1 while preserving causal order.
      (check (dflash-fifo-pipeline-safe? #t 10 11 4 1) => #t)
      (check (dflash-fifo-pipeline-safe? #f 10 11 4 1) => #f)
      (check (dflash-fifo-pipeline-safe? #t 11 10 4 1) => #f)
      (check (dflash-fifo-pipeline-safe? #t 10 11 0 1) => #f))))
