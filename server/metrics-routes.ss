;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-level server route payload and governance helpers: `/health`,
;;; `/v1/models`, `/metrics` response builders, bi-temporal fact-update
;;; dispatch, and ProducerDigest epoch-key formatting.

(import :std/sync/atomic
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/fact-store
        :tao3k/kontinuum/server/trust-governance
        :tao3k/kontinuum/server/marlin-dispatch
        :tao3k/kontinuum/server/evolution-dispatch
        :tao3k/kontinuum/server/graph-frontier
        :tao3k/kontinuum/server/convergent-trunk
        :tao3k/kontinuum/server/fleet-orchestrator
        :tao3k/kontinuum/server/security-gates
        :tao3k/kontinuum/server/epistemic-consolidation
        :tao3k/kontinuum/server/context-assembly
        :tao3k/kontinuum/server/graph-kv-serve
        :tao3k/kontinuum/server/serve-types
        :tao3k/kontinuum/server/kv-tiering
        :tao3k/kontinuum/server/spec-pipeline
        :tao3k/kontinuum/server/mode-selector
        :tao3k/kontinuum/server/spec-batch
        :tao3k/kontinuum/server/prefill-coalescer
        :tao3k/kontinuum/server/dfa-tools
        :tao3k/kontinuum/server/online-cut-policy)

(export build-health-payload
        build-models-payload
        build-metrics-payload
        apply-server-fact-updates!
        epoch->producer-key
        record-ascent-admission-stats!
        ascent-scheduler-metrics)

(def %ascent-plas-reorders (make-atomic-fxbox 0))
(def %ascent-sla-urgent-admits (make-atomic-fxbox 0))
(def %ascent-admission-passes (make-atomic-fxbox 0))

(def (record-ascent-admission-stats! (reordered : :fixnum) (urgent : :fixnum))
  => :void
  (atomic-fxbox-fetch-add! %ascent-admission-passes 1 (memory-order relaxed))
  (when (fx> reordered 0)
    (atomic-fxbox-fetch-add! %ascent-plas-reorders reordered (memory-order relaxed)))
  (when (fx> urgent 0)
    (atomic-fxbox-fetch-add! %ascent-sla-urgent-admits urgent (memory-order relaxed)))
  (void))

(def (ascent-scheduler-metrics)
  (hash ("policy" "plas_sla_aging")
        ("admission_passes" (atomic-fxbox-ref %ascent-admission-passes (memory-order acquire)))
        ("plas_reorders" (atomic-fxbox-ref %ascent-plas-reorders (memory-order acquire)))
        ("sla_urgent_admissions" (atomic-fxbox-ref %ascent-sla-urgent-admits (memory-order acquire)))))

(def (epoch->producer-key (ep :~ hash-table?))
  => :string
  (let ((pd (json-get ep "producer_digest")))
    (if (hash-table? pd)
      (string-append
        (number->string (or (json-get pd "weights_id") 1)) ":"
        (number->string (or (json-get pd "prefix_layer") 0)) ":"
        (number->string (or (json-get pd "numeric_mode") 1)) ":"
        (number->string (or (json-get pd "kv_layout") 16)))
      "1:0:1:16")))

(def (build-health-payload (st : server-state) (ep :~ hash-table?)
                           (sealed-ev-count : :fixnum) (causal-bypass-hits : :fixnum))
  (using (s st :- server-state)
    (hash ("status" "ok")
          ("engine" "kontinuum")
          ("http_stack" "gerbil-std-net-http-server")
          ("backend" (c-kont-engine-backend-name s.engine))
          ("device" (c-kont-engine-device-name s.engine))
          ("dtype" (c-kont-dtype-name (c-kont-model-weight-dtype s.model)))
          ("arch" (c-kont-model-arch-name s.model))
          ("has_qk_norm" (= (c-kont-model-has-qk-norm s.model) 1))
          ("model" s.model-name)
          ("continuous_batching" #t)
          ("max_batch" s.max-batch)
          ("max_seq_len" s.max-seq-len)
          ("zero_copy_cow" (= (c-kont-engine-zero-copy-arena s.engine) 1))
          ("batch_invariant_0ulp" #t)
          ("structured_outputs_dfa" #t)
          ("openai_tool_calling_dfa" #t)
          ("streaming_tool_calls_sse" #t)
          ("parallel_tool_calls_dfa" #t)
          ("online_cut_solver" #t)
          ("ascent_plas_admission" #t)
          ("online_exec_plan" (online-solver-health-plan))
          ("async_pipeline" (= (c-kont-engine-supports-async-pipeline s.engine) 1))
          ("c4_graph_kv" #t)
          ("trust_lattice_kv_isolation" #t)
          ("marlin_graph_engine_handoff" #t)
          ("closed_loop_self_evolution" #t)
          ("post_react_graph_control_plane" #t)
          ("convergent_context_trunk" #t)
          ("multi_actor_fleet_orchestrator" #t)
          ("governed_context_assembly" #t)
          ("security_gates_memory_bank" #t)
          ("epistemic_consolidation_replay" #t)
          ("plan_id" (c-kont-engine-active-plan-id s.engine))
          ("epoch_id" (json-get ep "epoch_id"))
          ("worker_healthy" (json-get ep "worker_healthy"))
          ("metal_pso_generation" (json-get ep "metal_pso_generation"))
          ("producer_digest" (json-get ep "producer_digest"))
          ("sealed_evidence_count" sealed-ev-count)
          ("causal_bypass_hits" causal-bypass-hits))))

(def (build-models-payload (st : server-state))
  (using (s st :- server-state)
    (hash ("object" "list")
          ("data" (list (hash ("id" s.model-name)
                              ("object" "model")
                              ("owned_by" "kontinuum")))))))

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
            ("live_cow_slabs" (c-kont-arena-live-blocks s.arena))
            ("peak_cow_slabs" (c-kont-arena-peak-live-blocks s.arena))
            ("arena_blocks_capacity" s.arena-blocks)
            ("bytes_per_slab" s.bytes-per-block)
            ("hbm_live_bytes" (* (c-kont-arena-live-blocks s.arena) s.bytes-per-block))
            ("hbm_peak_bytes" (* (c-kont-arena-peak-live-blocks s.arena) s.bytes-per-block))
            ("kv_tiering" (kv-tiering-metrics s))
            ("cow_copy_blocks" (c-kont-arena-cow-copy-blocks s.arena))
            ("cow_copy_bytes" (c-kont-arena-cow-copy-bytes s.arena))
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
            ("mode_selector" (mode-selector-metrics))
            ("lineage_draft_pool" (lineage-pool-metrics))
            ("prefill_coalescer" (prefill-coalescer-metrics))
            ("dfa" (dfa-cache-metrics))
            ("online_solver" (online-solver-metrics))
            ("ascent_scheduler" (ascent-scheduler-metrics))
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
            ("smp_post_pipeline" #t)
            ("semantic_bitset_guards" (atomic-fxbox-ref s.bitset-guards (memory-order acquire)))
            ("plan_repairs" (atomic-fxbox-ref s.plan-repairs (memory-order acquire)))
            ("sse_discarded_tokens" (atomic-fxbox-ref s.sse-discarded-t (memory-order acquire)))
            ("fact_mutations" (fact-store-mutation-count s.facts))
            ("selective_fact_invalidations" (fact-store-selective-invalidations s.facts))
            ("external_writes_committed" (fact-store-write-count s.facts))
            ("inflight_engine_slots" (c-kont-engine-inflight-slots s.engine))
            ("c4_graph_kv" (graph-kv-store-stats s.graph-kv))
            ("trust_governance" (trust-governance-metrics))
            ("marlin_dispatch" (marlin-dispatch-metrics))
            ("self_evolution" (self-evolution-metrics))
            ("graph_frontier" (graph-frontier-metrics))
            ("convergent_trunk" (convergent-trunk-metrics))
            ("fleet_orchestrator" (fleet-orchestrator-metrics))
            ("context_assembly" (context-assembly-metrics))
            ("security_gates" (security-gates-metrics))
            ("epistemic_consolidation" (epistemic-consolidation-metrics))
            ("rss_kb" (c-kont-process-rss-kb))
            ("peak_rss_kb" (c-kont-process-peak-rss-kb))))))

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
           (dfrom-raw (json-get obj "derived_from")) (dfrom (and (list? dfrom-raw) dfrom-raw)))
      (and (string? fid) (fx> (string-length fid) 0)
           (fact-store-upsert! s.facts fid valid? price label vt kt vdom kdom mod sup derivs dfrom)))))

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
        (mutex-lock! s.q-mutex)
        (condition-variable-signal! s.q-cv)
        (mutex-unlock! s.q-mutex))
      (reverse applied))))
