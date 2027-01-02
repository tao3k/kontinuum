;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-level inference server route payload helpers: `/health`, `/v1/models`,
;;; `/metrics` response builders, bi-temporal fact-update dispatch, and
;;; ProducerDigest epoch-key formatting.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defmethod)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/server/wire/metrics-hooks
        :tao3k/kontinuum/runtime/residency/features/epistemic-coupling/coupling
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/effects
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/effects
        :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/substrate-wave-actuator
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/thought-graph-transducer-plane
        :tao3k/kontinuum/server/actor-protocol/features/bucket-zero-gossip/byzantine-gossip-plane
        :tao3k/kontinuum/runtime/residency/features/residency-wave-guard/guard
        :tao3k/kontinuum/server/actor-protocol/serving-convergence-actor
        :tao3k/kontinuum/server/http-plane/epistemic-cascade-router
        (only-in :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry
                 HttpJepaClusterIngressCollector.
                 http-jepa-cluster-ingress-telemetry-hash)
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/device-span-wave-actuator
        (only-in :tao3k/kontinuum/runtime/emmu-kv/features/prompt-prefix-cache/cache SubblockPrefixCacheCollector.)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :std/sync/atomic
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/server/http-plane/serve-boot-config
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/kv-scope/scope
        :tao3k/kontinuum/runtime/residency/features/kv-disk-store/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/server/wire/agent-context-shield
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider
        :tao3k/kontinuum/runtime/continuation/features/dual-slot-pipeline/pipeline
        :tao3k/kontinuum/runtime/residency/features/pareto-kdt-governor/governor
        :tao3k/kontinuum/reasoning/temporal-causality/objects
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/demand-ascent/engine
        :tao3k/kontinuum/runtime/residency/features/moe-strata-cache/cache
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/spec-batch
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/think-convergence-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/cot-virtual-prefix-plane
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dfa-tools
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/multi-choice
        :tao3k/kontinuum/runtime/residency/features/online-cut-policy/policy
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation
        :tao3k/kontinuum/server/actor-protocol/features/epistemic-control/dag-compiler
        :tao3k/kontinuum/runtime/residency/features/kernel-staging/staging
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/continuation-vm
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/epistemic-serving/serving
        :tao3k/kontinuum/runtime/residency/overclock-telemetry
        (only-in :tao3k/kontinuum/runtime/continuation/features/think-trap/governor
                 ThinkTrapTelemetryCollector.
                 think-trap-metrics-hash)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/scheduler
                 MconeStratumTelemetryCollector.
                 mcone-stratum-metrics-hash)
        (only-in :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
                 EpistemicBackboneTelemetryCollector.)
        (only-in :tao3k/kontinuum/runtime/evolution/quiescent-catalog-swap
                 QuiescentCatalogSwapTelemetryCollector.)
        (only-in :tao3k/kontinuum/runtime/jepa/quotient-manifold
                 JepaTelemetryCollector.)
        (only-in :tao3k/kontinuum/server/http-plane/tile-crucible-serving
                 server-quiescent-crucible-telemetry-hash)
        (prefix-in :tao3k/kontinuum/server/http-plane/features/l0-morphism-gateway/interface l0gw.)
        (only-in :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
                 fanout-tokenize-waves-count
                 fanout-c4-compile-waves-count))

(export build-health-payload
        build-models-payload
        build-metrics-payload
        tiled-online-dataplane-metrics-hash
        metal-resident-dataplane-metrics-hash
        apply-fact-update-one!
        apply-server-fact-updates!
        epoch->producer-key
        record-ascent-admission-stats!
        ascent-scheduler-metrics
        AscentSchedulerTelemetryCollector.
        build-std-telemetry-prometheus-metrics
        register-ensemble-health-provider!
        register-decision-head-telemetry-provider!)

;; Ascent scheduler telemetry & health/decision-head provider hooks now live in
;; `:tao3k/kontinuum/server/wire/metrics-hooks` (re-exported above) so lower
;; planes never import `server/http-plane`.

;; Unified Prometheus text-exposition exporter aggregated via CLOS `policy-append`
;; across registered `Std.Telemetry` serving-plane collectors.
(def (build-std-telemetry-prometheus-metrics) => :list
  (append (telemetry-prometheus-lines AscentSchedulerTelemetryCollector.)
          (telemetry-prometheus-lines SubblockPrefixCacheCollector.)
          (telemetry-prometheus-lines EpistemicServingTelemetryCollector.)
          (telemetry-prometheus-lines SchedulerSteadyLaneTelemetryCollector.)
          (telemetry-prometheus-lines ComputePlaneExecutorTelemetryCollector.)
          (telemetry-prometheus-lines RuntimeProfileTelemetryCollector.)
          (telemetry-prometheus-lines OnlineProfileTunerTelemetryCollector.)
          (telemetry-prometheus-lines EffectHandlersTelemetryCollector.)
          (telemetry-prometheus-lines ServingRegimeTelemetryCollector.)
          (telemetry-prometheus-lines ServingEffectsTelemetryCollector.)
          (telemetry-prometheus-lines SpanKernelTelemetryCollector.)
          (telemetry-prometheus-lines MConeHoleMopTelemetryCollector.)
          (telemetry-prometheus-lines HoleDagEffectsTelemetryCollector.)
          (telemetry-prometheus-lines MConeHoleActorTelemetryCollector.)
          (telemetry-prometheus-lines BitPlaneFastWeightMopCollector.)
          (telemetry-prometheus-lines BitPlaneFastWeightEffectsCollector.)
          (telemetry-prometheus-lines BitPlaneFastWeightActorCollector.)
          (telemetry-prometheus-lines SubstrateActuatorCollector.)
          (telemetry-prometheus-lines ServingConvergenceActorCollector.)
          (telemetry-prometheus-lines ResidencyWaveGuardCollector.)
          (telemetry-prometheus-lines HttpEpistemicCascadeCollector.)
          (telemetry-prometheus-lines HttpJepaClusterIngressCollector.)
          (telemetry-prometheus-lines DeviceSpanActuatorCollector.)
          (telemetry-prometheus-lines ThinkTrapTelemetryCollector.)
          (telemetry-prometheus-lines ThoughtGraphServingCollector.)
          (telemetry-prometheus-lines ByzantineGossipServingCollector.)
          (telemetry-prometheus-lines MconeStratumTelemetryCollector.)
          (telemetry-prometheus-lines EpistemicBackboneTelemetryCollector.)
          (telemetry-prometheus-lines QuiescentCatalogSwapTelemetryCollector.)
          (telemetry-prometheus-lines JepaTelemetryCollector.)
          (begin (l0gw.l0-morphism-gateway-sync-telemetry-sink!)
                 (telemetry-prometheus-lines l0gw.L0MorphismGatewayTelemetryCollector.))))

(def (tiled-online-dataplane-metrics-hash)
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! h (symbol->string (car kv)) (cdr kv)))
      (c-kont-tiled-attn-telemetry-snapshot))
    h))

(def (metal-resident-dataplane-metrics-hash)
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (hash-put! h (symbol->string (car kv)) (cdr kv)))
      (c-kont-metal-resident-telemetry-snapshot))
    h))

(def (epoch->producer-key (ep :~ hash-table?) (kv-dtype-name : :string := ""))
  => :string
  (let* ((pd (json-get ep "producer_digest"))
         (base (if (hash-table? pd)
                 (string-append
                   (number->string (or (json-get pd "weights_id") 1)) ":"
                   (number->string (or (json-get pd "prefix_layer") 0)) ":"
                   (number->string (or (json-get pd "numeric_mode") 1)) ":"
                   (number->string (or (json-get pd "kv_layout") 16)))
                 "1:0:1:16")))
    (if (and (fx> (string-length kv-dtype-name) 0)
             (not (string=? kv-dtype-name "f16"))
             (not (string=? kv-dtype-name "f32")))
      (string-append base ":" kv-dtype-name)
      base)))

(def (weight-mem-mode->string (m : :fixnum))
  => :string
  (cond ((fx= m 1) "mmap_zero_copy")
        ((fx= m 2) "anonymous_q2t")
        ((fx= m 3) "q2t_mmap_zero_copy")
        (else "auto")))

(def (ssm-state-mode->string (m : :fixnum))
  => :string
  (cond ((fx= m 1) "f16")
        ((fx= m 2) "q8_0")
        (else "f32")))

(def (loaded-provider-plugin-names)
  => :list
  '())

(def (build-health-payload (st : server-state) (ep :~ hash-table?)
                           (sealed-ev-count : :fixnum) (causal-bypass-hits : :fixnum))
  (using (s st :- server-state)
    (let* ((rss-mb (quotient (host-process-rss-kb) 1024))
           (mmap-mb (quotient (c-kont-model-mmap-bytes s.model) (* 1024 1024)))
           (q2t-mmap-b (c-kont-engine-q2t-mmap-bytes s.engine))
           (q2t-mmap-mb (quotient q2t-mmap-b (* 1024 1024)))
           (mmap-res-mb (quotient (c-kont-engine-mmap-resident-kb s.engine) 1024))
           (true-unified-mb (+ rss-mb mmap-res-mb))
           (looped-zc-mb (quotient (c-kont-engine-looped-zero-copy-bytes s.engine) (* 1024 1024)))
           (est-total-mb (+ rss-mb (max mmap-mb q2t-mmap-mb))))
      (hash ("status" "ok")
            ("engine" "kontinuum")
            ("http_stack" "gerbil-std-net-http-server")
            ("backend" (c-kont-engine-backend-name s.engine))
            ("device" (c-kont-engine-device-name s.engine))
            ("dtype" (dtype-name (c-kont-model-weight-dtype s.model)))
            ("kv_dtype" (dtype-name (c-kont-model-kv-dtype s.model)))
            ("weight_mem_mode" (weight-mem-mode->string (c-kont-model-weight-mem-mode s.model)))
            ("rss_mb" rss-mb)
            ("mmap_file_mb" mmap-mb)
            ("mmap_resident_mb" mmap-res-mb)
            ("true_unified_mb" true-unified-mb)
            ("looped_zero_copy_mb" looped-zc-mb)
            ("q2t_mmap_bytes" q2t-mmap-b)
            ("q2t_mmap_mb" q2t-mmap-mb)
            ("est_total_ram_mb" est-total-mb)
            ("memory_governor" (memory-governor-metrics s))
            ("looped_prelude_core0_skips" (c-kont-batch-looped-prelude-skips s.bctx))
            ("ssm_decoupled" (= (c-kont-model-ssm-decoupled s.model) 1))
            ("ssm_state_mode" (ssm-state-mode->string (c-kont-model-ssm-state-mode s.model)))
            ("ssm_slot_bytes" (c-kont-model-ssm-pool-slot-bytes s.model))
            ("ssm_live_slots" (emmu-arena-ssm-live-slots s.arena))
            ("ssm_inplace_borrows" (emmu-arena-ssm-inplace-borrows))
            ("ssm_slots_capacity" (emmu-arena-ssm-capacity s.arena))
            ("arch" (c-kont-model-arch-name s.model))
            ("has_qk_norm" (= (c-kont-model-has-qk-norm s.model) 1))
            ("has_mtp_head" (= (model-has-mtp-head s.model) 1))
            ("self_spec" (self-spec-health-payload s.model))
            ("model_spec"
             (hash ("summary" (string-append (c-kont-model-arch-name s.model)
                                             "@" (dtype-name (c-kont-model-weight-dtype s.model))))
                   ("layer_ops" (c-kont-engine-active-plan-op-count s.engine))
                   ("topology_digest" (c-kont-engine-active-plan-digest s.engine))))
            ("model" s.model-name)
            ("continuous_batching" #t)
            ("max_batch" s.max-batch)
            ("max_seq_len" s.max-seq-len)
            ("zero_copy_cow" (= (c-kont-engine-zero-copy-arena s.engine) 1))
            ("linear_mode" s.linear-mode)
            ("linear_provider" s.linear-provider)
            ("provider_plugins" (loaded-provider-plugin-names))
            ("batch_invariant_0ulp" s.linear-0ulp?)
            ("external_linear_dispatches" (c-kont-linear-mps-dispatch-count))
            ("external_linear_fallbacks" (c-kont-linear-mps-fallback-count))
            ("ensemble_actor" (current-ensemble-health-payload))
            ("decision_head" (current-decision-head-telemetry-payload))
            ("epistemic_boot_barrier"
             (epistemic-health-summary (default-epistemic-bridge)))
            ("dynamic_config"
             (build-dynamic-config-health-summary))
            ("think_continuation_trap"
             (think-trap-metrics-hash))
            ("thought_graph_epistemic"
             (thought-graph-serving-telemetry-hash))
            ("byzantine_gossip_mesh"
             (byzantine-gossip-serving-telemetry-hash))
            ("mcone_stratum"
             (mcone-stratum-metrics-hash))
            ("structured_outputs_dfa" #t)
            ("openai_tool_calling_dfa" #t)
            ("streaming_tool_calls_sse" #t)
            ("parallel_tool_calls_dfa" #t)
            ("multi_choice_cow_fanout" #t)
            ("online_cut_solver" #t)
            ("ascent_plas_admission" #t)
            ("online_exec_plan" (online-solver-health-plan))
            ("runtime_profile" (runtime-profile-health-payload))
            ("online_profile_tuner" (online-profile-tuner-metrics))
            ("layer_slice_continuation" (layer-slice-continuation-metrics))
            ("actor_executor" (actor-exec-metrics))
            ("scheme_dag" (scheme-dag-health-payload s.engine))
            ("staged_kernels" (staged-kernels-health-payload))
            ("quiescent_tile_crucible" (server-quiescent-crucible-telemetry-hash))
            ("l0_morphism_gateway" (l0gw.l0-morphism-gateway-metrics-hash))
            ("virtual_prefix_cot_alignment" (cot-vpa-plane-metrics-hash))
            ("async_pipeline" (= (c-kont-engine-supports-async-pipeline s.engine) 1))
            ("c4_graph_kv" #t)
            ("agent_c4_shield" #t)
            ("continuation_vm" #t)
            ("rlvr_0ulp_rollout" #t)
            ("kv_scope_isolation" #t)
            ("kv_disk_enabled" (kv-disk-store-enabled?))
            ("plan_id" (c-kont-engine-active-plan-id s.engine))
            ("epoch_id" (json-get ep "epoch_id"))
            ("worker_healthy" (json-get ep "worker_healthy"))
            ("metal_pso_generation" (json-get ep "metal_pso_generation"))
            ("producer_digest" (json-get ep "producer_digest"))
            ("sealed_evidence_count" sealed-ev-count)
            ("causal_bypass_hits" causal-bypass-hits)))))

(def (build-models-payload (st : server-state))
  (using (s st :- server-state)
    (build-dynamic-models-payload s.model-name)))

(def (build-metrics-payload (st : server-state))
  (using (s st :- server-state)
    (let* ((gpu-act (c-kont-engine-gpu-active-ms-total s.engine))
           (gpu-uni (c-kont-engine-gpu-union-active-ms-total s.engine))
           (gpu-ovl (c-kont-engine-gpu-overlap-ms-total s.engine))
           (gpu-win (c-kont-engine-gpu-window-ms-total s.engine))
           (gpu-gap (c-kont-engine-gpu-gap-ms-total s.engine))
           (gpu-cov (if (> gpu-win 0.0) (* 100.0 (/ gpu-uni gpu-win)) 0.0)))
      (hash ("requests_served" (atomic-fxbox-ref s.reqs-served (memory-order acquire)))
            ("active_requests" (atomic-fxbox-ref s.active-reqs (memory-order acquire)))
            ("queued_requests" (atomic-fxbox-ref s.queued-reqs (memory-order acquire)))
            ("cancelled_requests" (atomic-fxbox-ref s.reqs-cancelled (memory-order acquire)))
            ("timed_out_requests" (atomic-fxbox-ref s.reqs-timed-out (memory-order acquire)))
            ("oom_rejected_requests" (atomic-fxbox-ref s.reqs-oom (memory-order acquire)))
            ("tokens_generated" (atomic-fxbox-ref s.toks-generated (memory-order acquire)))
            ("live_cow_slabs" (emmu-arena-live-blocks s.arena))
            ("peak_cow_slabs" (emmu-arena-peak-live-blocks s.arena))
            ("arena_blocks_capacity" s.arena-blocks)
            ("bytes_per_slab" s.bytes-per-block)
            ("kv_dtype" (dtype-name (c-kont-model-kv-dtype s.model)))
            ("hbm_live_bytes" (* (emmu-arena-live-blocks s.arena) s.bytes-per-block))
            ("hbm_peak_bytes" (* (emmu-arena-peak-live-blocks s.arena) s.bytes-per-block))
            ("kv_tiering" (kv-tiering-metrics s))
            ("kv_disk_tier" (kv-disk-store-metrics))
            ("cow_copy_blocks" (emmu-arena-cow-copy-blocks s.arena))
            ("cow_copy_bytes" (emmu-arena-cow-copy-bytes s.arena))
            ("radix_ttl_hits" (atomic-fxbox-ref s.ttl-hits (memory-order acquire)))
            ("radix_ttl_pins" (atomic-fxbox-ref s.ttl-pins (memory-order acquire)))
            ("global_spine_hits" (atomic-fxbox-ref s.global-spine-hits (memory-order acquire)))
            ("active_shared_spines" (hash-length s.spine-seqs))
            ("speculative_drafted_tokens" (atomic-fxbox-ref s.spec-drafted-t (memory-order acquire)))
            ("speculative_accepted_tokens" (atomic-fxbox-ref s.spec-accepted-t (memory-order acquire)))
            ("speculative_verify_passes" (atomic-fxbox-ref s.spec-passes-t (memory-order acquire)))
            ("speculative_tree_branch_hits" (atomic-fxbox-ref s.spec-tree-hits-t (memory-order acquire)))
            ("speculative_throttled_steps" (atomic-fxbox-ref s.spec-throttled-t (memory-order acquire)))
            ("coalesced_spec_waves" (coalesced-spec-waves-count))
            ("coalesced_spec_reqs" (coalesced-spec-reqs-count))
            ("fanout_spec_verify_waves" (fanout-spec-verify-waves-count))
            ("fanout_tokenize_waves" (fanout-tokenize-waves-count))
            ("fanout_c4_compile_waves" (fanout-c4-compile-waves-count))
            ("actor_executor" (actor-exec-metrics))
            ("online_profile_tuner" (online-profile-tuner-metrics))
            ("layer_slice_continuation" (layer-slice-continuation-metrics))
            ("mode_selector" (mode-selector-metrics))
            ("self_spec" (self-spec-metrics))
            ("spec_tree" (spec-tree-telemetry))
            ("draft_provider" (draft-provider-telemetry))
            ("dual_slot_pipeline" (dual-slot-pipeline-telemetry))
            ("pareto_kdt_governor" (pareto-kdt-governor-telemetry))
            ("moe_strata_cache" (moe-strata-telemetry s.model))
            ("continuation_registry"
             (let ((h (make-hash-table)))
               (for-each
                 (lambda (kv)
                   (let ((k (symbol->string (car kv)))
                         (v (cdr kv)))
                     (hash-put! h k (if (eq? v #f) -1 v))))
                 (registry-stats (default-continuation-registry)))
               h))
            ("lineage_draft_pool" (lineage-pool-metrics))
            ("subblock_prefix_cache" (subblock-prompt-cache-metrics))
            ("prefill_coalescer" (prefill-coalescer-metrics))
            ("dfa" (dfa-cache-metrics))
            ("multi_choice" (multi-choice-metrics))
            ("online_solver" (online-solver-metrics))
            ("scheme_dag" (scheme-dag-health-payload s.engine))
            ("staged_kernels" (staged-kernels-health-payload))
            ("ascent_scheduler" (ascent-scheduler-metrics))
            ("ascent_think_coprocessor" (ascent-think-coprocessor-telemetry))
            ("thinking_convergence" (thinking-convergence-plane-metrics-hash))
            ("decision_head" (current-decision-head-telemetry-payload))
            ("gpu_cmd_count" (c-kont-engine-gpu-cmd-count s.engine))
            ("gpu_active_ms_total" gpu-act)
            ("gpu_active_union_ms_total" gpu-uni)
            ("gpu_overlap_ms_total" gpu-ovl)
            ("gpu_window_ms_total" gpu-win)
            ("gpu_idle_gap_ms_total" gpu-gap)
            ("gpu_host_wait_ms_total" (c-kont-engine-gpu-host-wait-ms-total s.engine))
            ("gpu_cmd_time_coverage_pct" gpu-cov)
            ("gpu_utilization_pct" gpu-cov)
            ("lineage_gqa_batches" (c-kont-engine-lineage-gqa-batches s.engine))
            ("lineage_shared_slabs_saved" (c-kont-engine-lineage-slabs-saved s.engine))
            ("lineage_kv_bytes_saved" (c-kont-engine-lineage-kv-bytes-saved s.engine))
            ("fanout_post_pipeline" #t)
            ("linear_mode" s.linear-mode)
            ("linear_provider" s.linear-provider)
            ("external_linear_dispatches" (c-kont-linear-mps-dispatch-count))
            ("external_linear_fallbacks" (c-kont-linear-mps-fallback-count))
            ("io_wake_events" (atomic-fxbox-ref s.io-wake-events (memory-order acquire)))
            ("completion_direct_hits" (atomic-fxbox-ref s.completion-direct-hits (memory-order acquire)))
            ("zero_sleep_reclaims" (atomic-fxbox-ref s.zero-sleep-reclaims (memory-order acquire)))
            ("actor_rpc_calls" (atomic-fxbox-ref s.actor-rpc-calls (memory-order acquire)))
            ("actor_tree_runs" (atomic-fxbox-ref s.actor-tree-runs (memory-order acquire)))
            ("actor_branch_spawns" (atomic-fxbox-ref s.actor-branch-spawns (memory-order acquire)))
            ("semantic_bitset_guards" (atomic-fxbox-ref s.bitset-guards (memory-order acquire)))
            ("plan_repairs" (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
            ("sse_discarded_tokens" (atomic-fxbox-ref s.sse-discarded-t (memory-order acquire)))
            ("fact_mutations" (fact-store-mutation-count s.facts))
            ("selective_fact_invalidations" (fact-store-selective-invalidations s.facts))
            ("external_writes_committed" (fact-store-write-count s.facts))
            ("inflight_engine_slots" (c-kont-engine-inflight-slots s.engine))
            ("c4_graph_kv" (graph-kv-store-stats s.graph-kv))
            ("runtime_profile" (runtime-profile-metrics-payload))
            ("agent_shield" (agent-shield-metrics))
            ("continuation_vm" (continuation-vm-metrics))
            ("kv_scope" (kv-scope-metrics))
            ("weight_mem_mode" (weight-mem-mode->string (c-kont-model-weight-mem-mode s.model)))
            ("ssm_decoupled" (= (c-kont-model-ssm-decoupled s.model) 1))
            ("ssm_state_mode" (ssm-state-mode->string (c-kont-model-ssm-state-mode s.model)))
            ("ssm_slot_bytes" (c-kont-model-ssm-pool-slot-bytes s.model))
            ("ssm_live_slots" (emmu-arena-ssm-live-slots s.arena))
            ("ssm_inplace_borrows" (emmu-arena-ssm-inplace-borrows))
            ("ssm_slots_capacity" (emmu-arena-ssm-capacity s.arena))
            ("rss_kb" (host-process-rss-kb))
            ("rss_mb" (quotient (host-process-rss-kb) 1024))
            ("mmap_file_mb" (quotient (c-kont-model-mmap-bytes s.model) (* 1024 1024)))
            ("mmap_resident_mb" (quotient (c-kont-engine-mmap-resident-kb s.engine) 1024))
            ("true_unified_mb" (+ (quotient (host-process-rss-kb) 1024)
                                  (quotient (c-kont-engine-mmap-resident-kb s.engine) 1024)))
            ("looped_zero_copy_mb" (quotient (c-kont-engine-looped-zero-copy-bytes s.engine) (* 1024 1024)))
            ("memory_governor" (memory-governor-metrics s))
            ("credit_stock" (server-credit-metrics s))
            ("actor_ingress" (server-actor-ingress-metrics s))
            ("scheduler_steady_lane" (scheduler-steady-lane-metrics))
            ("sse_egress" (fanout-post-egress-metrics))
            ("q2t_mmap_bytes" (c-kont-engine-q2t-mmap-bytes s.engine))
            ("q2t_mmap_mb" (quotient (c-kont-engine-q2t-mmap-bytes s.engine) (* 1024 1024)))
            ("looped_prelude_core0_skips" (c-kont-batch-looped-prelude-skips s.bctx))
            ("est_total_ram_mb" (+ (quotient (host-process-rss-kb) 1024)
                                   (max (quotient (c-kont-model-mmap-bytes s.model) (* 1024 1024))
                                        (quotient (c-kont-engine-q2t-mmap-bytes s.engine) (* 1024 1024)))))
            ("peak_rss_kb" (host-process-peak-rss-kb))
            ("adr74_overclock" (current-overclock-telemetry-payload))
            ("epistemic_serving_convergence"
             (epistemic-metrics-payload (default-epistemic-bridge)))
            ("residency_wave_guard" (residency-wave-guard-metrics-hash))
            ("http_epistemic_cascade" (http-epistemic-cascade-telemetry-hash))
            ("jepa_cluster_ingress" (http-jepa-cluster-ingress-telemetry-hash))
            ("device_span_actuator" (device-span-actuator-telemetry-hash))
            ("think_trap" (think-trap-metrics-hash))
            ("thought_graph_epistemic" (thought-graph-serving-telemetry-hash))
            ("byzantine_gossip_mesh" (byzantine-gossip-serving-telemetry-hash))
            ("mcone_stratum" (mcone-stratum-metrics-hash))
            ("quiescent_tile_crucible" (server-quiescent-crucible-telemetry-hash))
            ("l0_morphism_gateway" (l0gw.l0-morphism-gateway-metrics-hash))
            ("virtual_prefix_cot_alignment" (cot-vpa-plane-metrics-hash))
            ("tiled_online_dataplane" (tiled-online-dataplane-metrics-hash))
            ("metal_resident_dataplane" (metal-resident-dataplane-metrics-hash))
            ("std_telemetry_prometheus_lines"
             (length (build-std-telemetry-prometheus-metrics)))))))

(def (apply-fact-update-one! (st : server-state) (obj :~ hash-table?))
  (using (s st :- server-state)
    (let* ((fid-raw (or (json-get obj "id") (json-get obj "subject_key")))
           (fid (cond ((string? fid-raw) fid-raw) ((integer? fid-raw) (number->string fid-raw)) (else #f)))
           (v-raw (json-get obj "valid"))
           (valid? (cond ((boolean? v-raw) v-raw) ((eq? (json-get obj "retract") #t) #f) (else #t)))
           (p-raw (json-get obj "price")) (price (and (real? p-raw) p-raw))
           (l-raw (json-get obj "label")) (label (and (string? l-raw) l-raw))
           (vt-raw (json-get obj "valid_time")) (vt (and (fixnum? vt-raw) vt-raw))
           (kt-raw (json-get obj "knowledge_time")) (kt (and (fixnum? kt-raw) kt-raw))
           (vdom-raw (json-get obj "valid_time_domain")) (vdom (and (string? vdom-raw) vdom-raw))
           (kdom-raw (json-get obj "knowledge_time_domain")) (kdom (and (string? kdom-raw) kdom-raw))
           (mod-raw (json-get obj "modality")) (mod (and (string? mod-raw) mod-raw))
           (sup-raw (json-get obj "supersedes")) (sup (and (string? sup-raw) sup-raw))
           (derivs-raw (json-get obj "derivations")) (derivs (and (list? derivs-raw) derivs-raw))
           (dfrom-raw (json-get obj "derived_from")) (dfrom (and (list? dfrom-raw) dfrom-raw))
           (auto-ab? (eq? (json-get obj "auto_abort_continuations") #t)))
      (and (string? fid) (fx> (string-length fid) 0)
           (let ((resp (fact-store-upsert! s.facts fid valid? price label vt kt vdom kdom mod sup derivs dfrom)))
             (when (hash-table? resp)
               (let ((ci (invalidate-continuations-from-fact-response!
                           (default-continuation-registry) fid resp valid? sup auto-ab?)))
                 (when ci
                   (hash-put! resp "continuation_invalidation" ci)))
               (epistemic-on-fact-mutation!
                 (default-epistemic-bridge) fid valid?)
               (unless valid?
                 (revoke-server-byzantine-gossip-epoch! #b1111 purge-bitset?: #t)))
             resp)))))

(def (apply-server-fact-updates! (st : server-state) (items : :list))
  => :list
  (using (s st :- server-state)
    (let ((applied '()))
      (for-each
        (lambda (it)
          (when (hash-table? it)
            (let ((res (apply-fact-update-one! s it)))
              (when res (set! applied (cons res applied))))))
        items)
      (when (pair? applied)
        (clear-lineage-pool!)
        (server-ingress-notify! st))
      (reverse applied))))
