;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Residency Domain Module: ADR-0074 Overclock & Self-Evolution
;;; Observability Telemetry + Adaptive 3-Tier Transport Selector
;;; (`runtime/residency/overclock-telemetry.ss`, ).
;;;
;;; Pure domain module (ZERO `server/` imports):
;;;   - Exposes CBMC-verified 3-tier federated expert transport selection
;;;     (`same-host-shm` > `cross-host-raw-slab` > `local-nvme-mmap`, Lean Thm 23).
;;;   - Lock-free provider registration powering `/metrics` JSON & Prometheus text
;;;     exposition for the Open Multi-Cadence Self-Evolution Control Loop (Lean Thm 24).

(import (only-in :tao3k/kontinuum/std/contracts/overclock-telemetry-capability
                 make-overclock-telemetry-capability
                 register-overclock-telemetry-capability!
                 unregister-overclock-telemetry-capability!
                 invoke-overclock-telemetry-snapshot-cap!)
        :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime)

(export select-expert-transport
        register-overclock-telemetry-provider!
        current-overclock-telemetry-payload
        render-overclock-prometheus-text)

;; Tier-1 POO CLOS-MOP atomic telemetry capability (`OverclockTelemetryCap.`).

;; CBMC-verified 3-tier adaptive transport selector (Lean 4 Theorem 23):
;; Returns `'same-host-shm`, `'cross-host-raw-slab`, or `'local-nvme-mmap`.
(def (select-expert-transport (same-host-shm-ok? : :boolean)
                              (shm-cost-ns : :integer)
                              (cross-host-roi-ok? : :boolean)
                              (net-cost-ns : :integer)
                              (nvme-cost-ns : :integer))
  => :symbol
  (let ((code (:- (lazy-cluster-select-transport
                    (if same-host-shm-ok? 1 0) (max 0 shm-cost-ns)
                    (if cross-host-roi-ok? 1 0) (max 0 net-cost-ns)
                    (max 0 nvme-cost-ns))
                  :fixnum)))
    (cond
     ((fx= code 1) 'same-host-shm)
     ((fx= code 2) 'cross-host-raw-slab)
     (else 'local-nvme-mmap))))

(def (register-overclock-telemetry-provider! fn) => :void
  (if (procedure? fn)
    (register-overclock-telemetry-capability!
      (make-overclock-telemetry-capability 'residency-overclock-telemetry fn))
    (unregister-overclock-telemetry-capability!))
  (void))

(def (%default-overclock-telemetry-disabled)
  (hash ("enabled" #f)))

(def (current-overclock-telemetry-payload)
  (invoke-overclock-telemetry-snapshot-cap! %default-overclock-telemetry-disabled))

(def (%hnum h k (defv 0))
  (let ((v (and (hash-table? h) (hash-get h k))))
    (if (number? v) v defv)))

(def (%vpt-stages-sum stgs key)
  (if (not (hash-table? stgs))
    0
    (let lp ((ks (hash-keys stgs)) (acc 0))
      (if (null? ks)
        acc
        (let ((v (hash-get stgs (car ks))))
          (if (and (hash-table? v) (hash-key? v "migrations_total"))
            (lp (cdr ks) (+ acc (%hnum v key)))
            (lp (cdr ks) acc)))))))

;; Render Prometheus exposition text from any overclock/evolution telemetry hash.
(def (render-overclock-prometheus-text (snap :~ hash-table?)) => :string
  (let* ((evo   (hash-get snap "self_evolution"))
         (adp   (and (hash-table? evo) (hash-get evo "adaptive_cadence")))
         (regm  (and (hash-table? evo) (hash-get evo "regime_memory")))
         (acts  (hash-get snap "lane_actuators"))
         (kv-a  (and (hash-table? acts) (hash-get acts "kv-paged")))
         (rx-a  (and (hash-table? acts) (hash-get acts "cow-prefix")))
         (sp-a  (and (hash-table? acts) (hash-get acts "spec-tree")))
         (la-a  (and (hash-table? acts) (hash-get acts "lookahead-ring")))
         (amx-a (and (hash-table? acts) (hash-get acts "amx-pretrans")))
         (emv-a (and (hash-table? acts) (hash-get acts "emmu-vm")))
         (stgs  (hash-get snap "stages"))
         (dlt   (hash-get snap "delta_strata"))
         (fed   (hash-get snap "federated_gossip"))
         (lines (list
                  (string-append "kontinuum_overclock_usable_bytes "
                                 (number->string (%hnum snap "usable_bytes")))
                  (string-append "kontinuum_overclock_floor_bytes "
                                 (number->string (%hnum snap "floor_bytes")))
                  (string-append "kontinuum_overclock_host_safe_headroom_bytes "
                                 (number->string (%hnum snap "host_safe_headroom")))
                  (string-append "kontinuum_overclock_cluster_safe_headroom_bytes "
                                 (number->string (%hnum snap "cluster_safe_headroom")))
                  (string-append "kontinuum_overclock_tier1_hot_pool_bytes "
                                 (number->string (%hnum snap "hot_pool_bytes")))
                  (string-append "kontinuum_overclock_tier1_dispatch_hits_total "
                                 (number->string (%hnum snap "hot_pool_dispatch_hits")))
                  (string-append "kontinuum_overclock_c11_cooldown_epochs "
                                 (number->string (%hnum snap "c11_cooldown_epochs")))
                  (string-append "kontinuum_self_evolution_generation "
                                 (number->string (%hnum evo "generation")))
                  (string-append "kontinuum_self_evolution_promotions_total "
                                 (number->string (%hnum evo "promotions")))
                  (string-append "kontinuum_self_evolution_rollbacks_total "
                                 (number->string (%hnum evo "rollbacks")))
                  (string-append "kontinuum_self_evolution_rejected_unsafe_total "
                                 (number->string (%hnum evo "rejected_unsafe")))
                  (string-append "kontinuum_self_evolution_active_taboo_count "
                                 (number->string (%hnum evo "active_taboo_count")))
                  (string-append "kontinuum_self_evolution_learned_strategies "
                                 (number->string (%hnum evo "learned_strategies_count")))
                  (string-append "kontinuum_self_evolution_adaptive_period_waves "
                                 (number->string (%hnum adp "current_period")))
                  (string-append "kontinuum_self_evolution_steady_streak "
                                 (number->string (%hnum adp "steady_streak")))
                  (string-append "kontinuum_self_evolution_regime_champions_count "
                                 (number->string (%hnum regm "champions_count")))
                  (string-append "kontinuum_self_evolution_regime_recalls_total "
                                 (number->string (%hnum regm "recalls_total")))
                  (string-append "kontinuum_self_evolution_regime_invalidations_total "
                                 (number->string (%hnum regm "invalidations_total")))
                  (string-append "kontinuum_self_evolution_regime_federated_seeds_total "
                                 (number->string (%hnum regm "federated_seeds_total")))
                  (string-append "kontinuum_self_evolution_regime_federated_suppressions_total "
                                 (number->string (%hnum regm "federated_suppressions_total")))
                  (string-append "kontinuum_self_evolution_regime_antiflap_blocks_total "
                                 (number->string (%hnum regm "antiflap_blocks_total")))
                  (string-append "kontinuum_self_evolution_regime_proactive_prestages_total "
                                 (number->string (%hnum regm "proactive_prestages_total")))
                  (string-append "kontinuum_self_evolution_regime_prestage_hits_total "
                                 (number->string (%hnum regm "prestage_hits_total")))
                  (string-append "kontinuum_self_evolution_regime_prestage_misses_total "
                                 (number->string (%hnum regm "prestage_misses_total")))
                  (string-append "kontinuum_self_evolution_regime_prestage_alpha_x100 "
                                 (number->string (%hnum regm "effective_prestage_alpha_x100")))
                  (string-append "kontinuum_self_evolution_regime_shadow_probes_total "
                                 (number->string (%hnum regm "shadow_probes_total")))
                  (string-append "kontinuum_self_evolution_regime_federated_tx_seeds_total "
                                 (number->string (%hnum regm "federated_tx_seeds_total")))
                  (string-append "kontinuum_self_evolution_regime_markov_order2_hits_total "
                                 (number->string (%hnum regm "markov_order2_hits_total")))
                  (string-append "kontinuum_self_evolution_regime_fed_tx_sybil_blocks_total "
                                 (number->string (%hnum regm "fed_tx_sybil_blocks_total")))
                  (string-append "kontinuum_self_evolution_regime_fed_conflict_blocks_total "
                                 (number->string (%hnum regm "fed_conflict_blocks_total")))
                  (string-append "kontinuum_self_evolution_regime_fed_shield_thaws_total "
                                 (number->string (%hnum regm "fed_shield_thaws_total")))
                  (string-append "kontinuum_self_evolution_regime_drifting_rows_count "
                                 (number->string (%hnum regm "drifting_rows_count")))
                  (string-append "kontinuum_self_evolution_regime_drift_ttl_expirations_total "
                                 (number->string (%hnum regm "drift_ttl_expirations_total")))
                  (string-append "kontinuum_self_evolution_regime_tx1_rows_count "
                                 (number->string (%hnum regm "tx1_rows_count")))
                  (string-append "kontinuum_self_evolution_regime_tx1_evictions_total "
                                 (number->string (%hnum regm "tx1_evictions_total")))
                  (string-append "kontinuum_self_evolution_regime_tx2_rows_count "
                                 (number->string (%hnum regm "tx2_rows_count")))
                  (string-append "kontinuum_self_evolution_regime_tx2_evictions_total "
                                 (number->string (%hnum regm "tx2_evictions_total")))
                  (string-append "kontinuum_self_evolution_regime_champion_evictions_total "
                                 (number->string (%hnum regm "champion_evictions_total")))
                  (string-append "kontinuum_lane_kv_dram_cap_blocks "
                                 (number->string (%hnum kv-a "dram_cap_blocks")))
                  (string-append "kontinuum_lane_kv_dram_live_blocks "
                                 (number->string (%hnum kv-a "dram_live_blocks")))
                  (string-append "kontinuum_lane_cow_radix_target_entries "
                                 (number->string (%hnum rx-a "target_entries")))
                  (string-append "kontinuum_lane_cow_radix_evicted_total "
                                 (number->string (%hnum rx-a "evicted_total")))
                  (string-append "kontinuum_lane_spec_window_cap "
                                 (number->string (%hnum sp-a "spec_window_cap")))
                  (string-append "kontinuum_lane_lookahead_prefetch_slabs_cap "
                                 (number->string (%hnum la-a "prefetch_slabs_cap")))
                  (string-append "kontinuum_lane_amx_prefill_chunk_cap "
                                 (number->string (%hnum amx-a "prefill_chunk_cap")))
                  (string-append "kontinuum_lane_emmu_vm_target_budget_bytes "
                                 (number->string (%hnum emv-a "target_budget_bytes")))
                  (string-append "kontinuum_lane_emmu_vm_adaptive_stratum_min_bps "
                                 (number->string (%hnum emv-a "adaptive_stratum_min_bps")))
                  (string-append "kontinuum_vpt_pressure_migrations_total "
                                 (number->string (%vpt-stages-sum stgs "migrations_total")))
                  (string-append "kontinuum_vpt_pressure_demotions_to_compact_total "
                                 (number->string (%vpt-stages-sum stgs "demotions_to_compact_total")))
                  (string-append "kontinuum_vpt_pressure_promotions_to_hot_total "
                                 (number->string (%vpt-stages-sum stgs "promotions_to_hot_total")))
                  (string-append "kontinuum_vpt_pressure_pinned_protected_total "
                                 (number->string (%vpt-stages-sum stgs "pinned_protected_total")))
                  (string-append "kontinuum_vpt_pressure_hysteresis_blocks_total "
                                 (number->string (%vpt-stages-sum stgs "hysteresis_blocks_total")))
                  (string-append "kontinuum_vpt_pressure_cooldown_blocks_total "
                                 (number->string (%vpt-stages-sum stgs "cooldown_blocks_total")))
                  (string-append "kontinuum_delta_strata_active_bank "
                                 (number->string (%hnum dlt "active_bank")))
                  (string-append "kontinuum_delta_strata_active_count "
                                 (number->string (%hnum dlt "active_deltas")))
                  (string-append "kontinuum_delta_strata_retired_pending "
                                 (number->string (%hnum dlt "retired_pending")))
                  (string-append "kontinuum_delta_strata_reclaimed_total "
                                 (number->string (%hnum dlt "reclaimed_total")))
                  (string-append "kontinuum_delta_strata_rejected_total "
                                 (number->string (+ (%hnum dlt "rejected_norm_total")
                                                    (%hnum dlt "rejected_tenant_total")
                                                    (%hnum dlt "rejected_qsbr_total"))))
                  (string-append "kontinuum_federated_gossip_published_total "
                                 (number->string (%hnum fed "published_count")))
                  (string-append "kontinuum_cadence_stage_count "
                                 (number->string (%hnum snap "stage_count"))))))
    (let lp ((xs lines) (acc ""))
      (if (null? xs)
        acc
        (lp (cdr xs) (string-append acc (car xs) "\n"))))))
