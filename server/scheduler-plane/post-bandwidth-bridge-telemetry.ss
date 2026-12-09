;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-bridge-telemetry
;;; Feature:   Live `/health` readiness summary and `/metrics` JSON telemetry
;;;            aggregator for `post-bandwidth-live-bridge`, unifying serving
;;;            plane, nine-engine frontier governance (including Still-Slab MCDE
;;;            depth-exit), lock-safe VSync wave guard, probationary distiller,
;;;            world-drift, coherent lease, config fence, and tool-effect health.
;;;
;;; Strictly ZERO direct C/FFI imports.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa
        :tao3k/kontinuum/server/scheduler-plane/epistemic-frame-scheduler
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/epistemic-plane/vsync-wave-guard
        :tao3k/kontinuum/server/epistemic-plane/short-circuit-serving
        :tao3k/kontinuum/server/epistemic-plane/probationary-distiller
        :tao3k/kontinuum/reasoning/lineage/long-horizon-coordinator
        :tao3k/kontinuum/std/algorithms/long-horizon-resumable-branch-governor
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/std/algorithms/coherent-serving-lease-governor
        "post-bandwidth-slot-slab.ss"
        "post-bandwidth-bridge-state.ss")

(export
  post-bandwidth-health-summary
  post-bandwidth-live-metrics-payload)

;; Compact `/health` Boot Barrier & Epistemic Convergence readiness payload.
(def (post-bandwidth-health-summary (br : post-bandwidth-live-bridge))
  (let* ((sp (post-bandwidth-live-bridge-serving-plane br))
         (fg (post-bandwidth-live-bridge-frontier br))
         (lease (post-bandwidth-live-bridge-lease-slab br))
         (online? (and (not (post-bandwidth-bridge-closed? br))
                       (epistemic-serving-plane-online? sp)))
         (emmu-st (.call (epistemic-serving-plane-emmu sp) stats))
         (gen-p (assq 'hydrated-gen emmu-st)))
    (hash ("boot_barrier_online" online?)
          ("bridge_closed" (post-bandwidth-bridge-closed? br))
          ("unified_slabs_coherent" (post-bandwidth-bridge-unified-slabs? br))
          ("frontier_all_engines_safe" (frontier-governance-all-engines-safe? fg))
          ("short_circuit_enabled" (fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 1))
          ("slab_generation" (if gen-p (cdr gen-p) 0))
          ("http_short_circuit_hits" (%pb-total-http-hits br))
          ("l2_auto_promotions" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-auto-promotions br) (memory-order acquire)))
          ("l2_stale_epoch_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-stale-epoch-blocks br) (memory-order acquire)))
          ("dynamic_config_gen" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br) (memory-order acquire)))
          ("config_policy_epoch" (coherent-lease-policy-epoch lease))
          ("world_drift_epoch" (world-drift-epoch (post-bandwidth-live-bridge-world-drift br)))
          ("frontier_rewind_epoch" (frontier-rewind-epoch fg)))))

;; JSON-ready `/metrics` payload exported under `"post_bandwidth_convergence"`.
(def (post-bandwidth-live-metrics-payload (br : post-bandwidth-live-bridge))
  (let* ((ftel (epistemic-scheduler-telemetry (post-bandwidth-live-bridge-frame-sched br)))
         (fg   (post-bandwidth-live-bridge-frontier br))
         (gtel (frontier-governance-telemetry fg))
         (dtel (probationary-distiller-telemetry (post-bandwidth-live-bridge-distiller br)))
         (sp   (post-bandwidth-live-bridge-serving-plane br))
         (spm  (epistemic-serving-plane-metrics sp 1.0))
         (emst (.@ spm emmu-stats))
         (al   (lambda (a k d) (let ((p (assq k a))) (if p (cdr p) d))))
         (hhit (%pb-total-http-hits br))
         (ftot (al ftel 'total-requests 0)) (ftlb (al ftel 'tlb-hits 0))
         (fsl  (al ftel 'silent-pcore-hits 0)) (fcls (al ftel 'closed-set-hits 0))
         (fdr  (al ftel 'dram-bytes-avoided 0))
         (tot-req (fx+ ftot hhit))
         (tot-sil (fx+ (fx+ fsl ftlb) (fx+ fcls hhit)))
         (nsr-val (if (fx> tot-req 0) (fl/ (exact->inexact tot-sil) (exact->inexact tot-req)) (al ftel 'nsr 0.0)))
         (lh (post-bandwidth-live-bridge-long-horizon br)) (rr (post-bandwidth-live-bridge-resume-ring br))
         (bg (post-bandwidth-live-bridge-branch-gov br))   (wd (post-bandwidth-live-bridge-world-drift br))
         (el (post-bandwidth-live-bridge-effect-ledger br)) (hf (post-bandwidth-live-bridge-handoff-firewall br))
         (cf (post-bandwidth-live-bridge-config-fence br)) (lease (post-bandwidth-live-bridge-lease-slab br)))
    (let-values (((lh-ep lh-st lh-dr lh-by lh-m6 lh-m7 rr-dur rr-by bg-act bg-lk
                   wd-ep wd-dty wd-stl wd-blk wd-wst cl-pe cl-di cl-cs cl-cb
                   cl-cm cl-sn cl-hm cl-bb cl-sc cl-sr cl-sw cl-uw)
                  (with-bridge-lock (post-bandwidth-live-bridge-mu br)
                    (values (lh-coord-epoch lh) (lh-coord-total-steps lh) (lh-coord-peak-drift lh)
                            (lh-coord-peak-bytes lh) (lh-coord-m6-blocked lh) (lh-coord-m7-rejected lh)
                            (resume-ring-durable-milestones rr) (resume-ring-active-bytes rr)
                            (branch-gov-active-branches bg) (branch-gov-cross-branch-leaks bg)
                            (world-drift-epoch wd) (world-drift-dirty-mask wd) (world-drift-stale-commits wd)
                            (world-drift-blocked-stale wd) (world-drift-clean-cone-wasted wd)
                            (coherent-lease-policy-epoch lease) (coherent-lease-blocked-dirty-installs lease)
                            (coherent-lease-blocked-config-stale lease) (coherent-lease-blocked-constraints lease)
                            (coherent-lease-cold-miss-releases lease) (coherent-lease-stale-epoch-noops lease)
                            (coherent-lease-http-misses lease) (coherent-lease-boot-blocks lease)
                            (coherent-lease-slab-commits lease) (coherent-lease-slab-revocations lease)
                            (coherent-lease-spec-waves lease) (coherent-lease-unnecessary-wipes lease)))))
      (hash
        ("paradigm" "post_bandwidth_epistemic_convergence")
        ("bridge_closed" (post-bandwidth-bridge-closed? br))
        ("unified_slabs_coherent" (post-bandwidth-bridge-unified-slabs? br))
        ("epistemic_boot_barrier_online" (.@ spm online?))
        ("epistemic_slab_generation" (al emst 'hydrated-gen 0))
        ("short_circuit_enabled" (fx= (atomic-fxbox-ref (post-bandwidth-live-bridge-short-circuit-enabled-box br) (memory-order acquire)) 1))
        ("http_short_circuit_hits" hhit) ("http_short_circuit_misses" cl-hm) ("http_boot_barrier_blocks" cl-bb)
        ("l2_auto_promotions" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-auto-promotions br) (memory-order acquire)))
        ("l2_stale_epoch_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-l2-stale-epoch-blocks br) (memory-order acquire)))
        ("frontier_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-frontier-blocks-seen br) (memory-order acquire)))
        ("probation_k_threshold" (al dtel 'k-threshold 3)) ("probation_candidates" (al dtel 'candidates 0))
        ("probation_drift_resets" (al dtel 'drift-resets 0)) ("probation_cone_purges" (al dtel 'cone-purges 0))
        ("probation_auto_seals" (al dtel 'auto-seals 0))
        ("perm_dfa_mounted" (perm-byte-dfa? (epistemic-serving-plane-perm-dfa sp)))
        ("handoff_safe" (.@ spm handoff-safe?))
        ("dynamic_config_gen" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-gen-box br) (memory-order acquire)))
        ("dynamic_config_syncs" (atomic-fxbox-ref (post-bandwidth-live-bridge-dynamic-config-syncs br) (memory-order acquire)))
        ("active_slice_us" (atomic-fxbox-ref (post-bandwidth-live-bridge-active-slice-us-box br) (memory-order acquire)))
        ("slab_commits" cl-sc) ("slab_revocations" cl-sr) ("spec_tree_scratch_waves" cl-sw)
        ("scheduler_ticks" (atomic-fxbox-ref (post-bandwidth-live-bridge-scheduler-ticks br) (memory-order acquire)))
        ("fact_mutations_seen" (atomic-fxbox-ref (post-bandwidth-live-bridge-fact-mutations-seen br) (memory-order acquire)))
        ("dirty_cone_blocks" (atomic-fxbox-ref (post-bandwidth-live-bridge-dirty-blocks-seen br) (memory-order acquire)))
        ("active_silicon_island" (%island-code->name (atomic-fxbox-ref (post-bandwidth-live-bridge-last-island-code br) (memory-order acquire))))
        ("thermal_cap_mw" (post-bandwidth-live-bridge-thermal-cap-mw br))
        ("nsr" nsr-val) ("vcv_bits_per_sec" (fl+ (al ftel 'vcv-bits-per-sec 0.0) (.@ spm vcv-bits-per-sec)))
        ("ui_headroom_us" (al ftel 'ui-headroom-us 8333))
        ("dram_bytes_avoided" (fx+ fdr (fx* hhit +pb-default-est-weight-bytes+)))
        ("total_requests" tot-req) ("pcore_bypass" fsl) ("tlb_hits" (fx+ ftlb hhit))
        ("closed_set_hits" fcls) ("l3_gpu_fallbacks" (al ftel 'l3-gpu-fallbacks 0))
        ("slc_within_ceiling" (al ftel 'slc-within-ceiling #t))
        ("waves_committed" (al gtel 'waves-committed 0)) ("cones_rewound" (al gtel 'cones-rewound 0))
        ("motifs_refuted" (al gtel 'motifs-refuted 0)) ("unsat_core_size" (al gtel 'unsat-core-size 0))
        ("frontier_all_engines_safe" (frontier-governance-all-engines-safe? fg))
        ("frontier_rewind_epoch" (frontier-rewind-epoch fg))
        ("frontier_godelian_epoch" (frontier-godelian-epoch fg))
        ("frontier_mcde_profile_epoch" (frontier-mcde-profile-epoch fg))
        ("frontier_mcde_early_exits" (al gtel 'mcde-early-exits 0))
        ("frontier_mcde_saved_layers" (al gtel 'mcde-saved-layers 0))
        ("frontier_mcde_saved_bytes" (al gtel 'mcde-saved-bytes 0))
        ("frontier_mcde_saved_us" (al gtel 'mcde-saved-us 0))
        ("frontier_depth_exit_blocks" (al gtel 'depth-exit-blocks 0))
        ("frontier_silicon_executions" (al gtel 'silicon-executed 0))
        ("frontier_residual_admits" (al gtel 'residuals-admitted 0))
        ("vsync_ui_headroom_us" (vsync-pre-wave-ui-headroom-us (default-vsync-pre-wave-guard)))
        ("vsync_closed" (vsync-pre-wave-closed? (default-vsync-pre-wave-guard)))
        ("long_horizon_epoch" lh-ep) ("long_horizon_steps" lh-st) ("long_horizon_peak_drift" lh-dr)
        ("long_horizon_peak_bytes" lh-by) ("defect_m6_blocked" lh-m6) ("defect_m7_rejected" lh-m7)
        ("resumable_milestones" rr-dur) ("resumable_active_bytes" rr-by)
        ("spec_branches_active" bg-act) ("defect_m8_cross_branch_leaks" bg-lk)
        ("world_drift_epoch" wd-ep) ("world_drift_dirty_mask" wd-dty)
        ("defect_m9_stale_commits" wd-stl) ("defect_m9_blocked_stale" wd-blk)
        ("defect_m9_clean_cone_wasted" wd-wst)
        ("effect_ledger_safe" (and (.@ spm effect-ledger-safe?) (tool-effect-ledger-safe? el)))
        ("handoff_firewall_safe" (causal-handoff-safe? hf))
        ("config_fence_safe" (turn-config-fence-safe? cf))
        ("config_live_gen" (turn-config-fence-live-gen cf))
        ("config_gdn_soft_limit" (turn-config-fence-soft-limit cf))
        ("config_gdn_draining_pinned" (turn-config-fence-draining-pinned-count cf))
        ("config_policy_epoch" cl-pe) ("blocked_dirty_installs" cl-di) ("blocked_config_stale" cl-cs)
        ("blocked_constraint_mismatches" cl-cb) ("cold_miss_branch_releases" cl-cm)
        ("stale_epoch_branch_noops" cl-sn) ("unnecessary_config_wipes" cl-uw)
        ("slot_slab_zombie_blocks" (pb-slot-slab-zombie-blocks (post-bandwidth-live-bridge-slot-slab br)))
        ("slot_slab_seqlock_retries" (pb-slot-slab-seqlock-retries (post-bandwidth-live-bridge-slot-slab br)))
        ("coherent_lease_safe" (coherent-lease-safe? lease))))))
