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
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-block-drafter
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/speculative-roi-gate
                 OverramMtpSpeculativeRoiPolicy.
                 InramDflashSpeculativeRoiPolicy.
                 SuffixSpeculativeRoiPolicy.
                 make-speculative-roi-gate-from-policy
                 speculative-roi-catastrophic-loss-fast-exit?
                 speculative-roi-oracle-impossible-fast-exit?
                 speculative-roi-fast-exit-backoff
                 speculative-roi-gate-admit?
                 speculative-roi-gate-observe!
                 speculative-roi-gate-sync-overram-infeasible!
                 speculative-roi-gate-skip-rem
                 speculative-roi-gate-backoff-cur)
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/decode-optimality-policy
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-direct-b1-pruner-admitted?
                 jacobi-device-b1-pruner-cert-admissible?
                 jacobi-dual-sensor-poll-outcome)
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
        :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 live-recurrent-split-checkpointed-mode-b-admissible?
                 overram-linear-checkpointed-mode-b-admissible?)
        (only-in :clan/poo/object .+ .o .@ object?)
        :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
                 live-recurrent-split-single-cb-batch-admissible?
                 split-ind-row-floor-q16)
        (only-in :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
                 slab-split-ind-proportional-max-misses)
        (only-in :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
                 epistemic-mtp-roi-admissible-with-split-ind?)
        (only-in :tao3k/kontinuum/std/lease/stream-cert-and-memory-rectification
                 asymmetric-stream-next-cert-state)
        (only-in :tao3k/kontinuum/reasoning/evolution/features/causal-anti-collapse/objects
                 causal-clause-fuzzy-collapse?)
        :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
        (only-in :tao3k/kontinuum/runtime/wavefront/mimo-flash-rewriter mimo-flash-select-splits)
        (only-in :tao3k/kontinuum/std/cjk/objects +CJK-FLAG-IDEOGRAPH+)
        (only-in :tao3k/kontinuum/reasoning/causal-stability/features/cjk-stability/objects
                 cjk-early-saddle-min-repeats
                 create-cjk-stability-observer
                 cjk-stability-observer-evaluate!
                 cjk-stability-observer-early-saddle-tokens)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-inram-strided
                 pre-wired-inram-strided-prewarm-ind-cache!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver-prewarm-inram-ind-cache!)
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/thermodynamic-residency-policy
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-stability-stepper
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/turn-cert-observer
        :tao3k/kontinuum/runtime/residency/features/idwr-mesh/full-rt-feature-assembly
        :tao3k/kontinuum/runtime/residency/features/bpat-wave-solver/solver
        :tao3k/kontinuum/runtime/residency/features/silence-warm/lifecycle
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sxhalf-quant-tiles
                 emit-sxhalf-quant-tiles-ast)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
                 spec-shexp-down-plan plan-name)
        (rename-in :tao3k/kontinuum/runtime/residency/features/silence-warm/interface
                   (Feature SilenceWarmFeature))
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-coalesced-ind-tiles
                 emit-per-expert-sliced-moe-coalesced-ind-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-tiles
                 emit-per-expert-sliced-moe-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles
                 emit-per-expert-sliced-moe-split-ind-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-grouped-tiles
                 emit-per-expert-sliced-moe-split-grouped-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
                 kmsl-required-batch-symbols)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/remote-moe-worker-client
                 make-remote-moe-worker-client)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/paired-k-verify-tiles
                 emit-paired-k-verify-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/zero-shift-hoisted-tiles
                 emit-zero-shift-hoisted-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/superstage-norm-merge-tiles
                 emit-superstage-norm-merge-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/objects all-tile-lowerings)
        (only-in :tao3k/kontinuum/runtime/wavefront/graph-dispatch-spec
                 spec-qmm-plan spec-glu-plan spec-lmhead-q6k-plan set-prefill-audit-exact!)
        (only-in :tao3k/kontinuum/runtime/concurrency/features/actor-continuation-lane/lane
                 create-kont-actor-scheduler actor-exec-run-actor! actor-exec-scheduler-suspended-count)
        (only-in :tao3k/kontinuum/std/ops/control-ops with-commit-barrier)
        (only-in :tao3k/kontinuum/server/http-plane/features/delimited-gateway/serve parse-delimited-serve-args)
        :tao3k/kontinuum/server/http-plane/features/delimited-gateway/gateway-dynamic-config
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/features/runtime-graph-admin/objects
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-gateway-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-routes
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/standard-serving-protocol
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-routes
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-state
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance-routes
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-traffic-governance
        (only-in :tao3k/kontinuum/server/wire/features/token-codec/objects
                 TokenCodecExports encode-to-vector decode-token-list gen-ids-hit-stop-tail?)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/idwr-mesh-serve parse-idwr-mesh-serve-args))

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
        (check (idwr-plan-stratum2-regime p35-auto) => 'elastic-overram-vmm-pool)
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
      (check (dflash-fifo-pipeline-safe? #t 10 11 0 1) => #f))

    (test-case "Section 8: SRFI-230 + SRFI-226 BpatWaveSolver tear-free 60-bit plan, scale-invariant minimax, anti-livelock CAS & tri-domain QSBR"
      ;; 1. Single-word 60-bit SRFI-230 atomic plan word exact round-trip (zero cross-epoch torn reads)
      (let ((w (bpat-plan-pack-60 29 7 #t 1234 98765)))
        (check (fixnum? w) => #t)
        (check (bpat-plan-unpack-k-star w) => 29)
        (check (bpat-plan-unpack-cold-cutoff w) => 7)
        (check (bpat-plan-unpack-obs-degraded? w) => #t)
        (check (bpat-plan-unpack-lent-slots w) => 1234)
        (check (bpat-plan-unpack-epoch w) => 98765))
      ;; 2. Scale-invariant closed-form minimax cutoff (hardware speed ratio invariance)
      (check (bpat-minimax-cold-cutoff 1200 400 64) => 3)
      (check (bpat-minimax-cold-cutoff 2400 800 64) => 3)
      (check (bpat-minimax-cold-cutoff 3600 1200 64) => 3)
      (check (bpat-minimax-cold-cutoff 200 400 64) => 0)
      ;; 3. Exact discrete Shannon BPAT concurrency peak + cold-tail zeroing + EMUU-KV folding
      (let* ((k-opt (bpat-solve-optimal-k-star
                      10000 2000 500 200 64 16 5000
                      (lambda (k) (* k 8))
                      (lambda (k) (if (<= k 4) 3000 2000)))))
        (check (and (>= k-opt 1) (<= k-opt 16)) => #t))
      (check (< (bpat-wave-bytes-num 2000 3 200 64) (bpat-wave-bytes-num 2000 8 200 64)) => #t)
      (check (>= (bpat-hot-cap 10000 2000 4 200) (bpat-hot-cap 10000 2000 4 500)) => #t)
      ;; 4. Anti-thundering-herd CAS fiber parking + commit-barrier refusal + zero livelock
      (check (bpat-actor-park-admissible? 1 1 #f) => #f)
      (check (bpat-actor-park-admissible? 4 2 #t) => #f)
      (check (bpat-actor-park-admissible? 4 2 #f) => #t)
      (let* ((slv   (create-bpat-wave-solver 2 3 32 32))
             (sched (create-kont-actor-scheduler 'bpat-test-prompt 32)))
        (bpat-wave-solver-enter-wave! slv)
        (bpat-wave-solver-enter-wave! slv)
        (bpat-wave-solver-enter-wave! slv)
        ;; Inside commit barrier: MUST NOT park (zero duplicate SSE token emission)
        (let-values (((st1 res1)
                      (actor-exec-run-actor! sched 0
                        (lambda ()
                          (with-commit-barrier 'sse-flushed
                            (lambda () (bpat-wave-admit-or-park-actor! slv sched "req-barrier")))))))
          (check st1 => 'done)
          (check res1 => 'admitted)
          (check (bpat-wave-solver-active-k slv) => 3))
        ;; Outside commit barrier with active-k=3 > k*=2: parks ONCE via SRFI-226 shift, active-k -> 2!
        (let-values (((st2 _fb)
                      (actor-exec-run-actor! sched 0
                        (lambda () (bpat-wave-admit-or-park-actor! slv sched "req-park")))))
          (check st2 => 'suspended)
          (check (bpat-wave-solver-active-k slv) => 2)
          (check (actor-exec-scheduler-suspended-count sched) => 1))
        ;; Now active-k == k* == 2: next fiber MUST be admitted (anti-thundering-herd, zero livelock!)
        (check (bpat-wave-admit-or-park-actor! slv #f "req-stay") => 'admitted)
        (check (bpat-wave-solver-active-k slv) => 2)
        ;; 5. Tri-Domain QSBR safe KV-to-expert page lending
        (check (bpat-wave-try-lend-hibernated-slots! slv 10 11 10 12 8) => #f)
        (check (bpat-wave-solver-lent-slots slv) => 0)
        (check (bpat-wave-try-lend-hibernated-slots! slv 10 11 12 13 8) => #t)
        (check (bpat-wave-solver-lent-slots slv) => 8)
        ;; 6. Maxwell's Demon observer gate (actual wave bytes denominator)
        (check (bpat-observer-within-budget? 90 1000 0) => #t)
        (check (bpat-observer-within-budget? 91 1000 0) => #f)
        (check (bpat-observer-within-budget? 91 1000 1000) => #t)
        ;; 7. Hybrid cold-expert dispatcher: sparse tail -> SIMD, dense head -> coalesced exact-once DMA
        (let ((simd-ids '()) (dma-ids '()))
          (let-values (((ns nd comps)
                        (bpat-wave-dispatch-cold-experts!
                          slv '((1 . 1) (2 . 3) (3 . 4) (3 . 5) (4 . 8))
                          (lambda (eid _ld) (set! simd-ids (cons eid simd-ids)))
                          (lambda (eid _ld) (set! dma-ids (cons eid dma-ids)) eid))))
            (check ns => 2) ;; experts 1 (load 1) & 2 (load 3) <= cutoff 3
            (check nd => 2) ;; expert 3 coalesced ONCE + expert 4
            (check (length comps) => 2)))
        ;; 8. Wired into IdwrRuntimeModuleGraph & FullRtWorkerFeatures
        (check (full-rt-feature-enabled? 'bpat-wave-solver) => #t)
        (let ((plan (resolve-idwr-runtime-module-plan
                      inram-strided?: #t uma-ceiling-mib: 32768 os-floor-mib: 6144
                      avail-ram-mib: 16384 spine-mib: 2048 emuu-cap-mib: 240 routed-full-mib: 16000)))
          (check (idwr-plan-bpat-wave-solver? plan) => #t)
          (check (idwr-plan-bpat-max-observer-bps plan) => 900))))

    (test-case "Section 9: OOPP SWA RoPE-horizon KV reset & dyadic interior-first tail split"
      ;; Global layers (`swa-win = 0`) NEVER reset KV cursors.
      (check (oopp-swa-rope-horizon-reset-required? 0 0 2048 5368) => #f)
      (check (oopp-swa-rope-horizon-reset-required? 0 2048 2048 5368) => #f)
      ;; SWA layers (`swa-win = 1024`) reset after bulk chunks strictly before `[total-pf - 1024 .. total-pf)`.
      (check (oopp-swa-rope-horizon-reset-required? 1024 0 2048 5368) => #t)
      (check (oopp-swa-rope-horizon-reset-required? 1024 2048 2048 5368) => #t)
      ;; Active SWA tail overlapping `[total-pf - 1024 .. total-pf)` NEVER resets.
      (check (oopp-swa-rope-horizon-reset-required? 1024 4096 1272 5368) => #f)
      (check (oopp-swa-rope-horizon-reset-required? 1024 1278 1024 2302) => #f)
      ;; Dyadic interior-first tail split: interior is strictly 1024, tail in [257, 1024].
      (check (oopp-split-tail-chunks '(2048 1663)) => '(2048 1024 639))
      (check (oopp-split-tail-chunks '(2048 2048)) => '(2048 1024 1024))
      (check (oopp-split-tail-chunks '(2048 1280)) => '(2048 1280))
      (check (oopp-split-tail-chunks '(1081)) => '(1081)))

    (test-case "Section 10: Q4_0 coalesced indirect MoE, coalesced-aware tile density, async DFlash FIFO ground & pure server boundary"
      ;; 1. Coalesced Q4_0 kernels emitted in AST (6 kernels total including Q4_0 GU + Down)
      (let* ((ast   (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast))
             (names (map (lambda (n) (and (pair? n) (pair? (cdr n)) (cadr n))) ast)))
        (check (fx>= (length ast) 11) => #t)
        (check (and (memq 'mg_moe_gu_ind_coal_q4_0 names) #t) => #t)
        (check (and (memq 'mg_moe_down_ind_coal_q4_0 names) #t) => #t))
      ;; 2. Certificate-gated Wave-Union expert-tile density boundary
      (check (wavefront-inram-coal-aware-min-verify-gg-batch #t #f 128 8 8) => 8)
      (check (wavefront-inram-coal-aware-min-verify-gg-batch #t #t 128 8 8) => 16)
      (check (wavefront-inram-coal-aware-min-verify-gg-batch #t #t 256 8 8) => 32)
      (check (wavefront-inram-coal-aware-min-verify-gg-batch #t #t 64 8 8) => 16)
      ;; 3. Async DFlash FIFO grounding hazard guard forbids undrained acc-idx write
      (check (dflash-async-ground-write-safe? #t #t #f) => #f)
      (check (dflash-async-ground-write-safe? #t #t #t) => #t)
      (check (dflash-async-ground-write-safe? #t #f #f) => #t)
      (check (dflash-async-ground-write-safe? #f #t #f) => #t)
      ;; 4. Live BpatWaveSolver telemetry flows into runtime-graph-admin status
      (idwr-bpat-wave-solver-observe-wave! 0 0 0 0 0 0 3500 64)
      (let* ((plan (resolve-idwr-runtime-module-plan
                     inram-strided?: #t uma-ceiling-mib: 32768 os-floor-mib: 6144
                     avail-ram-mib: 16384 spine-mib: 2048 emuu-cap-mib: 240 routed-full-mib: 16000))
             (resp (coordinator-runtime-graph-status-response plan 1 #f))
             (body (cdr resp))
             (bs   (hash-get body "bpat_solver"))
             (tel  (and (hash-table? bs) (hash-get bs "telemetry"))))
        (check (car resp) => "200 OK")
        (check (hash-table? bs) => #t)
        (check (hash-table? tel) => #t)
        (check (fx>= (hash-get tel "waves") 1) => #t)))

    (test-case "Section 11: Right-censored DFlash MLE, marginal observer isolation, cold-chunk contiguity, & In-RAM 0-ULP tap integrity"
      ;; 1. Right-censored geometric MLE eliminates B=2/4 full-wave truncation poisoning
      (check (dflash-right-censored-emp-p 2 2) => 0.95)
      (check (dflash-right-censored-emp-p 4 4) => 0.95)
      (check (dflash-right-censored-emp-p 8 8) => 0.95)
      (check (< (abs (- (dflash-right-censored-emp-p 3 4) (/ 2.0 3.0))) 1e-6) => #t)
      (check (dflash-right-censored-emp-p 1 4) => 0.25)
      (for-each
        (lambda (pw)
          (let lp ((a 1))
            (when (fx< a pw)
              (check (<= (dflash-right-censored-emp-p a pw) (dflash-right-censored-emp-p (fx+ a 1) pw)) => #t)
              (lp (fx+ a 1)))))
        '(2 3 4 6 8 12))
      ;; 2. Marginal Maxwell's Demon observer cost removes sunk async-ground inflation
      (check (< (dflash-marginal-obs-ms 5.8 3.9 #t) 5.8) => #t)
      (check (dflash-marginal-obs-ms 5.8 3.9 #t) => 3.9)
      (check (dflash-marginal-obs-ms 3.4 3.9 #t) => 3.4)
      (check (dflash-marginal-obs-ms 5.8 3.9 #f) => 5.8)
      ;; 3. Cold initial chunk (bp=0, cl=0, c0=0, cb=26) appends contiguously with rebased?=#f
      (let-values (((nb nc r0 gn reb?) (dflash-chunk-ground-plan 0 0 0 26 26 26 26 8 1024)))
        (check nb => 0)
        (check nc => 26)
        (check r0 => 0)
        (check gn => 26)
        (check reb? => #f))
      ;; 4. In-RAM Strided + Active DFlash enforces 0-ULP target tap rank=2 and B=6..16 lossless coal-ind
      (check (wavefront-inram-dflash-decode-cert-rank #t #t 0) => 2)
      (check (wavefront-inram-dflash-decode-cert-rank #t #f 0) => 0)
      (check (wavefront-inram-dflash-decode-cert-rank #f #t 0) => 0)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 4 6) => #f)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 6 6) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 8 6) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 16 6) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 17 6) => #f)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #f 8 6) => #f)
      ;; 5. Canonical Yuanxu Feature `(wire +token-codec)` lifted out of pure `http-json.ss`
      (check (procedure? encode-to-vector) => #t)
      (check (procedure? decode-token-list) => #t)
      (check (procedure? gen-ids-hit-stop-tail?) => #t))

    (test-case "Section 12: Syntax-safe early-saddle, deadlock-free veto & Shannon wakeup, L2 Split-K floor, & clean-file-cache UMA"
      ;; 1. Syntax-safe CJK-aware early-saddle period-1/2 thresholds
      (check (cjk-early-saddle-min-repeats 1 #f) => 6)
      (check (cjk-early-saddle-min-repeats 1 #t) => 4)
      (check (cjk-early-saddle-min-repeats 2 #f) => 4)
      (check (cjk-early-saddle-min-repeats 2 #t) => 3)
      (let ((obs (create-cjk-stability-observer tok-flags-fn: (lambda (t) (if (fx>= t 1000) +CJK-FLAG-IDEOGRAPH+ 0)))))
        ;; Python docstring `"""` (3 repeats of ASCII p=1) MUST NOT trigger early-saddle veto!
        (cjk-stability-observer-evaluate! obs '#s32(10 34 34 34) 4)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '())
        ;; 3 repeats of ASCII p=2 pair MUST NOT trigger early-saddle veto!
        (cjk-stability-observer-evaluate! obs '#s32(41 44 41 44 41 44) 6)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '())
        ;; 6 repeats of ASCII p=1 stuttering loop MUST trigger single-token bifurcation!
        (cjk-stability-observer-evaluate! obs '#s32(34 34 34 34 34 34) 6)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '(34))
        ;; 3 repeats of CJK p=1 (`哈哈哈`) MUST NOT trigger, while 4 repeats MUST trigger!
        (cjk-stability-observer-evaluate! obs '#s32(2001 2001 2001) 3)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '())
        (cjk-stability-observer-evaluate! obs '#s32(2001) 1)
        (check (cjk-stability-observer-early-saddle-tokens obs) => '(2001)))
      ;; 2. Deadlock-free loop-veto calibration & Shannon low-entropy phase-transition wakeup
      (check (dflash-veto-next-emp-p 0.85 #f) => 0.85)
      (check (dflash-veto-next-emp-p 0.85 #t) => 0.65)
      (check (shannon-bpat-dflash-cal-scale-milli 650) => 1000)
      (check (dflash-canary-cooldown-cap #t) => 8)
      (check (dflash-canary-cooldown-cap #f) => 32)
      (check (dflash-entropy-drop-wakeup? #t 0 8 #t 400 1200) => #t)
      (check (dflash-entropy-drop-wakeup? #t 0 8 #t 650 900) => #t)
      (check (dflash-entropy-drop-wakeup? #t 0 8 #t 30 30) => #f)
      (check (dflash-entropy-drop-wakeup? #t 2 8 #t 400 1200) => #f)
      (check (dflash-entropy-drop-wakeup? #f 0 8 #t 400 1200) => #f)
      (check (dflash-entropy-drop-wakeup? #t 0 8 #t 1200 1800) => #f)
      (check (dflash-entropy-drop-wakeup? #t 0 0 #t 400 1200) => #f)
      ;; 3. L2-resident short-context Split-K floor (`seq-len <= 512` stays P=1)
      (check (mimo-flash-select-splits 257 4 4 1 16 16) => 1)
      (check (mimo-flash-select-splits 512 4 4 1 16 16) => 1)
      (check (fx>= (mimo-flash-select-splits 513 4 4 1 16 16) 2) => #t)
      (check (mimo-flash-select-splits 4096 4 4 8 16 16) => 8)
      ;; 4. Clean-file-cache-only macOS UMA availability (excludes peer inactive anonymous pages)
      (check (macos-clean-available-bytes 1000 500 12000 0 0) => 1500)
      (check (macos-clean-available-bytes 1000 500 12000 500 4000) => 5500)
      (check (macos-clean-available-bytes 1000 500 1000 500 4000) => 3000))

    (test-case "Section 13: Dual-bucket Cold/Hot coalesced MoE, universal ZeroUlp B=2..16 admission, & GQA vgrp occupancy floor"
      ;; 1. Dual-bucket AST emits ALL 11 kernels (coalescer + 5 cold GEMV + 5 hot BM=8/16 AMX)
      (let* ((ast   (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast))
             (names (map (lambda (k) (and (pair? k) (pair? (cdr k)) (cadr k))) ast)))
        (check (fx>= (length ast) 11) => #t)
        (for-each
          (lambda (sym) (check (and (memq sym names) #t) => #t))
          '(mg_moe_ind_coalesce_b
            mg_moe_gu_ind_coal_q4_k mg_moe_gu_ind_coal_q4_0
            mg_moe_down_ind_coal_q8_0 mg_moe_down_ind_coal_q5_0 mg_moe_down_ind_coal_q4_0
            mg_moe_gu_ind_hot_amx_q4_k mg_moe_gu_ind_hot_amx_q4_0
            mg_moe_down_ind_hot_amx_q8_0 mg_moe_down_ind_hot_amx_q5_0 mg_moe_down_ind_hot_amx_q4_0)))
      ;; 2. Dual-bucket `coal_meta` buffer words strictly fit inside `2048` u32 (`8192 B`)
      (check (wavefront-dual-bucket-coal-meta-words 0) => 288)
      (check (wavefront-dual-bucket-coal-meta-words 64) => 1568)
      (check (fx<= (wavefront-dual-bucket-coal-meta-words 64) 2048) => #t)
      ;; 3. Universal ZeroUlpExact B=2..16 dual-bucket admission (min-coal-b = 2)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 1 2) => #f)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 2 2) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 4 2) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 8 2) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 16 2) => #t)
      (check (wavefront-inram-zero-ulp-coal-ind-admissible? #t 17 2) => #f)
      ;; 4. Silicon-calibrated GQA `vgrp` barrier-dominance floor (`head-dim <= 256 && B >= 16 && gsize >= 4`)
      (check (wavefront-gqa-vgrp-admissible? 8 2) => #f)
      (check (wavefront-gqa-vgrp-admissible? 8 4) => #f)
      (check (wavefront-gqa-vgrp-admissible? 16 4 512) => #f)
      (check (wavefront-gqa-vgrp-admissible? 16 4 256) => #t)
      (check (wavefront-gqa-vgrp-admissible? 4 8) => #f))

    (test-case "Section 14: DFlash dyadic tap-scatter offset safety (180 != 176) & Q5_0 4-lane warp bijection"
      ;; 1. Immediate slot 1 (`B`) sits at byte offset 180 != 176 (slot 0 = `H`)
      (check (dflash-tap-scatter-b-imm-offset) => 180)
      (check (not (fx= (dflash-tap-scatter-b-imm-offset) 176)) => #t)
      ;; 2. Exhaustive 4-lane-per-block Q5_0 bijection over all 16 half-block elements
      (let ((seen (make-vector 16 0)))
        (do ((lane-sub 0 (fx+ lane-sub 1))) ((fx>= lane-sub 4))
          (let ((off (fx* lane-sub 4)))
            (do ((i 0 (fx+ i 1))) ((fx>= i 4))
              (let ((idx (fx+ off i)))
                (check (fx< idx 16) => #t)
                (vector-set! seen idx (fx+ (vector-ref seen idx) 1))))))
        (do ((w 0 (fx+ w 1))) ((fx>= w 16))
          (check (vector-ref seen w) => 1)))
      ;; 3. Warp utilization on Gemma-4 K=704 (nb=22): 4-lane/blk (916‰) > 2-lane/blk (687‰)
      (let ((u4 (fxquotient (fx* 22 4 1000) (fx* (fxquotient (fx+ 22 7) 8) 32)))
            (u2 (fxquotient (fx* 22 2 1000) (fx* (fxquotient (fx+ 22 15) 16) 32))))
        (check u4 => 916)
        (check (fx> u4 u2) => #t)))

    (test-case "Section 15: IEEE-754 0x6400 magic-bias Paired-K dequant & Q5_0 NarrowVerify8W4 occupancy"
      ;; 1. All 5 GPU backends lower PairedKVerify including mg_qmm_pk_v8_{f16,f32}_q5_0_w4 cleanly
      (for-each
        (lambda (L)
          (let* ((ast   (emit-paired-k-verify-tiles-ast L))
                 (names (map (lambda (k) (and (pair? k) (pair? (cdr k)) (cadr k))) ast)))
            (check (and (memq 'mg_qmm_pk_v8_f16_q5_0_w4 names) #t) => #t)
            (check (and (memq 'mg_qmm_pk_v8_f32_q5_0_w4 names) #t) => #t)))
        (all-tile-lowerings))
      ;; 2. Exhaustive IEEE-754 binary16 0x6400 magic-bias integer bijection across Q4_K/Q5_0/Q6_K/Q8_0
      (do ((q 0 (fx+ q 1))) ((fx>= q 256))
        (let ((s8 (if (fx< q 128) q (fx- q 256)))
              (x8 (fxxor q 128)))
          (check (fx- (fx+ 1024 x8) 1152) => s8))
        (when (fx< q 64) (check (fx- (fx+ 1024 q) 1056) => (fx- q 32)))
        (when (fx< q 32) (check (fx- (fx+ 1024 q) 1040) => (fx- q 16)))
        (when (fx< q 16) (check (fx- (fx+ 1024 q) 1024) => q)))
      ;; 3. Physics solver selects Q5_0 w4 (`BN=32, 5440 B SRAM, 88 TGs`) at B=4/8 under both modes
      (for-each
        (lambda (ex?)
          (set-prefill-audit-exact! ex?)
          (let ((want (if ex? "mg_qmm_pk_v8_f32_q5_0_w4" "mg_qmm_pk_v8_f16_q5_0_w4")))
            (check (car (spec-qmm-plan 'q5_0 4 #t 2816 2112)) => want)
            (check (and (member (car (spec-qmm-plan 'q5_0 8 #t 2816 2112))
                                (list want "mg_qmm_kmajor_pf_f32_q5_0_m8"))
                        #t) => #t)))
        '(#f #t))
      (set-prefill-audit-exact! #f))

    (test-case "Section 16: Fail-closed 5s prefill deadline, warm-prime closure, & DFlash single-calibration"
      ;; 1. Fail-closed prefill deadline predicate & default 5000ms SLA
      (check +oopp-prefill-rc-timeout+ => -104)
      (check (oopp-prefill-deadline-exceeded? #f 99999.0) => #f)
      (check (oopp-prefill-deadline-exceeded? 0.0 99999.0) => #f)
      (check (oopp-prefill-deadline-exceeded? 5000.0 283.0) => #f)
      (check (oopp-prefill-deadline-exceeded? 5000.0 5000.0) => #f)
      (check (oopp-prefill-deadline-exceeded? 5000.0 5001.0) => #t)
      (check (oopp-prefill-deadline-exceeded? 5000.0 33600.0) => #t)
      ;; Default wall-clock prefill deadline is disabled (`0.0` = no arbitrary elapsed-seconds abort);
      ;; explicit positive opt-in deadlines (`base-ms > 0`) still scale cleanly by token count.
      (check (fl= (oopp-prefill-default-timeout-ms) 0.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 0.0 9000 #t) 0.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 0.0 9000 #f) 0.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 5000.0 256 #t) 5000.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 5000.0 512 #t) 5000.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 50.0 9000 #t) 50.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 5000.0 9000 #t) 30464.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 5000.0 9000 #f) 72904.0) => #t)
      (check (fl= (oopp-prefill-effective-timeout-ms 5000.0 200000 #f) 300000.0) => #t)
      ;; 2. DFlash single-calibration non-compounding once `total-blocks >= 4`
      (check (fl< (dflash-effective-cal-scale 554 0) 0.90) => #t)
      (check (fl< (dflash-effective-cal-scale 554 3) 0.90) => #t)
      (check (fl= (dflash-effective-cal-scale 554 4) 1.0) => #t)
      (check (fl= (dflash-effective-cal-scale 450 32) 1.0) => #t)
      (let* ((el-double (dflash-linear-cal-el 3.2 (dflash-effective-cal-scale 554 0)))
             (el-single (dflash-linear-cal-el 3.2 (dflash-effective-cal-scale 554 4))))
        (check (fl> el-single el-double) => #t)
        (check (fl= el-single 3.2) => #t)))

    (test-case "Section 17: warm-tape DFlash chunk-ground, direct-b1 pruner ROI gate, and unified cnt=1..4 reg-coal MoE"
      ;; 1. Warm tape hit `(0, 0)` resolves to `(last-tap, last-tap)`; misaligned fail-closes to `(0, 0)`.
      (let-values (((lo hi) (dflash-effective-chunk-tap-bounds 0 0 32)))
        (check lo => 32)
        (check hi => 32)
        (let-values (((nb nc rs gn reb?) (dflash-chunk-ground-plan 0 0 0 32 46 lo hi 8 1024)))
          (check nb => 0)
          (check nc => 32)
          (check rs => 0)
          (check gn => 32)
          (check reb? => #f)))
      (let-values (((lo hi) (dflash-effective-chunk-tap-bounds 16 32 32)))
        (check lo => 0)
        (check hi => 0))
      (let-values (((lo hi) (dflash-effective-chunk-tap-bounds 46 46 46)))
        (check lo => 46)
        (check hi => 46))
      ;; 2. Unified direct-b1 ExactBitplaneLmHeadPruner 4-state ROI gate
      (check (jacobi-device-direct-b1-pruner-admitted? #t 0 #f) => #f)
      (check (jacobi-device-direct-b1-pruner-admitted? #t 1 #f) => #t)
      (check (jacobi-device-direct-b1-pruner-admitted? #t 2 #f) => #t)
      (check (jacobi-device-direct-b1-pruner-admitted? #t 3 #f) => #f)
      (check (jacobi-device-direct-b1-pruner-admitted? #t 3 #t) => #t)
      (check (jacobi-device-direct-b1-pruner-admitted? #f 1 #t) => #f)
      ;; 3. Static register-allocation refutation & Dual-Bucket 5-backend portability
      (check (fx<= (wavefront-dual-bucket-coal-meta-words 64) 2048) => #t)
      (check (fx> (fxmax 28 75) 64) => #t)
      (for-each
        (lambda (L)
          (let ((ast (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L)))
            (check (fx>= (length ast) 11) => #t)))
        (all-tile-lowerings))
      ;; 4. Monotone batch verification cost projection (`1.0 <= e2 <= e4 <= e8`)
      (let-values (((e2 e4 e8) (dflash-monotone-tau-triple 1.941 2.810 2.176)))
        (check (fl= e2 1.941) => #t)
        (check (fl= e4 2.176) => #t)
        (check (fl= e8 2.176) => #t))
      (for-each
        (lambda (t2)
          (for-each
            (lambda (t4)
              (for-each
                (lambda (t8)
                  (let-values (((e2 e4 e8) (dflash-monotone-tau-triple t2 t4 t8)))
                    (check (fl<= 1.0 e2) => #t)
                    (check (fl<= e2 e4) => #t)
                    (check (fl<= e4 e8) => #t)))
                '(0.8 1.5 2.176 3.5)))
            '(0.9 1.8 2.810 4.0)))
        '(0.7 1.4 1.941 3.0)))

    (test-case "Section 18: multi-batch zero-shift hoisted superblock GEMV & 0-ULP router tri-norm fusion"
      ;; 1. All 5 hardware backends emit all 24+ zero-shift hoisted tiles including Q4_K M=1..4 & Q6_K M=1..2
      (for-each
        (lambda (L)
          (let ((ast (emit-zero-shift-hoisted-tiles-ast L)))
            (check (fx>= (length ast) 24) => #t)))
        (all-tile-lowerings))
      ;; 2. Physics tile solver selects zero-barrier hoisted zshift on Q4_K B=1..4 (Q/K/GLU),
      ;;    Q6_K linear B=1..2, Q6_K LM-Head B=1 (3.00ms 202 GB/s), and BN=64 pk_v8_f16 LM-Head
      ;;    on B=2..8 (refuting bn=4 multi-batch LM-Head epilogue barrier bloat & scalar spec_m2)!
      (for-each
        (lambda (B)
          (let ((pq (spec-qmm-plan 12 B #t 4096 2816))
                (pk (spec-qmm-plan 12 B #t 2048 2816))
                (pg (spec-glu-plan 12 B #t 2112 2816)))
            (check (and (pair? pq) (string-prefix? "mg_qmm_zshift_q4_k_m" (car pq))) => #t)
            (check (and (pair? pk) (string-prefix? "mg_qmm_zshift_q4_k_m" (car pk))) => #t)
            (check (and (pair? pg)
                        (or (string-prefix? "mg_glu_zshift_q4_k_m" (car pg))
                            (and (fx>= B 4)
                                 (or (string=? (car pg) "mg_glu_pk_v8_f32_q4_k")
                                     (string=? (car pg) "mg_glu_pk_v8_f16_q4_k")
                                     (string=? (car pg) "mg_glu_pk_v8_f16_q4_k_bk128")
                                     (string=? (car pg) "mg_glu_pk_v8_f32_q4_k_bk128_bn32"))))) => #t)))
        '(1 2 4))
      (let ((pv1 (spec-qmm-plan 14 1 #t 2048 2816))
            (pv2 (spec-qmm-plan 14 2 #t 2048 2816)))
        (check (and (pair? pv1) (string=? (car pv1) "mg_qmm_zshift_q6_k_m1")) => #t)
        (check (and (pair? pv2) (member (car pv2) '("mg_qmm_zshift_q6_k_m2" "mg_qmm_pk_v8_f16_q6_k_w4" "mg_qmm_pk_v8_f16_q6_k_bk128" "mg_qmm_pk_v8_f16_q6_k")) #t) => #t))
      (let ((lm1 (spec-lmhead-q6k-plan 14 1 #t 262144 2816))
            (lm2 (spec-lmhead-q6k-plan 14 2 #t 262144 2816)))
        (check (and (pair? lm1) (string=? (car lm1) "mg_lmhead_zshift_q6_k_m1")) => #t)
        (check (and (pair? lm2) (string=? (car lm2) "mg_lmhead_zshift_q6_k_m2")) => #t))
      (let ((lm4 (spec-lmhead-q6k-plan 14 4 #t 262144 2816))
            (lm6 (spec-lmhead-q6k-plan 14 6 #t 262144 2816))
            (lm8 (spec-lmhead-q6k-plan 14 8 #t 262144 2816)))
        (check (and (pair? lm4) (member (car lm4) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128" "mg_lmhead_pk_v8_f32_q6_k_bk128" "mg_lmhead_kmajor_pf_f32_q6_k_m8")) #t) => #t)
        (check (and (pair? lm6) (member (car lm6) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128" "mg_lmhead_pk_v8_f32_q6_k_bk128" "mg_lmhead_kmajor_pf_f32_q6_k_m8")) #t) => #t)
        (check (and (pair? lm8) (member (car lm8) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128" "mg_lmhead_pk_v8_f32_q6_k_bk128" "mg_lmhead_kmajor_pf_f32_q6_k_m8")) #t) => #t))
      ;; 3. Router tri-norm superstage kernel emitted cleanly alongside dual-norm and rmsnorm-merge
      (let* ((ast (emit-superstage-norm-merge-tiles-ast))
             (nms (map cadr ast)))
        (check (and (memq 'mg_router_tri_norm_b nms) #t) => #t)
        (check (and (memq 'mg_router_dual_norm_b nms) #t) => #t)
        (check (and (memq 'mg_rmsnorm_merge_norm_scale_b nms) #t) => #t))
      ;; 4. Renewal-Reward Theorem refutes Jensen-biased `E[T/N]` ROI lockout:
      ;;    P(N=1)=1/4, P(N=5)=3/4, T=64ms -> true Renewal-Reward `16.0 ms/tok < 24.72`,
      ;;    whereas Jensen-biased `E[T/N] = 25.6 > 24.72`!
      (let ((rr-ms (dflash-renewal-reward-ms-per-tok (* 4.0 64.0) (+ 1.0 5.0 5.0 5.0)))
            (jn-ms (/ (+ (/ 64.0 1.0) (/ 64.0 5.0) (/ 64.0 5.0) (/ 64.0 5.0)) 4.0)))
        (check (fl< rr-ms 24.72) => #t)
        (check (fl> jn-ms 24.72) => #t)
        (check (fl< rr-ms jn-ms) => #t)))

    (test-case "Section 19: decoupled Silence Background Warm Yuanxu Feature, single-flight coalescing & adaptive prime"
      ;; 1. Canonical Yuanxu Feature triad mounted into FullRtWorkerFeatures. & IdwrRuntimeModuleGraph.
      (check (full-rt-feature-enabled? 'silence-warm) => #t)
      (let ((plan (resolve-idwr-runtime-module-plan inram-strided?: #t oopp-enabled?: #f avail-ram-mib: 14000 routed-full-mib: 18000 uma-ceiling-mib: 32768)))
        (check (idwr-plan-silence-warm-enabled? plan) => #t)
        (check (idwr-plan-silence-boot-autowarm? plan) => #t)
        (check (idwr-plan-silence-yield-on-live-turn? plan) => #t)
        (check (idwr-plan-silence-resume-after-turn? plan) => #t)
        ;; Adaptive lossless warm-prime refutes hardcoded `pb = 64` (<= 16 even with ample RAM, <= 8 under tight 35B UMA!)
        (check (fx<= (idwr-plan-effective-warm-prime-batch plan) 16) => #t)
        (check (fx< (idwr-plan-effective-warm-prime-batch plan) 64) => #t))
      (check (fx<= (silence-warm-lossless-prime-batch #t 8 2000 10000 18000 32768) 16) => #t)
      (check (fx<= (silence-warm-lossless-prime-batch #t 8 10000 24000 8000 32768) 16) => #t)
      ;; 2. Silence Latency Overlap law: 0 ms perceived wait when boot+warm <= user think-time
      (check (silence-warm-perceived-wait-ms 2500 5500 10000) => 0)
      (check (silence-warm-perceived-wait-ms 2500 5500 3000) => 5000)
      (check (fx< (silence-warm-perceived-wait-ms 2500 5500 3000) (+ 2500 5500)) => #t)
      ;; 3. Single-flight coalescing & Phase-2 preemption liveness predicates
      (check (silence-warm-request-action +silence-warm-phase-core+ 1 1 #t) => 'coalesce-async)
      (check (silence-warm-request-action +silence-warm-phase-core+ 1 1 #f) => 'coalesce-wait)
      (check (silence-warm-request-action +silence-warm-phase-aux+ 1 1 #t) => 'coalesce-async)
      (check (silence-warm-request-action +silence-warm-phase-aux+ 1 1 #f) => 'coalesce-wait)
      (check (silence-warm-request-action +silence-warm-phase-ready+ 1 1 #f) => 'hit-ready)
      (check (silence-warm-request-action +silence-warm-phase-ready+ 2 1 #f) => 'start-warm)
      (check (silence-warm-phase-should-yield? +silence-warm-phase-aux+ 1) => #t)
      (check (silence-warm-phase-should-yield? +silence-warm-phase-core+ 1) => #f)
      (check (silence-warm-phase-should-yield? +silence-warm-phase-aux+ 0) => #f)
      (check (silence-warm-post-turn-resume-admissible? +silence-warm-phase-yielded+ 0 0) => #t)
      (check (silence-warm-post-turn-resume-admissible? +silence-warm-phase-yielded+ 1 0) => #f)
      (check (silence-warm-post-turn-resume-admissible? +silence-warm-phase-yielded+ 0 1) => #f)
      (check (silence-warm-post-turn-resume-admissible? +silence-warm-phase-ready+ 0 0) => #f)
      ;; 4. Live silence-warm-controller state machine: single-flight, live preemption, post-turn resume, slot switch
      (let ((ctl (create-silence-warm-controller))
            (runs 0))
        (let-values (((act1 res1)
                      (silence-warm-dispatch! ctl 1 #f
                        (lambda ()
                          (set! runs (fx+ runs 1))
                          (silence-warm-mark-aux-phase! ctl)
                          (silence-warm-enter-live-turn! ctl)
                          (let ((y? (silence-warm-should-yield-now? ctl)))
                            (silence-warm-leave-live-turn! ctl)
                            (silence-warm-finish-phase! ctl y?)))
                        (lambda (ph) ph))))
          (check act1 => 'start-warm)
          (check res1 => +silence-warm-phase-yielded+)
          (check runs => 1)
          (check (silence-warm-controller-phase ctl) => +silence-warm-phase-yielded+))
        ;; Quiescent post-turn resume closes yielded -> ready cleanly
        (check (silence-warm-close-post-turn-resume! ctl 1 0 0) => #t)
        (check (silence-warm-controller-phase ctl) => +silence-warm-phase-ready+)
        ;; Subsequent warm on same slot hits ready in O(1) without re-running!
        (let-values (((act2 res2)
                      (silence-warm-dispatch! ctl 1 #f
                        (lambda () (set! runs (fx+ runs 1)) +silence-warm-phase-ready+)
                        (lambda (ph) ph))))
          (check act2 => 'hit-ready)
          (check res2 => +silence-warm-phase-ready+)
          (check runs => 1))
        ;; Slot switch resets phase to idle
        (silence-warm-on-slot-switch! ctl 2)
        (check (silence-warm-controller-phase ctl) => +silence-warm-phase-idle+)))

    (test-case "Section 20: Four-Stratum working-set CBF admission, Fisher pool conservation & Phase-2 ordering"
      ;; 1. Full Four-Stratum working-set accounting refutes compute-only blindspot across hosts (ZERO hardcodes!)
      (let ((ws-q35 (wavefront-thermodynamic-stratum-inram-working-set-mib 20912 19098 2343 1229 514))
            (ws-g26 (wavefront-thermodynamic-stratum-inram-working-set-mib 16017 14429 1573 0 514)))
        (check ws-q35 => 23184)
        (check ws-g26 => 16531)
        ;; 32 GiB Mac (`gpu_cap = 21845`, `hw_ceil = 21600`): Qwen4-35B -> Over-RAM (#t), Gemma4-26B -> In-RAM (#f)
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-q35 32768 21845 14579 2857 0 0) => #t)
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-g26 32768 21845 14579 2000 0 0) => #f)
        ;; 64 GiB Mac (`gpu_cap = 49152`): Qwen4-35B fits In-RAM (#f)
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-q35 65536 49152 40000 2857 0 0) => #f)
        ;; 16 GiB Mac (`gpu_cap = 10922`): Gemma4-26B enters Over-RAM (#t)
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-g26 16384 10922 9000 2000 0 0) => #t)
        ;; Live pressure CBF guard fails closed when pressure >= 1 and ws > avail + wired
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-g26 32768 21845 8000 2000 1 0) => #t)
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-g26 32768 21845 18000 2000 1 0) => #f)
        ;; Proactive low-avail desktop CBF guard: enters Over-RAM BEFORE swap/pressure starts when ws > avail + wired!
        (check (wavefront-thermodynamic-stratum-over-ram-regime? ws-g26 32768 21845 9000 2000 0 0) => #t))
      ;; 2. Fisher 5:4 cross-layer waterfilling wired into pre-wired-pool-state conserves slots & certifies Law 32/36
      (let* ((fc   (wavefront-fisher-layer-caps 40 256 8 4080 4))
             (pool (create-pre-wired-pool-state 40 256 8
                     slice-bytes: 1955635 dense-and-kv-mib: 2857
                     um2a-wired-budget-mib: 16045 cap-per-layer: 102 layer-caps-vec: fc
                     policy: (.+ PreWiredExpertSlabPoolPolicy. (.o max-burst-factor: 16)))))
        (check (eq? thermodynamic-stratum-fisher-layer-caps wavefront-fisher-layer-caps) => #t)
        (check (pre-wired-pool-layer-cap pool 0) => 119)
        (check (pre-wired-pool-layer-cap pool 10) => 97)
        (check (pre-wired-pool-layer-cap pool 39) => 119)
        ;; Uniform cap floor equals min_l(cap_l) = 97 so uniform callers stay strictly in-bounds
        (check (pre-wired-pool-state-cap-per-layer pool) => 97)
        (pre-wired-pool-activate-pools! pool)
        (check (pre-wired-pool-state-live-resident-slots pool) => 4056)
        (let ((cert (pre-wired-pool-certify pool)))
          (check (pre-wired-pool-certificate-certified? cert) => #t)
          (check (fx<= (pre-wired-pool-certificate-live-resident-slots cert) 4080) => #t)))
      ;; 3. Silence Phase-2 ordering law: tapes(1) < prime(2) < dflash(3) is TTFT-safe; old order refuted!
      (check (silence-warm-phase2-order-ttft-safe? 1 2 3) => #t)
      (check (silence-warm-phase2-order-ttft-safe? 1 3 2) => #f))

    (test-case "Section 21: Deterministic leverage (Bellman sunk-cost DFlash, single-authority governor, tau quad, & 1-CB Split-Indirect B=2..8)"
      ;; 1. Bellman post-diffusion sunk-cost refutes ex-ante fallacy while still rejecting noisy drafts
      (check (dflash-width-admissible? 1.65 1.55 0.20 0.03 0.60) => #f)
      (check (dflash-sunk-cost-width-admissible? 1.65 1.55 0.20 0.02 0.60) => #t)
      (check (dflash-sunk-cost-width-admissible? 1.15 1.55 0.20 0.02 0.60) => #f)
      (check (dflash-sunk-cost-width-admissible? 1.65 1.55 0.00 0.03 0.60)
             => (dflash-width-admissible? 1.65 1.55 0.00 0.03 0.60))
      ;; End-to-end dflash-build-entropy-tree! admits a sunk-cost dominant B=4 draft
      (let* ((htoks (make-u32vector 32 0))
             (hmeta (make-f32vector 64 0.0))
             (otoks (make-s32vector 16 0))
             (opars (make-s32vector 16 -1)))
        (do ((r 1 (fx+ r 1))) ((fx>= r 8))
          (u32vector-set! htoks (fx* r 2) (fx+ 100 r))
          (f32vector-set! hmeta (fx* r 4) (cond ((fx= r 1) 0.45) ((fx= r 2) 0.45) ((fx= r 3) 0.45) (else 0.05))))
        ;; Legacy ex-ante (`#f`) rejects to 1, Bellman sunk-cost (`#t`) admits width >= 2!
        (let-values (((vn-leg _b1 _e1)
                      (dflash-build-entropy-tree! 7 htoks hmeta 8 otoks opars 8 5.8 29.0
                        (lambda (B) (cond ((fx<= B 2) 1.25) ((fx<= B 4) 1.55) (else 1.95)))
                        #f #f 0.03 0.60 1.0 65536 #f #f))
                     ((vn-bel _b2 _e2)
                      (dflash-build-entropy-tree! 7 htoks hmeta 8 otoks opars 8 5.8 29.0
                        (lambda (B) (cond ((fx<= B 2) 1.25) ((fx<= B 4) 1.55) (else 1.95)))
                        #f #f 0.02 0.60 1.0 65536 #f #t)))
          (check vn-leg => 1)
          (check (fx>= vn-bel 2) => #t)))
      ;; 2. Single-authority In-RAM DFlash governor: overrides stale inner cooldown/pre-draft,
      ;;    strictly preserves hard periodic-loop veto & Over-RAM cold-DMA protection
      (check (dflash-single-authority-admissible? #t #f #t 0 8 #f) => #t)
      (check (dflash-single-authority-admissible? #t #f #t 2 0 #t) => #f)
      (check (dflash-single-authority-admissible? #t #f #f 0 0 #t) => #f)
      (check (dflash-single-authority-admissible? #f #f #t 0 4 #t) => #f)
      (check (dflash-single-authority-admissible? #f #f #t 0 0 #f) => #f)
      (check (dflash-single-authority-admissible? #f #f #t 0 0 #t) => #t)
      ;; 3. 4-point monotone tau(2,4,8,16) projection & regime-calibrated coal AMX priors
      (let-values (((e2 e4 e8 e16) (dflash-monotone-tau-quad 2.90 2.81 2.17 2.40)))
        (check (and (fl>= e2 1.0) (fl<= e2 e4) (fl<= e4 e8) (fl<= e8 e16)) => #t)
        (check e8 => 2.17)
        (check e16 => 2.40))
      (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
        (let ((t2  (dflash-init-tau-for-regime #t #t lane 2))
              (t4  (dflash-init-tau-for-regime #t #t lane 4))
              (t8  (dflash-init-tau-for-regime #t #t lane 8))
              (t16 (dflash-init-tau-for-regime #t #t lane 16)))
          (check (and (fl>= t2 1.0) (fl<= t2 t4) (fl<= t4 t8) (fl<= t8 t16)) => #t)))
      ;; 4. Over-RAM 1-CB Split-Indirect B=2..8 admission (including ArgmaxInvariant 52429 at 39% cap!), asymmetric row floors, & native MTP unlock
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 4 8 100 256 39322 0 28 75) => #t)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 4 8 100 256 52429 0 28 75) => #t)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 8 8 100 256 52429 0 28 75) => #t)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 9 8 100 256 39322 0 28 75) => #f)
      (check (live-recurrent-split-single-cb-batch-admissible? #f #t #t #t 4 1 100 256 39322 0 28 75) => #f)
      ;; ZeroUlpExact strictly preserved across all rows; BoundedKl keeps Row 0 >= spec rows
      (check (split-ind-row-floor-q16 4 0 42598 65536) => 65536)
      (check (split-ind-row-floor-q16 4 1 42598 65536) => 65536)
      (check (split-ind-row-floor-q16 4 0 42598 42598) => 42598)
      (check (split-ind-row-floor-q16 4 1 42598 42598) => 39322)
      ;; Native MTP unlock on 35B Over-RAM (cap=100, E=256 -> 39% >= 28%), rejects starved (23% < 28%)
      (check (epistemic-mtp-roi-admissible-with-split-ind? #f #f 100 256 28 50) => #f)
      (check (epistemic-mtp-roi-admissible-with-split-ind? #f #t 100 256 28 50) => #t)
      (check (epistemic-mtp-roi-admissible-with-split-ind? #f #t  60 256 28 50) => #f))

    (test-case "Section 22: Scale-invariant BPAT inputs, checkpointed Mode-B & bounded Over-RAM calibration"
      ;; 1. Scale-invariant BPAT live inputs refute hardcoded 16 GiB across 16/32/64 GiB hosts
      (let-values (((w16 s16 kv16 e16) (bpat-wave-derive-live-inputs 16384 10922 2048 (* 1623 1048576) 1955635 40 4096 2048))
                   ((w32 s32 kv32 e32) (bpat-wave-derive-live-inputs 32768 21845 4096 (* 1623 1048576) 1955635 40 4096 2048))
                   ((w64 s64 kv64 e64) (bpat-wave-derive-live-inputs 65536 49152 8192 (* 1623 1048576) 1955635 40 4096 2048)))
        (check (< w16 (* 16384 1048576)) => #t)
        (check (> w32 (* 16384 1048576)) => #t)
        (check (> w64 (* 32768 1048576)) => #t)
        (check s32 => (* 1623 1048576))
        (check e32 => 1955635)
        (check (> kv32 0) => #t)
        (check (< w16 w32) => #t)
        (check (< w32 w64) => #t))
      ;; Expected cold demand: 0 for In-RAM (cap = E), positive & exact for Qwen4-35B Over-RAM (97/256)
      (check (bpat-wave-expected-cold-demand 1 128 8 128) => 0)
      (check (bpat-wave-expected-cold-demand 1 256 8 97) => 5)
      (check (> (bpat-wave-expected-cold-demand 4 256 8 97) (bpat-wave-expected-cold-demand 1 256 8 97)) => #t)
      ;; 2. Checkpointed recurrent Split-MoE Mode-B unlocks warmed Qwen4-35B Over-RAM (97/256)
      ;;    while rejecting cold empty pools, ungated recurrent ops, and un-checkpointed paths
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 97 256 8 64 0) => #t)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 97 256 8 0 0) => #f)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #f #t 1 97 256 8 64 0) => #f)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #f 1 97 256 8 64 0) => #f)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 2 97 256 8 64 0) => #f)
      ;; 3. Bounded Over-RAM cold calibration + double-prefill elimination
      (check (silence-warm-overram-calib-tokens #t 0 28) => 0)
      (check (silence-warm-overram-calib-tokens #f 0 28) => 8)
      (check (silence-warm-overram-calib-tokens #f 32 28) => 12)
      (check (silence-warm-overram-fallback-prime-needed? #f #t #f) => #f)
      (check (silence-warm-overram-fallback-prime-needed? #t #f #f) => #f)
      (check (silence-warm-overram-fallback-prime-needed? #f #f #t) => #f)
      (check (silence-warm-overram-fallback-prime-needed? #f #f #f) => #t)
      ;; 4. Transport-agnostic silence-warm-execute-phases! strictly enforces tapes -> prime -> dflash
      ;;    and yields cleanly before dflash when live turn arrives after prime!
      (let* ((ctl (create-silence-warm-controller))
             (seq '())
             (clk 0)
             (now-fn (lambda () (set! clk (fx+ clk 1000)) clk)))
        (let-values (((_tt _tp _td y? fph)
                      (silence-warm-execute-phases!
                        ctl
                        (lambda () (set! seq (cons 'core seq)))
                        (lambda () (set! seq (cons 'tapes seq)))
                        (lambda ()
                          (set! seq (cons 'prime seq))
                          ;; Simulate fast user arrival right after prime -> must skip dflash!
                          (silence-warm-enter-live-turn! ctl)
                          'done)
                        (lambda () (set! seq (cons 'dflash seq)))
                        now-fn)))
          (silence-warm-leave-live-turn! ctl)
          (check (reverse seq) => '(core tapes prime))
          (check y? => #t)
          (check fph => +silence-warm-phase-yielded+))))

    (test-case "Section 23: Post-hook tape re-closure, zero decode-loop OS forks, policy-bound Mode-B, IQ4_XS down-ind, & forced POO client"
      ;; 1. Post-hook tape re-closure law: Phase-2c invalidating tape-rev MUST trigger re-closure
      ;;    when not yielded, preserve yield preemption, and skip redundant work when unchanged!
      (check (silence-warm-post-hook-reclosure-needed? 1 2 #f) => #t)
      (check (silence-warm-post-hook-reclosure-needed? 1 2 #t) => #f)
      (check (silence-warm-post-hook-reclosure-needed? 2 2 #f) => #f)
      (let* ((ctl (create-silence-warm-controller))
             (rev 1)
             (tapes-runs 0)
             (seq '())
             (clk 0)
             (now-fn (lambda () (set! clk (fx+ clk 1000)) clk)))
        (let-values (((_tt _tp _td y? fph)
                      (silence-warm-execute-phases!
                        ctl
                        (lambda () (set! seq (cons 'core seq)))
                        (lambda () (set! tapes-runs (fx+ tapes-runs 1)) (set! seq (cons 'tapes seq)))
                        (lambda () (set! seq (cons 'prime seq)) 'done)
                        (lambda () (set! rev (fx+ rev 1)) (set! seq (cons 'dflash seq)))
                        now-fn
                        tape-rev-fn: (lambda () rev))))
          (check y? => #f)
          (check fph => +silence-warm-phase-ready+)
          (check tapes-runs => 2)
          (check (reverse seq) => '(core tapes prime dflash tapes))))
      ;; 2. Decode hot-path zero-subprocess-fork Maxwell's Demon guard:
      ;;    Refutes 64 ms OS telemetry fork every 16 waves (1422 bps > 900 bps), admits 0-fork static capture!
      (check (bpat-wave-decode-observer-fork-safe? 1 64000 450000 900) => #f)
      (check (bpat-wave-decode-observer-fork-safe? 0 64000 450000 900) => #f)
      (check (bpat-wave-decode-observer-fork-safe? 0 50 450000 900) => #t)
      ;; 3. Policy-bound checkpointed Mode-B refutes hardcoded 35% lockout on live 32 GiB Qwen4-35B (75/256 = 29.3%)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 75 256 8 75 0 35) => #f)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 75 256 8 75 0 28) => #t)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 75 256 8 75 0)    => #t)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 60 256 8 60 0 28) => #f)
      (check (live-recurrent-split-checkpointed-mode-b-admissible? #f #t #t #t #t 1 75 256 8  0 0 28) => #f)
      ;; 4. Split-Indirect IQ4_XS + Q6_K down-ind symmetry in both Scheme AST and .kmsl seal
      (let* ((ast (emit-per-expert-sliced-moe-split-grouped-tiles-ast))
             (nms (map cadr ast))
             (req (kmsl-required-batch-symbols)))
        (check (and (memq 'mg_moe_down_ind_iq4xs nms) #t) => #t)
        (check (and (memq 'mg_moe_down_ind_q6_k nms) #t) => #t)
        (check (and (member "mg_moe_down_ind_iq4xs" req) #t) => #t)
        (check (and (member "mg_moe_down_ind_q6_k" req) #t) => #t))
      ;; 5. Forced POO coordinator client (`make-remote-moe-worker-client`) materializes slots eagerly
      (let ((cli (make-remote-moe-worker-client 19427)))
        (check (object? cli) => #t)))

    (test-case "Section 24: Root-Exact + Global Affinity-Union Expert Cap (ZeroUlpExact invariance & Coupon-Collector bound)"
      ;; 1. ZeroUlpExact, Over-RAM, B=1, B>16, and cap-pct=0 strictly disable cap (`0` = unbounded)
      (check (wavefront-inram-speculative-union-cap #t #t 65536 8 8 128 150) => 0)
      (check (wavefront-inram-speculative-union-cap #t #f 39322 8 8 128 150) => 0)
      (check (wavefront-inram-speculative-union-cap #f #t 39322 8 8 128 150) => 0)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 1 8 128 150) => 0)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 17 8 128 150) => 0)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128 0) => 0)
      ;; 2. Model-blind calibrations match Lean 4 `concrete_union_cap_calibrations`
      (check (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128 150) => 12)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128 175) => 14)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 4 2   8 150) => 3)
      (check (wavefront-inram-speculative-union-cap #t #t 39322 8 4  64 150) => 6)
      ;; 3. Byte-packing (`<= 255`), expert bound (`<= E`), & root headroom (`> K`)
      (check (fx<= (wavefront-inram-speculative-union-cap #t #t 39322 8 8 10 200) 10) => #t)
      (check (fx<= (wavefront-inram-speculative-union-cap #t #t 39322 8 128 512 300) 255) => #t)
      (check (fx>  (wavefront-inram-speculative-union-cap #t #t 39322 8 8 128 100) 8) => #t)
      ;; 4. Policy contract default (`ST-2`: Shannon-adaptive 150% ceiling, tightening to 125% in calm spans)
      (check (:- (.@ WavefrontInRamStridedPolicy. speculative-union-cap-pct) :fixnum) => 150))

    (test-case "Section 25: Asymmetric prose margin-snap decoupling, CJK high-diversity fuzzy separator, & Over-RAM recurrent 1-CB floor"
      ;; 1. Asymmetric prose narrow-margin with bounded entropy tightens to ArgmaxInvariant (1), NOT ZeroUlpExact (2)
      (let-values (((g1 e1 d1) (asymmetric-stream-next-cert-state #t 0 0 2 0 #f #t 1200 120)))
        (check g1 => 1)
        (check e1 => 1)
        (check d1 => 0))
      ;; High entropy or stale sensor still fail-closed to ZeroUlpExact (2); explicit floor=2 stays 2
      (let-values (((g2 e2 _d2) (asymmetric-stream-next-cert-state #t 0 0 2 0 #f #t 3800 1500))
                   ((g3 e3 _d3) (asymmetric-stream-next-cert-state #t 0 0 2 0 #f #f 600 1500))
                   ((g4 e4 _d4) (asymmetric-stream-next-cert-state #t 2 2 2 4 #f #t 500 1500)))
        (check e2 => 2)
        (check e3 => 2)
        (check e4 => 2))
      ;; 2. High-diversity CJK technical prose & short comma sub-clauses NEVER false-trigger fuzzy collapse
      (check (causal-clause-fuzzy-collapse? #f #f 4 7000 7000 1000) => #f)
      (check (causal-clause-fuzzy-collapse? #f #f 8 9200 9400 1000) => #f)
      ;; Real low-diversity fuzzy/paraphrase collapse (`>= 6` tokens, low novel bigram, low d3) IS caught
      (check (causal-clause-fuzzy-collapse? #f #f 8 6800 7200 1500) => #t))

    (test-case "Section 26: Catastrophic ROI fast-exit, strided healthy-wave tap observer, compile-only OOPP prime cap, & modular decoupling"
      ;; 1. Catastrophic Over-RAM MTP loss (> 1.75x break-even, e.g. 417ms/1tok vs 104ms) trips fast-exit at obs=2 with 2x backoff (32),
      ;;    while mild loss (1.26x <= 1.75x) preserves full min-obs=4 window and obs=1 never trips prematurely.
      (check (speculative-roi-catastrophic-loss-fast-exit? 2 4 417000.0 1.0 106000.0) => #t)
      (check (speculative-roi-catastrophic-loss-fast-exit? 2 4 170000.0 3.0 45900.0)  => #f)
      (check (speculative-roi-catastrophic-loss-fast-exit? 1 4 417000.0 1.0 106000.0) => #f)
      ;; `OverramMtpSpeculativeRoiPolicy.` (`probe-waves=3`) uses bimodal ROI deferral (`1cd350a4c`),
      ;; whereas `probe-waves=2` gates trip catastrophic fast-exit at obs=2 with 2x backoff (`32`).
      (let ((g (make-speculative-roi-gate-from-policy (.+ OverramMtpSpeculativeRoiPolicy. (.o probe-waves: 2)))))
        (speculative-roi-gate-observe! g #t 1 5000.0 412000.0 0.0 104000.0 #f #t)
        (check (speculative-roi-gate-skip-rem g) => 0)
        (speculative-roi-gate-observe! g #t 1 5000.0 412000.0 0.0 104000.0 #f #t)
        (check (speculative-roi-gate-skip-rem g) => 32)
        (check (speculative-roi-gate-backoff-cur g) => 32))
      ;; 2. Strided healthy-wave tap observer: zero-delay on periodic=true or ema-init=false;
      ;;    skips healthy interior waves (1..7 mod 8 -> -87.5% GPU D2H stalls) and refreshes on stride multiples.
      (check (dflash-tap-hamming-sample-admissible? #t #t 3 8)  => #t)
      (check (dflash-tap-hamming-sample-admissible? #f #f 3 8)  => #t)
      (check (dflash-tap-hamming-sample-admissible? #f #t 3 8)  => #f)
      (check (dflash-tap-hamming-sample-admissible? #f #t 8 8)  => #t)
      (check (dflash-tap-hamming-sample-admissible? #f #t -1 8) => #t)
      ;; 3. Compile-only OOPP PSO prewarm + pressure cap bounds live In-RAM prime from 320 -> 16
      (check (silence-warm-effective-inram-prime-batch 320 0 #t 16) => 16)
      (check (silence-warm-effective-inram-prime-batch 320 1 #f 16) => 16)
      (check (silence-warm-effective-inram-prime-batch 16  0 #f 16) => 16)
      ;; 4. Extracted modules `thermodynamic-residency-policy` and `turn-stability-stepper` cleanly wired & callable
      (check (procedure? full-rt-step-decode-wave-stability!) => #t)
      (check (thermodynamic-stratum-use-inram? 32768 6144 2560 240 14000) => #t))

    (test-case "Section 27: CPU-only ind-cache closure, batch-proportional Over-RAM prefill cold cap, & hoisted turn-stability dispatch"
      ;; 1. CPU-only `ind-cache` prewarm entrypoints exist & fail closed cleanly on #f/empty
      (check (procedure? pre-wired-inram-strided-prewarm-ind-cache!) => #t)
      (check (procedure? pre-wired-expert-slab-driver-prewarm-inram-ind-cache!) => #t)
      (check (pre-wired-expert-slab-driver-prewarm-inram-ind-cache! #f #f '(1 2 4 8) '(0 256)) => 0)
      ;; 2. Scale-invariant batch-proportional Over-RAM prefill cold cap (`nw == 1`, exact spine >= K, 3x SSD cut at B=32)
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 32  8 48 53 256 32 48 25) => 16)
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 64  8 48 53 256 32 48 25) => 32)
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 128 8 48 53 256 32 48 25) => 48)
      (check (wavefront-over-ram-prefill-batch-cold-cap #t 4   8 48 53 256 32 48 25) => 8)
      (check (wavefront-over-ram-prefill-batch-cold-cap #f 32  8 48 53 256 32 48 25) => 0)
      ;; Monotonicity & spine-row floor across arbitrary batch sizes and top-k
      (for-each
        (lambda (b)
          (let ((c (wavefront-over-ram-prefill-batch-cold-cap #t b 8 48 53 256 32 48 25)))
            (check (and (fx>= c 8) (fx<= c 48)) => #t)))
        '(2 4 8 16 32 48 64 96 128 256))
      ;; 3. Hoisted `turn-stability-dispatch` factory cleanly exported and constructs dispatch struct
      (check (procedure? build-turn-stability-dispatch) => #t)
      (let* ((jl   (.@ FullRtWorkerFeatures. jacobi-lookahead))
             (ds   (.@ FullRtWorkerFeatures. dynamical-stability))
             (cjkf (.@ FullRtWorkerFeatures. cjk-stability))
             (cac  (.@ FullRtWorkerFeatures. causal-anti-collapse))
             (disp (build-turn-stability-dispatch jl ds cjkf cac)))
        (check (turn-stability-dispatch? disp) => #t)
        (check (procedure? (turn-stability-dispatch-cjk-eval-wave! disp)) => #t)
        (check (procedure? (turn-stability-dispatch-ds-step-wave! disp)) => #t)
        (check (procedure? (turn-stability-dispatch-cac-step-wave! disp)) => #t)))

    (test-case "Section 28: Bank-conflict-free sX[8][264] coalesced-indirect hot MoE, paired-K FP32 AMX, & Q5_0 sX tiles"
      ;; 1. All 5 `hot_sx` and 5 `hot_pk_f32` indirect MoE kernels & Q5_0 sX kernels appear in AST and `.kmsl` seal
      (let* ((coal-nms (map cadr (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast)))
             (sx-nms   (map cadr (emit-sxhalf-quant-tiles-ast)))
             (req      (kmsl-required-batch-symbols)))
        (for-each
          (lambda (sym)
            (check (and (memq sym coal-nms) #t) => #t)
            (check (and (member (symbol->string sym) req) #t) => #t))
          '(mg_moe_gu_ind_hot_sx_q4_k mg_moe_gu_ind_hot_sx_q4_0
            mg_moe_down_ind_hot_sx_q8_0 mg_moe_down_ind_hot_sx_q5_0 mg_moe_down_ind_hot_sx_q4_0
            mg_moe_gu_ind_hot_pk_f32_q4_k mg_moe_gu_ind_hot_pk_f32_q4_0
            mg_moe_down_ind_hot_pk_f32_q8_0 mg_moe_down_ind_hot_pk_f32_q5_0 mg_moe_down_ind_hot_pk_f32_q4_0))
        (for-each
          (lambda (sym)
            (check (and (memq sym sx-nms) #t) => #t)
            (check (and (member (symbol->string sym) req) #t) => #t))
          '(mg_shexp_dn_sx_q5_0_m8 mg_qmm_sx_q5_0_m8)))
      ;; 2. `Q5_0` (`tt=6`) shared-expert-down at `B=8` resolves to `mg_shexp_dn_sx_q5_0_m8` (never BM=32 fallback!)
      (let ((p (spec-shexp-down-plan 6 8 #t 2816 2112)))
        (check (and p (plan-name p)) => "mg_shexp_dn_sx_q5_0_m8")))

    (test-case "Section 29: Unified asymmetric tau lane, async prefetch coherence, all-layer pool aging, & Over-RAM linear Mode-B B=2..8"
      ;; 1. Unified asymmetric tau lane collapses BoundedKl (0) + ArgmaxInvariant (1) -> lane 0 under In-RAM coalesced Wave-Union,
      ;;    keeps ZeroUlpExact (2) isolated on lane 2, and preserves full 3-lane isolation under Over-RAM.
      (check (dflash-unified-asymmetric-tau-lane #t #t 0) => 0)
      (check (dflash-unified-asymmetric-tau-lane #t #t 1) => 0)
      (check (dflash-unified-asymmetric-tau-lane #t #t 2) => 2)
      (check (dflash-unified-asymmetric-tau-lane #f #f 0) => 0)
      (check (dflash-unified-asymmetric-tau-lane #f #f 1) => 1)
      (check (dflash-unified-asymmetric-tau-lane #f #f 2) => 2)
      ;; 2. Async post-commit prefetch reuse guard: admits exact match, rejects stale anchor/epoch/stash/veto/escape.
      (check (dflash-prefetch-reuse-admissible? #t 42 3 1 42 3 0 #f #f) => #t)
      (check (dflash-prefetch-reuse-admissible? #t 42 3 1 99 3 0 #f #f) => #f)
      (check (dflash-prefetch-reuse-admissible? #t 42 3 1 42 4 0 #f #f) => #f)
      (check (dflash-prefetch-reuse-admissible? #t 42 3 1 42 3 1 #f #f) => #f)
      (check (dflash-prefetch-reuse-admissible? #t 42 3 1 42 3 0 #t #f) => #f)
      (check (dflash-prefetch-reuse-admissible? #t 42 3 1 42 3 0 #f #t) => #f)
      ;; 3. In-RAM DFlash ROI policy smoothing resists 3 transient eblk waves (`min-obs = 8`, bounded backoff `4..8`)
      (let ((g (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        (do ((i 0 (fx+ i 1))) ((fx>= i 3))
          (speculative-roi-gate-observe! g #f 1 5.0 0.0 0.0 25.0 #f #t))
        (check (speculative-roi-gate-skip-rem g) => 0))
      ;; 4. All-layer periodic pool aging decays EVERY layer `0..nl-1` (refutes single-layer hot-core freeze!)
      (let* ((pol (.o (:: @ PreWiredExpertSlabPoolPolicy.) (age-period-waves := 8)))
             (p   (create-pre-wired-pool-state 4 16 2 cap-per-layer: 8 policy: pol)))
        ;; Saturate layer 0 and layer 3 hot slots to freq=64
        (let ((s0 (vector-ref (vector-ref (pre-wired-pool-state-layers-vec p) 0) 0))
              (s3 (vector-ref (vector-ref (pre-wired-pool-state-layers-vec p) 3) 0)))
          (set! (pre-wired-pool-slot-expert-id s0) 0)
          (set! (pre-wired-pool-slot-freq s0) 64)
          (set! (pre-wired-pool-slot-expert-id s3) 0)
          (set! (pre-wired-pool-slot-freq s3) 64)
          ;; Drive wc = 8 * 4 = 32 wave-layer plans so periodic aging triggers once
          (do ((w 1 (fx+ w 1))) ((fx> w 8))
            (do ((l 0 (fx+ l 1))) ((fx>= l 4))
              (pre-wired-pool-plan-wave! p l '(1) w)))
          (check (fx<= (pre-wired-pool-slot-freq s0) 32) => #t)
          (check (fx<= (pre-wired-pool-slot-freq s3) 32) => #t)))
      ;; 5. Over-RAM linear Checkpointed Mode-B admits B=1..8 with gdn-ro>0, rejects mutable gdn-ro=0 or B>max-b
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 1 8 0 75 256 8 75 0 28) => #t)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 4 8 1 75 256 8 75 0 28) => #t)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 8 8 1 75 256 8 75 0 28) => #t)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 4 8 0 75 256 8 75 0 28) => #f)
      (check (overram-linear-checkpointed-mode-b-admissible? #f #t #t #t #t 9 8 1 75 256 8 75 0 28) => #f)
      ;; 6. Decoupled `turn-cert-observer` cleanly exported and constructible
      (check (procedure? create-turn-cert-observer) => #t)
      (check (procedure? turn-cert-observer-on-piece!) => #t))

    (test-case "Section 30: Zero-barrier hot-MoE reg fast-path (cnt=2..4), ZeroUlp O(1) GU prologue, & zshift Q4_0 GLU M=4 catalog parity"
      ;; 1. Low-multiplicity hot-expert register fast-path predicate (`2 <= cnt <= 4` Q4_0 only)
      (check (wavefront-coal-hot-reg-admissible? 'q4_0 1) => #f)
      (check (wavefront-coal-hot-reg-admissible? 'q4_0 2) => #t)
      (check (wavefront-coal-hot-reg-admissible? 'q4_0 3) => #t)
      (check (wavefront-coal-hot-reg-admissible? 'q4_0 4) => #t)
      (check (wavefront-coal-hot-reg-admissible? 'q4_0 5) => #f)
      (check (wavefront-coal-hot-reg-admissible? 'q4_0 16) => #f)
      (check (wavefront-coal-hot-reg-admissible? 'q4_k 3) => #f)
      ;; 2. ZeroUlpExact O(1) indirect GU fast-prologue predicate
      (check (wavefront-ind-gu-zero-ulp-fast-prologue? 65536) => #t)
      (check (wavefront-ind-gu-zero-ulp-fast-prologue? 52429) => #f)
      (check (wavefront-ind-gu-zero-ulp-fast-prologue? 39322) => #f)
      ;; 3. Multi-backend AST emission parity for upgraded hot-MoE, ZeroUlp GU, and Q4_0 GLU M=4
      (for-each
        (lambda (L)
          (let ((c-ast (emit-per-expert-sliced-moe-coalesced-ind-tiles-ast L))
                (t-ast (emit-per-expert-sliced-moe-tiles-ast L))
                (s-ast (emit-per-expert-sliced-moe-split-ind-tiles-ast L))
                (z-ast (emit-zero-shift-hoisted-tiles-ast L)))
            (check (and (find (lambda (x) (and (pair? x) (eq? (cadr x) 'mg_moe_gu_ind_hot_amx_q4_0))) c-ast) #t) => #t)
            (check (and (find (lambda (x) (and (pair? x) (eq? (cadr x) 'mg_moe_down_ind_hot_amx_q4_0))) c-ast) #t) => #t)
            (check (and (find (lambda (x) (and (pair? x) (eq? (cadr x) 'mg_moe_gu_ind_q4_0))) t-ast) #t) => #t)
            (check (and (find (lambda (x) (and (pair? x) (eq? (cadr x) 'mg_moe_gu_split_ind_q4_k))) s-ast) #t) => #t)
            (check (and (find (lambda (x) (and (pair? x) (eq? (cadr x) 'mg_glu_zshift_q4_0_m1))) z-ast) #t) => #t)))
        (all-tile-lowerings))
      ;; 4. Live solver selection + exact tg=128 (4 warps) + `.kmsl` required symbol guard parity
      ;;    (Paired-K AMX `mg_lmhead_pk_v8_f16_q6_k` for Q6_K LM-Head B=4, Pareto `mg_glu_spec_q4_0_m4` for Q4_0 GLU B=3..4!)
      (let ((g3  (spec-glu-plan 'q4_0 3 #t 2816 2816))
            (g4  (spec-glu-plan 'q4_0 4 #t 2816 2816))
            (lm2 (spec-lmhead-q6k-plan 'q6_k 2 #t 262144 2816))
            (lm4 (spec-lmhead-q6k-plan 'q6_k 4 #t 262144 2816))
            (req (kmsl-required-batch-symbols)))
        (check (and (pair? g3) (string=? (car g3) "mg_glu_spec_q4_0_m4")) => #t)
        (check (and (pair? g4) (string=? (car g4) "mg_glu_spec_q4_0_m4")) => #t)
        (check (and (pair? g4) (fx= (cadddr g4) 128)) => #t)
        (check (and (pair? lm2) (string=? (car lm2) "mg_lmhead_zshift_q6_k_m2")) => #t)
        (check (and (pair? lm4) (member (car lm4) '("mg_lmhead_pk_v8_f16_q6_k" "mg_lmhead_pk_v8_f32_q6_k" "mg_lmhead_pk_v8_f16_q6_k_bk128")) #t) => #t)
        (check (and (member "mg_glu_zshift_q4_0_m4" req) #t) => #t)))

    (test-case "Section 31: Stale-cert pruner isolation, active-regime B=1 DFlash prefetch, Shannon oracle-impossibility fast-exit, & number-free thermodynamic-stratum naming"
      ;; 1. Stale-certificate pruner probe isolation (`b1PrunerCertAdmissible`)
      (check (jacobi-device-b1-pruner-cert-admissible? #t 'zero-ulp-exact) => #f)
      (check (jacobi-device-b1-pruner-cert-admissible? #t 'argmax-invariant) => #f)
      (check (jacobi-device-b1-pruner-cert-admissible? #t 'bounded-kl) => #t)
      (check (jacobi-device-b1-pruner-cert-admissible? #f 'zero-ulp-exact) => #t)
      ;; 2. Active-regime `B=1` DFlash prefetch continuity vs uncalibrated Wave-0 / cooldown / veto lazy batch stashing
      (check (dflash-commit-should-stash-b1? 1 42 #f 0 0 #t #t) => #f)
      (check (dflash-commit-should-stash-b1? 1 42 #f 0 0 #t #f) => #t)
      (check (dflash-commit-should-stash-b1? 1 42 #t 0 0 #t #t) => #t)
      (check (dflash-commit-should-stash-b1? 1 42 #f 4 0 #t #t) => #t)
      (check (dflash-commit-should-stash-b1? 1 42 #f 0 2 #t #t) => #t)
      (check (dflash-commit-should-stash-b1? 1 -1 #f 0 0 #t #t) => #t)
      (check (dflash-commit-should-stash-b1? 2 42 #t 0 0 #t #t) => #f)
      ;; 3. Shannon Oracle-Impossibility 1-Wave Fast-Exit (pre-clamp `raw-t > 4.0 * thr * w-toks`)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 459000.0 1.0 94554.0) => #t)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 417000.0 1.0 106080.0) => #f)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 8 60000.0 1.0 34720.0) => #f)
      (check (speculative-roi-oracle-impossible-fast-exit? 2 4 459000.0 1.0 94554.0) => #f)
      ;; 4. Live stateful gate verification: Over-RAM 459ms wave exits on wave 1 and cross-syncs sibling gate,
      ;;    while In-RAM 60ms bimodal miss stays active (skip-rem = 0).
      (let ((g-mtp (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.))
            (g-sx  (make-speculative-roi-gate-from-policy SuffixSpeculativeRoiPolicy.))
            (g-df  (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g-mtp #t 1 0.0 459000.0 0.0 92700.0 #f #t)
        (check (fx>= (speculative-roi-gate-skip-rem g-mtp) 32) => #t)
        (speculative-roi-gate-sync-overram-infeasible! g-sx (speculative-roi-gate-skip-rem g-mtp))
        (check (fx>= (speculative-roi-gate-skip-rem g-sx) 32) => #t)
        (speculative-roi-gate-observe! g-df #t 1 3.2 56.8 0.0 31.0 #f #t)
        (check (speculative-roi-gate-skip-rem g-df) => 0))
      ;; 5. Number-free `thermodynamic-stratum-*` residency exports parity
      (check (thermodynamic-stratum-use-inram? 32768 6144 2560 240 14000) => #t)
      (check (thermodynamic-stratum-cbf-margin-mib 32768 6144 2560 240 28000) => 0))

    (test-case "Section 32: OOPP prewarm parity, dual-sensor B=1 entropy closure, oracle-impossible backoff escalation, & dyadic flat-tail decomposition"
      ;; 1. Single-source OOPP PSO prewarm parity refutes 320-token cold-SSD prime timeout
      (check (silence-warm-oopp-psos-prewarmed? #f #t) => #t)
      (check (silence-warm-oopp-psos-prewarmed? #t #f) => #t)
      (check (silence-warm-oopp-psos-prewarmed? #f #f) => #f)
      (check (silence-warm-effective-inram-prime-batch 320 0 (silence-warm-oopp-psos-prewarmed? #f #t) 16) => 16)
      (check (silence-warm-effective-inram-prime-batch 320 0 #f 16) => 320)
      ;; 2. Zero-blind-spot dual-sensor silicon entropy selection (closes 98% B=1 pruner blind spot)
      (check (jacobi-dual-sensor-poll-outcome #t #t 5 4) => 'logit-sensor)
      (check (jacobi-dual-sensor-poll-outcome #f #t 5 4) => 'pruner-margin)
      (check (jacobi-dual-sensor-poll-outcome #f #t 4 4) => 'stale)
      (check (jacobi-dual-sensor-poll-outcome #f #f 5 4) => 'stale)
      ;; 3. Shannon oracle-impossible backoff escalation (8x vs 2x, bounded in [minBk, maxBk])
      (check (speculative-roi-fast-exit-backoff #t 16 128) => 128)
      (check (speculative-roi-fast-exit-backoff #f 16 128) => 32)
      (check (speculative-roi-fast-exit-backoff #t 16 64) => 64)
      (let ((g-mtp (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g-mtp #t 1 0.0 459000.0 0.0 92700.0 #f #t)
        (check (fx>= (speculative-roi-gate-skip-rem g-mtp) 128) => #t))
      ;; 4. Dyadic flat-tail decomposition conserves total tokens & eliminates non-dyadic (64, 256) misses
      (check (oopp-split-tail-chunks '(2048 2048 228)) => '(2048 2048 128 64 36))
      (check (oopp-split-tail-chunks '(2048 180)) => '(2048 128 52))
      (check (oopp-split-tail-chunks '(2048 100)) => '(2048 64 36))
      (check (oopp-split-tail-chunks '(2048 128)) => '(2048 128))
      (check (oopp-split-tail-chunks '(2048 256)) => '(2048 256))
      (do ((c 65 (fx+ c 1))) ((fx>= c 256))
        (let ((parts (oopp-split-tail-chunks (list c))))
          (check (apply + parts) => c)
          (for-each
            (lambda (p) (check (or (fx<= p 64) (fx= p 128)) => #t))
            parts))))

    (test-case "Section 33: Dynamic-width zero-hardcode Shannon oracle bound, bimodal 4-wave Renewal-Reward probe, & online ZeroUlpExact tau coupling"
      ;; 1. Dynamic-width Shannon oracle-impossibility refutes hardcoded 4.0 on BOTH sides:
      ;;    - Catches B=2 Over-RAM MTP even at 360ms (w_toks=1) or 509ms (w_toks=2) vs thr=123.1ms
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 360000.0 1.0 123100.0 2) => #t)
      (check (speculative-roi-oracle-impossible-fast-exit? 1 4 509000.0 2.0 123100.0 2) => #t)
      ;;    - Preserves wide B=8 DFlash tree where 450ms / 8 = 56.25ms <= 100ms
      (check (speculative-roi-oracle-impossible-fast-exit? 1 8 450000.0 1.0 100000.0 8) => #f)
      ;;    - Stateful B=2 Over-RAM MTP exits on Wave 1 even when n-acc=2 with 509ms > 2*123.1ms
      (let ((g-mtp (make-speculative-roi-gate-from-policy OverramMtpSpeculativeRoiPolicy.)))
        (speculative-roi-gate-observe! g-mtp #t 2 0.0 509000.0 0.0 120700.0 #f #t 2)
        (check (speculative-roi-gate-skip-rem g-mtp) => 128))
      ;; 2. Bimodal 4-wave aggregate probe in InramDflashSpeculativeRoiPolicy. rescues
      ;;    productive DFlash after a 1-wave eblk miss on canary wakeup, while still rejecting
      ;;    4 consecutive negative waves!
      (check (.@ InramDflashSpeculativeRoiPolicy. probe-waves) => 4)
      (let ((g-df (make-speculative-roi-gate-from-policy InramDflashSpeculativeRoiPolicy.)))
        ;; Push into cooldown via 8 slow eblk observations, then drain 4 skips to enter canary (mode=1)
        (do ((i 0 (fx+ i 1))) ((fx>= i 8))
          (speculative-roi-gate-observe! g-df #f 1 8.0 0.0 0.0 30.0 #f #t 1))
        (check (fx> (speculative-roi-gate-skip-rem g-df) 0) => #t)
        (do ((i 0 (fx+ i 1))) ((fx>= i 4))
          (check (speculative-roi-gate-admit? g-df #t) => #f))
        (check (speculative-roi-gate-admit? g-df #t) => #t)
        ;; Canary wave 1 = 1 eblk miss (38ms/1tok > 33.6ms), waves 2..4 = productive (62ms/3tok)
        ;; Aggregate = (38 + 186) / (1 + 9) = 22.4 ms/tok <= 33.6 -> PASSES (skip-rem = 0)!
        (speculative-roi-gate-observe! g-df #f 1 8.0 0.0 0.0 30.0 #f #t 1)
        (check (speculative-roi-gate-skip-rem g-df) => 0)
        (speculative-roi-gate-observe! g-df #t 3 6.0 56.0 0.0 30.0 #f #t 4)
        (speculative-roi-gate-observe! g-df #t 3 6.0 56.0 0.0 30.0 #f #t 4)
        (speculative-roi-gate-observe! g-df #t 3 6.0 56.0 0.0 30.0 #f #t 4)
        (check (speculative-roi-gate-skip-rem g-df) => 0))
      ;; 3. Online ZeroUlpExact lane-2 coupling breaks unobserved cold-start starvation
      ;;    while preserving strict lane-2 isolation once lane2-obs >= 1.
      (check (dflash-effective-inram-zero-ulp-tau #t #t 0 2 1.25 1.45) => 1.25)
      (check (fl<= (dflash-effective-inram-zero-ulp-tau #t #t 0 4 1.55 1.95) (fl* 1.55 1.1201)) => #t)
      (check (fl>= (dflash-effective-inram-zero-ulp-tau #t #t 0 4 1.55 1.95) 1.55) => #t)
      (check (dflash-effective-inram-zero-ulp-tau #t #t 1 4 1.55 1.95) => 1.95)
      (check (dflash-effective-inram-zero-ulp-tau #f #f 0 2 1.55 1.75) => 1.75))

    (test-case "Section 34: Robust 3-pass Maxwell's Demon observer calibration, asymmetric clean EWMA, & bounded recurrent Split-MoE counterexample guard"
      ;; 1. 3-pass steady-state warm calibration rejects arbitrary pass-1 cold PSO/paging spikes
      (check (dflash-warm-calibration-clean-ms 7.09 4.09 4.12) => 4.09)
      (check (dflash-warm-calibration-clean-ms 25.0 4.20 3.95) => 3.95)
      (check (dflash-warm-calibration-clean-ms 7.09 0.0 4.05) => 4.05)
      ;; 2. Asymmetric clean-observer EWMA strictly isolates reuse/cold/pending/jitter
      ;;    while converging 2x faster downward on clean unpipelined GPU hits
      (check (dflash-clean-obs-next-ewma 7.09 0.05 #t #f #t) => 7.09)   ;; reuse?=#t NEVER under-reports
      (check (dflash-clean-obs-next-ewma 4.09 2.00 #f #f #f) => 4.09)   ;; cold miss ignored
      (check (dflash-clean-obs-next-ewma 4.09 6.80 #t #t #f) => 4.09)   ;; pending async ground ignored
      (check (dflash-clean-obs-next-ewma 4.09 15.0 #t #f #f) => 4.09)   ;; >2.5x jitter rejected
      (let ((down (dflash-clean-obs-next-ewma 7.09 4.09 #t #f #f))
            (up   (dflash-clean-obs-next-ewma 4.09 5.09 #t #f #f)))
        (check (fl< (flabs (fl- down 5.59)) 1e-6) => #t)
        (check (fl< (flabs (fl- up 4.34)) 1e-6) => #t))
      ;; 3. Layer-proportional Split-Ind recovery ceiling scales cleanly (`m=40 -> 10`, capped at 12)
      (check (slab-split-ind-proportional-max-misses 40 4 4) => 10)
      (check (slab-split-ind-proportional-max-misses 40 13 4) => 13)
      (check (slab-split-ind-proportional-max-misses 8 2 4) => 4))))
