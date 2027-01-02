;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-JSON In-Process C-ABI Differential Equivalence Gate
;;; (`dev/verify-lean-scheme-equivalence.ss`).
;;;
;;; Loads Lake-compiled `libKontinuumProofs_DomainEquivalenceOracle.{dylib,so}`
;;; directly into the Gambit Scheme VM via `dlopen`/`dlsym`, initializes the
;;; Lean 4 module once, and verifies 1-to-1 bit-exact input/output equality
;;; between compiled `@[export kont_eq_*]` Lean theorem functions and the live
;;; compiled Gerbil Scheme implementations across 10,000 randomized + boundary
;;; inputs per law (`100,000` direct C-ABI checks, `0` JSON marshaling, `0` drift).

(import (only-in :clan/poo/object .cc)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/device-program-waves wf.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/coexistent-spacetime-policy csp.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/std/lease/host-os-probe host-os-probe-cache-action)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/latent-depth-loop/interface ldl.)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.)
        (only-in :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
                 dag-desc-compute-digest-fields)
        (only-in :tao3k/kontinuum/compiler/graph-ir/dag-lowerer
                 scheme-dag-digest-fnv64
                 +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+)
        (prefix-in :tao3k/kontinuum/models/mtl-graph/features/mcone/interface mc.))

(export main verify-all-lean-scheme-equivalences!)

(declare (block) (standard-bindings) (extended-bindings))

(extern %oracle-load!
        %lean-resync-action
        %lean-adaptive-root-width
        %lean-neural-horizon-depth
        %lean-adaptive-scratch-width
        %lean-ewma-update-bps
        %lean-calibrator-regime
        %lean-sc3-union-cap
        %lean-quotient-prefix-accept
        %lean-coexistent-budget-and-quantum
        %lean-latent-bellman-verdict
        %lean-sgpt-fault-dispatch-mode
        %lean-cot-turn-compaction-plan
        %lean-plasticity-commit-gate
        %lean-l0-morphism-admissible
        %lean-b3-slab-admitted
        %lean-b3-takeover-select
        %lean-b3-replay-plan
        %lean-b1-cartridge-verdict
        %lean-targeted-margin-mode
        %lean-cross-vocab-seq-step
        %lean-cross-vocab-seq-verdict
        %lean-federated-l0-promotion
        %lean-template-prefix-align
        %lean-b3-cutset-cadence
        %lean-b3-lease-retry
        %lean-live-fed-boot
        %lean-cold-expert-trim
        %lean-daemon-tier1-admit
        %lean-b3-cadence-healthy
        %lean-contention-backoff-budget
        %lean-cold-trim-dispatch-mode
        %lean-cold-stride-selected-count
        %lean-delimited-gw-pre-gpu-route
        %lean-dag-desc-digest-admitted
        %lean-wtc-probe-admission
        %lean-wtc-trim-snapshot-accept
        %lean-wtc-b3-cadence-step
        %lean-lumi-rss-plan-pack
        %lean-lumi-slab-replace
        %lean-lumi-shannon-utility
        %lean-host-probe-action
        %lean-oeh-adaptive-envelope-pack
        %lean-oeh-ontology-action
        %lean-oeh-continuous-hotreload
        %lean-oeh-overlap-pack
        %lean-sso-split-surge
        %lean-sso-lumi-defer
        %lean-sso-session-lease
        %lean-sso-wave-union
        %lean-srm-surge-mtp-turn
        %lean-srm-dynamic-mtp-slot
        %lean-srm-surge-replace
        %lean-srm-t2-surge-blit
        %lean-esd-dflash-load
        %lean-esd-fused-1cb
        %lean-esd-dflash-fastpath
        %lean-esd-mtp-rollout-cap
        %lean-esd-mtp-preserve-ewma
        %lean-esd-surge-ws-target
        %lean-swu-spec-floor
        %lean-swu-union-cap
        %lean-swu-lmhead-fuse
        %lean-swu-concurrent-dag
        %lean-swu-midturn-blit
        %lean-swu-ws-target
        %lean-swu-cert-next
        %lean-eqd-dual-tier-part
        %lean-eqd-tagged-addr
        %lean-eqd-midturn-blit
        %lean-eqd-retained-resize
        %lean-eqd-span-cert
        %lean-eqd-spec-ucap
        %lean-eqd-root-fl
        %lean-aqs-waterfill-part
        %lean-aqs-t1-spill
        %lean-aqs-t1-promote-src
        %lean-aqs-pruner-feed
        %lean-aqs-dflash-miss
        %lean-aqs-half2-off
        %lean-aqs-split-q2-kib
        %lean-aqs-split-bit63
        %lean-rdq-tier-part
        %lean-rdq-h2-off
        %lean-rdq-q3-kib
        %lean-rdq-tag-ok
        %lean-rdq-mrow-ld
        %lean-rdq-gdn-ok
        %lean-rdq-anc-ok
        %lean-rdq-ref-ok
        %lean-rdq-rep-bud
        %lean-ttp-pyr-bud
        %lean-ttp-tri-part
        %lean-ttp-row0-fl
        %lean-ttp-mode-a
        %lean-ttp-ucap
        %lean-ttp-mma-ok
        %lean-ttp-mma-rd
        %lean-ttp-df-att
        %lean-ttp-sl-pw
        %lean-zpr-pruner-mbits
        %lean-zpr-resident-df
        %lean-zpr-tau16-obs
        %lean-zpr-wide-probe
        %lean-zpr-init-tau16
        %lean-acp-union-cap-pct
        %lean-acp-resident-spec-fl
        %lean-acp-tau-stable
        %lean-acp-sunk-b2
        %lean-pcs-t1-q3-swap
        %lean-pcs-tau16-milli
        %lean-pcs-draft-frspec-k
        %lean-pcs-topic-shift-reset
        %lean-ebc-calm-wakeup
        %lean-ebc-dual-poll
        %lean-ebc-tap-prefill
        %lean-ebc-pruner-roofline
        %lean-ebc-sunk-b2
        %lean-ebc-res-pause
        %lean-cps-smooth-bud
        %lean-cps-smooth-fcov
        %lean-cps-smooth-part
        %lean-cps-runner-bkl
        %lean-cps-cd-skip-inc
        %lean-cps-q2-guard
        %lean-cps-sl-tau-prior
        %lean-cps-slab-cert-rk
        %lean-ssw-kmajor-db
        %lean-ssw-kmajor-q40
        %lean-ssw-coal-admit
        %lean-ssw-ucap-pct
        %lean-ssw-spec-ucap
        %lean-ssw-cond-surv
        %lean-ssw-flat-fill
        %lean-ssw-dual-mode
        %lean-ssw-hybrid-cap
        %lean-ssw-router-amx
        %lean-ssw-wide-pk32
        %lean-ssw-cold-split-cnt
        %lean-ssw-sunk-rescue)

(begin-foreign
  (namespace ("tao3k/kontinuum/dev/verify-lean-scheme-equivalence#"
              %oracle-load!
              %lean-resync-action
              %lean-adaptive-root-width
              %lean-neural-horizon-depth
              %lean-adaptive-scratch-width
              %lean-ewma-update-bps
              %lean-calibrator-regime
              %lean-sc3-union-cap
              %lean-quotient-prefix-accept
              %lean-coexistent-budget-and-quantum
              %lean-latent-bellman-verdict
              %lean-sgpt-fault-dispatch-mode
              %lean-cot-turn-compaction-plan
              %lean-plasticity-commit-gate
              %lean-l0-morphism-admissible
              %lean-b3-slab-admitted
              %lean-b3-takeover-select
              %lean-b3-replay-plan
              %lean-b1-cartridge-verdict
              %lean-targeted-margin-mode
              %lean-cross-vocab-seq-step
              %lean-cross-vocab-seq-verdict
              %lean-federated-l0-promotion
              %lean-template-prefix-align
              %lean-b3-cutset-cadence
              %lean-b3-lease-retry
              %lean-live-fed-boot
              %lean-cold-expert-trim
              %lean-daemon-tier1-admit
              %lean-b3-cadence-healthy
              %lean-contention-backoff-budget
              %lean-cold-trim-dispatch-mode
              %lean-cold-stride-selected-count
              %lean-delimited-gw-pre-gpu-route
              %lean-dag-desc-digest-admitted
              %lean-wtc-probe-admission
              %lean-wtc-trim-snapshot-accept
              %lean-wtc-b3-cadence-step
              %lean-lumi-rss-plan-pack
              %lean-lumi-slab-replace
              %lean-lumi-shannon-utility
              %lean-host-probe-action
              %lean-oeh-adaptive-envelope-pack
              %lean-oeh-ontology-action
              %lean-oeh-continuous-hotreload
              %lean-oeh-overlap-pack
              %lean-sso-split-surge
              %lean-sso-lumi-defer
              %lean-sso-session-lease
              %lean-sso-wave-union
              %lean-srm-surge-mtp-turn
              %lean-srm-dynamic-mtp-slot
              %lean-srm-surge-replace
              %lean-srm-t2-surge-blit
              %lean-esd-dflash-load
              %lean-esd-fused-1cb
              %lean-esd-dflash-fastpath
              %lean-esd-mtp-rollout-cap
              %lean-esd-mtp-preserve-ewma
              %lean-esd-surge-ws-target
              %lean-swu-spec-floor
              %lean-swu-union-cap
              %lean-swu-lmhead-fuse
              %lean-swu-concurrent-dag
              %lean-swu-midturn-blit
              %lean-swu-ws-target
              %lean-swu-cert-next
              %lean-eqd-dual-tier-part
              %lean-eqd-tagged-addr
              %lean-eqd-midturn-blit
              %lean-eqd-retained-resize
              %lean-eqd-span-cert
              %lean-eqd-spec-ucap
              %lean-eqd-root-fl
              %lean-aqs-waterfill-part
              %lean-aqs-t1-spill
              %lean-aqs-t1-promote-src
              %lean-aqs-pruner-feed
              %lean-aqs-dflash-miss
              %lean-aqs-half2-off
              %lean-aqs-split-q2-kib
              %lean-aqs-split-bit63
              %lean-rdq-tier-part
              %lean-rdq-h2-off
              %lean-rdq-q3-kib
              %lean-rdq-tag-ok
              %lean-rdq-mrow-ld
              %lean-rdq-gdn-ok
              %lean-rdq-anc-ok
              %lean-rdq-ref-ok
              %lean-rdq-rep-bud
              %lean-ttp-pyr-bud
              %lean-ttp-tri-part
              %lean-ttp-row0-fl
              %lean-ttp-mode-a
              %lean-ttp-ucap
              %lean-ttp-mma-ok
              %lean-ttp-mma-rd
              %lean-ttp-df-att
              %lean-ttp-sl-pw
              %lean-zpr-pruner-mbits
              %lean-zpr-resident-df
              %lean-zpr-tau16-obs
              %lean-zpr-wide-probe
              %lean-zpr-init-tau16
              %lean-acp-union-cap-pct
              %lean-acp-resident-spec-fl
              %lean-acp-tau-stable
              %lean-acp-sunk-b2
              %lean-pcs-t1-q3-swap
              %lean-pcs-tau16-milli
              %lean-pcs-draft-frspec-k
              %lean-pcs-topic-shift-reset
              %lean-ebc-calm-wakeup
              %lean-ebc-dual-poll
              %lean-ebc-tap-prefill
              %lean-ebc-pruner-roofline
              %lean-ebc-sunk-b2
              %lean-ebc-res-pause
              %lean-cps-smooth-bud
              %lean-cps-smooth-fcov
              %lean-cps-smooth-part
              %lean-cps-runner-bkl
              %lean-cps-cd-skip-inc
              %lean-cps-q2-guard
              %lean-cps-sl-tau-prior
              %lean-cps-slab-cert-rk
              %lean-ssw-kmajor-db
              %lean-ssw-kmajor-q40
              %lean-ssw-coal-admit
              %lean-ssw-ucap-pct
              %lean-ssw-spec-ucap
              %lean-ssw-cond-surv
              %lean-ssw-flat-fill
              %lean-ssw-dual-mode
              %lean-ssw-hybrid-cap
              %lean-ssw-router-amx
              %lean-ssw-wide-pk32
              %lean-ssw-cold-split-cnt
              %lean-ssw-sunk-rescue))
  (c-declare #<<END-C
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>

typedef void *(*kont_lean_init_fn)(uint8_t);
typedef void  (*kont_lean_void_fn)(void);

static uint64_t (*g_fn_resync)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_root_w)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint8_t) = NULL;
static uint64_t (*g_fn_horizon)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_scratch)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ewma)(uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_regime)(uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_sc3_ucap)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_quot_acc)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_coexist)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_latent)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_sgpt_mode)(uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_cot_plan)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_plast_gate)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_l0_admit)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b3_slab)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b3_sel)(uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b3_rep)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b1_verd)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_tmode)(uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_xv_step)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_xv_verd)(uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_fed_l0)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_tpl_align)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b3_cad)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b3_retry)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_fed_boot)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_cold_trim)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_daemon_t1)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_b3_health)(uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_backoff_bud)(uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_trim_mode)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_stride_cnt)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_dg_route)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t) = NULL;
static uint64_t (*g_fn_dag_dig)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_wtc_probe)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_wtc_trim_acc)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_wtc_b3_step)(uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_lumi_plan)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_lumi_repl)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_lumi_util)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_probe_act)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_oeh_env)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_oeh_ont)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_oeh_hot)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_oeh_ovl)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_sso_split)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_sso_defer)(uint8_t, uint8_t, uint8_t) = NULL;
static uint64_t (*g_fn_sso_lease)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_sso_wu)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_srm_mtp_turn)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_srm_dyn_slot)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_srm_repl)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_srm_t2_blit)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_esd_df_load)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_esd_fused_1cb)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_esd_df_fast)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_esd_mtp_cap)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_esd_mtp_ewma)(uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_esd_ws_target)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_swu_spec_fl)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_swu_ucap)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_swu_lm_fuse)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_swu_dag)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_swu_blit)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_swu_ws_tgt)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_swu_cert)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_eqd_part)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_eqd_addr)(uint8_t, uint8_t, uint64_t) = NULL;
static uint64_t (*g_fn_eqd_blit)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_eqd_resize)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_eqd_cert)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_eqd_ucap)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_eqd_root_fl)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_aqs_wf_part)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_aqs_t1_spill)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_aqs_t1_prom)(uint8_t, uint8_t) = NULL;
static uint64_t (*g_fn_aqs_prn_feed)(uint8_t, uint8_t) = NULL;
static uint64_t (*g_fn_aqs_df_miss)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_aqs_h2_off)(uint64_t) = NULL;
static uint64_t (*g_fn_aqs_sg_kib)(uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_aqs_sg_b63)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_part)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_h2_off)(uint64_t) = NULL;
static uint64_t (*g_fn_rdq_q3_kib)(uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_tag_ok)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_mrow_ld)(uint64_t) = NULL;
static uint64_t (*g_fn_rdq_gdn_ok)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_anc_ok)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_ref_ok)(uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_rdq_rep_bud)(uint64_t) = NULL;
static uint64_t (*g_fn_ttp_pyr_bud)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_tri_part)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_row0_fl)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_mode_a)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_ucap)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_mma_ok)(uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_mma_rd)(uint64_t) = NULL;
static uint64_t (*g_fn_ttp_df_att)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ttp_sl_pw)(uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_zpr_prn_mb)(uint8_t, uint64_t) = NULL;
static uint64_t (*g_fn_zpr_res_df)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_zpr_t16_obs)(uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_zpr_probe)(uint64_t, uint64_t, uint8_t, uint64_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_zpr_it16)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_acp_ucap)(uint64_t, uint64_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_acp_spec_fl)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_acp_tau_st)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_acp_sunk_b2)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_pcs_swap)(uint8_t, uint8_t, uint8_t, uint64_t, uint64_t, uint64_t,
                                 uint8_t, uint8_t, uint8_t, uint64_t, uint64_t,
                                 uint8_t, uint64_t, uint8_t) = NULL;
static uint64_t (*g_fn_pcs_tau16)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_pcs_frspec)(uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_pcs_tshift)(uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ebc_wake)(uint64_t, uint64_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ebc_poll)(uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ebc_tap_pf)(uint8_t, uint64_t, uint8_t) = NULL;
static uint8_t  (*g_fn_ebc_prn_rf)(uint8_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ebc_sunk_b2)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ebc_res_pause)(uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_cps_smooth_bud)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_cps_smooth_fcov)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_cps_smooth_part)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_cps_runner_bkl)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t) = NULL;
static uint8_t  (*g_fn_cps_cd_skip_inc)(uint8_t, uint8_t, uint8_t, uint8_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_cps_q2_guard)(uint8_t, uint64_t, uint64_t, uint64_t, uint8_t, uint8_t) = NULL;
static uint8_t  (*g_fn_cps_sl_tau_prior)(uint64_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_cps_slab_cert_rk)(uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ssw_kmajor_db)(uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ssw_kmajor_q40)(uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ssw_coal_admit)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_ucap_pct)(uint64_t, uint64_t, uint8_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_spec_ucap)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_cond_surv)(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint8_t) = NULL;
static uint64_t (*g_fn_ssw_flat_fill)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_dual_mode)(uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_hybrid_cap)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ssw_router_amx)(uint64_t, uint64_t, uint64_t) = NULL;
static uint8_t  (*g_fn_ssw_wide_pk32)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_cold_split_cnt)(uint8_t, uint8_t, uint8_t, uint64_t) = NULL;
static uint64_t (*g_fn_ssw_sunk_rescue)(uint8_t, uint8_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = NULL;

static int kont_oracle_load(const char *leanpoo_path, const char *dylib_path) {
    if (g_fn_resync != NULL) return 1;
    if (leanpoo_path && leanpoo_path[0] != '\0') {
        (void)dlopen(leanpoo_path, RTLD_NOW | RTLD_GLOBAL);
    }
    void *h = dlopen(dylib_path, RTLD_NOW | RTLD_GLOBAL);
    if (!h) {
        fprintf(stderr, "kont_oracle_load dlopen failed (%s): %s\n", dylib_path, dlerror());
        return 0;
    }
    kont_lean_void_fn init_rt = (kont_lean_void_fn)dlsym(h, "lean_initialize_runtime_module");
    if (init_rt) init_rt();
    kont_lean_init_fn init_mod =
        (kont_lean_init_fn)dlsym(h, "initialize_KontinuumProofs_BeyondTransformerEdvm_DomainEquivalenceOracle");
    if (!init_mod) {
        init_mod = (kont_lean_init_fn)dlsym(h, "initialize_BeyondTransformerEdvm_DomainEquivalenceOracle");
    }
    if (!init_mod) {
        fprintf(stderr, "kont_oracle_load missing module initializer in %s\n", dylib_path);
        return 0;
    }
    void *res = init_mod(1);
    kont_lean_void_fn mark_end = (kont_lean_void_fn)dlsym(h, "lean_io_mark_end_init");
    if (mark_end) mark_end();
    (void)res;

    g_fn_resync   = dlsym(h, "kont_eq_resync_action");
    g_fn_root_w   = dlsym(h, "kont_eq_adaptive_root_width");
    g_fn_horizon  = dlsym(h, "kont_eq_neural_horizon_depth");
    g_fn_scratch  = dlsym(h, "kont_eq_adaptive_scratch_width");
    g_fn_ewma     = dlsym(h, "kont_eq_ewma_update_bps");
    g_fn_regime   = dlsym(h, "kont_eq_calibrator_regime");
    g_fn_sc3_ucap = dlsym(h, "kont_eq_sc3_union_cap");
    g_fn_quot_acc = dlsym(h, "kont_eq_quotient_prefix_accept");
    g_fn_coexist    = dlsym(h, "kont_eq_coexistent_budget_and_quantum");
    g_fn_latent     = dlsym(h, "kont_eq_latent_bellman_verdict");
    g_fn_sgpt_mode  = dlsym(h, "kont_eq_sgpt_fault_dispatch_mode");
    g_fn_cot_plan   = dlsym(h, "kont_eq_cot_turn_compaction_plan");
    g_fn_plast_gate = dlsym(h, "kont_eq_plasticity_quiescent_commit_gate");
    g_fn_l0_admit   = dlsym(h, "kont_eq_l0_morphism_admissible");
    g_fn_b3_slab    = dlsym(h, "kont_eq_bucket3_split_merkle_slab_admitted");
    g_fn_b3_sel     = dlsym(h, "kont_eq_bucket3_pingpong_takeover_select");
    g_fn_b3_rep     = dlsym(h, "kont_eq_bucket3_failover_replay_plan");
    g_fn_b1_verd    = dlsym(h, "kont_eq_bucket1_heterogeneous_cartridge_verdict");
    g_fn_tmode      = dlsym(h, "kont_eq_targeted_margin_mode");
    g_fn_xv_step    = dlsym(h, "kont_eq_cross_vocab_seq_step");
    g_fn_xv_verd    = dlsym(h, "kont_eq_cross_vocab_seq_verdict");
    g_fn_fed_l0     = dlsym(h, "kont_eq_federated_l0_promotion_admitted");
    g_fn_tpl_align  = dlsym(h, "kont_eq_template_prefix_align_action");
    g_fn_b3_cad     = dlsym(h, "kont_eq_bucket3_cutset_cadence_action");
    g_fn_b3_retry   = dlsym(h, "kont_eq_bucket3_lease_retry_action");
    g_fn_fed_boot   = dlsym(h, "kont_eq_live_federation_boot_admitted");
    g_fn_cold_trim  = dlsym(h, "kont_eq_cold_expert_trim_action");
    g_fn_daemon_t1  = dlsym(h, "kont_eq_daemon_tier1_verify_admission");
    g_fn_b3_health   = dlsym(h, "kont_eq_bucket3_cadence_telemetry_healthy");
    g_fn_backoff_bud = dlsym(h, "kont_eq_contention_backoff_total_budget_ms");
    g_fn_trim_mode   = dlsym(h, "kont_eq_cold_expert_trim_dispatch_mode");
    g_fn_stride_cnt  = dlsym(h, "kont_eq_cold_expert_stride_selected_count");
    g_fn_dg_route    = dlsym(h, "kont_eq_delimited_gateway_pre_gpu_route");
    g_fn_dag_dig     = dlsym(h, "kont_eq_dag_desc_digest_match_admitted");
    g_fn_wtc_probe   = dlsym(h, "kont_eq_worker_tier1_probe_admission");
    g_fn_wtc_trim_acc = dlsym(h, "kont_eq_worker_trim_snapshot_accept");
    g_fn_wtc_b3_step = dlsym(h, "kont_eq_gateway_bucket3_cadence_step");
    g_fn_lumi_plan   = dlsym(h, "kont_eq_lumi_bounded_rss_plan_pack");
    g_fn_lumi_repl   = dlsym(h, "kont_eq_lumi_slab_replace_action");
    g_fn_lumi_util   = dlsym(h, "kont_eq_lumi_shannon_expert_utility");
    g_fn_probe_act   = dlsym(h, "kont_eq_host_os_probe_cache_action");
    g_fn_oeh_env     = dlsym(h, "kont_eq_oeh_adaptive_envelope_pack");
    g_fn_oeh_ont     = dlsym(h, "kont_eq_oeh_ontology_residency_action");
    g_fn_oeh_hot     = dlsym(h, "kont_eq_oeh_continuous_hotreload_decision");
    g_fn_oeh_ovl     = dlsym(h, "kont_eq_oeh_overlap_amortization_pack");
    g_fn_sso_split   = dlsym(h, "kont_eq_sso_split_surge_admissible");
    g_fn_sso_defer   = dlsym(h, "kont_eq_sso_lumi_defer_evict");
    g_fn_sso_lease   = dlsym(h, "kont_eq_sso_session_lease_pack");
    g_fn_sso_wu      = dlsym(h, "kont_eq_sso_wave_union_kib_per_tok");
    g_fn_srm_mtp_turn = dlsym(h, "kont_eq_srm_surge_mtp_turn_admissible");
    g_fn_srm_dyn_slot = dlsym(h, "kont_eq_srm_dynamic_mtp_slot_action");
    g_fn_srm_repl     = dlsym(h, "kont_eq_srm_surge_replace_admissible");
    g_fn_srm_t2_blit  = dlsym(h, "kont_eq_srm_t2_to_surge_blit_admissible");
    g_fn_esd_df_load  = dlsym(h, "kont_eq_esd_dflash_load_admissible");
    g_fn_esd_fused_1cb = dlsym(h, "kont_eq_esd_fused_surge_single_cb_admissible");
    g_fn_esd_df_fast  = dlsym(h, "kont_eq_esd_surge_dflash_fastpath_admissible");
    g_fn_esd_mtp_cap  = dlsym(h, "kont_eq_esd_surge_mtp_rollout_cap");
    g_fn_esd_mtp_ewma = dlsym(h, "kont_eq_esd_mtp_preserve_ewma");
    g_fn_esd_ws_target = dlsym(h, "kont_eq_esd_surge_working_set_slot_target");
    g_fn_swu_spec_fl  = dlsym(h, "kont_eq_swu_coalesced_spec_floor");
    g_fn_swu_ucap     = dlsym(h, "kont_eq_swu_spec_union_cap");
    g_fn_swu_lm_fuse  = dlsym(h, "kont_eq_swu_lmhead_tail_fuse");
    g_fn_swu_dag      = dlsym(h, "kont_eq_swu_concurrent_dag");
    g_fn_swu_blit     = dlsym(h, "kont_eq_swu_midturn_t2_blit_action");
    g_fn_swu_ws_tgt   = dlsym(h, "kont_eq_swu_working_set_surge_target");
    g_fn_swu_cert     = dlsym(h, "kont_eq_swu_partial_surge_cert_next");
    g_fn_eqd_part     = dlsym(h, "kont_eq_eqd_dual_tier_partition");
    g_fn_eqd_addr     = dlsym(h, "kont_eq_eqd_tagged_addr_admissible");
    g_fn_eqd_blit     = dlsym(h, "kont_eq_eqd_midturn_dual_tier_blit");
    g_fn_eqd_resize   = dlsym(h, "kont_eq_eqd_retained_surge_resize");
    g_fn_eqd_cert     = dlsym(h, "kont_eq_eqd_protected_span_cert_next");
    g_fn_eqd_ucap     = dlsym(h, "kont_eq_eqd_dual_tier_spec_union_cap");
    g_fn_eqd_root_fl  = dlsym(h, "kont_eq_eqd_surge_root_floor_q16");
    g_fn_aqs_wf_part  = dlsym(h, "kont_eq_aqs_waterfill_partition_packed");
    g_fn_aqs_t1_spill = dlsym(h, "kont_eq_aqs_t1_evict_q2_spill");
    g_fn_aqs_t1_prom  = dlsym(h, "kont_eq_aqs_t1_promote_source");
    g_fn_aqs_prn_feed = dlsym(h, "kont_eq_aqs_pruner_entropy_feed");
    g_fn_aqs_df_miss  = dlsym(h, "kont_eq_aqs_surge_dflash_transient_miss");
    g_fn_aqs_h2_off   = dlsym(h, "kont_eq_aqs_q2_half2_magic_signed_off");
    g_fn_aqs_sg_kib   = dlsym(h, "kont_eq_aqs_split_gu_q2_slice_kib");
    g_fn_aqs_sg_b63   = dlsym(h, "kont_eq_aqs_split_ind_bit63_admissible");
    g_fn_rdq_part     = dlsym(h, "kont_eq_rdq_tier_partition_packed");
    g_fn_rdq_h2_off   = dlsym(h, "kont_eq_rdq_q3_half2_magic_offset");
    g_fn_rdq_q3_kib   = dlsym(h, "kont_eq_rdq_q3_slice_kib");
    g_fn_rdq_tag_ok   = dlsym(h, "kont_eq_rdq_addr_tag_admissible");
    g_fn_rdq_mrow_ld  = dlsym(h, "kont_eq_rdq_single_read_mrow_loads");
    g_fn_rdq_gdn_ok   = dlsym(h, "kont_eq_rdq_calm_surge_gdn_snapshot");
    g_fn_rdq_anc_ok   = dlsym(h, "kont_eq_rdq_recurrent_anchor_coherent");
    g_fn_rdq_ref_ok   = dlsym(h, "kont_eq_rdq_retained_refresh_admissible");
    g_fn_rdq_rep_bud  = dlsym(h, "kont_eq_rdq_layer_replace_budget");
    g_fn_ttp_pyr_bud  = dlsym(h, "kont_eq_ttp_pyramid_budget_mib");
    g_fn_ttp_tri_part = dlsym(h, "kont_eq_ttp_tri_tier_partition_packed");
    g_fn_ttp_row0_fl  = dlsym(h, "kont_eq_ttp_row0_root_floor_q16");
    g_fn_ttp_mode_a   = dlsym(h, "kont_eq_ttp_mode_a_full_1cb");
    g_fn_ttp_ucap     = dlsym(h, "kont_eq_ttp_spec_union_cap");
    g_fn_ttp_mma_ok   = dlsym(h, "kont_eq_ttp_q3q2_mma_admissible");
    g_fn_ttp_mma_rd   = dlsym(h, "kont_eq_ttp_q3q2_mma_reads");
    g_fn_ttp_df_att   = dlsym(h, "kont_eq_ttp_http_dflash_attach");
    g_fn_ttp_sl_pw    = dlsym(h, "kont_eq_ttp_lumi_shortlist_prewarm");
    g_fn_zpr_prn_mb   = dlsym(h, "kont_eq_zpr_pruner_calibrated_mbits");
    g_fn_zpr_res_df   = dlsym(h, "kont_eq_zpr_resident_dflash_regime");
    g_fn_zpr_t16_obs  = dlsym(h, "kont_eq_zpr_tau16_obs_valid");
    g_fn_zpr_probe    = dlsym(h, "kont_eq_zpr_wide_horizon_probe");
    g_fn_zpr_it16     = dlsym(h, "kont_eq_zpr_resident_coal_init_tau16");
    g_fn_acp_ucap     = dlsym(h, "kont_eq_acp_spec_union_cap_pct");
    g_fn_acp_spec_fl  = dlsym(h, "kont_eq_acp_resident_spec_floor_q16");
    g_fn_acp_tau_st   = dlsym(h, "kont_eq_acp_resident_tau_regime_stable");
    g_fn_acp_sunk_b2  = dlsym(h, "kont_eq_acp_sunk_cost_b2_admissible");
    g_fn_pcs_swap     = dlsym(h, "kont_eq_pcs_t1_q3_atomic_swap");
    g_fn_pcs_tau16    = dlsym(h, "kont_eq_pcs_unbiased_tau16_milli");
    g_fn_pcs_frspec   = dlsym(h, "kont_eq_pcs_compact_draft_frspec_k");
    g_fn_pcs_tshift   = dlsym(h, "kont_eq_pcs_topic_shift_cal_reset");
    g_fn_ebc_wake     = dlsym(h, "kont_eq_ebc_calm_backoff_wakeup");
    g_fn_ebc_poll     = dlsym(h, "kont_eq_ebc_dual_sensor_poll_source");
    g_fn_ebc_tap_pf   = dlsym(h, "kont_eq_ebc_tap_prefill_pending");
    g_fn_ebc_prn_rf   = dlsym(h, "kont_eq_ebc_pruner_roofline_survivor");
    g_fn_ebc_sunk_b2  = dlsym(h, "kont_eq_ebc_calibrated_sunk_cost_b2");
    g_fn_ebc_res_pause = dlsym(h, "kont_eq_ebc_resident_backoff_pause");
    g_fn_cps_smooth_bud  = dlsym(h, "kont_eq_cps_smooth_pyramid_budget_mib");
    g_fn_cps_smooth_fcov = dlsym(h, "kont_eq_cps_smooth_pyramid_full_cov");
    g_fn_cps_smooth_part = dlsym(h, "kont_eq_cps_smooth_pyramid_part_packed");
    g_fn_cps_runner_bkl  = dlsym(h, "kont_eq_cps_runner_asym_bkl_admit");
    g_fn_cps_cd_skip_inc = dlsym(h, "kont_eq_cps_cooldown_skip_inc_admit");
    g_fn_cps_q2_guard    = dlsym(h, "kont_eq_cps_q2_slab_mutation_guard");
    g_fn_cps_sl_tau_prior = dlsym(h, "kont_eq_cps_shortlist_tau_prior_active");
    g_fn_cps_slab_cert_rk = dlsym(h, "kont_eq_cps_slab_cert_kind_floor_rank");
    g_fn_ssw_kmajor_db    = dlsym(h, "kont_eq_ssw_kmajor_db_admissible");
    g_fn_ssw_kmajor_q40   = dlsym(h, "kont_eq_ssw_kmajor_q40_narrow_admissible");
    g_fn_ssw_coal_admit   = dlsym(h, "kont_eq_ssw_superwave_coal_admissible");
    g_fn_ssw_ucap_pct     = dlsym(h, "kont_eq_ssw_saturating_union_cap_pct");
    g_fn_ssw_spec_ucap    = dlsym(h, "kont_eq_ssw_speculative_union_cap");
    g_fn_ssw_cond_surv    = dlsym(h, "kont_eq_ssw_conditional_survival_step");
    g_fn_ssw_flat_fill    = dlsym(h, "kont_eq_ssw_flat_tile_fill_width");
    g_fn_ssw_dual_mode    = dlsym(h, "kont_eq_ssw_dual_block_pass_mode");
    g_fn_ssw_hybrid_cap   = dlsym(h, "kont_eq_ssw_hybrid_tree_cap");
    g_fn_ssw_router_amx   = dlsym(h, "kont_eq_ssw_router_amx_occupancy");
    g_fn_ssw_wide_pk32    = dlsym(h, "kont_eq_ssw_wide_verify_pk32");
    g_fn_ssw_cold_split_cnt = dlsym(h, "kont_eq_ssw_compressed_cold_split_cnt");
    g_fn_ssw_sunk_rescue  = dlsym(h, "kont_eq_ssw_resident_sunk_rescue_width");
    return (g_fn_resync && g_fn_root_w && g_fn_horizon &&
            g_fn_scratch && g_fn_ewma && g_fn_regime &&
            g_fn_sc3_ucap && g_fn_quot_acc && g_fn_coexist && g_fn_latent &&
            g_fn_sgpt_mode && g_fn_cot_plan && g_fn_plast_gate && g_fn_l0_admit &&
            g_fn_b3_slab && g_fn_b3_sel && g_fn_b3_rep && g_fn_b1_verd &&
            g_fn_tmode && g_fn_xv_step && g_fn_xv_verd && g_fn_fed_l0 &&
            g_fn_tpl_align && g_fn_b3_cad && g_fn_b3_retry && g_fn_fed_boot &&
            g_fn_cold_trim && g_fn_daemon_t1 && g_fn_b3_health && g_fn_backoff_bud &&
            g_fn_trim_mode && g_fn_stride_cnt && g_fn_dg_route && g_fn_dag_dig &&
            g_fn_wtc_probe && g_fn_wtc_trim_acc && g_fn_wtc_b3_step &&
            g_fn_lumi_plan && g_fn_lumi_repl && g_fn_lumi_util && g_fn_probe_act &&
            g_fn_oeh_env && g_fn_oeh_ont && g_fn_oeh_hot && g_fn_oeh_ovl &&
            g_fn_sso_split && g_fn_sso_defer && g_fn_sso_lease && g_fn_sso_wu &&
            g_fn_srm_mtp_turn && g_fn_srm_dyn_slot && g_fn_srm_repl && g_fn_srm_t2_blit &&
            g_fn_esd_df_load && g_fn_esd_fused_1cb && g_fn_esd_df_fast &&
            g_fn_esd_mtp_cap && g_fn_esd_mtp_ewma && g_fn_esd_ws_target &&
            g_fn_swu_spec_fl && g_fn_swu_ucap && g_fn_swu_lm_fuse && g_fn_swu_dag &&
            g_fn_swu_blit && g_fn_swu_ws_tgt && g_fn_swu_cert &&
            g_fn_eqd_part && g_fn_eqd_addr && g_fn_eqd_blit &&
            g_fn_eqd_resize && g_fn_eqd_cert && g_fn_eqd_ucap && g_fn_eqd_root_fl &&
            g_fn_aqs_wf_part && g_fn_aqs_t1_spill && g_fn_aqs_t1_prom &&
            g_fn_aqs_prn_feed && g_fn_aqs_df_miss && g_fn_aqs_h2_off &&
            g_fn_aqs_sg_kib && g_fn_aqs_sg_b63 &&
            g_fn_rdq_part && g_fn_rdq_h2_off && g_fn_rdq_q3_kib &&
            g_fn_rdq_tag_ok && g_fn_rdq_mrow_ld && g_fn_rdq_gdn_ok &&
            g_fn_rdq_anc_ok && g_fn_rdq_ref_ok && g_fn_rdq_rep_bud &&
            g_fn_ttp_pyr_bud && g_fn_ttp_tri_part && g_fn_ttp_row0_fl &&
            g_fn_ttp_mode_a && g_fn_ttp_ucap && g_fn_ttp_mma_ok &&
            g_fn_ttp_mma_rd && g_fn_ttp_df_att && g_fn_ttp_sl_pw &&
            g_fn_zpr_prn_mb && g_fn_zpr_res_df && g_fn_zpr_t16_obs &&
            g_fn_zpr_probe && g_fn_zpr_it16 &&
            g_fn_acp_ucap && g_fn_acp_spec_fl && g_fn_acp_tau_st && g_fn_acp_sunk_b2 &&
            g_fn_pcs_swap && g_fn_pcs_tau16 && g_fn_pcs_frspec && g_fn_pcs_tshift &&
            g_fn_ebc_wake && g_fn_ebc_poll && g_fn_ebc_tap_pf && g_fn_ebc_prn_rf &&
            g_fn_ebc_sunk_b2 && g_fn_ebc_res_pause &&
            g_fn_cps_smooth_bud && g_fn_cps_smooth_fcov && g_fn_cps_smooth_part &&
            g_fn_cps_runner_bkl && g_fn_cps_cd_skip_inc && g_fn_cps_q2_guard &&
            g_fn_cps_sl_tau_prior && g_fn_cps_slab_cert_rk &&
            g_fn_ssw_kmajor_db && g_fn_ssw_kmajor_q40 && g_fn_ssw_coal_admit &&
            g_fn_ssw_ucap_pct && g_fn_ssw_spec_ucap && g_fn_ssw_cond_surv &&
            g_fn_ssw_flat_fill && g_fn_ssw_dual_mode && g_fn_ssw_hybrid_cap &&
            g_fn_ssw_router_amx && g_fn_ssw_wide_pk32 && g_fn_ssw_cold_split_cnt &&
            g_fn_ssw_sunk_rescue) ? 1 : 0;
}

static int64_t kont_call_resync(int so, int es, int cg, int64_t db, int64_t da, int64_t tp) {
    return (int64_t)g_fn_resync((uint8_t)so, (uint8_t)es, (uint8_t)cg, (uint64_t)db, (uint64_t)da, (uint64_t)tp);
}
static int64_t kont_call_root_w(int64_t d, int64_t m, int64_t sc, int64_t pd, int64_t mg, int64_t cm, int64_t nf, int en) {
    return (int64_t)g_fn_root_w((uint64_t)d, (uint64_t)m, (uint64_t)sc, (uint64_t)pd, (uint64_t)mg, (uint64_t)cm, (uint64_t)nf, (uint8_t)en);
}
static int64_t kont_call_horizon(int rec, int64_t p1, int64_t mg, int64_t ew, int64_t pl) {
    return (int64_t)g_fn_horizon((uint8_t)rec, (uint64_t)p1, (uint64_t)mg, (uint64_t)ew, (uint64_t)pl);
}
static int64_t kont_call_scratch(int64_t cw, int64_t na, int64_t pc, int64_t ng, int64_t rb, int64_t bb) {
    return (int64_t)g_fn_scratch((uint64_t)cw, (uint64_t)na, (uint64_t)pc, (uint64_t)ng, (uint64_t)rb, (uint64_t)bb);
}
static int64_t kont_call_ewma(int64_t c, int64_t o, int64_t a) {
    return (int64_t)g_fn_ewma((uint64_t)c, (uint64_t)o, (uint64_t)a);
}
static int64_t kont_call_regime(int64_t ew, int64_t lo, int64_t hi) {
    return (int64_t)g_fn_regime((uint64_t)ew, (uint64_t)lo, (uint64_t)hi);
}
static int64_t kont_call_sc3_ucap(int ov, int64_t b, int64_t k, int64_t e, int64_t h) {
    return (int64_t)g_fn_sc3_ucap((uint8_t)ov, (uint64_t)b, (uint64_t)k, (uint64_t)e, (uint64_t)h);
}
static int64_t kont_call_quot_acc(int ex, int64_t dt, int64_t wt, int64_t dc, int64_t wc,
                                  int64_t cu, int64_t bh, int64_t dl, int64_t wl, int64_t eps) {
    return (int64_t)g_fn_quot_acc((uint8_t)ex, (uint64_t)dt, (uint64_t)wt, (uint64_t)dc, (uint64_t)wc,
                                  (uint64_t)cu, (uint64_t)bh, (uint64_t)dl, (uint64_t)wl, (uint64_t)eps);
}
static int64_t kont_call_coexist(int64_t tr, int64_t av, int64_t mq, int64_t nl,
                                 int64_t fw, int64_t qm, int64_t sw, int64_t pl) {
    return (int64_t)g_fn_coexist((uint64_t)tr, (uint64_t)av, (uint64_t)mq, (uint64_t)nl,
                                 (uint64_t)fw, (uint64_t)qm, (uint64_t)sw, (uint64_t)pl);
}
static int64_t kont_call_latent(int ta, int64_t rc, int64_t ra, int64_t md, int64_t d1, int64_t d2, int64_t d3,
                                int64_t eps, int64_t si, int64_t ms, int64_t lh, int64_t ch,
                                int64_t tc, int64_t sc, int64_t ca, int64_t mg, int64_t bw) {
    return (int64_t)g_fn_latent((uint8_t)ta, (uint64_t)rc, (uint64_t)ra, (uint64_t)md, (uint64_t)d1,
                                (uint64_t)d2, (uint64_t)d3, (uint64_t)eps, (uint64_t)si, (uint64_t)ms,
                                (uint64_t)lh, (uint64_t)ch, (uint64_t)tc, (uint64_t)sc, (uint64_t)ca,
                                (uint64_t)mg, (uint64_t)bw);
}
static int64_t kont_call_sgpt_mode(int64_t gr, int64_t vm, int64_t dt) {
    return (int64_t)g_fn_sgpt_mode((uint64_t)gr, (uint64_t)vm, (uint64_t)dt);
}
static int64_t kont_call_cot_plan(int ht, int sv, int64_t ts, int64_t uf, int64_t bl) {
    return (int64_t)g_fn_cot_plan((uint8_t)ht, (uint8_t)sv, (uint64_t)ts, (uint64_t)uf, (uint64_t)bl);
}
static int64_t kont_call_plast_gate(int q, int a, int b, int64_t rk, int64_t tc, int64_t ds, int64_t rs, int64_t cm, int64_t fm) {
    return (int64_t)g_fn_plast_gate((uint8_t)q, (uint8_t)a, (uint8_t)b, (uint64_t)rk, (uint64_t)tc, (uint64_t)ds, (uint64_t)rs, (uint64_t)cm, (uint64_t)fm);
}
static int64_t kont_call_l0_admit(int d, int n, int c, int64_t ed, int64_t ld, int64_t ep, int64_t lp, int64_t rs, int64_t rk, int64_t tc) {
    return (int64_t)g_fn_l0_admit((uint8_t)d, (uint8_t)n, (uint8_t)c, (uint64_t)ed, (uint64_t)ld, (uint64_t)ep, (uint64_t)lp, (uint64_t)rs, (uint64_t)rk, (uint64_t)tc);
}
static int64_t kont_call_b3_slab(int w, int l, int f, int s, int64_t a, int64_t st, int64_t si, int64_t ts, int64_t pb, int64_t rk, int64_t tc) {
    return (int64_t)g_fn_b3_slab((uint8_t)w, (uint8_t)l, (uint8_t)f, (uint8_t)s, (uint64_t)a, (uint64_t)st, (uint64_t)si, (uint64_t)ts, (uint64_t)pb, (uint64_t)rk, (uint64_t)tc);
}
static int64_t kont_call_b3_sel(int ok0, int ok1, int64_t g0, int64_t g1) {
    return (int64_t)g_fn_b3_sel((uint8_t)ok0, (uint8_t)ok1, (uint64_t)g0, (uint64_t)g1);
}
static int64_t kont_call_b3_rep(int cc, int wo, int lo, int64_t cp, int64_t tp, int64_t sd, int64_t td, int64_t tc) {
    return (int64_t)g_fn_b3_rep((uint8_t)cc, (uint8_t)wo, (uint8_t)lo, (uint64_t)cp, (uint64_t)tp, (uint64_t)sd, (uint64_t)td, (uint64_t)tc);
}
static int64_t kont_call_b1_verd(int u, int m, int sv, int sw, int ht, int av, int64_t ek, int64_t pb, int64_t rk, int64_t tc, int64_t bm, int64_t eh) {
    return (int64_t)g_fn_b1_verd((uint8_t)u, (uint8_t)m, (uint8_t)sv, (uint8_t)sw, (uint8_t)ht, (uint8_t)av, (uint64_t)ek, (uint64_t)pb, (uint64_t)rk, (uint64_t)tc, (uint64_t)bm, (uint64_t)eh);
}
static int64_t kont_call_tmode(int64_t tt, int64_t t1, int64_t vs, int64_t bw) {
    return (int64_t)g_fn_tmode((uint64_t)tt, (uint64_t)t1, (uint64_t)vs, (uint64_t)bw);
}
static int64_t kont_call_xv_step(int hp, int64_t pm, int64_t cm, int64_t eh) {
    return (int64_t)g_fn_xv_step((uint8_t)hp, (uint64_t)pm, (uint64_t)cm, (uint64_t)eh);
}
static int64_t kont_call_xv_verd(int64_t tc, int64_t mc, int64_t bm, int64_t eh) {
    return (int64_t)g_fn_xv_verd((uint64_t)tc, (uint64_t)mc, (uint64_t)bm, (uint64_t)eh);
}
static int64_t kont_call_fed_l0(int pn, int ln, int64_t vc, int64_t rk, int64_t tc, int64_t cd, int64_t ld, int64_t cp, int64_t lp) {
    return (int64_t)g_fn_fed_l0((uint8_t)pn, (uint8_t)ln, (uint64_t)vc, (uint64_t)rk, (uint64_t)tc, (uint64_t)cd, (uint64_t)ld, (uint64_t)cp, (uint64_t)lp);
}
static int64_t kont_call_tpl_align(int mm, int ws, int64_t pc, int64_t mc, int64_t cm, int64_t eh) {
    return (int64_t)g_fn_tpl_align((uint8_t)mm, (uint8_t)ws, (uint64_t)pc, (uint64_t)mc, (uint64_t)cm, (uint64_t)eh);
}
static int64_t kont_call_b3_cad(int64_t ts, int64_t ci, int64_t tl, int64_t db, int64_t ms) {
    return (int64_t)g_fn_b3_cad((uint64_t)ts, (uint64_t)ci, (uint64_t)tl, (uint64_t)db, (uint64_t)ms);
}
static int64_t kont_call_b3_retry(int tc, int si, int64_t att, int64_t ma, int64_t bb, int64_t cb) {
    return (int64_t)g_fn_b3_retry((uint8_t)tc, (uint8_t)si, (uint64_t)att, (uint64_t)ma, (uint64_t)bb, (uint64_t)cb);
}
static int64_t kont_call_fed_boot(int hs, int64_t ci, int64_t tl, int64_t eh, int64_t lr) {
    return (int64_t)g_fn_fed_boot((uint8_t)hs, (uint64_t)ci, (uint64_t)tl, (uint64_t)eh, (uint64_t)lr);
}
static int64_t kont_call_cold_trim(int moe, int act, int64_t hd, int64_t hc, int64_t rss, int64_t cap, int64_t pr) {
    return (int64_t)g_fn_cold_trim((uint8_t)moe, (uint8_t)act, (uint64_t)hd, (uint64_t)hc, (uint64_t)rss, (uint64_t)cap, (uint64_t)pr);
}
static int64_t kont_call_daemon_t1(int sd, int en, int64_t pr, int64_t ar, int64_t ma, int64_t ig) {
    return (int64_t)g_fn_daemon_t1((uint8_t)sd, (uint8_t)en, (uint64_t)pr, (uint64_t)ar, (uint64_t)ma, (uint64_t)ig);
}
static int64_t kont_call_b3_health(int64_t ci, int64_t tl, int64_t ts, int64_t mt) {
    return (int64_t)g_fn_b3_health((uint64_t)ci, (uint64_t)tl, (uint64_t)ts, (uint64_t)mt);
}
static int64_t kont_call_backoff_bud(int64_t ma, int64_t bm, int64_t cm) {
    return (int64_t)g_fn_backoff_bud((uint64_t)ma, (uint64_t)bm, (uint64_t)cm);
}
static int64_t kont_call_trim_mode(int ha, int64_t ba, int64_t pr, int64_t rss, int64_t cap) {
    return (int64_t)g_fn_trim_mode((uint8_t)ha, (uint64_t)ba, (uint64_t)pr, (uint64_t)rss, (uint64_t)cap);
}
static int64_t kont_call_stride_cnt(int urg, int64_t ns, int64_t sk, int64_t ep) {
    return (int64_t)g_fn_stride_cnt((uint8_t)urg, (uint64_t)ns, (uint64_t)sk, (uint64_t)ep);
}
static int64_t kont_call_dg_route(int oo, int ht, int wf, int hd, int dt, int ns, int l0, int ec) {
    return (int64_t)g_fn_dg_route((uint8_t)oo, (uint8_t)ht, (uint8_t)wf, (uint8_t)hd,
                                  (uint8_t)dt, (uint8_t)ns, (uint8_t)l0, (uint8_t)ec);
}
static int64_t kont_call_dag_dig(int r0, uint64_t ld, uint64_t cd, uint64_t fl, uint64_t km, uint64_t r0b, uint64_t fm) {
    return (int64_t)g_fn_dag_dig((uint8_t)r0, ld, cd, fl, km, r0b, fm);
}
static int64_t kont_call_wtc_probe(int sd, int sl, int pr, int64_t at, int64_t vp, int64_t pb, int64_t lb, int64_t mpb, int64_t mlb) {
    return (int64_t)g_fn_wtc_probe((uint8_t)sd, (uint8_t)sl, (uint8_t)pr, (uint64_t)at, (uint64_t)vp, (uint64_t)pb, (uint64_t)lb, (uint64_t)mpb, (uint64_t)mlb);
}
static int64_t kont_call_wtc_trim_acc(int64_t pt, int64_t pb, int64_t ps, int64_t ct, int64_t ca, int64_t cs, int64_t cu, int64_t cb, int64_t csp) {
    return (int64_t)g_fn_wtc_trim_acc((uint64_t)pt, (uint64_t)pb, (uint64_t)ps, (uint64_t)ct, (uint64_t)ca, (uint64_t)cs, (uint64_t)cu, (uint64_t)cb, (uint64_t)csp);
}
static int64_t kont_call_wtc_b3_step(int64_t tb, int64_t ci, int64_t tl, int64_t em) {
    return (int64_t)g_fn_wtc_b3_step((uint64_t)tb, (uint64_t)ci, (uint64_t)tl, (uint64_t)em);
}
static int64_t kont_call_lumi_plan(int64_t tr, int64_t av, int64_t bc, int64_t dm, int64_t km,
                                   int64_t nl, int64_t ne, int64_t tk, int64_t sk, int64_t pr, int64_t sw) {
    return (int64_t)g_fn_lumi_plan((uint64_t)tr, (uint64_t)av, (uint64_t)bc, (uint64_t)dm, (uint64_t)km,
                                   (uint64_t)nl, (uint64_t)ne, (uint64_t)tk, (uint64_t)sk, (uint64_t)pr, (uint64_t)sw);
}
static int64_t kont_call_lumi_repl(int sp, int pf, int dt, int64_t ge, int64_t ce, int64_t vu, int64_t cu, int64_t hy) {
    return (int64_t)g_fn_lumi_repl((uint8_t)sp, (uint8_t)pf, (uint8_t)dt,
                                   (uint64_t)ge, (uint64_t)ce, (uint64_t)vu, (uint64_t)cu, (uint64_t)hy);
}
static int64_t kont_call_lumi_util(int bc, int pm, int64_t mq, int64_t dw, int64_t hm) {
    return (int64_t)g_fn_lumi_util((uint8_t)bc, (uint8_t)pm, (uint64_t)mq, (uint64_t)dw, (uint64_t)hm);
}
static int64_t kont_call_probe_act(int hs, int inf, int64_t am, int64_t tm, int64_t hm) {
    return (int64_t)g_fn_probe_act((uint8_t)hs, (uint8_t)inf, (uint64_t)am, (uint64_t)tm, (uint64_t)hm);
}
static uint64_t kont_call_oeh_env(int64_t tr, int64_t av, int64_t dm, int64_t km,
                                  int64_t nl, int64_t ne, int64_t tk, int64_t sk,
                                  int64_t pr, int64_t sw, int64_t dem) {
    return g_fn_oeh_env((uint64_t)tr, (uint64_t)av, (uint64_t)dm, (uint64_t)km,
                        (uint64_t)nl, (uint64_t)ne, (uint64_t)tk, (uint64_t)sk,
                        (uint64_t)pr, (uint64_t)sw, (uint64_t)dem);
}
static int64_t kont_call_oeh_ont(int bc, int def, int cls, int64_t pl, int64_t hp,
                                 int64_t pins, int64_t aff, int64_t minp) {
    return (int64_t)g_fn_oeh_ont((uint8_t)bc, (uint8_t)def, (uint8_t)cls,
                                 (uint64_t)pl, (uint64_t)hp, (uint64_t)pins, (uint64_t)aff, (uint64_t)minp);
}
static int64_t kont_call_oeh_hot(int sp, int pf, int dt, int op, int t2,
                                 int64_t si, int64_t bc, int64_t ge, int64_t ce,
                                 int64_t ch, int64_t vf, int64_t hy) {
    return (int64_t)g_fn_oeh_hot((uint8_t)sp, (uint8_t)pf, (uint8_t)dt, (uint8_t)op, (uint8_t)t2,
                                 (uint64_t)si, (uint64_t)bc, (uint64_t)ge, (uint64_t)ce,
                                 (uint64_t)ch, (uint64_t)vf, (uint64_t)hy);
}
static uint64_t kont_call_oeh_ovl(int rh, int64_t tg, int64_t ti, int64_t bw, int64_t uc, int64_t sk) {
    return g_fn_oeh_ovl((uint8_t)rh, (uint64_t)tg, (uint64_t)ti, (uint64_t)bw, (uint64_t)uc, (uint64_t)sk);
}
static int64_t kont_call_sso_split(int cl, int si, int t2, int ig, int cp, int sr, int hr, int gr, int gbr,
                                   int64_t b, int64_t mb, int64_t gdn, int64_t cd, int64_t sg, int64_t ef, int64_t ne, int64_t tk) {
    return (int64_t)g_fn_sso_split((uint8_t)cl, (uint8_t)si, (uint8_t)t2, (uint8_t)ig, (uint8_t)cp, (uint8_t)sr,
                                   (uint8_t)hr, (uint8_t)gr, (uint8_t)gbr,
                                   (uint64_t)b, (uint64_t)mb, (uint64_t)gdn, (uint64_t)cd,
                                   (uint64_t)sg, (uint64_t)ef, (uint64_t)ne, (uint64_t)tk);
}
static int64_t kont_call_sso_defer(int hl, int t2d, int pf) {
    return (int64_t)g_fn_sso_defer((uint8_t)hl, (uint8_t)t2d, (uint8_t)pf);
}
static int64_t kont_call_sso_lease(int sc, int sa, int hl, int64_t ev, int64_t av, int64_t tr, int64_t pr, int64_t sw, int64_t id) {
    return (int64_t)g_fn_sso_lease((uint8_t)sc, (uint8_t)sa, (uint8_t)hl,
                                   (uint64_t)ev, (uint64_t)av, (uint64_t)tr, (uint64_t)pr, (uint64_t)sw, (uint64_t)id);
}
static int64_t kont_call_sso_wu(int ar, int64_t bw, int64_t uc, int64_t sk) {
    return (int64_t)g_fn_sso_wu((uint8_t)ar, (uint64_t)bw, (uint64_t)uc, (uint64_t)sk);
}
static int64_t kont_call_srm_mtp_turn(int ov, int sp, int mw, int mk,
                                      int64_t pr, int64_t sw, int64_t bh, int64_t sl,
                                      int64_t bc, int64_t sc, int64_t ne, int64_t tk) {
    return (int64_t)g_fn_srm_mtp_turn((uint8_t)ov, (uint8_t)sp, (uint8_t)mw, (uint8_t)mk,
                                      (uint64_t)pr, (uint64_t)sw, (uint64_t)bh, (uint64_t)sl,
                                      (uint64_t)bc, (uint64_t)sc, (uint64_t)ne, (uint64_t)tk);
}
static int64_t kont_call_srm_dyn_slot(int hd, int ov, int ca, int ro, int64_t pr, int64_t sw) {
    return (int64_t)g_fn_srm_dyn_slot((uint8_t)hd, (uint8_t)ov, (uint8_t)ca, (uint8_t)ro,
                                      (uint64_t)pr, (uint64_t)sw);
}
static int64_t kont_call_srm_repl(int t1, int sg, int vp, int64_t pr, int64_t sw,
                                  int64_t rl, int64_t sc, int64_t ca, int64_t va, int64_t hy) {
    return (int64_t)g_fn_srm_repl((uint8_t)t1, (uint8_t)sg, (uint8_t)vp,
                                  (uint64_t)pr, (uint64_t)sw, (uint64_t)rl, (uint64_t)sc,
                                  (uint64_t)ca, (uint64_t)va, (uint64_t)hy);
}
static int64_t kont_call_srm_t2_blit(int cls, int inf, int64_t sc, int64_t t2s, int64_t stc,
                                     int64_t t2l, int64_t tgl, int64_t t2e, int64_t tge,
                                     int64_t t2ep, int64_t cep) {
    return (int64_t)g_fn_srm_t2_blit((uint8_t)cls, (uint8_t)inf,
                                     (uint64_t)sc, (uint64_t)t2s, (uint64_t)stc,
                                     (uint64_t)t2l, (uint64_t)tgl, (uint64_t)t2e, (uint64_t)tge,
                                     (uint64_t)t2ep, (uint64_t)cep);
}
static int64_t kont_call_esd_df_load(int hc, int64_t tr, int64_t av, int64_t bf, int64_t df, int64_t pr, int64_t sw) {
    return (int64_t)g_fn_esd_df_load((uint8_t)hc, (uint64_t)tr, (uint64_t)av, (uint64_t)bf, (uint64_t)df, (uint64_t)pr, (uint64_t)sw);
}
static int64_t kont_call_esd_fused_1cb(int cl, int hr, int t2, int64_t b, int64_t mb, int64_t cd, int64_t sl, int64_t ef, int64_t ne, int64_t tk) {
    return (int64_t)g_fn_esd_fused_1cb((uint8_t)cl, (uint8_t)hr, (uint8_t)t2,
                                       (uint64_t)b, (uint64_t)mb, (uint64_t)cd, (uint64_t)sl, (uint64_t)ef, (uint64_t)ne, (uint64_t)tk);
}
static int64_t kont_call_esd_df_fast(int ir, int t2, int co, int64_t pr, int64_t sw, int64_t sl, int64_t ef, int64_t ne, int64_t tk) {
    return (int64_t)g_fn_esd_df_fast((uint8_t)ir, (uint8_t)t2, (uint8_t)co,
                                     (uint64_t)pr, (uint64_t)sw, (uint64_t)sl, (uint64_t)ef, (uint64_t)ne, (uint64_t)tk);
}
static int64_t kont_call_esd_mtp_cap(int ov, int sp, int64_t cf, int64_t en, int64_t sl, int64_t ef, int64_t ne) {
    return (int64_t)g_fn_esd_mtp_cap((uint8_t)ov, (uint8_t)sp, (uint64_t)cf, (uint64_t)en, (uint64_t)sl, (uint64_t)ef, (uint64_t)ne);
}
static int64_t kont_call_esd_mtp_ewma(int ri, int rp, int64_t pr, int64_t sw) {
    return (int64_t)g_fn_esd_mtp_ewma((uint8_t)ri, (uint8_t)rp, (uint64_t)pr, (uint64_t)sw);
}
static int64_t kont_call_esd_ws_target(int64_t sc, int64_t bc, int64_t ne, int64_t tk, int64_t ob) {
    return (int64_t)g_fn_esd_ws_target((uint64_t)sc, (uint64_t)bc, (uint64_t)ne, (uint64_t)tk, (uint64_t)ob);
}
static int64_t kont_call_swu_spec_fl(int sg, int64_t rk, int64_t rf, int64_t b) {
    return (int64_t)g_fn_swu_spec_fl((uint8_t)sg, (uint64_t)rk, (uint64_t)rf, (uint64_t)b);
}
static int64_t kont_call_swu_ucap(int sg, int64_t fl, int64_t b, int64_t tk, int64_t ec, int64_t ne, int64_t cp) {
    return (int64_t)g_fn_swu_ucap((uint8_t)sg, (uint64_t)fl, (uint64_t)b, (uint64_t)tk, (uint64_t)ec, (uint64_t)ne, (uint64_t)cp);
}
static int64_t kont_call_swu_lm_fuse(int sg, int fm, int64_t b, int64_t cap, int64_t ne, int64_t cc) {
    return (int64_t)g_fn_swu_lm_fuse((uint8_t)sg, (uint8_t)fm, (uint64_t)b, (uint64_t)cap, (uint64_t)ne, (uint64_t)cc);
}
static int64_t kont_call_swu_dag(int de, int ot, int sg, int64_t b, int64_t cap, int64_t ne) {
    return (int64_t)g_fn_swu_dag((uint8_t)de, (uint8_t)ot, (uint8_t)sg, (uint64_t)b, (uint64_t)cap, (uint64_t)ne);
}
static int64_t kont_call_swu_blit(int cl, int pf, int t1, int ins, int inf,
                                  int64_t b, int64_t pr, int64_t sw, int64_t sc, int64_t sl,
                                  int64_t t2s, int64_t stc, int64_t gep, int64_t cep,
                                  int64_t wb, int64_t mwb, int64_t ca, int64_t va, int64_t hy) {
    return (int64_t)g_fn_swu_blit((uint8_t)cl, (uint8_t)pf, (uint8_t)t1, (uint8_t)ins, (uint8_t)inf,
                                  (uint64_t)b, (uint64_t)pr, (uint64_t)sw, (uint64_t)sc, (uint64_t)sl,
                                  (uint64_t)t2s, (uint64_t)stc, (uint64_t)gep, (uint64_t)cep,
                                  (uint64_t)wb, (uint64_t)mwb, (uint64_t)ca, (uint64_t)va, (uint64_t)hy);
}
static int64_t kont_call_swu_ws_tgt(int hsd, int64_t sc, int64_t bc, int64_t ne, int64_t tk, int64_t ob) {
    return (int64_t)g_fn_swu_ws_tgt((uint8_t)hsd, (uint64_t)sc, (uint64_t)bc, (uint64_t)ne, (uint64_t)tk, (uint64_t)ob);
}
static int64_t kont_call_swu_cert(int ar, int ps, int isp, int fr,
                                  int64_t cg, int64_t cf, int64_t dw, int64_t hm, int64_t mg) {
    return (int64_t)g_fn_swu_cert((uint8_t)ar, (uint8_t)ps, (uint8_t)isp, (uint8_t)fr,
                                  (uint64_t)cg, (uint64_t)cf, (uint64_t)dw, (uint64_t)hm, (uint64_t)mg);
}
static int64_t kont_call_eqd_part(int q2s, int64_t sm, int64_t bc, int64_t nl, int64_t ne,
                                  int64_t tk, int64_t q4k, int64_t q2k) {
    return (int64_t)g_fn_eqd_part((uint8_t)q2s, (uint64_t)sm, (uint64_t)bc, (uint64_t)nl,
                                  (uint64_t)ne, (uint64_t)tk, (uint64_t)q4k, (uint64_t)q2k);
}
static int64_t kont_call_eqd_addr(int nz, int isq2, int64_t fl) {
    return (int64_t)g_fn_eqd_addr((uint8_t)nz, (uint8_t)isq2, (uint64_t)fl);
}
static int64_t kont_call_eqd_blit(int cl, int pf, int t1, int iq4, int iq2, int inf,
                                  int64_t rk, int64_t b, int64_t pr, int64_t sw,
                                  int64_t q4c, int64_t q4l, int64_t q2c, int64_t q2l,
                                  int64_t t2s, int64_t stc, int64_t gep, int64_t cep,
                                  int64_t wb, int64_t mwb, int64_t ca, int64_t va4, int64_t va2, int64_t hy) {
    return (int64_t)g_fn_eqd_blit((uint8_t)cl, (uint8_t)pf, (uint8_t)t1, (uint8_t)iq4, (uint8_t)iq2, (uint8_t)inf,
                                  (uint64_t)rk, (uint64_t)b, (uint64_t)pr, (uint64_t)sw,
                                  (uint64_t)q4c, (uint64_t)q4l, (uint64_t)q2c, (uint64_t)q2l,
                                  (uint64_t)t2s, (uint64_t)stc, (uint64_t)gep, (uint64_t)cep,
                                  (uint64_t)wb, (uint64_t)mwb, (uint64_t)ca, (uint64_t)va4, (uint64_t)va2, (uint64_t)hy);
}
static int64_t kont_call_eqd_resize(int cl, int act, int64_t pr, int64_t sw, int64_t cur, int64_t wnt) {
    return (int64_t)g_fn_eqd_resize((uint8_t)cl, (uint8_t)act, (uint64_t)pr, (uint64_t)sw, (uint64_t)cur, (uint64_t)wnt);
}
static int64_t kont_call_eqd_cert(int ar, int ps, int isp, int fr,
                                  int64_t cg, int64_t cf, int64_t dw, int64_t hm, int64_t mg) {
    return (int64_t)g_fn_eqd_cert((uint8_t)ar, (uint8_t)ps, (uint8_t)isp, (uint8_t)fr,
                                  (uint64_t)cg, (uint64_t)cf, (uint64_t)dw, (uint64_t)hm, (uint64_t)mg);
}
static int64_t kont_call_eqd_ucap(int sg, int64_t fl, int64_t b, int64_t tk,
                                  int64_t ec, int64_t q2l, int64_t ne, int64_t cp) {
    return (int64_t)g_fn_eqd_ucap((uint8_t)sg, (uint64_t)fl, (uint64_t)b, (uint64_t)tk,
                                  (uint64_t)ec, (uint64_t)q2l, (uint64_t)ne, (uint64_t)cp);
}
static int64_t kont_call_eqd_root_fl(int sg, int64_t rk, int64_t fl, int64_t b, int64_t ec, int64_t ne) {
    return (int64_t)g_fn_eqd_root_fl((uint8_t)sg, (uint64_t)rk, (uint64_t)fl, (uint64_t)b, (uint64_t)ec, (uint64_t)ne);
}
static int64_t kont_call_aqs_wf_part(int q2s, int64_t sm, int64_t bc, int64_t nl, int64_t ne,
                                     int64_t tk, int64_t q4k, int64_t q2k, int64_t ws) {
    return (int64_t)g_fn_aqs_wf_part((uint8_t)q2s, (uint64_t)sm, (uint64_t)bc, (uint64_t)nl,
                                     (uint64_t)ne, (uint64_t)tk, (uint64_t)q4k, (uint64_t)q2k, (uint64_t)ws);
}
static int64_t kont_call_aqs_t1_spill(int cl, int pf, int q2s, int ov, int iq4, int iq2,
                                      int64_t rk, int64_t pr, int64_t sw,
                                      int64_t q2c, int64_t q2l, int64_t ws, int64_t ms,
                                      int64_t oa, int64_t va, int64_t hy) {
    return (int64_t)g_fn_aqs_t1_spill((uint8_t)cl, (uint8_t)pf, (uint8_t)q2s, (uint8_t)ov, (uint8_t)iq4, (uint8_t)iq2,
                                      (uint64_t)rk, (uint64_t)pr, (uint64_t)sw,
                                      (uint64_t)q2c, (uint64_t)q2l, (uint64_t)ws, (uint64_t)ms,
                                      (uint64_t)oa, (uint64_t)va, (uint64_t)hy);
}
static int64_t kont_call_aqs_t1_prom(int t2, int q4s) {
    return (int64_t)g_fn_aqs_t1_prom((uint8_t)t2, (uint8_t)q4s);
}
static int64_t kont_call_aqs_prn_feed(int sens, int fr) {
    return (int64_t)g_fn_aqs_prn_feed((uint8_t)sens, (uint8_t)fr);
}
static int64_t kont_call_aqs_df_miss(int ir, int sf, int64_t pr, int64_t sw, int64_t sd, int64_t hd) {
    return (int64_t)g_fn_aqs_df_miss((uint8_t)ir, (uint8_t)sf, (uint64_t)pr, (uint64_t)sw, (uint64_t)sd, (uint64_t)hd);
}
static int64_t kont_call_aqs_h2_off(int64_t c) {
    return (int64_t)g_fn_aqs_h2_off((uint64_t)c);
}
static int64_t kont_call_aqs_sg_kib(int64_t H, int64_t ff) {
    return (int64_t)g_fn_aqs_sg_kib((uint64_t)H, (uint64_t)ff);
}
static int64_t kont_call_aqs_sg_b63(int agn, int aun, int agq, int auq, int64_t fl) {
    return (int64_t)g_fn_aqs_sg_b63((uint8_t)agn, (uint8_t)aun, (uint8_t)agq, (uint8_t)auq, (uint64_t)fl);
}
static int64_t kont_call_rdq_part(int q3s, int q2s, int64_t sm, int64_t bc, int64_t nl, int64_t ne,
                                  int64_t tk, int64_t q4k, int64_t q3k, int64_t q2k, int64_t ws) {
    return (int64_t)g_fn_rdq_part((uint8_t)q3s, (uint8_t)q2s, (uint64_t)sm, (uint64_t)bc, (uint64_t)nl,
                                  (uint64_t)ne, (uint64_t)tk, (uint64_t)q4k, (uint64_t)q3k, (uint64_t)q2k, (uint64_t)ws);
}
static int64_t kont_call_rdq_h2_off(int64_t c) {
    return (int64_t)g_fn_rdq_h2_off((uint64_t)c);
}
static int64_t kont_call_rdq_q3_kib(int64_t H, int64_t ff) {
    return (int64_t)g_fn_rdq_q3_kib((uint64_t)H, (uint64_t)ff);
}
static int64_t kont_call_rdq_tag_ok(int agn, int aun, int64_t tg, int64_t tu, int64_t fl) {
    return (int64_t)g_fn_rdq_tag_ok((uint8_t)agn, (uint8_t)aun, (uint64_t)tg, (uint64_t)tu, (uint64_t)fl);
}
static int64_t kont_call_rdq_mrow_ld(int64_t cnt) {
    return (int64_t)g_fn_rdq_mrow_ld((uint64_t)cnt);
}
static int64_t kont_call_rdq_gdn_ok(int ir, int sg, int64_t bp, int64_t pr, int64_t sw) {
    return (int64_t)g_fn_rdq_gdn_ok((uint8_t)ir, (uint8_t)sg, (uint64_t)bp, (uint64_t)pr, (uint64_t)sw);
}
static int64_t kont_call_rdq_anc_ok(int lo, int hr, int oc, int64_t ll, int64_t sl, int64_t lc, int64_t cp) {
    return (int64_t)g_fn_rdq_anc_ok((uint8_t)lo, (uint8_t)hr, (uint8_t)oc, (uint64_t)ll, (uint64_t)sl, (uint64_t)lc, (uint64_t)cp);
}
static int64_t kont_call_rdq_ref_ok(int64_t oe, int64_t le, int64_t pr, int64_t sw) {
    return (int64_t)g_fn_rdq_ref_ok((uint64_t)oe, (uint64_t)le, (uint64_t)pr, (uint64_t)sw);
}
static int64_t kont_call_rdq_rep_bud(int64_t cap) {
    return (int64_t)g_fn_rdq_rep_bud((uint64_t)cap);
}
static int64_t kont_call_ttp_pyr_bud(int q3s, int q2s, int64_t tram, int64_t av, int64_t bfl, int64_t bsg,
                                     int64_t bc, int64_t nl, int64_t ne, int64_t q4k, int64_t q2k,
                                     int64_t prs, int64_t swp) {
    return (int64_t)g_fn_ttp_pyr_bud((uint8_t)q3s, (uint8_t)q2s, (uint64_t)tram, (uint64_t)av, (uint64_t)bfl,
                                     (uint64_t)bsg, (uint64_t)bc, (uint64_t)nl, (uint64_t)ne, (uint64_t)q4k,
                                     (uint64_t)q2k, (uint64_t)prs, (uint64_t)swp);
}
static int64_t kont_call_ttp_tri_part(int q3s, int q2s, int64_t sm, int64_t bc, int64_t nl, int64_t ne,
                                      int64_t tk, int64_t q4k, int64_t q3k, int64_t q2k, int64_t ws) {
    return (int64_t)g_fn_ttp_tri_part((uint8_t)q3s, (uint8_t)q2s, (uint64_t)sm, (uint64_t)bc, (uint64_t)nl,
                                      (uint64_t)ne, (uint64_t)tk, (uint64_t)q4k, (uint64_t)q3k, (uint64_t)q2k, (uint64_t)ws);
}
static int64_t kont_call_ttp_row0_fl(int sg, int64_t rk, int64_t rf, int64_t B, int64_t ml, int64_t ne) {
    return (int64_t)g_fn_ttp_row0_fl((uint8_t)sg, (uint64_t)rk, (uint64_t)rf, (uint64_t)B, (uint64_t)ml, (uint64_t)ne);
}
static int64_t kont_call_ttp_mode_a(int sg, int cr, int64_t cap, int64_t ml, int64_t ne, int64_t B, int64_t cc) {
    return (int64_t)g_fn_ttp_mode_a((uint8_t)sg, (uint8_t)cr, (uint64_t)cap, (uint64_t)ml, (uint64_t)ne, (uint64_t)B, (uint64_t)cc);
}
static int64_t kont_call_ttp_ucap(int sg, int64_t fls, int64_t B, int64_t tk, int64_t ec, int64_t ml,
                                  int64_t cl, int64_t ne, int64_t cp) {
    return (int64_t)g_fn_ttp_ucap((uint8_t)sg, (uint64_t)fls, (uint64_t)B, (uint64_t)tk, (uint64_t)ec,
                                  (uint64_t)ml, (uint64_t)cl, (uint64_t)ne, (uint64_t)cp);
}
static int64_t kont_call_ttp_mma_ok(int64_t B, int64_t H, int64_t ffe) {
    return (int64_t)g_fn_ttp_mma_ok((uint64_t)B, (uint64_t)H, (uint64_t)ffe);
}
static int64_t kont_call_ttp_mma_rd(int64_t cnt) {
    return (int64_t)g_fn_ttp_mma_rd((uint64_t)cnt);
}
static int64_t kont_call_ttp_df_att(int act, int pdf, int kd, int esd, int64_t prs, int64_t swp) {
    return (int64_t)g_fn_ttp_df_att((uint8_t)act, (uint8_t)pdf, (uint8_t)kd, (uint8_t)esd, (uint64_t)prs, (uint64_t)swp);
}
static int64_t kont_call_ttp_sl_pw(int ir, int sc, int yld, int slv, int64_t kfr, int64_t vsz, int64_t prs, int64_t swp) {
    return (int64_t)g_fn_ttp_sl_pw((uint8_t)ir, (uint8_t)sc, (uint8_t)yld, (uint8_t)slv,
                                   (uint64_t)kfr, (uint64_t)vsz, (uint64_t)prs, (uint64_t)swp);
}
static int64_t kont_call_zpr_prn_mb(int valid, int64_t mm) {
    return (int64_t)g_fn_zpr_prn_mb((uint8_t)valid, (uint64_t)mm);
}
static int64_t kont_call_zpr_res_df(int ir, int fp, int cr, int64_t rk, int64_t prs, int64_t swp) {
    return (int64_t)g_fn_zpr_res_df((uint8_t)ir, (uint8_t)fp, (uint8_t)cr,
                                    (uint64_t)rk, (uint64_t)prs, (uint64_t)swp);
}
static int64_t kont_call_zpr_t16_obs(int ct, int tmb, int64_t ablk, int64_t obsb) {
    return (int64_t)g_fn_zpr_t16_obs((uint8_t)ct, (uint8_t)tmb, (uint64_t)ablk, (uint64_t)obsb);
}
static int64_t kont_call_zpr_probe(int64_t cfg, int64_t cur, int cal, int64_t ow, int rzm, int64_t ep, int64_t nk, int64_t mvc) {
    return (int64_t)g_fn_zpr_probe((uint64_t)cfg, (uint64_t)cur, (uint8_t)cal, (uint64_t)ow,
                                   (uint8_t)rzm, (uint64_t)ep, (uint64_t)nk, (uint64_t)mvc);
}
static int64_t kont_call_zpr_it16(int sl, int64_t lane, int64_t t8, int64_t t16) {
    return (int64_t)g_fn_zpr_it16((uint8_t)sl, (uint64_t)lane, (uint64_t)t8, (uint64_t)t16);
}
static int64_t kont_call_acp_ucap(int64_t B, int64_t rk, int lhv, int64_t lhm, int64_t bp) {
    return (int64_t)g_fn_acp_ucap((uint64_t)B, (uint64_t)rk, (uint8_t)lhv, (uint64_t)lhm, (uint64_t)bp);
}
static int64_t kont_call_acp_spec_fl(int res, int64_t rk, int64_t B, int64_t bf) {
    return (int64_t)g_fn_acp_spec_fl((uint8_t)res, (uint64_t)rk, (uint64_t)B, (uint64_t)bf);
}
static int64_t kont_call_acp_tau_st(int ir, int fp, int cr, int64_t cfrk, int64_t prs, int64_t swp) {
    return (int64_t)g_fn_acp_tau_st((uint8_t)ir, (uint8_t)fp, (uint8_t)cr,
                                    (uint64_t)cfrk, (uint64_t)prs, (uint64_t)swp);
}
static int64_t kont_call_acp_sunk_b2(int rzm, int sc, int64_t added, int64_t p1, int64_t t2, int64_t cobs) {
    return (int64_t)g_fn_acp_sunk_b2((uint8_t)rzm, (uint8_t)sc,
                                     (uint64_t)added, (uint64_t)p1, (uint64_t)t2, (uint64_t)cobs);
}
static int64_t kont_call_pcs_swap(int cl, int pf, int q2s, int64_t cfrk, int64_t prs, int64_t swp,
                                  int ov, int iq4, int iq2, int64_t q2c, int64_t q2l,
                                  int inq, int64_t islt, int hf) {
    return (int64_t)g_fn_pcs_swap((uint8_t)cl, (uint8_t)pf, (uint8_t)q2s,
                                  (uint64_t)cfrk, (uint64_t)prs, (uint64_t)swp,
                                  (uint8_t)ov, (uint8_t)iq4, (uint8_t)iq2,
                                  (uint64_t)q2c, (uint64_t)q2l,
                                  (uint8_t)inq, (uint64_t)islt, (uint8_t)hf);
}
static int64_t kont_call_pcs_tau16(int f16, int64_t t8, int64_t t16, int64_t obs) {
    return (int64_t)g_fn_pcs_tau16((uint8_t)f16, (uint64_t)t8, (uint64_t)t16, (uint64_t)obs);
}
static int64_t kont_call_pcs_frspec(int oov, int64_t kt, int64_t vs, int64_t bcap) {
    return (int64_t)g_fn_pcs_frspec((uint8_t)oov, (uint64_t)kt, (uint64_t)vs, (uint64_t)bcap);
}
static int64_t kont_call_pcs_tshift(int64_t st, int64_t op, int64_t np) {
    return (int64_t)g_fn_pcs_tshift((uint64_t)st, (uint64_t)op, (uint64_t)np);
}
static int64_t kont_call_ebc_wake(int64_t pr, int64_t bc, int lv, int64_t lh, int64_t bh) {
    return (int64_t)g_fn_ebc_wake((uint64_t)pr, (uint64_t)bc, (uint8_t)lv, (uint64_t)lh, (uint64_t)bh);
}
static int64_t kont_call_ebc_poll(int hs, int hp, int64_t pn, int64_t lpn) {
    return (int64_t)g_fn_ebc_poll((uint8_t)hs, (uint8_t)hp, (uint64_t)pn, (uint64_t)lpn);
}
static int64_t kont_call_ebc_tap_pf(int rlm, int64_t bs, int ft) {
    return (int64_t)g_fn_ebc_tap_pf((uint8_t)rlm, (uint64_t)bs, (uint8_t)ft);
}
static int64_t kont_call_ebc_prn_rf(int ovf, int64_t surv, int64_t vsz) {
    return (int64_t)g_fn_ebc_prn_rf((uint8_t)ovf, (uint64_t)surv, (uint64_t)vsz);
}
static int64_t kont_call_ebc_sunk_b2(int rzm, int sunk, int64_t aw, int64_t p1, int64_t cal, int64_t t2, int64_t co) {
    return (int64_t)g_fn_ebc_sunk_b2((uint8_t)rzm, (uint8_t)sunk, (uint64_t)aw, (uint64_t)p1, (uint64_t)cal, (uint64_t)t2, (uint64_t)co);
}
static int64_t kont_call_ebc_res_pause(int ie, int64_t cc, int64_t cp) {
    return (int64_t)g_fn_ebc_res_pause((uint8_t)ie, (uint64_t)cc, (uint64_t)cp);
}
static int64_t kont_call_cps_smooth_bud(int q3s, int q2s, int64_t tram, int64_t av, int64_t bfl, int64_t bsg,
                                        int64_t bc, int64_t nl, int64_t ne, int64_t q4k, int64_t q2k,
                                        int64_t prs, int64_t swp) {
    return (int64_t)g_fn_cps_smooth_bud((uint8_t)q3s, (uint8_t)q2s, (uint64_t)tram, (uint64_t)av, (uint64_t)bfl,
                                        (uint64_t)bsg, (uint64_t)bc, (uint64_t)nl, (uint64_t)ne, (uint64_t)q4k,
                                        (uint64_t)q2k, (uint64_t)prs, (uint64_t)swp);
}
static int64_t kont_call_cps_smooth_fcov(int q3s, int q2s, int64_t sm, int64_t bc, int64_t nl, int64_t ne, int64_t q3k, int64_t q2k) {
    return (int64_t)g_fn_cps_smooth_fcov((uint8_t)q3s, (uint8_t)q2s, (uint64_t)sm, (uint64_t)bc, (uint64_t)nl,
                                         (uint64_t)ne, (uint64_t)q3k, (uint64_t)q2k);
}
static int64_t kont_call_cps_smooth_part(int q3s, int q2s, int64_t sm, int64_t bc, int64_t nl, int64_t ne,
                                         int64_t tk, int64_t q4k, int64_t q3k, int64_t q2k, int64_t ws) {
    return (int64_t)g_fn_cps_smooth_part((uint8_t)q3s, (uint8_t)q2s, (uint64_t)sm, (uint64_t)bc, (uint64_t)nl,
                                         (uint64_t)ne, (uint64_t)tk, (uint64_t)q4k, (uint64_t)q3k, (uint64_t)q2k, (uint64_t)ws);
}
static int64_t kont_call_cps_runner_bkl(int hc, int ex, int hd, int df, int tp, int64_t rk) {
    return (int64_t)g_fn_cps_runner_bkl((uint8_t)hc, (uint8_t)ex, (uint8_t)hd, (uint8_t)df, (uint8_t)tp, (uint64_t)rk);
}
static int64_t kont_call_cps_cd_skip_inc(int hv, int hc, int zm, int op, int rp, int64_t va, int64_t ca) {
    return (int64_t)g_fn_cps_cd_skip_inc((uint8_t)hv, (uint8_t)hc, (uint8_t)zm, (uint8_t)op, (uint8_t)rp, (uint64_t)va, (uint64_t)ca);
}
static int64_t kont_call_cps_q2_guard(int hp, int64_t prev, int64_t dst, int64_t cap, int rok, int iq4) {
    return (int64_t)g_fn_cps_q2_guard((uint8_t)hp, (uint64_t)prev, (uint64_t)dst, (uint64_t)cap, (uint8_t)rok, (uint8_t)iq4);
}
static int64_t kont_call_cps_sl_tau_prior(int64_t lane, int slv, int64_t kfr, int64_t vsz) {
    return (int64_t)g_fn_cps_sl_tau_prior((uint64_t)lane, (uint8_t)slv, (uint64_t)kfr, (uint64_t)vsz);
}
static int64_t kont_call_cps_slab_cert_rk(int64_t ckc, int64_t flq) {
    return (int64_t)g_fn_cps_slab_cert_rk((uint64_t)ckc, (uint64_t)flq);
}
static int64_t kont_call_ssw_kmajor_db(int64_t bm, int64_t sw, int64_t ms) {
    return (int64_t)g_fn_ssw_kmajor_db((uint64_t)bm, (uint64_t)sw, (uint64_t)ms);
}
static int64_t kont_call_ssw_kmajor_q40(int64_t b, int64_t h, int64_t n) {
    return (int64_t)g_fn_ssw_kmajor_q40((uint64_t)b, (uint64_t)h, (uint64_t)n);
}
static int64_t kont_call_ssw_coal_admit(int cr, int64_t b, int64_t h, int64_t k, int64_t ym) {
    return (int64_t)g_fn_ssw_coal_admit((uint8_t)cr, (uint64_t)b, (uint64_t)h, (uint64_t)k, (uint64_t)ym);
}
static int64_t kont_call_ssw_ucap_pct(int64_t b, int64_t rk, int lhv, int64_t lhm, int64_t bp) {
    return (int64_t)g_fn_ssw_ucap_pct((uint64_t)b, (uint64_t)rk, (uint8_t)lhv, (uint64_t)lhm, (uint64_t)bp);
}
static int64_t kont_call_ssw_spec_ucap(int rf, int64_t fl, int64_t b, int64_t k, int64_t e, int64_t cp) {
    return (int64_t)g_fn_ssw_spec_ucap((uint8_t)rf, (uint64_t)fl, (uint64_t)b, (uint64_t)k, (uint64_t)e, (uint64_t)cp);
}
static int64_t kont_call_ssw_cond_surv(int64_t pp, int64_t p0, int64_t p1, int64_t ep, int64_t d, int zm) {
    return (int64_t)g_fn_ssw_cond_surv((uint64_t)pp, (uint64_t)p0, (uint64_t)p1, (uint64_t)ep, (uint64_t)d, (uint8_t)zm);
}
static int64_t kont_call_ssw_flat_fill(int zm, int64_t bk, int64_t ad, int64_t tb, int64_t tc, int64_t eb, int64_t ec, int64_t co) {
    return (int64_t)g_fn_ssw_flat_fill((uint8_t)zm, (uint64_t)bk, (uint64_t)ad, (uint64_t)tb, (uint64_t)tc, (uint64_t)eb, (uint64_t)ec, (uint64_t)co);
}
static int64_t kont_call_ssw_dual_mode(int zm, int64_t ad, int64_t fd, int64_t p1f, int64_t p2f, int64_t ts, int64_t ep, int64_t tdf, int64_t tv, int64_t mc, int64_t t16, int64_t t32) {
    return (int64_t)g_fn_ssw_dual_mode((uint8_t)zm, (uint64_t)ad, (uint64_t)fd, (uint64_t)p1f, (uint64_t)p2f, (uint64_t)ts, (uint64_t)ep, (uint64_t)tdf, (uint64_t)tv, (uint64_t)mc, (uint64_t)t16, (uint64_t)t32);
}
static int64_t kont_call_ssw_hybrid_cap(int zm, int sw, int64_t dn, int64_t al, int64_t rm) {
    return (int64_t)g_fn_ssw_hybrid_cap((uint8_t)zm, (uint8_t)sw, (uint64_t)dn, (uint64_t)al, (uint64_t)rm);
}
static int64_t kont_call_ssw_router_amx(int64_t b, int64_t e, int64_t h) {
    return (int64_t)g_fn_ssw_router_amx((uint64_t)b, (uint64_t)e, (uint64_t)h);
}
static int64_t kont_call_ssw_wide_pk32(int ig, int rz, int64_t b, int64_t h, int64_t n) {
    return (int64_t)g_fn_ssw_wide_pk32((uint8_t)ig, (uint8_t)rz, (uint64_t)b, (uint64_t)h, (uint64_t)n);
}
static int64_t kont_call_ssw_cold_split_cnt(int eq2, int q3m, int cp, int64_t b) {
    return (int64_t)g_fn_ssw_cold_split_cnt((uint8_t)eq2, (uint8_t)q3m, (uint8_t)cp, (uint64_t)b);
}
static int64_t kont_call_ssw_sunk_rescue(int zm, int ps, int64_t aw, int64_t p1, int64_t ep, int64_t cb2, int64_t t2, int64_t t4, int64_t co) {
    return (int64_t)g_fn_ssw_sunk_rescue((uint8_t)zm, (uint8_t)ps, (uint64_t)aw, (uint64_t)p1, (uint64_t)ep, (uint64_t)cb2, (uint64_t)t2, (uint64_t)t4, (uint64_t)co);
}
END-C
)
  (define %oracle-load! (c-lambda (UTF-8-string UTF-8-string) int "kont_oracle_load"))
  (define %lean-resync-action (c-lambda (int int int int64 int64 int64) int64 "kont_call_resync"))
  (define %lean-adaptive-root-width (c-lambda (int64 int64 int64 int64 int64 int64 int64 int) int64 "kont_call_root_w"))
  (define %lean-neural-horizon-depth (c-lambda (int int64 int64 int64 int64) int64 "kont_call_horizon"))
  (define %lean-adaptive-scratch-width (c-lambda (int64 int64 int64 int64 int64 int64) int64 "kont_call_scratch"))
  (define %lean-ewma-update-bps (c-lambda (int64 int64 int64) int64 "kont_call_ewma"))
  (define %lean-calibrator-regime (c-lambda (int64 int64 int64) int64 "kont_call_regime"))
  (define %lean-sc3-union-cap (c-lambda (int int64 int64 int64 int64) int64 "kont_call_sc3_ucap"))
  (define %lean-quotient-prefix-accept (c-lambda (int int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_quot_acc"))
  (define %lean-coexistent-budget-and-quantum (c-lambda (int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_coexist"))
  (define %lean-latent-bellman-verdict (c-lambda (int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_latent"))
  (define %lean-sgpt-fault-dispatch-mode (c-lambda (int64 int64 int64) int64 "kont_call_sgpt_mode"))
  (define %lean-cot-turn-compaction-plan (c-lambda (int int int64 int64 int64) int64 "kont_call_cot_plan"))
  (define %lean-plasticity-commit-gate (c-lambda (int int int int64 int64 int64 int64 int64 int64) int64 "kont_call_plast_gate"))
  (define %lean-l0-morphism-admissible (c-lambda (int int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_l0_admit"))
  (define %lean-b3-slab-admitted (c-lambda (int int int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_b3_slab"))
  (define %lean-b3-takeover-select (c-lambda (int int int64 int64) int64 "kont_call_b3_sel"))
  (define %lean-b3-replay-plan (c-lambda (int int int int64 int64 int64 int64 int64) int64 "kont_call_b3_rep"))
  (define %lean-b1-cartridge-verdict (c-lambda (int int int int int int int64 int64 int64 int64 int64 int64) int64 "kont_call_b1_verd"))
  (define %lean-targeted-margin-mode (c-lambda (int64 int64 int64 int64) int64 "kont_call_tmode"))
  (define %lean-cross-vocab-seq-step (c-lambda (int int64 int64 int64) int64 "kont_call_xv_step"))
  (define %lean-cross-vocab-seq-verdict (c-lambda (int64 int64 int64 int64) int64 "kont_call_xv_verd"))
  (define %lean-federated-l0-promotion (c-lambda (int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_fed_l0"))
  (define %lean-template-prefix-align (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_tpl_align"))
  (define %lean-b3-cutset-cadence (c-lambda (int64 int64 int64 int64 int64) int64 "kont_call_b3_cad"))
  (define %lean-b3-lease-retry (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_b3_retry"))
  (define %lean-live-fed-boot (c-lambda (int int64 int64 int64 int64) int64 "kont_call_fed_boot"))
  (define %lean-cold-expert-trim (c-lambda (int int int64 int64 int64 int64 int64) int64 "kont_call_cold_trim"))
  (define %lean-daemon-tier1-admit (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_daemon_t1"))
  (define %lean-b3-cadence-healthy (c-lambda (int64 int64 int64 int64) int64 "kont_call_b3_health"))
  (define %lean-contention-backoff-budget (c-lambda (int64 int64 int64) int64 "kont_call_backoff_bud"))
  (define %lean-cold-trim-dispatch-mode (c-lambda (int int64 int64 int64 int64) int64 "kont_call_trim_mode"))
  (define %lean-cold-stride-selected-count (c-lambda (int int64 int64 int64) int64 "kont_call_stride_cnt"))
  (define %lean-delimited-gw-pre-gpu-route (c-lambda (int int int int int int int int) int64 "kont_call_dg_route"))
  (define %lean-dag-desc-digest-admitted (c-lambda (int unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int64 "kont_call_dag_dig"))
  (define %lean-wtc-probe-admission (c-lambda (int int int int64 int64 int64 int64 int64 int64) int64 "kont_call_wtc_probe"))
  (define %lean-wtc-trim-snapshot-accept (c-lambda (int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_wtc_trim_acc"))
  (define %lean-wtc-b3-cadence-step (c-lambda (int64 int64 int64 int64) int64 "kont_call_wtc_b3_step"))
  (define %lean-lumi-rss-plan-pack (c-lambda (int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_lumi_plan"))
  (define %lean-lumi-slab-replace (c-lambda (int int int int64 int64 int64 int64 int64) int64 "kont_call_lumi_repl"))
  (define %lean-lumi-shannon-utility (c-lambda (int int int64 int64 int64) int64 "kont_call_lumi_util"))
  (define %lean-host-probe-action (c-lambda (int int int64 int64 int64) int64 "kont_call_probe_act"))
  (define %lean-oeh-adaptive-envelope-pack (c-lambda (int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) unsigned-int64 "kont_call_oeh_env"))
  (define %lean-oeh-ontology-action (c-lambda (int int int int64 int64 int64 int64 int64) int64 "kont_call_oeh_ont"))
  (define %lean-oeh-continuous-hotreload (c-lambda (int int int int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_oeh_hot"))
  (define %lean-oeh-overlap-pack (c-lambda (int int64 int64 int64 int64 int64) unsigned-int64 "kont_call_oeh_ovl"))
  (define %lean-sso-split-surge (c-lambda (int int int int int int int int int int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_sso_split"))
  (define %lean-sso-lumi-defer (c-lambda (int int int) int64 "kont_call_sso_defer"))
  (define %lean-sso-session-lease (c-lambda (int int int int64 int64 int64 int64 int64 int64) int64 "kont_call_sso_lease"))
  (define %lean-sso-wave-union (c-lambda (int int64 int64 int64) int64 "kont_call_sso_wu"))
  (define %lean-srm-surge-mtp-turn (c-lambda (int int int int int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_srm_mtp_turn"))
  (define %lean-srm-dynamic-mtp-slot (c-lambda (int int int int int64 int64) int64 "kont_call_srm_dyn_slot"))
  (define %lean-srm-surge-replace (c-lambda (int int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_srm_repl"))
  (define %lean-srm-t2-surge-blit (c-lambda (int int int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_srm_t2_blit"))
  (define %lean-esd-dflash-load (c-lambda (int int64 int64 int64 int64 int64 int64) int64 "kont_call_esd_df_load"))
  (define %lean-esd-fused-1cb (c-lambda (int int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_esd_fused_1cb"))
  (define %lean-esd-dflash-fastpath (c-lambda (int int int int64 int64 int64 int64 int64 int64) int64 "kont_call_esd_df_fast"))
  (define %lean-esd-mtp-rollout-cap (c-lambda (int int int64 int64 int64 int64 int64) int64 "kont_call_esd_mtp_cap"))
  (define %lean-esd-mtp-preserve-ewma (c-lambda (int int int64 int64) int64 "kont_call_esd_mtp_ewma"))
  (define %lean-esd-surge-ws-target (c-lambda (int64 int64 int64 int64 int64) int64 "kont_call_esd_ws_target"))
  (define %lean-swu-spec-floor (c-lambda (int int64 int64 int64) int64 "kont_call_swu_spec_fl"))
  (define %lean-swu-union-cap (c-lambda (int int64 int64 int64 int64 int64 int64) int64 "kont_call_swu_ucap"))
  (define %lean-swu-lmhead-fuse (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_swu_lm_fuse"))
  (define %lean-swu-concurrent-dag (c-lambda (int int int int64 int64 int64) int64 "kont_call_swu_dag"))
  (define %lean-swu-midturn-blit (c-lambda (int int int int int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_swu_blit"))
  (define %lean-swu-ws-target (c-lambda (int int64 int64 int64 int64 int64) int64 "kont_call_swu_ws_tgt"))
  (define %lean-swu-cert-next (c-lambda (int int int int int64 int64 int64 int64 int64) int64 "kont_call_swu_cert"))
  (define %lean-eqd-dual-tier-part (c-lambda (int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_eqd_part"))
  (define %lean-eqd-tagged-addr (c-lambda (int int int64) int64 "kont_call_eqd_addr"))
  (define %lean-eqd-midturn-blit (c-lambda (int int int int int int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_eqd_blit"))
  (define %lean-eqd-retained-resize (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_eqd_resize"))
  (define %lean-eqd-span-cert (c-lambda (int int int int int64 int64 int64 int64 int64) int64 "kont_call_eqd_cert"))
  (define %lean-eqd-spec-ucap (c-lambda (int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_eqd_ucap"))
  (define %lean-eqd-root-fl (c-lambda (int int64 int64 int64 int64 int64) int64 "kont_call_eqd_root_fl"))
  (define %lean-aqs-waterfill-part (c-lambda (int int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_aqs_wf_part"))
  (define %lean-aqs-t1-spill (c-lambda (int int int int int int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_aqs_t1_spill"))
  (define %lean-aqs-t1-promote-src (c-lambda (int int) int64 "kont_call_aqs_t1_prom"))
  (define %lean-aqs-pruner-feed (c-lambda (int int) int64 "kont_call_aqs_prn_feed"))
  (define %lean-aqs-dflash-miss (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_aqs_df_miss"))
  (define %lean-aqs-half2-off (c-lambda (int64) int64 "kont_call_aqs_h2_off"))
  (define %lean-aqs-split-q2-kib (c-lambda (int64 int64) int64 "kont_call_aqs_sg_kib"))
  (define %lean-aqs-split-bit63 (c-lambda (int int int int int64) int64 "kont_call_aqs_sg_b63"))
  (define %lean-rdq-tier-part (c-lambda (int int int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_rdq_part"))
  (define %lean-rdq-h2-off (c-lambda (int64) int64 "kont_call_rdq_h2_off"))
  (define %lean-rdq-q3-kib (c-lambda (int64 int64) int64 "kont_call_rdq_q3_kib"))
  (define %lean-rdq-tag-ok (c-lambda (int int int64 int64 int64) int64 "kont_call_rdq_tag_ok"))
  (define %lean-rdq-mrow-ld (c-lambda (int64) int64 "kont_call_rdq_mrow_ld"))
  (define %lean-rdq-gdn-ok (c-lambda (int int int64 int64 int64) int64 "kont_call_rdq_gdn_ok"))
  (define %lean-rdq-anc-ok (c-lambda (int int int int64 int64 int64 int64) int64 "kont_call_rdq_anc_ok"))
  (define %lean-rdq-ref-ok (c-lambda (int64 int64 int64 int64) int64 "kont_call_rdq_ref_ok"))
  (define %lean-rdq-rep-bud (c-lambda (int64) int64 "kont_call_rdq_rep_bud"))
  (define %lean-ttp-pyr-bud (c-lambda (int int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_ttp_pyr_bud"))
  (define %lean-ttp-tri-part (c-lambda (int int int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_ttp_tri_part"))
  (define %lean-ttp-row0-fl (c-lambda (int int64 int64 int64 int64 int64) int64 "kont_call_ttp_row0_fl"))
  (define %lean-ttp-mode-a (c-lambda (int int int64 int64 int64 int64 int64) int64 "kont_call_ttp_mode_a"))
  (define %lean-ttp-ucap (c-lambda (int int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_ttp_ucap"))
  (define %lean-ttp-mma-ok (c-lambda (int64 int64 int64) int64 "kont_call_ttp_mma_ok"))
  (define %lean-ttp-mma-rd (c-lambda (int64) int64 "kont_call_ttp_mma_rd"))
  (define %lean-ttp-df-att (c-lambda (int int int int int64 int64) int64 "kont_call_ttp_df_att"))
  (define %lean-ttp-sl-pw (c-lambda (int int int int int64 int64 int64 int64) int64 "kont_call_ttp_sl_pw"))
  (define %lean-zpr-pruner-mbits (c-lambda (int int64) int64 "kont_call_zpr_prn_mb"))
  (define %lean-zpr-resident-df (c-lambda (int int int int64 int64 int64) int64 "kont_call_zpr_res_df"))
  (define %lean-zpr-tau16-obs (c-lambda (int int int64 int64) int64 "kont_call_zpr_t16_obs"))
  (define %lean-zpr-wide-probe (c-lambda (int64 int64 int int64 int int64 int64 int64) int64 "kont_call_zpr_probe"))
  (define %lean-zpr-init-tau16 (c-lambda (int int64 int64 int64) int64 "kont_call_zpr_it16"))
  (define %lean-acp-union-cap-pct (c-lambda (int64 int64 int int64 int64) int64 "kont_call_acp_ucap"))
  (define %lean-acp-resident-spec-fl (c-lambda (int int64 int64 int64) int64 "kont_call_acp_spec_fl"))
  (define %lean-acp-tau-stable (c-lambda (int int int int64 int64 int64) int64 "kont_call_acp_tau_st"))
  (define %lean-acp-sunk-b2 (c-lambda (int int int64 int64 int64 int64) int64 "kont_call_acp_sunk_b2"))
  (define %lean-pcs-t1-q3-swap (c-lambda (int int int int64 int64 int64 int int int int64 int64 int int64 int) int64 "kont_call_pcs_swap"))
  (define %lean-pcs-tau16-milli (c-lambda (int int64 int64 int64) int64 "kont_call_pcs_tau16"))
  (define %lean-pcs-draft-frspec-k (c-lambda (int int64 int64 int64) int64 "kont_call_pcs_frspec"))
  (define %lean-pcs-topic-shift-reset (c-lambda (int64 int64 int64) int64 "kont_call_pcs_tshift"))
  (define %lean-ebc-calm-wakeup (c-lambda (int64 int64 int int64 int64) int64 "kont_call_ebc_wake"))
  (define %lean-ebc-dual-poll (c-lambda (int int int64 int64) int64 "kont_call_ebc_poll"))
  (define %lean-ebc-tap-prefill (c-lambda (int int64 int) int64 "kont_call_ebc_tap_pf"))
  (define %lean-ebc-pruner-roofline (c-lambda (int int64 int64) int64 "kont_call_ebc_prn_rf"))
  (define %lean-ebc-sunk-b2 (c-lambda (int int int64 int64 int64 int64 int64) int64 "kont_call_ebc_sunk_b2"))
  (define %lean-ebc-res-pause (c-lambda (int int64 int64) int64 "kont_call_ebc_res_pause"))
  (define %lean-cps-smooth-bud (c-lambda (int int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_cps_smooth_bud"))
  (define %lean-cps-smooth-fcov (c-lambda (int int int64 int64 int64 int64 int64 int64) int64 "kont_call_cps_smooth_fcov"))
  (define %lean-cps-smooth-part (c-lambda (int int int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_cps_smooth_part"))
  (define %lean-cps-runner-bkl (c-lambda (int int int int int int64) int64 "kont_call_cps_runner_bkl"))
  (define %lean-cps-cd-skip-inc (c-lambda (int int int int int int64 int64) int64 "kont_call_cps_cd_skip_inc"))
  (define %lean-cps-q2-guard (c-lambda (int int64 int64 int64 int int) int64 "kont_call_cps_q2_guard"))
  (define %lean-cps-sl-tau-prior (c-lambda (int64 int int64 int64) int64 "kont_call_cps_sl_tau_prior"))
  (define %lean-cps-slab-cert-rk (c-lambda (int64 int64) int64 "kont_call_cps_slab_cert_rk"))
  (define %lean-ssw-kmajor-db (c-lambda (int64 int64 int64) int64 "kont_call_ssw_kmajor_db"))
  (define %lean-ssw-kmajor-q40 (c-lambda (int64 int64 int64) int64 "kont_call_ssw_kmajor_q40"))
  (define %lean-ssw-coal-admit (c-lambda (int int64 int64 int64 int64) int64 "kont_call_ssw_coal_admit"))
  (define %lean-ssw-ucap-pct (c-lambda (int64 int64 int int64 int64) int64 "kont_call_ssw_ucap_pct"))
  (define %lean-ssw-spec-ucap (c-lambda (int int64 int64 int64 int64 int64) int64 "kont_call_ssw_spec_ucap"))
  (define %lean-ssw-cond-surv (c-lambda (int64 int64 int64 int64 int64 int) int64 "kont_call_ssw_cond_surv"))
  (define %lean-ssw-flat-fill (c-lambda (int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_ssw_flat_fill"))
  (define %lean-ssw-dual-mode (c-lambda (int int64 int64 int64 int64 int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_ssw_dual_mode"))
  (define %lean-ssw-hybrid-cap (c-lambda (int int int64 int64 int64) int64 "kont_call_ssw_hybrid_cap"))
  (define %lean-ssw-router-amx (c-lambda (int64 int64 int64) int64 "kont_call_ssw_router_amx"))
  (define %lean-ssw-wide-pk32 (c-lambda (int int int64 int64 int64) int64 "kont_call_ssw_wide_pk32"))
  (define %lean-ssw-cold-split-cnt (c-lambda (int int int int64) int64 "kont_call_ssw_cold_split_cnt"))
  (define %lean-ssw-sunk-rescue (c-lambda (int int int64 int64 int64 int64 int64 int64 int64) int64 "kont_call_ssw_sunk_rescue")))

(def (%lcg-next (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* (fxand s #x7fffff) 1103515245) 12345) #x3fffffff))

(def (%encode-resync-sym sym) => :fixnum
  (case sym ((noop) 0) ((sync-prefill) 1) ((rollback-prefix) 2) ((purge-reset) 3) (else -1)))

(def (%encode-regime-sym sym) => :fixnum
  (case sym ((fanout-guard) 0) ((balanced-adaptive) 1) ((aggressive-deep) 2) (else -1)))

(def (%resolve-oracle-dylib root) => :string
  (let ((cands (list (string-append root "/dev/proofs/lean/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle.dylib")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle.so")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libDomainEquivalenceOracle.dylib")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libDomainEquivalenceOracle.so"))))
    (:- (let lp ((xs cands))
          (cond ((null? xs) (car cands)) ((file-exists? (car xs)) (car xs)) (else (lp (cdr xs)))))
        :string)))

(def (%resolve-leanpoo-dylib root) => :string
  (let ((cands (list (string-append root "/dev/proofs/lean/.lake/packages/LeanPoo/.lake/build/lib/libLeanPoo_LeanPoo.dylib")
                     (string-append root "/dev/proofs/lean/.lake/packages/LeanPoo/.lake/build/lib/libLeanPoo_LeanPoo.so")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libLeanPoo_LeanPoo.dylib")
                     (string-append root "/dev/proofs/lean/.lake/build/lib/libLeanPoo_LeanPoo.so"))))
    (:- (let lp ((xs cands))
          (cond ((null? xs) "") ((file-exists? (car xs)) (car xs)) (else (lp (cdr xs)))))
        :string)))

(def (verify-all-lean-scheme-equivalences! (root : :string := ".") (samples : :fixnum := 10000)) => :fixnum
  (let ((lp-dylib (%resolve-leanpoo-dylib root))
        (dylib    (%resolve-oracle-dylib root)))
    (unless (fx= (%oracle-load! lp-dylib dylib) 1)
      (error "Failed to load native Lean DomainEquivalenceOracle dylib" dylib))
    (let* ((s 1337) (mismatches 0) (total 0)
           (next-r! (lambda (mod) (set! s (%lcg-next s)) (fxmodulo s mod)))
           (chk!    (lambda (tag scm ln ctx)
                      (set! total (fx+ total 1))
                      (unless (= scm ln)
                        (set! mismatches (fx+ mismatches 1))
                        (error (string-append "Lean/Scheme drift in " tag) (cons (cons scm ln) ctx))))))
      (let lp ((i 0))
        (when (fx< i samples)
          ;; 1. `classifyResyncAction`
          (let* ((so? (fx= (next-r! 2) 1)) (es? (fx= (next-r! 2) 1)) (cg? (fx= (next-r! 2) 1))
                 (db (next-r! 256)) (da (if (fx= (next-r! 4) 0) db (fx+ db (next-r! 256))))
                 (tp (if (fx= (next-r! 5) 0) da (next-r! 512))))
            (chk! "resync-action"
                  (%encode-resync-sym (mc.mcone-neural-spine-sync-action so? es? cg? db da tp))
                  (%lean-resync-action (if so? 1 0) (if es? 1 0) (if cg? 1 0) db da tp)
                  (list so? es? cg? db da tp)))
          ;; 2. `adaptiveRootWidth`
          (let* ((dr (fx+ 1 (next-r! 12))) (mr (next-r! 6)) (sc (fx+ 4 (next-r! 29)))
                 (pd (fx+ 1 (next-r! 20))) (mg (next-r! 10001)) (cm (next-r! 10001))
                 (nf (next-r! 6)) (en? (fx= (next-r! 2) 1)))
            (chk! "adaptive-root-width"
                  (mc.mcone-adaptive-root-width dr mr sc pd mg cm nf en?)
                  (%lean-adaptive-root-width dr mr sc pd mg cm nf (if en? 1 0))
                  (list dr mr sc pd mg cm nf en?)))
          ;; 3. `neuralHorizonDepth`
          (let* ((rec? (fx= (next-r! 2) 1)) (p1 (next-r! 10001)) (mg (next-r! 10001))
                 (ew (next-r! 10001)) (pl (next-r! 20)))
            (chk! "neural-horizon-depth"
                  (mc.mcone-neural-spine-horizon-budget rec? p1 mg ew pl)
                  (%lean-neural-horizon-depth (if rec? 1 0) p1 mg ew pl)
                  (list rec? p1 mg ew pl)))
          ;; 4. `adaptiveScratchWidth`
          (let* ((cw (next-r! 33)) (na (next-r! 33)) (pc (next-r! 65))
                 (ng (next-r! 40)) (rb (fx* 256 (next-r! 64))) (bb (fx* 65536 (next-r! 128))))
            (chk! "adaptive-scratch-width"
                  (wf.recur-replay-adaptive-scratch-width cw na pc ng rb bb)
                  (%lean-adaptive-scratch-width cw na pc ng rb bb)
                  (list cw na pc ng rb bb)))
          ;; 5. `ewmaUpdateBps`
          (let* ((cb (next-r! 12000)) (ob (next-r! 12000)) (ab (next-r! 10000)))
            (chk! "ewma-update-bps"
                  (mc.mcone-ewma-update-bps cb ob ab)
                  (%lean-ewma-update-bps cb ob ab)
                  (list cb ob ab)))
          ;; 6. `calibratorRegime`
          (let* ((ew (next-r! 10001)) (lo (next-r! 9999))
                 (hi (fx+ lo (fx+ 1 (next-r! (fx- 10000 lo)))))
                 (pol (.cc mc.MconeCalibratorPolicy. low-accept-bps: lo high-accept-bps: hi init-accept-bps: ew))
                 (cal (mc.new-mcone-calibrator-state policy: pol)))
            (chk! "calibrator-regime"
                  (%encode-regime-sym (mc.mcone-calibrator-regime cal))
                  (%lean-calibrator-regime ew lo hi)
                  (list ew lo hi)))
          ;; 7. `sc3SpeculativeUnionCap`
          (let* ((ov? (fx= (next-r! 2) 1)) (b (next-r! 17)) (k (next-r! 17))
                 (e (next-r! 260)) (h (next-r! 3000)))
            (chk! "sc3-union-cap"
                  (csp.sc3-speculative-union-cap ov? b k e h)
                  (%lean-sc3-union-cap (if ov? 1 0) b k e h)
                  (list ov? b k e h)))
          ;; 8. `quotientPrefixAccept`
          (let* ((ex? (fx= (next-r! 2) 1)) (dt (next-r! 32))
                 (wt (if (fx= (next-r! 4) 0) dt (next-r! 32)))
                 (dc (next-r! 8)) (wc (if (fx= (next-r! 2) 0) dc (next-r! 8)))
                 (cu (next-r! 20000)) (bh (next-r! 20000))
                 (dl (next-r! 20000)) (wl (fx+ dl (fx- (next-r! 1200) 600)))
                 (wl2 (fxmax 0 wl)) (eps (next-r! 700)))
            (chk! "quotient-prefix-accept"
                  (if (mc.quotient-prefix-accept? ex? dt wt dc wc cu bh dl wl2 eps) 1 0)
                  (%lean-quotient-prefix-accept (if ex? 1 0) dt wt dc wc cu bh dl wl2 eps)
                  (list ex? dt wt dc wc cu bh dl wl2 eps)))
          ;; 9. `coexistentBudgetAndQuantumPack`
          (let* ((tr (fx* 4096 (fx+ 1 (next-r! 16)))) (av (next-r! (fx+ tr 1)))
                 (mq (fx* 1024 (fx+ 1 (next-r! 40)))) (nl (next-r! 65))
                 (fw (next-r! 50)) (qm (next-r! 17)) (sw (next-r! 3)) (pl (next-r! 3)))
            (chk! "coexistent-budget-and-quantum"
                  (csp.coexistent-budget-and-quantum-pack tr av mq nl fw qm sw pl)
                  (%lean-coexistent-budget-and-quantum tr av mq nl fw qm sw pl)
                  (list tr av mq nl fw qm sw pl)))
          ;; 10. `latentBellmanVerdict`
          (let* ((ta? (fx= (next-r! 2) 1)) (rc (next-r! 2000)) (ra (fx+ 100 (next-r! 1500)))
                 (md (fx+ 1000 (next-r! 400))) (d1 (next-r! 200)) (d2 (next-r! 200))
                 (d3 (next-r! 200)) (eps (next-r! 100)) (si (next-r! 8)) (ms (fx+ 1 (next-r! 8)))
                 (lh (next-r! 2500)) (ch (next-r! 1500)) (tc (fx+ 1 (next-r! 500)))
                 (sc (next-r! 100)) (ca (next-r! 8)) (mg (next-r! 6)) (bw (fx+ 1 (next-r! 16))))
            (chk! "latent-bellman-verdict"
                  (ldl.latent-bellman-verdict ta? rc ra md d1 d2 d3 eps si ms lh ch tc sc ca mg bw)
                  (%lean-latent-bellman-verdict (if ta? 1 0) rc ra md d1 d2 d3 eps si ms lh ch tc sc ca mg bw)
                  (list ta? rc ra md d1 d2 d3 eps si ms lh ch tc sc ca mg bw)))
          ;; 11. `sgptFaultDispatchMode`
          (let* ((gr (next-r! 2000)) (vm (next-r! 2000)) (dt (next-r! 4000000)))
            (chk! "sgpt-fault-dispatch-mode"
                  (qsm.quaternary-sgpt-fault-dispatch-mode gr vm dt)
                  (%lean-sgpt-fault-dispatch-mode gr vm dt)
                  (list gr vm dt)))
          ;; 12. `cotTurnCompactionPlan`
          (let* ((ht? (fx= (next-r! 2) 1)) (sv? (fx= (next-r! 2) 1))
                 (ts (next-r! 2048)) (uf (next-r! 2048)) (bl (next-r! 512)))
            (chk! "cot-turn-compaction-plan"
                  (qsm.quaternary-cot-turn-compaction-plan ht? sv? ts uf bl)
                  (%lean-cot-turn-compaction-plan (if ht? 1 0) (if sv? 1 0) ts uf bl)
                  (list ht? sv? ts uf bl)))
          ;; 13. `plasticityQuiescentCommitGate`
          (let* ((q? (fx= (next-r! 2) 1)) (a? (fx= (next-r! 2) 1)) (b? (fx= (next-r! 2) 1))
                 (rk (next-r! 200)) (tc (next-r! 160)) (ds (next-r! 900)) (rs (next-r! 800))
                 (cm (if (fx= (next-r! 2) 0) #b1111 (next-r! 16))) (fm #b1111))
            (chk! "plasticity-quiescent-commit-gate"
                  (if (qsm.quaternary-plasticity-commit-gate q? a? b? rk tc ds rs cm fm) 1 0)
                  (%lean-plasticity-commit-gate (if q? 1 0) (if a? 1 0) (if b? 1 0) rk tc ds rs cm fm)
                  (list q? a? b? rk tc ds rs cm fm)))
          ;; 14. `l0MorphismAdmissible`
          (let* ((d? (fx= (next-r! 2) 1)) (n? (fx= (next-r! 2) 1)) (c? (fx= (next-r! 2) 1))
                 (ed (next-r! 10)) (ld (next-r! 10)) (ep (next-r! 10)) (lp (next-r! 10))
                 (rs (if (fx= (next-r! 3) 0) 0 (next-r! 4))) (rk (next-r! 180)) (tc 105))
            (chk! "l0-morphism-admissible"
                  (if (qsm.l0-serving-short-circuit-admissible? d? n? c? ed ld ep lp rs rk tc) 1 0)
                  (%lean-l0-morphism-admissible (if d? 1 0) (if n? 1 0) (if c? 1 0) ed ld ep lp rs rk tc)
                  (list d? n? c? ed ld ep lp rs rk tc)))
          ;; 15. `bucket3SplitMerkleSlabAdmitted`
          (let* ((w? (fx= (next-r! 2) 1)) (l? (fx= (next-r! 2) 1))
                 (f? (fx= (next-r! 2) 1)) (sp? (fx= (next-r! 2) 1))
                 (as (next-r! 4)) (ss (next-r! 3)) (si (next-r! 10)) (ts (next-r! 10))
                 (pb (if (fx= (next-r! 4) 0) (fx+ 8388500 (next-r! 120)) (next-r! 8000000)))
                 (rk (next-r! 140)) (tc 105))
            (chk! "bucket3-split-merkle-slab-admitted"
                  (if (qsm.bucket3-split-merkle-slab-admissible? w? l? f? sp? as ss si ts pb rk tc) 1 0)
                  (%lean-b3-slab-admitted (if w? 1 0) (if l? 1 0) (if f? 1 0) (if sp? 1 0) as ss si ts pb rk tc)
                  (list w? l? f? sp? as ss si ts pb rk tc)))
          ;; 16. `bucket3PingPongTakeoverSelect`
          (let* ((ok0? (fx= (next-r! 2) 1)) (ok1? (fx= (next-r! 2) 1))
                 (g0 (next-r! 20)) (g1 (next-r! 20)))
            (chk! "bucket3-pingpong-takeover-select"
                  (qsm.bucket3-pingpong-takeover-select ok0? ok1? g0 g1)
                  (%lean-b3-takeover-select (if ok0? 1 0) (if ok1? 1 0) g0 g1)
                  (list ok0? ok1? g0 g1)))
          ;; 17. `bucket3FailoverReplayPlan`
          (let* ((cc? (fx= (next-r! 2) 1)) (wo? (fx= (next-r! 2) 1)) (lo? (fx= (next-r! 2) 1))
                 (cp (next-r! 512)) (tp (fx+ cp (fx- (next-r! 32) 4))) (tp2 (fxmax 0 tp))
                 (sd (next-r! 32)) (td (next-r! 32)) (tc (if (fx= (next-r! 5) 0) 300 16)))
            (chk! "bucket3-failover-replay-plan"
                  (qsm.bucket3-failover-replay-plan cc? wo? lo? cp tp2 sd td tc)
                  (%lean-b3-replay-plan (if cc? 1 0) (if wo? 1 0) (if lo? 1 0) cp tp2 sd td tc)
                  (list cc? wo? lo? cp tp2 sd td tc)))
          ;; 18. `bucket1HeterogeneousCartridgeVerdict`
          (let* ((u? (fx= (next-r! 2) 1)) (m? (fx= (next-r! 2) 1))
                 (sv? (fx= (next-r! 2) 1)) (sw? (fx= (next-r! 2) 1))
                 (ht? (fx= (next-r! 2) 1)) (av? (fx= (next-r! 2) 1))
                 (ek (next-r! 4)) (pb (if (fx= (next-r! 5) 0) (fx+ 65460 (next-r! 40)) (next-r! 65472)))
                 (rk (next-r! 130)) (tc 105)
                 (bm (fx+ 999800 (next-r! 400))) (eh (fx+ 1 (next-r! 40))))
            (chk! "bucket1-heterogeneous-cartridge-verdict"
                  (qsm.bucket1-heterogeneous-cartridge-verdict u? ek pb m? rk tc sv? sw? ht? av? bm eh)
                  (%lean-b1-cartridge-verdict (if u? 1 0) (if m? 1 0) (if sv? 1 0) (if sw? 1 0)
                                              (if ht? 1 0) (if av? 1 0) ek pb rk tc bm eh)
                  (list u? ek pb m? rk tc sv? sw? ht? av? bm eh)))
          ;; 19. `targetedMarginProbeMode`
          (let* ((vs (if (fx= (next-r! 8) 0) (next-r! 3) (fx+ 2 (next-r! 262200))))
                 (bw (if (fx= (next-r! 10) 0) 0 16))
                 (t1 (if (fx> vs 0) (next-r! (fx+ vs 4)) 0))
                 (tt (if (fx= (next-r! 3) 0) t1 (next-r! (fx+ vs 8)))))
            (chk! "targeted-margin-mode"
                  (qsm.targeted-lmhead-margin-probe-mode tt t1 vs bw)
                  (%lean-targeted-margin-mode tt t1 vs bw)
                  (list tt t1 vs bw)))
          ;; 20. `crossVocabSeqMarginStep`
          (let* ((hp? (fx= (next-r! 2) 1))
                 (pm  (fx+ 999500 (next-r! 1000)))
                 (cm  (fx+ 999500 (next-r! 1000)))
                 (eh  (fx+ 1 (next-r! 40))))
            (chk! "cross-vocab-seq-step"
                  (qsm.cross-vocab-sequence-margin-step hp? pm cm eh)
                  (%lean-cross-vocab-seq-step (if hp? 1 0) pm cm eh)
                  (list hp? pm cm eh)))
          ;; 21. `crossVocabSeqMarginVerdict`
          (let* ((tc (next-r! 72)) (mc 64)
                 (bm (fx+ 999800 (next-r! 400)))
                 (eh (fx+ 1 (next-r! 40))))
            (chk! "cross-vocab-seq-verdict"
                  (qsm.cross-vocab-sequence-margin-verdict tc mc bm eh)
                  (%lean-cross-vocab-seq-verdict tc mc bm eh)
                  (list tc mc bm eh)))
          ;; 22. `federatedL0PromotionAdmitted`
          (let* ((vc (next-r! 4)) (pn? (fx= (next-r! 2) 1)) (ln? (fx= (next-r! 2) 1))
                 (rk (next-r! 140)) (tc 105)
                 (cd (next-r! 12)) (ld (next-r! 12))
                 (cp (next-r! 12)) (lp (next-r! 12)))
            (chk! "federated-l0-promotion-admitted"
                  (if (qsm.federated-l0-promotion-admissible? vc pn? ln? rk tc cd ld cp lp) 1 0)
                  (%lean-federated-l0-promotion (if pn? 1 0) (if ln? 1 0) vc rk tc cd ld cp lp)
                  (list vc pn? ln? rk tc cd ld cp lp)))
          ;; 23. `templatePrefixAlignAction`
          (let* ((pc (next-r! 5)) (mc (next-r! 5))
                 (mm? (fx= (next-r! 2) 1)) (ws? (fx= (next-r! 2) 1))
                 (cm (fx+ 999800 (next-r! 500))) (eh (fx+ 1 (next-r! 40))))
            (chk! "template-prefix-align-action"
                  (qsm.template-prefix-align-action pc mc mm? ws? cm eh)
                  (%lean-template-prefix-align (if mm? 1 0) (if ws? 1 0) pc mc cm eh)
                  (list pc mc mm? ws? cm eh)))
          ;; 24. `bucket3CutsetCadenceAction`
          (let* ((ts (next-r! 24)) (ci (next-r! 20))
                 (tl (if (fx= (next-r! 6) 0) 300 (next-r! 24)))
                 (db (if (fx= (next-r! 4) 0) (fx+ 8388500 (next-r! 120)) (next-r! 8000000)))
                 (ms (if (fx= (next-r! 12) 0) 0 8388544)))
            (chk! "bucket3-cutset-cadence-action"
                  (qsm.bucket3-cutset-cadence-action ts ci tl db ms)
                  (%lean-b3-cutset-cadence ts ci tl db ms)
                  (list ts ci tl db ms)))
          ;; 25. `bucket3TakeoverLeaseRetryAction`
          (let* ((att (next-r! 12)) (ma (next-r! 12))
                 (tc? (fx= (next-r! 2) 1)) (si? (fx= (next-r! 3) 0))
                 (bb (if (fx= (next-r! 10) 0) 0 (fx+ 50 (next-r! 600))))
                 (cb (if (fx= (next-r! 8) 0) 65000 (fx+ 200 (next-r! 4000)))))
            (chk! "bucket3-lease-retry-action"
                  (qsm.bucket3-takeover-lease-retry-action att ma tc? si? bb cb)
                  (%lean-b3-lease-retry (if tc? 1 0) (if si? 1 0) att ma bb cb)
                  (list att ma tc? si? bb cb)))
          ;; 26. `liveFederationBootAdmitted`
          (let* ((hs? (fx= (next-r! 2) 1)) (ci (next-r! 20)) (tl (next-r! 22))
                 (eh (next-r! 600)) (lr (next-r! 22)))
            (chk! "live-federation-boot-admitted"
                  (qsm.live-federation-boot-admitted hs? ci tl eh lr)
                  (%lean-live-fed-boot (if hs? 1 0) ci tl eh lr)
                  (list hs? ci tl eh lr)))
          ;; 27. `coldExpertTrimAction`
          (let* ((moe? (fx= (next-r! 2) 1)) (act? (fx= (next-r! 2) 1))
                 (hd (next-r! 8)) (hc (next-r! 5))
                 (rss (fx* 128 (next-r! 80))) (cap (fx* 256 (next-r! 32)))
                 (pr (next-r! 3)))
            (chk! "cold-expert-trim-action"
                  (qsm.cold-expert-trim-action moe? act? hd hc rss cap pr)
                  (%lean-cold-expert-trim (if moe? 1 0) (if act? 1 0) hd hc rss cap pr)
                  (list moe? act? hd hc rss cap pr)))
          ;; 28. `daemonTier1VerifyAdmission`
          (let* ((sd? (fx= (next-r! 2) 1)) (en? (fx= (next-r! 2) 1))
                 (pr (next-r! 3)) (ar (next-r! 6)) (ma (next-r! 4)) (ig (next-r! 4)))
            (chk! "daemon-tier1-verify-admission"
                  (qsm.daemon-tier1-verify-admission sd? en? pr ar ma ig)
                  (%lean-daemon-tier1-admit (if sd? 1 0) (if en? 1 0) pr ar ma ig)
                  (list sd? en? pr ar ma ig)))
          ;; 29. `bucket3CadenceTelemetryHealthy`
          (let* ((ci (next-r! 20)) (tl (if (fx= (next-r! 6) 0) 300 (next-r! 24)))
                 (ts (next-r! 24)) (mt (next-r! 24)))
            (chk! "bucket3-cadence-telemetry-healthy"
                  (if (qsm.bucket3-cadence-telemetry-healthy? ci tl ts mt) 1 0)
                  (%lean-b3-cadence-healthy ci tl ts mt)
                  (list ci tl ts mt)))
          ;; 30. `contentionBackoffTotalBudgetMs`
          (let* ((ma (next-r! 20))
                 (bm (if (fx= (next-r! 10) 0) 0 (fx+ 50 (next-r! 600))))
                 (cm (if (fx= (next-r! 8) 0) 65000 (fx+ 100 (next-r! 4000)))))
            (chk! "contention-backoff-total-budget-ms"
                  (qsm.contention-backoff-total-budget-ms ma bm cm)
                  (%lean-contention-backoff-budget ma bm cm)
                  (list ma bm cm)))
          ;; 31. `coldExpertTrimDispatchMode`
          (let* ((ba  (next-r! 4))
                 (ha? (fx= (next-r! 2) 1))
                 (pr  (next-r! 3))
                 (rss (fx* 128 (next-r! 64)))
                 (cap (fx* 256 (next-r! 24))))
            (chk! "cold-expert-trim-dispatch-mode"
                  (qsm.cold-expert-trim-dispatch-mode ba ha? pr rss cap)
                  (%lean-cold-trim-dispatch-mode (if ha? 1 0) ba pr rss cap)
                  (list ba ha? pr rss cap)))
          ;; 32. `coldExpertStrideSelectedCount`
          (let* ((ns   (next-r! 96))
                 (sk   (next-r! 12))
                 (ep   (next-r! 64))
                 (urg? (fx= (next-r! 2) 1)))
            (chk! "cold-expert-stride-selected-count"
                  (qsm.cold-expert-stride-selected-count ns sk ep urg?)
                  (%lean-cold-stride-selected-count (if urg? 1 0) ns sk ep)
                  (list ns sk ep urg?)))
          ;; 33. `delimitedGatewayPreGpuRoute`
          (let* ((oo? (fx= (next-r! 2) 1)) (ht? (fx= (next-r! 2) 1))
                 (wf? (fx= (next-r! 2) 1)) (hd? (fx= (next-r! 2) 1))
                 (dt? (fx= (next-r! 2) 1)) (ns? (fx= (next-r! 2) 1))
                 (l0? (fx= (next-r! 2) 1)) (ec? (fx= (next-r! 2) 1)))
            (chk! "delimited-gateway-pre-gpu-route"
                  (qsm.delimited-gateway-pre-gpu-route oo? ht? wf? hd? dt? ns? l0? ec?)
                  (%lean-delimited-gw-pre-gpu-route
                    (if oo? 1 0) (if ht? 1 0) (if wf? 1 0) (if hd? 1 0)
                    (if dt? 1 0) (if ns? 1 0) (if l0? 1 0) (if ec? 1 0))
                  (list oo? ht? wf? hd? dt? ns? l0? ec?)))
          ;; 34. `dagDescDigestMatchAdmitted` + live 10-field `dag-lowerer` == `platform-catalog` FNV-64 parity
          (let* ((r0?  (fx= (next-r! 2) 1))
                 (rawf (bitwise-and (bitwise-ior (next-r! #x1000000)
                                                 (if (fx= (next-r! 2) 1) +dag-require-0ulp+ 0)
                                                 (if (fx= (next-r! 3) 0) #x40000000 0))
                                    #xFFFFFFFF))
                 (fl   (if (fx= (next-r! 3) 0)
                         rawf
                         (bitwise-and rawf (bitwise-not +dag-fast-only-flags-mask+))))
                 (cg   (fx* 1024 (next-r! 1024)))
                 (cm   (fx* 1024 (next-r! 1024)))
                 (cs   (fx* 1024 (next-r! 1024)))
                 (m4b  (fx+ 1 (next-r! 64)))
                 (m4d  (fx* 64 (next-r! 32)))
                 (mrb  (fx+ 1 (next-r! 32)))
                 (swb  (next-r! 64))
                 (mpb  (next-r! 64))
                 (cgb  (next-r! 32))
                 (ld0  (scheme-dag-digest-fnv64 fl cg cm cs m4b m4d mrb swb mpb cgb))
                 (cd   (dag-desc-compute-digest-fields fl cg cm cs m4b m4d mrb swb mpb cgb))
                 (_par (unless (= ld0 cd)
                         (error "FNV-64 DAG digest drift between dag-lowerer and platform-catalog" ld0 cd fl)))
                 (ld   (cond ((fx= (next-r! 8) 0) 0)
                             ((fx= (next-r! 8) 0) (bitwise-xor ld0 1))
                             (else ld0))))
            (chk! "dag-desc-digest-match-admitted"
                  (if (qsm.dag-desc-digest-match-admitted?
                        ld cd fl +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+ r0?)
                    1 0)
                  (%lean-dag-desc-digest-admitted
                    (if r0? 1 0) ld cd fl +dag-known-flags-mask+ +dag-require-0ulp+ +dag-fast-only-flags-mask+)
                  (list r0? ld cd fl)))
          ;; 35. `workerTier1ProbeAdmission`
          (let* ((sd? (fx= (next-r! 3) 0))
                 (sl? (fx= (next-r! 3) 1))
                 (pr? (fx= (next-r! 3) 1))
                 (at  (next-r! 3))
                 (vp  (next-r! 3))
                 (pb  (if (fx= (next-r! 6) 0) (next-r! 5000) (next-r! 4200)))
                 (lb  (if (fx= (next-r! 6) 0) (next-r! 400) (next-r! 300))))
            (chk! "worker-tier1-probe-admission"
                  (qsm.worker-tier1-probe-admission sd? sl? pr? at vp pb lb 4096 256)
                  (%lean-wtc-probe-admission (if sd? 1 0) (if sl? 1 0) (if pr? 1 0) at vp pb lb 4096 256)
                  (list sd? sl? pr? at vp pb lb)))
          ;; 36. `workerTrimSnapshotAccept`
          (let* ((pt  (next-r! 20))
                 (pb  (next-r! 4000))
                 (ps  (next-r! 2000))
                 (ca  (next-r! 25))
                 (cs  (next-r! 25))
                 (ct  (if (fx= (next-r! 4) 0) (next-r! 30) (fx+ ca cs)))
                 (cu  (next-r! 26))
                 (cb  (next-r! 5000))
                 (csp (next-r! 3000)))
            (chk! "worker-trim-snapshot-accept"
                  (if (qsm.worker-trim-snapshot-accept? pt pb ps ct ca cs cu cb csp) 1 0)
                  (%lean-wtc-trim-snapshot-accept pt pb ps ct ca cs cu cb csp)
                  (list pt pb ps ct ca cs cu cb csp)))
          ;; 37. `gatewayBucket3CadenceStep`
          (let* ((tb (next-r! 64))
                 (ci (next-r! 24))
                 (tl (if (fx= (next-r! 6) 0) (fx+ 250 (next-r! 20)) (next-r! 32)))
                 (em (next-r! 128)))
            (chk! "gateway-bucket3-cadence-step"
                  (qsm.gateway-bucket3-cadence-step tb ci tl em)
                  (%lean-wtc-b3-cadence-step tb ci tl em)
                  (list tb ci tl em)))
          ;; 38. `lumiBoundedRssPlanPack` (`LBR-1`)
          (let* ((tr (fx+ 4096 (fx* 1024 (next-r! 64))))
                 (av (next-r! tr))
                 (bc (if (fx= (next-r! 3) 0) 0 (fx+ 1024 (next-r! 16384))))
                 (dm (fx+ 256 (next-r! 3072)))
                 (km (fx+ 128 (next-r! 1024)))
                 (nl (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 64))))
                 (ne (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk (fx+ 1 (next-r! 8)))
                 (sk (if (fx= (next-r! 16) 0) 0 (fx+ 128 (next-r! 4096))))
                 (pr (next-r! 3))
                 (sw (next-r! 3)))
            (chk! "lumi-bounded-rss-plan-pack"
                  (ewm.lumi-bounded-rss-plan-pack tr av bc dm km nl ne tk sk pr sw)
                  (%lean-lumi-rss-plan-pack tr av bc dm km nl ne tk sk pr sw)
                  (list tr av bc dm km nl ne tk sk pr sw)))
          ;; 39. `lumiSlabReplaceAction` (`LBR-2`)
          (let* ((sp? (fx= (next-r! 3) 0))
                 (pf? (fx= (next-r! 2) 1))
                 (dt? (fx= (next-r! 2) 1))
                 (ge  (next-r! 500))
                 (ce  (next-r! 500))
                 (vu  (next-r! 200000))
                 (cu  (next-r! 200000))
                 (hy  (next-r! 5000)))
            (chk! "lumi-slab-replace-action"
                  (ewm.lumi-slab-replace-action sp? pf? dt? ge ce vu cu hy)
                  (%lean-lumi-slab-replace (if sp? 1 0) (if pf? 1 0) (if dt? 1 0) ge ce vu cu hy)
                  (list sp? pf? dt? ge ce vu cu hy)))
          ;; 40. `lumiShannonExpertUtility` (`LBR-3`)
          (let* ((bc? (fx= (next-r! 2) 1))
                 (pm? (fx= (next-r! 2) 1))
                 (mq  (next-r! 100000))
                 (dw  (next-r! 64))
                 (hm  (next-r! 4000)))
            (chk! "lumi-shannon-expert-utility"
                  (ewm.lumi-shannon-expert-utility bc? pm? mq dw hm)
                  (%lean-lumi-shannon-utility (if bc? 1 0) (if pm? 1 0) mq dw hm)
                  (list bc? pm? mq dw hm)))
          ;; 41. `hostOsProbeCacheAction` (`LBR-4` — checks BOTH `ewm.` and `std/lease/host-os-probe`)
          (let* ((hs?  (fx= (next-r! 5) 0))
                 (inf? (fx= (next-r! 2) 1))
                 (am   (next-r! 3000))
                 (tm   (fx+ 50 (next-r! 300)))
                 (hm   (fx+ 500 (next-r! 2500)))
                 (s1   (ewm.host-os-probe-cache-action hs? inf? am tm hm))
                 (s2   (host-os-probe-cache-action hs? inf? am tm hm)))
            (unless (fx= s1 s2)
              (error "host-os-probe-cache-action drift between ewm and std/lease/host-os-probe" s1 s2))
            (chk! "host-os-probe-cache-action"
                  s2
                  (%lean-host-probe-action (if hs? 1 0) (if inf? 1 0) am tm hm)
                  (list hs? inf? am tm hm)))
          ;; 42. `oehAdaptiveEnvelopePack` (`OEH-1`)
          (let* ((tr  (fx+ 4096 (fx* 1024 (next-r! 64))))
                 (av  (next-r! (fx+ tr 1)))
                 (dm  (fx+ 256 (next-r! 3072)))
                 (km  (fx+ 128 (next-r! 1024)))
                 (nl  (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 64))))
                 (ne  (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk  (fx+ 1 (next-r! 8)))
                 (sk  (if (fx= (next-r! 16) 0) 0 (fx+ 128 (next-r! 4096))))
                 (pr  (next-r! 3))
                 (sw  (next-r! 3))
                 (dem (if (fx= (next-r! 3) 0) 0 (next-r! 12000))))
            (chk! "oeh-adaptive-envelope-pack"
                  (ewm.oeh-adaptive-envelope-pack tr av dm km nl ne tk sk pr sw dem)
                  (%lean-oeh-adaptive-envelope-pack tr av dm km nl ne tk sk pr sw dem)
                  (list tr av dm km nl ne tk sk pr sw dem)))
          ;; 43. `oehOntologyResidencyAction` (`OEH-2`)
          (let* ((bc?  (fx= (next-r! 4) 0))
                 (pl   (next-r! 3))
                 (hp   (next-r! 4))
                 (def? (fx= (next-r! 3) 0))
                 (cls? (fx= (next-r! 3) 0))
                 (pins (next-r! 5))
                 (aff  (next-r! 70000))
                 (minp (next-r! 32768)))
            (chk! "oeh-ontology-residency-action"
                  (ewm.oeh-ontology-residency-action bc? pl hp def? cls? pins aff minp)
                  (%lean-oeh-ontology-action (if bc? 1 0) (if def? 1 0) (if cls? 1 0) pl hp pins aff minp)
                  (list bc? pl hp def? cls? pins aff minp)))
          ;; 44. `oehContinuousHotReloadDecision` (`OEH-3`)
          (let* ((sp? (fx= (next-r! 4) 0))
                 (pf? (fx= (next-r! 3) 0))
                 (dt? (fx= (next-r! 2) 1))
                 (op? (fx= (next-r! 3) 0))
                 (t2? (fx= (next-r! 2) 1))
                 (si  (next-r! 64))
                 (bc  (next-r! 16))
                 (ge  (next-r! 500))
                 (ce  (next-r! 500))
                 (ch  (next-r! 32))
                 (vf  (next-r! 32))
                 (hy  (next-r! 8)))
            (chk! "oeh-continuous-hotreload-decision"
                  (ewm.oeh-continuous-hotreload-decision sp? pf? dt? op? t2? si bc ge ce ch vf hy)
                  (%lean-oeh-continuous-hotreload
                    (if sp? 1 0) (if pf? 1 0) (if dt? 1 0) (if op? 1 0) (if t2? 1 0)
                    si bc ge ce ch vf hy)
                  (list sp? pf? dt? op? t2? si bc ge ce ch vf hy)))
          ;; 45. `oehOverlapAmortizationPack` (`OEH-4`)
          (let* ((rh? (fx= (next-r! 3) 0))
                 (tg  (next-r! 50000))
                 (ti  (next-r! 50000))
                 (bw  (next-r! 17))
                 (uc  (next-r! 64))
                 (sk  (fx+ 128 (next-r! 4096))))
            (chk! "oeh-overlap-amortization-pack"
                  (ewm.oeh-overlap-amortization-pack tg ti bw uc sk rh?)
                  (%lean-oeh-overlap-pack (if rh? 1 0) tg ti bw uc sk)
                  (list rh? tg ti bw uc sk)))
          ;; 46. `splitSurgeSingleCbAdmissible` (`SSO-1`)
          (let* ((cl?  (fx= (next-r! 8) 0))
                 (si?  (fx> (next-r! 8) 0))
                 (t2?  (fx> (next-r! 8) 0))
                 (ig?  (fx> (next-r! 8) 0))
                 (cp?  (fx> (next-r! 8) 0))
                 (sr?  (fx> (next-r! 8) 0))
                 (hr?  (fx= (next-r! 2) 1))
                 (gr?  (fx> (next-r! 4) 0))
                 (gbr? (fx= (next-r! 2) 1))
                 (b    (next-r! 12))
                 (mb   (next-r! 12))
                 (gdn  (next-r! 3))
                 (cd   (if (fx= (next-r! 4) 0) (fx+ 1 (next-r! 4)) 0))
                 (sg   (if (fx= (next-r! 4) 0) 0 (fx+ 1 (next-r! 80))))
                 (ef   (next-r! 260))
                 (ne   (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk   (next-r! 12)))
            (chk! "sso-split-surge-admissible"
                  (if (ewm.sso-split-surge-single-cb-admissible?
                        cl? si? t2? ig? cp? sr? hr? gr? gbr? b mb gdn cd sg ef ne tk)
                    1 0)
                  (%lean-sso-split-surge
                    (if cl? 1 0) (if si? 1 0) (if t2? 1 0) (if ig? 1 0) (if cp? 1 0)
                    (if sr? 1 0) (if hr? 1 0) (if gr? 1 0) (if gbr? 1 0)
                    b mb gdn cd sg ef ne tk)
                  (list cl? si? t2? ig? cp? sr? hr? gr? gbr? b mb gdn cd sg ef ne tk)))
          ;; 47. `lumiMidDecodeDeferEvict` (`SSO-2`)
          (let* ((hl?  (fx= (next-r! 2) 1))
                 (t2d? (fx= (next-r! 2) 1))
                 (pf?  (fx= (next-r! 2) 1)))
            (chk! "sso-lumi-defer-evict"
                  (if (ewm.sso-lumi-mid-decode-defer-evict? hl? t2d? pf?) 1 0)
                  (%lean-sso-lumi-defer (if hl? 1 0) (if t2d? 1 0) (if pf? 1 0))
                  (list hl? t2d? pf?)))
          ;; 48. `sessionLeasePack` (`SSO-3`)
          (let* ((ev  (next-r! 6))
                 (sc? (fx= (next-r! 2) 1))
                 (tr  (if (fx= (next-r! 16) 0) 0 (fx+ 4096 (fx* 1024 (next-r! 64)))))
                 (av  (if (fx= tr 0) 0 (next-r! (fx+ tr 1))))
                 (pr  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 4)) 0))
                 (id  (next-r! 200))
                 (sa? (fx= (next-r! 2) 1))
                 (hl? (fx= (next-r! 2) 1)))
            (chk! "sso-session-lease-pack"
                  (ewm.sso-session-lease-pack ev sc? av tr pr sw id sa? hl?)
                  (%lean-sso-session-lease
                    (if sc? 1 0) (if sa? 1 0) (if hl? 1 0) ev av tr pr sw id)
                  (list ev sc? av tr pr sw id sa? hl?)))
          ;; 49. `waveUnionAmortizedColdKibPerTok` (`SSO-4`)
          (let* ((ar? (fx= (next-r! 4) 0))
                 (bw  (next-r! 10))
                 (uc  (next-r! 64))
                 (sk  (fx+ 128 (next-r! 4096))))
            (chk! "sso-wave-union-kib-per-tok"
                  (ewm.sso-wave-union-cold-kib-per-tok bw uc sk ar?)
                  (%lean-sso-wave-union (if ar? 1 0) bw uc sk)
                  (list ar? bw uc sk)))
          ;; 50. `srmSurgeMtpTurnAdmissible` (`SRM-1`)
          (let* ((ov? (fx= (next-r! 4) 0))
                 (sp? (fx> (next-r! 5) 0))
                 (mw? (fx> (next-r! 5) 0))
                 (mk? (fx> (next-r! 5) 0))
                 (pr  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 3)) 0))
                 (bh  (next-r! 160))
                 (sl  (if (fx= (next-r! 3) 0) 0 (next-r! 96)))
                 (bc  (next-r! 160))
                 (sc  (if (fx= (next-r! 3) 0) 0 (next-r! 96)))
                 (ne  (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk  (next-r! 12)))
            (chk! "srm-surge-mtp-turn"
                  (if (ewm.srm-surge-mtp-turn-admissible? ov? sp? mw? mk? pr sw bh sl bc sc ne tk) 1 0)
                  (%lean-srm-surge-mtp-turn
                    (if ov? 1 0) (if sp? 1 0) (if mw? 1 0) (if mk? 1 0)
                    pr sw bh sl bc sc ne tk)
                  (list ov? sp? mw? mk? pr sw bh sl bc sc ne tk)))
          ;; 51. `srmDynamicMtpSlotAction` (`SRM-2`)
          (let* ((hd? (fx= (next-r! 3) 0))
                 (ov? (fx= (next-r! 2) 1))
                 (ca? (fx= (next-r! 2) 1))
                 (ro? (fx= (next-r! 2) 1))
                 (pr  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 3)) 0)))
            (chk! "srm-dynamic-mtp-slot"
                  (ewm.srm-dynamic-mtp-slot-action hd? ov? ca? ro? pr sw)
                  (%lean-srm-dynamic-mtp-slot
                    (if hd? 1 0) (if ov? 1 0) (if ca? 1 0) (if ro? 1 0) pr sw)
                  (list hd? ov? ca? ro? pr sw)))
          ;; 52. `srmSurgeReplaceAdmissible` (`SRM-3`)
          (let* ((t1? (fx= (next-r! 6) 0))
                 (sg? (fx= (next-r! 6) 0))
                 (vp? (fx= (next-r! 6) 0))
                 (pr  (if (fx= (next-r! 6) 0) 1 0))
                 (sw  (if (fx= (next-r! 6) 0) 1 0))
                 (rl  (next-r! 12))
                 (sc  (if (fx= (next-r! 10) 0) 0 (fx+ 1 (next-r! 96))))
                 (ca  (next-r! 20000))
                 (va  (next-r! 20000))
                 (hy  (next-r! 60)))
            (chk! "srm-surge-replace"
                  (if (ewm.srm-surge-replace-admissible? t1? sg? vp? pr sw rl sc ca va hy) 1 0)
                  (%lean-srm-surge-replace
                    (if t1? 1 0) (if sg? 1 0) (if vp? 1 0) pr sw rl sc ca va hy)
                  (list t1? sg? vp? pr sw rl sc ca va hy)))
          ;; 53. `srmT2ToSurgeBlitAdmissible` (`SRM-4`)
          (let* ((cl? (fx= (next-r! 8) 0))
                 (in? (fx= (next-r! 6) 0))
                 (sc  (if (fx= (next-r! 10) 0) 0 (fx+ 1 (next-r! 64))))
                 (stc (fx+ 1 (next-r! 64)))
                 (t2s (next-r! (fx+ stc 4)))
                 (tgl (next-r! 40))
                 (t2l (if (fx= (next-r! 5) 0) (next-r! 40) tgl))
                 (tge (next-r! 256))
                 (t2e (if (fx= (next-r! 5) 0) (next-r! 256) tge))
                 (cep (next-r! 200))
                 (t2ep (next-r! 220)))
            (chk! "srm-t2-to-surge-blit"
                  (if (ewm.srm-t2-to-surge-blit-admissible? cl? in? sc t2s stc t2l tgl t2e tge t2ep cep) 1 0)
                  (%lean-srm-t2-surge-blit
                    (if cl? 1 0) (if in? 1 0) sc t2s stc t2l tgl t2e tge t2ep cep)
                  (list cl? in? sc t2s stc t2l tgl t2e tge t2ep cep)))
          ;; 54. `esdDflashLoadAdmissible` (`ESD-1`)
          (let* ((hc? (fx> (next-r! 5) 0))
                 (tr  (if (fx= (next-r! 16) 0) 0 (fx+ 4096 (fx* 1024 (next-r! 64)))))
                 (av  (if (fx= tr 0) 0 (next-r! (fx+ tr 1))))
                 (bf  (if (fx= tr 0) 0 (next-r! (fx+ tr 1))))
                 (df  (if (fx= (next-r! 12) 0) 0 (fx+ 64 (next-r! 1024))))
                 (pr  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 3)) 0)))
            (chk! "esd-dflash-load"
                  (if (ewm.esd-dflash-load-admissible? hc? tr av bf df pr sw) 1 0)
                  (%lean-esd-dflash-load (if hc? 1 0) tr av bf df pr sw)
                  (list hc? tr av bf df pr sw)))
          ;; 55. `esdFusedSurgeSingleCbAdmissible` (`ESD-2`)
          (let* ((cl? (fx= (next-r! 8) 0))
                 (hr? (fx= (next-r! 8) 0))
                 (t2? (fx> (next-r! 6) 0))
                 (b   (next-r! 24))
                 (mb  (fx+ 1 (next-r! 24)))
                 (cd  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 4)) 0))
                 (sl  (if (fx= (next-r! 4) 0) 0 (next-r! 64)))
                 (ef  (next-r! 160))
                 (ne  (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk  (next-r! 12)))
            (chk! "esd-fused-surge-1cb"
                  (if (ewm.esd-fused-surge-single-cb-admissible? cl? hr? t2? b mb cd sl ef ne tk) 1 0)
                  (%lean-esd-fused-1cb (if cl? 1 0) (if hr? 1 0) (if t2? 1 0) b mb cd sl ef ne tk)
                  (list cl? hr? t2? b mb cd sl ef ne tk)))
          ;; 56. `esdSurgeDflashFastpathAdmissible` (`ESD-3`)
          (let* ((ir? (fx= (next-r! 4) 0))
                 (t2? (fx> (next-r! 6) 0))
                 (co? (fx> (next-r! 6) 0))
                 (pr  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 6) 0) (fx+ 1 (next-r! 3)) 0))
                 (sl  (if (fx= (next-r! 4) 0) 0 (next-r! 64)))
                 (ef  (next-r! 160))
                 (ne  (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk  (next-r! 12)))
            (chk! "esd-surge-dflash-fastpath"
                  (if (ewm.esd-surge-dflash-fastpath-admissible? ir? t2? co? pr sw sl ef ne tk) 1 0)
                  (%lean-esd-dflash-fastpath (if ir? 1 0) (if t2? 1 0) (if co? 1 0) pr sw sl ef ne tk)
                  (list ir? t2? co? pr sw sl ef ne tk)))
          ;; 57. `esdSurgeMtpRolloutCap` (`ESD-4a`)
          (let* ((ov? (fx= (next-r! 3) 0))
                 (sp? (fx> (next-r! 5) 0))
                 (cf  (next-r! 5))
                 (en  (next-r! 5))
                 (sl  (if (fx= (next-r! 4) 0) 0 (next-r! 96)))
                 (ef  (next-r! 160))
                 (ne  (if (fx= (next-r! 16) 0) 0 (fx+ 1 (next-r! 256)))))
            (chk! "esd-surge-mtp-rollout-cap"
                  (ewm.esd-surge-mtp-rollout-cap ov? sp? cf en sl ef ne)
                  (%lean-esd-mtp-rollout-cap (if ov? 1 0) (if sp? 1 0) cf en sl ef ne)
                  (list ov? sp? cf en sl ef ne)))
          ;; 58. `esdMtpPreserveEwma` (`ESD-4b`)
          (let* ((ri? (fx= (next-r! 2) 1))
                 (rp? (fx= (next-r! 3) 0))
                 (pr  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 3)) 0)))
            (chk! "esd-mtp-preserve-ewma"
                  (if (ewm.esd-mtp-preserve-ewma-on-begin-turn? ri? rp? pr sw) 1 0)
                  (%lean-esd-mtp-preserve-ewma (if ri? 1 0) (if rp? 1 0) pr sw)
                  (list ri? rp? pr sw)))
          ;; 59. `esdSurgeWorkingSetSlotTarget` (`ESD-5`)
          (let* ((sc (if (fx= (next-r! 10) 0) 0 (next-r! 128)))
                 (bc (next-r! 64))
                 (ne (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk (next-r! 16))
                 (ob (if (fx= (next-r! 8) 0) 0 (next-r! 96))))
            (chk! "esd-surge-working-set-slot-target"
                  (ewm.esd-surge-working-set-slot-target sc bc ne tk ob)
                  (%lean-esd-surge-ws-target sc bc ne tk ob)
                  (list sc bc ne tk ob)))
          ;; 60. `swuCoalescedSpecFloorQ16` (`SWU-1a`)
          (let* ((rk (next-r! 4))
                 (rf (next-r! 70000))
                 (b  (next-r! 24))
                 (sg? (fx= (next-r! 2) 1)))
            (chk! "swu-coalesced-spec-floor"
                  (ewm.swu-coalesced-spec-floor-q16 rk rf b sg?)
                  (%lean-swu-spec-floor (if sg? 1 0) rk rf b)
                  (list rk rf b sg?)))
          ;; 61. `swuSurgeSpecUnionCap` (`SWU-1b`)
          (let* ((sg? (fx> (next-r! 5) 0))
                 (fl  (if (fx= (next-r! 6) 0) 65536 (fx+ 39322 (next-r! 26214))))
                 (b   (next-r! 24))
                 (tk  (next-r! 16))
                 (ec  (next-r! 256))
                 (ne  (next-r! 256))
                 (cp  (next-r! 350)))
            (chk! "swu-surge-spec-union-cap"
                  (ewm.swu-surge-spec-union-cap sg? fl b tk ec ne cp)
                  (%lean-swu-union-cap (if sg? 1 0) fl b tk ec ne cp)
                  (list sg? fl b tk ec ne cp)))
          ;; 62. `swuSurgeLmheadTailFuseAdmissible` (`SWU-1c`)
          (let* ((b   (next-r! 24))
                 (cap (next-r! 256))
                 (ne  (next-r! 256))
                 (sg? (fx= (next-r! 2) 1))
                 (fm? (fx= (next-r! 2) 1))
                 (cc  (next-r! 6)))
            (chk! "swu-surge-lmhead-tail-fuse"
                  (if (ewm.swu-surge-lmhead-tail-fuse-admissible? b cap ne sg? fm? cc) 1 0)
                  (%lean-swu-lmhead-fuse (if sg? 1 0) (if fm? 1 0) b cap ne cc)
                  (list b cap ne sg? fm? cc)))
          ;; 63. `swuSurgeConcurrentDagAdmissible` (`SWU-2`)
          (let* ((de? (fx= (next-r! 2) 1))
                 (ot? (fx= (next-r! 2) 1))
                 (sg? (fx= (next-r! 2) 1))
                 (b   (next-r! 24))
                 (cap (next-r! 256))
                 (ne  (next-r! 256)))
            (chk! "swu-surge-concurrent-dag"
                  (if (ewm.swu-surge-concurrent-dag-admissible? de? ot? b cap ne sg?) 1 0)
                  (%lean-swu-concurrent-dag (if de? 1 0) (if ot? 1 0) (if sg? 1 0) b cap ne)
                  (list de? ot? sg? b cap ne)))
          ;; 64. `swuMidturnT2BlitAction` (`SWU-3`)
          (let* ((cl?  (fx= (next-r! 8) 0))
                 (pf?  (fx= (next-r! 8) 0))
                 (t1?  (fx= (next-r! 8) 0))
                 (ins? (fx= (next-r! 8) 0))
                 (inf? (fx= (next-r! 8) 0))
                 (b    (next-r! 12))
                 (pr   (if (fx= (next-r! 8) 0) 1 0))
                 (sw   (if (fx= (next-r! 8) 0) 1 0))
                 (sc   (if (fx= (next-r! 10) 0) 0 (fx+ 1 (next-r! 96))))
                 (sl   (next-r! 96))
                 (stc  (fx+ 1 (next-r! 64)))
                 (t2s  (next-r! (fx+ stc 4)))
                 (gep  (next-r! 100))
                 (cep  (next-r! 120))
                 (wb   (next-r! 6))
                 (mwb  (next-r! 6))
                 (ca   (next-r! 20000))
                 (va   (next-r! 20000))
                 (hy   (next-r! 60)))
            (chk! "swu-midturn-t2-blit-action"
                  (ewm.swu-midturn-t2-blit-action
                    cl? pf? t1? ins? inf? b pr sw sc sl t2s stc gep cep wb mwb ca va hy)
                  (%lean-swu-midturn-blit
                    (if cl? 1 0) (if pf? 1 0) (if t1? 1 0) (if ins? 1 0) (if inf? 1 0)
                    b pr sw sc sl t2s stc gep cep wb mwb ca va hy)
                  (list cl? pf? t1? ins? inf? b pr sw sc sl t2s stc gep cep wb mwb ca va hy)))
          ;; 65. `swuWorkingSetSurgeTarget` (`SWU-4`)
          (let* ((hsd? (fx= (next-r! 2) 1))
                 (sc   (if (fx= (next-r! 10) 0) 0 (next-r! 160)))
                 (bc   (next-r! 64))
                 (ne   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 256))))
                 (tk   (next-r! 16))
                 (ob   (if (fx= (next-r! 8) 0) 0 (next-r! 96))))
            (chk! "swu-working-set-surge-target"
                  (ewm.swu-working-set-surge-target sc bc ne tk ob hsd?)
                  (%lean-swu-ws-target (if hsd? 1 0) sc bc ne tk ob)
                  (list hsd? sc bc ne tk ob)))
          ;; 66. `swuPartialSurgeCertNextPacked` (`SWU-5`)
          (let* ((ar?  (fx> (next-r! 5) 0))
                 (ps?  (fx> (next-r! 5) 0))
                 (isp? (fx= (next-r! 6) 0))
                 (fr?  (fx> (next-r! 6) 0))
                 (cg   (next-r! 4))
                 (cf   (next-r! 4))
                 (dw   (next-r! 6))
                 (hm   (next-r! 6000))
                 (mg   (next-r! 1500)))
            (chk! "swu-partial-surge-cert-next"
                  (ewm.swu-partial-surge-cert-next-packed ar? ps? isp? fr? cg cf dw hm mg)
                  (%lean-swu-cert-next
                    (if ar? 1 0) (if ps? 1 0) (if isp? 1 0) (if fr? 1 0) cg cf dw hm mg)
                  (list ar? ps? isp? fr? cg cf dw hm mg)))
          ;; 67. `eqdDualTierSurgePartitionPacked` (`EQD-1`)
          (let* ((q2s? (fx> (next-r! 5) 0))
                 (sm   (if (fx= (next-r! 10) 0) 0 (next-r! 16000)))
                 (ne   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 256))))
                 (bc   (next-r! (fx+ ne 16)))
                 (nl   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 48))))
                 (tk   (next-r! 16))
                 (q4k  (if (fx= (next-r! 12) 0) 0 (fx+ 256 (next-r! 4096))))
                 (q2k  (if (fx= (next-r! 12) 0) 0 (fx+ 128 (next-r! 4096)))))
            (chk! "eqd-dual-tier-surge-partition"
                  (ewm.eqd-dual-tier-surge-partition-packed q2s? sm bc nl ne tk q4k q2k)
                  (%lean-eqd-dual-tier-part (if q2s? 1 0) sm bc nl ne tk q4k q2k)
                  (list q2s? sm bc nl ne tk q4k q2k)))
          ;; 68. `eqdTaggedAddrAdmissible` (`EQD-2a`)
          (let* ((nz?  (fx= (next-r! 2) 1))
                 (iq2? (fx= (next-r! 2) 1))
                 (fl   (if (fx= (next-r! 4) 0) 65536 (next-r! 80000))))
            (chk! "eqd-tagged-addr-admissible"
                  (if (ewm.eqd-tagged-addr-admissible? nz? iq2? fl) 1 0)
                  (%lean-eqd-tagged-addr (if nz? 1 0) (if iq2? 1 0) fl)
                  (list nz? iq2? fl)))
          ;; 69. `eqdMidturnDualTierBlitAction` (`EQD-2b`)
          (let* ((cl?  (fx= (next-r! 8) 0))
                 (pf?  (fx= (next-r! 8) 0))
                 (t1?  (fx= (next-r! 8) 0))
                 (iq4? (fx= (next-r! 8) 0))
                 (iq2? (fx= (next-r! 4) 0))
                 (inf? (fx= (next-r! 8) 0))
                 (rk   (next-r! 3))
                 (b    (next-r! 12))
                 (pr   (if (fx= (next-r! 8) 0) 1 0))
                 (sw   (if (fx= (next-r! 8) 0) 1 0))
                 (q4c  (if (fx= (next-r! 8) 0) 0 (fx+ 1 (next-r! 48))))
                 (q4l  (next-r! 52))
                 (q2c  (if (fx= (next-r! 8) 0) 0 (fx+ 1 (next-r! 96))))
                 (q2l  (next-r! 100))
                 (stc  (fx+ 1 (next-r! 64)))
                 (t2s  (next-r! (fx+ stc 4)))
                 (gep  (next-r! 100))
                 (cep  (next-r! 120))
                 (wb   (next-r! 6))
                 (mwb  (next-r! 6))
                 (ca   (next-r! 20000))
                 (va4  (next-r! 20000))
                 (va2  (next-r! 20000))
                 (hy   (next-r! 60)))
            (chk! "eqd-midturn-dual-tier-blit"
                  (ewm.eqd-midturn-dual-tier-blit-action
                    cl? pf? t1? iq4? iq2? inf? rk b pr sw q4c q4l q2c q2l t2s stc gep cep wb mwb ca va4 va2 hy)
                  (%lean-eqd-midturn-blit
                    (if cl? 1 0) (if pf? 1 0) (if t1? 1 0) (if iq4? 1 0) (if iq2? 1 0) (if inf? 1 0)
                    rk b pr sw q4c q4l q2c q2l t2s stc gep cep wb mwb ca va4 va2 hy)
                  (list cl? pf? t1? iq4? iq2? inf? rk b pr sw q4c q4l q2c q2l t2s stc gep cep wb mwb ca va4 va2 hy)))
          ;; 70. `eqdRetainedSurgeResizeAction` (`EQD-3`)
          (let* ((cl?  (fx= (next-r! 8) 0))
                 (act? (fx> (next-r! 4) 0))
                 (pr   (if (fx= (next-r! 8) 0) 1 0))
                 (sw   (if (fx= (next-r! 8) 0) 1 0))
                 (cur  (next-r! 128))
                 (wnt  (next-r! 160)))
            (chk! "eqd-retained-surge-resize"
                  (ewm.eqd-retained-surge-resize-action cl? act? pr sw cur wnt)
                  (%lean-eqd-retained-resize (if cl? 1 0) (if act? 1 0) pr sw cur wnt)
                  (list cl? act? pr sw cur wnt)))
          ;; 71. `eqdProtectedSpanCertNextPacked` (`EQD-4`)
          (let* ((ar?  (fx> (next-r! 5) 0))
                 (ps?  (fx> (next-r! 5) 0))
                 (isp? (fx= (next-r! 2) 1))
                 (fr?  (fx> (next-r! 6) 0))
                 (cg   (next-r! 4))
                 (cf   (next-r! 4))
                 (dw   (next-r! 6))
                 (hm   (next-r! 4500))
                 (mg   (next-r! 1800)))
            (chk! "eqd-protected-span-cert-next"
                  (ewm.eqd-protected-span-cert-next-packed ar? ps? isp? fr? cg cf dw hm mg)
                  (%lean-eqd-span-cert
                    (if ar? 1 0) (if ps? 1 0) (if isp? 1 0) (if fr? 1 0) cg cf dw hm mg)
                  (list ar? ps? isp? fr? cg cf dw hm mg)))
          ;; 72. `eqdDualTierSpecUnionCap` (`EQD-5`)
          (let* ((sg? (fx> (next-r! 5) 0))
                 (fl  (if (fx= (next-r! 6) 0) 65536 (fx+ 39322 (next-r! 26214))))
                 (b   (next-r! 24))
                 (tk  (next-r! 16))
                 (ec  (next-r! 256))
                 (q2l (if (fx= (next-r! 3) 0) 0 (next-r! 128)))
                 (ne  (next-r! 256))
                 (cp  (next-r! 350)))
            (chk! "eqd-dual-tier-spec-union-cap"
                  (ewm.eqd-dual-tier-spec-union-cap sg? fl b tk ec q2l ne cp)
                  (%lean-eqd-spec-ucap (if sg? 1 0) fl b tk ec q2l ne cp)
                  (list sg? fl b tk ec q2l ne cp)))
          ;; 73. `eqdSurgeCoalescedRootFloorQ16` (`EQD-5b`)
          (let* ((sg? (fx> (next-r! 5) 0))
                 (rk  (next-r! 4))
                 (fl  (if (fx= (next-r! 6) 0) 65536 (fx+ 35000 (next-r! 35000))))
                 (b   (next-r! 24))
                 (ne  (fx+ 16 (next-r! 240)))
                 (ec  (next-r! (fx+ ne 16))))
            (chk! "eqd-surge-coalesced-root-floor-q16"
                  (ewm.eqd-surge-coalesced-root-floor-q16 sg? rk fl b ec ne)
                  (%lean-eqd-root-fl (if sg? 1 0) rk fl b ec ne)
                  (list sg? rk fl b ec ne)))
          ;; 74. `aqsWaterfillDualTierPartitionPacked` (`AQS-1`)
          (let* ((q2s? (fx> (next-r! 5) 0))
                 (sm   (if (fx= (next-r! 10) 0) 0 (next-r! 16000)))
                 (ne   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 256))))
                 (bc   (next-r! (fx+ ne 16)))
                 (nl   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 48))))
                 (tk   (next-r! 16))
                 (q4k  (if (fx= (next-r! 12) 0) 0 (fx+ 256 (next-r! 4096))))
                 (q2k  (if (fx= (next-r! 12) 0) 0 (fx+ 128 (next-r! 4096))))
                 (ws   (if (fx= (next-r! 10) 0) 0 (next-r! (fx+ ne 32)))))
            (chk! "aqs-waterfill-dual-tier-partition"
                  (ewm.aqs-waterfill-dual-tier-partition-packed q2s? sm bc nl ne tk q4k q2k ws)
                  (%lean-aqs-waterfill-part (if q2s? 1 0) sm bc nl ne tk q4k q2k ws)
                  (list q2s? sm bc nl ne tk q4k q2k ws)))
          ;; 75. `aqsT1EvictQ2SpillAction` (`AQS-2a`)
          (let* ((cl?  (fx= (next-r! 8) 0))
                 (pf?  (fx= (next-r! 8) 0))
                 (q2s? (fx> (next-r! 6) 0))
                 (ov?  (fx> (next-r! 6) 0))
                 (iq4? (fx= (next-r! 6) 0))
                 (iq2? (fx= (next-r! 6) 0))
                 (rk   (next-r! 3))
                 (pr   (if (fx= (next-r! 8) 0) 1 0))
                 (sw   (if (fx= (next-r! 8) 0) 1 0))
                 (q2c  (if (fx= (next-r! 8) 0) 0 (fx+ 1 (next-r! 96))))
                 (q2l  (next-r! 100))
                 (ws   (next-r! 8))
                 (ms   (next-r! 8))
                 (oa   (next-r! 20000))
                 (va   (next-r! 20000))
                 (hy   (next-r! 60)))
            (chk! "aqs-t1-evict-q2-spill"
                  (ewm.aqs-t1-evict-q2-spill-action cl? pf? q2s? rk pr sw ov? iq4? iq2? q2c q2l ws ms oa va hy)
                  (%lean-aqs-t1-spill
                    (if cl? 1 0) (if pf? 1 0) (if q2s? 1 0) (if ov? 1 0) (if iq4? 1 0) (if iq2? 1 0)
                    rk pr sw q2c q2l ws ms oa va hy)
                  (list cl? pf? q2s? rk pr sw ov? iq4? iq2? q2c q2l ws ms oa va hy)))
          ;; 76. `aqsT1PromoteSource` (`AQS-2b`)
          (let* ((t2?  (fx= (next-r! 2) 1))
                 (q4s? (fx= (next-r! 2) 1)))
            (chk! "aqs-t1-promote-source"
                  (ewm.aqs-t1-promote-source t2? q4s?)
                  (%lean-aqs-t1-promote-src (if t2? 1 0) (if q4s? 1 0))
                  (list t2? q4s?)))
          ;; 77. `aqsPrunerEntropyFeedAdmissible` (`AQS-3a`)
          (let* ((sens? (fx= (next-r! 2) 1))
                 (fr?   (fx= (next-r! 2) 1)))
            (chk! "aqs-pruner-entropy-feed"
                  (if (ewm.aqs-pruner-entropy-feed-admissible? sens? fr?) 1 0)
                  (%lean-aqs-pruner-feed (if sens? 1 0) (if fr? 1 0))
                  (list sens? fr?)))
          ;; 78. `aqsSurgeDflashTransientMissBurst` (`AQS-3b`)
          (let* ((ir? (fx= (next-r! 4) 0))
                 (sf? (fx> (next-r! 4) 0))
                 (pr  (if (fx= (next-r! 6) 0) 1 0))
                 (sw  (if (fx= (next-r! 6) 0) 1 0))
                 (sd  (next-r! 16))
                 (hd  (next-r! 16)))
            (chk! "aqs-surge-dflash-transient-miss"
                  (if (ewm.aqs-surge-dflash-transient-miss-burst? ir? sf? pr sw sd hd) 1 0)
                  (%lean-aqs-dflash-miss (if ir? 1 0) (if sf? 1 0) pr sw sd hd)
                  (list ir? sf? pr sw sd hd)))
          ;; 79. `aqsQ2Half2MagicDecodeSigned` (`AQS-4`)
          (let ((c (next-r! 64)))
            (chk! "aqs-q2-half2-magic-decode"
                  (fx+ (ewm.aqs-q2-half2-magic-decode-signed c) 3)
                  (%lean-aqs-half2-off c)
                  (list c)))
          ;; 80. `aqsSplitGuQ2SliceKib` (`AQS-5a`)
          (let* ((H  (if (fx= (next-r! 4) 0) (next-r! 4096) (fx* 32 (next-r! 160))))
                 (ff (if (fx= (next-r! 4) 0) (next-r! 2048) (fx* 32 (next-r! 96)))))
            (chk! "aqs-split-gu-q2-slice-kib"
                  (ewm.aqs-split-gu-q2-slice-kib H ff)
                  (%lean-aqs-split-q2-kib H ff)
                  (list H ff)))
          ;; 81. `aqsSplitIndBit63Admissible` (`AQS-5b`)
          (let* ((agn? (fx> (next-r! 6) 0))
                 (aun? (fx> (next-r! 6) 0))
                 (agq? (fx= (next-r! 2) 1))
                 (auq? (fx= (next-r! 2) 1))
                 (fl   (if (fx= (next-r! 3) 0) 65536 (next-r! 80000))))
            (chk! "aqs-split-ind-bit63-admissible"
                  (if (ewm.aqs-split-ind-bit63-admissible? agn? aun? agq? auq? fl) 1 0)
                  (%lean-aqs-split-bit63 (if agn? 1 0) (if aun? 1 0) (if agq? 1 0) (if auq? 1 0) fl)
                  (list agn? aun? agq? auq? fl)))
          ;; 82. `rdqRateDistortionTierPartitionPacked` (`RDQ-1`)
          (let* ((q3s? (fx> (next-r! 5) 0))
                 (q2s? (fx> (next-r! 5) 0))
                 (sm   (if (fx= (next-r! 10) 0) 0 (next-r! 12000)))
                 (ne   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 256))))
                 (bc   (next-r! (fx+ ne 16)))
                 (nl   (if (fx= (next-r! 12) 0) 0 (fx+ 1 (next-r! 48))))
                 (tk   (next-r! 16))
                 (q4k  (if (fx= (next-r! 12) 0) 0 (fx+ 256 (next-r! 4096))))
                 (q3k  (if (fx= (next-r! 12) 0) 0 (fx+ 192 (next-r! 4096))))
                 (q2k  (if (fx= (next-r! 12) 0) 0 (fx+ 128 (next-r! 4096))))
                 (ws   (if (fx= (next-r! 10) 0) 0 (next-r! (fx+ ne 32)))))
            (chk! "rdq-rate-distortion-tier-partition"
                  (ewm.rdq-rate-distortion-tier-partition-packed q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)
                  (%lean-rdq-tier-part (if q3s? 1 0) (if q2s? 1 0) sm bc nl ne tk q4k q3k q2k ws)
                  (list q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)))
          ;; 83. `rdqQ3Half2MagicDecodeOffset` (`RDQ-2a`)
          (let ((c (next-r! 64)))
            (chk! "rdq-q3-half2-magic-offset"
                  (ewm.rdq-q3-half2-magic-decode-offset c)
                  (%lean-rdq-h2-off c)
                  (list c)))
          ;; 84. `rdqQ3SliceKib` (`RDQ-2b`)
          (let* ((H  (if (fx= (next-r! 4) 0) (next-r! 4096) (fx* 32 (next-r! 160))))
                 (ff (if (fx= (next-r! 4) 0) (next-r! 2048) (fx* 32 (next-r! 96)))))
            (chk! "rdq-q3-slice-kib"
                  (ewm.rdq-q3-slice-kib H ff)
                  (%lean-rdq-q3-kib H ff)
                  (list H ff)))
          ;; 85. `rdqAddrTagAdmissible` (`RDQ-2c`)
          (let* ((agn? (fx> (next-r! 6) 0))
                 (aun? (fx> (next-r! 6) 0))
                 (tg   (next-r! 5))
                 (tu   (if (fx= (next-r! 2) 0) tg (next-r! 5)))
                 (fl   (if (fx= (next-r! 3) 0) 65536 (next-r! 80000))))
            (chk! "rdq-addr-tag-admissible"
                  (if (ewm.rdq-addr-tag-admissible? agn? aun? tg tu fl) 1 0)
                  (%lean-rdq-tag-ok (if agn? 1 0) (if aun? 1 0) tg tu fl)
                  (list agn? aun? tg tu fl)))
          ;; 86. `rdqSingleReadMrowWeightLoads` (`RDQ-3`)
          (let ((cnt (next-r! 8)))
            (chk! "rdq-single-read-mrow-loads"
                  (ewm.rdq-single-read-mrow-weight-loads cnt)
                  (%lean-rdq-mrow-ld cnt)
                  (list cnt)))
          ;; 87. `rdqCalmSurgeGdnSnapshotAdmissible` (`RDQ-4a`)
          (let* ((bp (next-r! 4))
                 (ir? (fx= (next-r! 2) 1))
                 (sg? (fx= (next-r! 2) 1))
                 (pr  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 2)) 0))
                 (sw  (if (fx= (next-r! 5) 0) (fx+ 1 (next-r! 3)) 0)))
            (chk! "rdq-calm-surge-gdn-snapshot"
                  (if (ewm.rdq-calm-surge-gdn-snapshot-admissible? bp ir? sg? pr sw) 1 0)
                  (%lean-rdq-gdn-ok (if ir? 1 0) (if sg? 1 0) bp pr sw)
                  (list bp ir? sg? pr sw)))
          ;; 88. `rdqRecurrentAnchorKvCoherent` (`RDQ-4b`)
          (let* ((lo? (fx= (next-r! 2) 1))
                 (hr? (fx= (next-r! 2) 1))
                 (oc? (fx= (next-r! 4) 0))
                 (ll  (next-r! 1024))
                 (sl  (if (fx= (next-r! 8) 0) 0 (next-r! 1024)))
                 (lc  (next-r! 1024))
                 (cp  (next-r! 1024)))
            (chk! "rdq-recurrent-anchor-coherent"
                  (if (ewm.rdq-recurrent-anchor-kv-coherent? lo? ll sl hr? oc? lc cp) 1 0)
                  (%lean-rdq-anc-ok (if lo? 1 0) (if hr? 1 0) (if oc? 1 0) ll sl lc cp)
                  (list lo? ll sl hr? oc? lc cp)))
          ;; 89. `rdqRetainedRefreshAdmissible` (`RDQ-5a`)
          (let* ((oe (next-r! 128))
                 (le (if (fx= (next-r! 2) 0) oe (next-r! 128)))
                 (pr (if (fx= (next-r! 6) 0) 1 0))
                 (sw (if (fx= (next-r! 6) 0) 1 0)))
            (chk! "rdq-retained-refresh-admissible"
                  (if (ewm.rdq-retained-refresh-admissible? oe le pr sw) 1 0)
                  (%lean-rdq-ref-ok oe le pr sw)
                  (list oe le pr sw)))
          ;; 90. `rdqLayerReplaceBudget` (`RDQ-5b`)
          (let ((cap (next-r! 256)))
            (chk! "rdq-layer-replace-budget"
                  (ewm.rdq-layer-replace-budget cap)
                  (%lean-rdq-rep-bud cap)
                  (list cap)))
          ;; 91. `ttpPyramidSurgeBudgetMib` (`TTP-1a`)
          (let* ((q3s? (fx= (next-r! 2) 1))
                 (q2s? (fx= (next-r! 2) 1))
                 (tram (fx* 1024 (fx+ 8 (next-r! 64))))
                 (av   (fxmin tram (fx* 512 (next-r! 96))))
                 (bfl  (fx* 256 (fx+ 4 (next-r! 24))))
                 (bsg  (fx* 128 (next-r! 32)))
                 (bc   (next-r! 48))
                 (nl   (fx+ 1 (next-r! 48)))
                 (ne   (fx+ bc (next-r! 160)))
                 (q2k  (fx+ 64 (next-r! 2560)))
                 (q4k  (fx+ q2k (next-r! 3072)))
                 (prs  (if (fx= (next-r! 6) 0) 1 0))
                 (swp  (if (fx= (next-r! 6) 0) 1 0)))
            (chk! "ttp-pyramid-surge-budget-mib"
                  (ewm.ttp-pyramid-surge-budget-mib q3s? q2s? tram av bfl bsg bc nl ne q4k q2k prs swp)
                  (%lean-ttp-pyr-bud (if q3s? 1 0) (if q2s? 1 0) tram av bfl bsg bc nl ne q4k q2k prs swp)
                  (list q3s? q2s? tram av bfl bsg bc nl ne q4k q2k prs swp)))
          ;; 92. `ttpTriTierPyramidPartitionPacked` (`TTP-1b`)
          (let* ((q3s? (fx= (next-r! 2) 1))
                 (q2s? (fx= (next-r! 2) 1))
                 (sm   (fx* 256 (next-r! 48)))
                 (bc   (next-r! 32))
                 (nl   (fx+ 1 (next-r! 40)))
                 (ne   (fx+ bc (fx+ 1 (next-r! 140))))
                 (tk   (fx+ 1 (next-r! 16)))
                 (q2k  (fx+ 64 (next-r! 2048)))
                 (q3k  (fx+ q2k (fx+ 1 (next-r! 1024))))
                 (q4k  (fx+ q3k (fx+ 1 (next-r! 2048))))
                 (ws   (next-r! 160)))
            (chk! "ttp-tri-tier-pyramid-partition-packed"
                  (ewm.ttp-tri-tier-pyramid-partition-packed q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)
                  (%lean-ttp-tri-part (if q3s? 1 0) (if q2s? 1 0) sm bc nl ne tk q4k q3k q2k ws)
                  (list q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)))
          ;; 93. `ttpRow0RootFloorQ16` (`TTP-2a`)
          (let* ((sg? (fx= (next-r! 2) 1))
                 (rk  (next-r! 3))
                 (rf  (vector-ref '#(32768 39322 52429 65536) (next-r! 4)))
                 (B   (fx+ 1 (next-r! 20)))
                 (ne  (fx+ 8 (next-r! 136)))
                 (ml  (if (fx= (next-r! 3) 0) ne (next-r! (fx+ ne 8)))))
            (chk! "ttp-row0-root-floor-q16"
                  (ewm.ttp-row0-root-floor-q16 sg? rk rf B ml ne)
                  (%lean-ttp-row0-fl (if sg? 1 0) rk rf B ml ne)
                  (list sg? rk rf B ml ne)))
          ;; 94. `ttpModeAFullSingleCbAdmissible` (`TTP-2b`)
          (let* ((sg? (fx= (next-r! 2) 1))
                 (cr? (fx= (next-r! 2) 1))
                 (ne  (fx+ 8 (next-r! 136)))
                 (cap (next-r! (fx+ ne 8)))
                 (ml  (if (fx= (next-r! 3) 0) ne (next-r! (fx+ ne 8))))
                 (B   (next-r! 20))
                 (cc  (next-r! 4)))
            (chk! "ttp-mode-a-full-1cb"
                  (if (ewm.ttp-mode-a-full-single-cb-admissible? cap ml ne sg? cr? B cc) 1 0)
                  (%lean-ttp-mode-a (if sg? 1 0) (if cr? 1 0) cap ml ne B cc)
                  (list cap ml ne sg? cr? B cc)))
          ;; 95. `ttpTriTierSpecUnionCap` (`TTP-2c`)
          (let* ((sg? (fx= (next-r! 2) 1))
                 (fls (vector-ref '#(32768 39322 52429 65536) (next-r! 4)))
                 (B   (fx+ 1 (next-r! 16)))
                 (tk  (fx+ 1 (next-r! 16)))
                 (ne  (fx+ 16 (next-r! 128)))
                 (ec  (next-r! (fx+ ne 8)))
                 (ml  (if (fx= (next-r! 3) 0) ne (next-r! (fx+ ne 8))))
                 (cl  (next-r! (fx+ ne 8)))
                 (cp  (fx+ 10 (next-r! 91))))
            (chk! "ttp-tri-tier-spec-union-cap"
                  (ewm.ttp-tri-tier-spec-union-cap sg? fls B tk ec ml cl ne cp)
                  (%lean-ttp-ucap (if sg? 1 0) fls B tk ec ml cl ne cp)
                  (list sg? fls B tk ec ml cl ne cp)))
          ;; 96. `ttpQ3Q2KmajorMmaAdmissible` (`TTP-3a`)
          (let* ((B   (next-r! 20))
                 (H   (fx* 32 (next-r! 128)))
                 (ffe (fx* 32 (next-r! 64))))
            (chk! "ttp-q3q2-mma-admissible"
                  (if (ewm.ttp-q3q2-kmajor-mma-admissible? B H ffe) 1 0)
                  (%lean-ttp-mma-ok B H ffe)
                  (list B H ffe)))
          ;; 97. `ttpQ3Q2MmaWeightReadsPerExpert` (`TTP-3b`)
          (let ((cnt (next-r! 40)))
            (chk! "ttp-q3q2-mma-reads"
                  (ewm.ttp-q3q2-mma-weight-reads cnt)
                  (%lean-ttp-mma-rd cnt)
                  (list cnt)))
          ;; 98. `ttpLiveHttpDflashAttachAdmissible` (`TTP-4a`)
          (let* ((act? (fx= (next-r! 2) 1))
                 (pdf? (fx= (next-r! 2) 1))
                 (kd?  (fx= (next-r! 2) 1))
                 (esd? (fx= (next-r! 2) 1))
                 (prs  (if (fx= (next-r! 5) 0) 1 0))
                 (swp  (if (fx= (next-r! 5) 0) 1 0)))
            (chk! "ttp-live-http-dflash-attach"
                  (if (ewm.ttp-live-http-dflash-attach-admissible? act? pdf? kd? esd? prs swp) 1 0)
                  (%lean-ttp-df-att (if act? 1 0) (if pdf? 1 0) (if kd? 1 0) (if esd? 1 0) prs swp)
                  (list act? pdf? kd? esd? prs swp)))
          ;; 99. `ttpLumiShortlistPrewarmAdmissible` (`TTP-4b`)
          (let* ((ir?  (fx= (next-r! 2) 1))
                 (sc?  (fx= (next-r! 2) 1))
                 (yld? (fx= (next-r! 4) 0))
                 (slv? (fx= (next-r! 2) 1))
                 (vsz  (fx+ 1024 (fx* 1024 (next-r! 300))))
                 (kfr  (fx* 1024 (next-r! 320)))
                 (prs  (if (fx= (next-r! 5) 0) 1 0))
                 (swp  (if (fx= (next-r! 5) 0) 1 0)))
            (chk! "ttp-lumi-shortlist-prewarm"
                  (if (ewm.ttp-lumi-shortlist-prewarm-admissible? ir? sc? yld? slv? kfr vsz prs swp) 1 0)
                  (%lean-ttp-sl-pw (if ir? 1 0) (if sc? 1 0) (if yld? 1 0) (if slv? 1 0) kfr vsz prs swp)
                  (list ir? sc? yld? slv? kfr vsz prs swp)))
          ;; 100. `zprPrunerCalibratedEntropyMbits` (`ZPR-1`)
          (let* ((ok? (not (fx= (next-r! 8) 0)))
                 (mm  (next-r! 8000)))
            (chk! "zpr-pruner-calibrated-entropy-mbits"
                  (ewm.zpr-pruner-calibrated-entropy-mbits ok? mm)
                  (%lean-zpr-pruner-mbits (if ok? 1 0) mm)
                  (list ok? mm)))
          ;; 101. `zprZeroMissResidentDflashRegime` (`ZPR-2`)
          (let* ((ir? (fx= (next-r! 3) 0))
                 (fp? (fx= (next-r! 2) 1))
                 (cr? (fx= (next-r! 2) 1))
                 (rk  (next-r! 4))
                 (prs (if (fx= (next-r! 5) 0) 1 0))
                 (swp (if (fx= (next-r! 5) 0) 1 0)))
            (chk! "zpr-zero-miss-resident-dflash-regime"
                  (if (ewm.zpr-zero-miss-resident-dflash-regime? ir? fp? cr? rk prs swp) 1 0)
                  (%lean-zpr-resident-df (if ir? 1 0) (if fp? 1 0) (if cr? 1 0) rk prs swp)
                  (list ir? fp? cr? rk prs swp)))
          ;; 102. `zprTau16ObsValid` (`ZPR-3a`)
          (let* ((ct?  (fx= (next-r! 4) 0))
                 (tmb? (fx= (next-r! 4) 0))
                 (ablk (vector-ref '#(1 4 8 12 16 24) (next-r! 6)))
                 (obsb (next-r! 20)))
            (chk! "zpr-tau16-obs-valid"
                  (if (ewm.zpr-tau16-obs-valid? ct? tmb? ablk obsb) 1 0)
                  (%lean-zpr-tau16-obs (if ct? 1 0) (if tmb? 1 0) ablk obsb)
                  (list ct? tmb? ablk obsb)))
          ;; 103. `zprWideHorizonProbeAdmissible` (`ZPR-3b`)
          (let* ((cfg  (vector-ref '#(4 8 12 16 24) (next-r! 5)))
                 (cur  (vector-ref '#(4 8 12 16) (next-r! 4)))
                 (cal? (fx= (next-r! 3) 0))
                 (ow   (next-r! 6))
                 (rzm? (fx= (next-r! 2) 1))
                 (ep   (fx+ 400 (next-r! 601)))
                 (nk   (next-r! 10))
                 (mvc  (vector-ref '#(0 8 12 16 24) (next-r! 5))))
            (chk! "zpr-wide-horizon-probe-admissible"
                  (if (ewm.zpr-wide-horizon-probe-admissible? cfg cur cal? ow rzm? ep nk mvc) 1 0)
                  (%lean-zpr-wide-probe cfg cur (if cal? 1 0) ow (if rzm? 1 0) ep nk mvc)
                  (list cfg cur cal? ow rzm? ep nk mvc)))
          ;; 104. `zprResidentCoalInitTau16Milli` (`ZPR-3c`)
          (let* ((sl?  (fx= (next-r! 2) 1))
                 (lane (next-r! 4))
                 (t8   (fx+ 1500 (next-r! 2000)))
                 (t16  (fx+ 1800 (next-r! 2000))))
            (chk! "zpr-resident-coal-init-tau16-milli"
                  (ewm.zpr-resident-coal-init-tau16-milli sl? lane t8 t16)
                  (%lean-zpr-init-tau16 (if sl? 1 0) lane t8 t16)
                  (list sl? lane t8 t16)))
          ;; 105. `acpSpecUnionCapPct` (`ACP-1`)
          (let* ((B    (next-r! 20))
                 (rk   (next-r! 4))
                 (lhv? (fx= (next-r! 2) 1))
                 (lhm  (next-r! 4000))
                 (bp   (if (fx= (next-r! 8) 0) 0 (fx+ 50 (next-r! 450)))))
            (chk! "acp-spec-union-cap-pct"
                  (ewm.acp-spec-union-cap-pct B rk lhv? lhm bp)
                  (%lean-acp-union-cap-pct B rk (if lhv? 1 0) lhm bp)
                  (list B rk lhv? lhm bp)))
          ;; 106. `acpResidentSpecFloorQ16` (`ACP-2`)
          (let* ((res? (fx= (next-r! 2) 1))
                 (rk   (next-r! 4))
                 (B    (next-r! 18))
                 (bf   (vector-ref '#(0 32768 39322 45875 52429 52431 60000 65536) (next-r! 8))))
            (chk! "acp-resident-spec-floor-q16"
                  (ewm.acp-resident-spec-floor-q16 res? rk B bf)
                  (%lean-acp-resident-spec-fl (if res? 1 0) rk B bf)
                  (list res? rk B bf)))
          ;; 107. `acpResidentTauRegimeStable` (`ACP-3`)
          (let* ((ir?  (fx= (next-r! 3) 0))
                 (fp?  (fx= (next-r! 2) 1))
                 (cr?  (fx= (next-r! 2) 1))
                 (cfrk (next-r! 4))
                 (prs  (if (fx= (next-r! 5) 0) 1 0))
                 (swp  (if (fx= (next-r! 5) 0) 1 0)))
            (chk! "acp-resident-tau-regime-stable"
                  (if (ewm.acp-resident-tau-regime-stable? ir? fp? cr? cfrk prs swp) 1 0)
                  (%lean-acp-tau-stable (if ir? 1 0) (if fp? 1 0) (if cr? 1 0) cfrk prs swp)
                  (list ir? fp? cr? cfrk prs swp)))
          ;; 108. `acpSunkCostB2Admissible` (`ACP-4`)
          (let* ((rzm?  (fx= (next-r! 2) 1))
                 (sc?   (fx= (next-r! 2) 1))
                 (added (next-r! 18))
                 (p1    (next-r! 1200))
                 (t2    (fx+ 900 (next-r! 900)))
                 (cobs  (next-r! 2500)))
            (chk! "acp-sunk-cost-b2-admissible"
                  (if (ewm.acp-sunk-cost-b2-admissible? rzm? sc? added p1 t2 cobs) 1 0)
                  (%lean-acp-sunk-b2 (if rzm? 1 0) (if sc? 1 0) added p1 t2 cobs)
                  (list rzm? sc? added p1 t2 cobs)))
          ;; 109. `pcsT1Q3AtomicSwapAction` (`PCS-1`)
          (let* ((cl?  (fx= (next-r! 8) 0))
                 (pf?  (fx= (next-r! 8) 0))
                 (q2s? (not (fx= (next-r! 8) 0)))
                 (cfrk (next-r! 4))
                 (prs  (if (fx= (next-r! 6) 0) 1 0))
                 (swp  (if (fx= (next-r! 6) 0) 1 0))
                 (ov?  (not (fx= (next-r! 8) 0)))
                 (iq4? (fx= (next-r! 5) 0))
                 (iq2? (fx= (next-r! 5) 0))
                 (q2c  (vector-ref '#(0 16 64 119 128) (next-r! 5)))
                 (q2l  (if (fx> q2c 0) (next-r! (fx+ q2c 1)) 0))
                 (inq? (fx= (next-r! 2) 1))
                 (islt (next-r! 140))
                 (hf?  (fx= (next-r! 2) 1)))
            (chk! "pcs-t1-q3-atomic-swap-action"
                  (ewm.pcs-t1-q3-atomic-swap-action cl? pf? q2s? cfrk prs swp ov? iq4? iq2? q2c q2l inq? islt hf?)
                  (%lean-pcs-t1-q3-swap (if cl? 1 0) (if pf? 1 0) (if q2s? 1 0) cfrk prs swp
                                        (if ov? 1 0) (if iq4? 1 0) (if iq2? 1 0) q2c q2l
                                        (if inq? 1 0) islt (if hf? 1 0))
                  (list cl? pf? q2s? cfrk prs swp ov? iq4? iq2? q2c q2l inq? islt hf?)))
          ;; 110. `pcsUnbiasedTau16ObserveMilli` (`PCS-2`)
          (let* ((f16? (fx= (next-r! 2) 1))
                 (t8   (fx+ 800 (next-r! 5600)))
                 (t16  (fx+ 800 (next-r! 5600)))
                 (obs  (fx+ 500 (next-r! 6200))))
            (chk! "pcs-unbiased-tau16-observe-milli"
                  (ewm.pcs-unbiased-tau16-observe-milli f16? t8 t16 obs)
                  (%lean-pcs-tau16-milli (if f16? 1 0) t8 t16 obs)
                  (list f16? t8 t16 obs)))
          ;; 111. `pcsCompactDraftFrspecK` (`PCS-3`)
          (let* ((oov? (fx= (next-r! 2) 1))
                 (kt   (next-r! 131072))
                 (vs   (vector-ref '#(128 1024 32768 100000 131072 151936 262144) (next-r! 7)))
                 (bcap (vector-ref '#(0 8192 16384 32768 49152 65536 98304) (next-r! 7))))
            (chk! "pcs-compact-draft-frspec-k"
                  (ewm.pcs-compact-draft-frspec-k oov? kt vs bcap)
                  (%lean-pcs-draft-frspec-k (if oov? 1 0) kt vs bcap)
                  (list oov? kt vs bcap)))
          ;; 112. `pcsTopicShiftCalResetRequired` (`PCS-4`)
          (let* ((st (next-r! 32))
                 (op (if (fx= (next-r! 4) 0) 0 (fx+ 1 (next-r! 256))))
                 (np (next-r! 128)))
            (chk! "pcs-topic-shift-cal-reset-required"
                  (if (ewm.pcs-topic-shift-cal-reset-required? st op np) 1 0)
                  (%lean-pcs-topic-shift-reset st op np)
                  (list st op np)))
          ;; 113. `ebcCalmBackoffWakeupAdmissible` (`EBC-1`)
          (let* ((pr  (next-r! 16))
                 (bc  (next-r! 16))
                 (lv? (fx= (next-r! 2) 1))
                 (lh  (next-r! 3000))
                 (bh  (next-r! 3000)))
            (chk! "ebc-calm-backoff-wakeup-admissible"
                  (if (ewm.ebc-calm-backoff-wakeup-admissible? pr bc lv? lh bh) 1 0)
                  (%lean-ebc-calm-wakeup pr bc (if lv? 1 0) lh bh)
                  (list pr bc lv? lh bh)))
          ;; 114. `ebcDualSensorPollSource` (`EBC-2a`)
          (let* ((hs? (fx= (next-r! 2) 1))
                 (hp? (fx= (next-r! 2) 1))
                 (pn  (next-r! 100))
                 (lpn (next-r! 100)))
            (chk! "ebc-dual-sensor-poll-source"
                  (ewm.ebc-dual-sensor-poll-source hs? hp? pn lpn)
                  (%lean-ebc-dual-poll (if hs? 1 0) (if hp? 1 0) pn lpn)
                  (list hs? hp? pn lpn)))
          ;; 115. `ebcTapPrefillPendingAdmissible` (`EBC-2b`)
          (let* ((rlm? (fx= (next-r! 2) 1))
                 (bs   (next-r! 64))
                 (ft?  (fx= (next-r! 2) 1)))
            (chk! "ebc-tap-prefill-pending-admissible"
                  (if (ewm.ebc-tap-prefill-pending-admissible? rlm? bs ft?) 1 0)
                  (%lean-ebc-tap-prefill (if rlm? 1 0) bs (if ft? 1 0))
                  (list rlm? bs ft?)))
          ;; 116. `ebcPrunerRooflineSurvivorAdmissible` (`EBC-3`)
          (let* ((ovf? (fx= (next-r! 4) 0))
                 (vsz  (vector-ref '#(0 1024 32768 65536 131072 151936 262144) (next-r! 7)))
                 (surv (if (fx= (next-r! 3) 0) (next-r! 2048) (next-r! 65536))))
            (chk! "ebc-pruner-roofline-survivor-admissible"
                  (if (ewm.ebc-pruner-roofline-survivor-admissible? ovf? surv vsz) 1 0)
                  (%lean-ebc-pruner-roofline (if ovf? 1 0) surv vsz)
                  (list ovf? surv vsz)))
          ;; 117. `ebcCalibratedSunkCostB2Admissible` (`EBC-4`)
          (let* ((rzm?  (fx= (next-r! 2) 1))
                 (sunk? (fx= (next-r! 2) 1))
                 (aw    (next-r! 18))
                 (p1    (next-r! 1100))
                 (cal   (fx+ 20000 (next-r! 80000)))
                 (t2    (fx+ 900 (next-r! 900)))
                 (co    (next-r! 2500)))
            (chk! "ebc-calibrated-sunk-cost-b2-admissible"
                  (if (ewm.ebc-calibrated-sunk-cost-b2-admissible? rzm? sunk? aw p1 cal t2 co) 1 0)
                  (%lean-ebc-sunk-b2 (if rzm? 1 0) (if sunk? 1 0) aw p1 cal t2 co)
                  (list rzm? sunk? aw p1 cal t2 co)))
          ;; 118. `ebcResidentBackoffEmitPause` (`EBC-1b`)
          (let* ((ie? (fx= (next-r! 2) 1))
                 (cc  (next-r! 8))
                 (cp  (next-r! 16)))
            (chk! "ebc-resident-backoff-emit-pause"
                  (ewm.ebc-resident-backoff-emit-pause ie? cc cp)
                  (%lean-ebc-res-pause (if ie? 1 0) cc cp)
                  (list ie? cc cp)))
          ;; 119. `smoothPyramidTierBudgetMib`
          (let* ((q3s? (fx= (next-r! 4) 0))
                 (q2s? (not (fx= (next-r! 5) 0)))
                 (tram (vector-ref '#(0 16384 24576 32768 49152 65536) (next-r! 6)))
                 (av   (if (fx= tram 0) 0 (next-r! (fx+ tram 1))))
                 (bfl  (next-r! 10000))
                 (bsg  (next-r! 8000))
                 (bc   (next-r! 32))
                 (nl   (vector-ref '#(0 24 30 40 48) (next-r! 5)))
                 (ne   (vector-ref '#(16 64 128 256) (next-r! 4)))
                 (q2k  (vector-ref '#(0 1360 1986 2048) (next-r! 4)))
                 (q4k  (fx+ q2k (next-r! 1600)))
                 (prs  (if (fx= (next-r! 6) 0) 1 0))
                 (swp  (if (fx= (next-r! 6) 0) 1 0)))
            (chk! "smooth-pyramid-tier-budget-mib"
                  (ewm.smooth-pyramid-tier-budget-mib (not q3s?) q2s? tram av bfl bsg bc nl ne q4k q2k prs swp)
                  (%lean-cps-smooth-bud (if (not q3s?) 1 0) (if q2s? 1 0) tram av bfl bsg bc nl ne q4k q2k prs swp)
                  (list (not q3s?) q2s? tram av bfl bsg bc nl ne q4k q2k prs swp)))
          ;; 120. `smoothPyramidTierFullCoverage`
          (let* ((q3s? (not (fx= (next-r! 5) 0)))
                 (q2s? (not (fx= (next-r! 5) 0)))
                 (sm   (next-r! 16000))
                 (bc   (next-r! 32))
                 (nl   (vector-ref '#(0 24 30 40) (next-r! 4)))
                 (ne   (vector-ref '#(16 64 128 256) (next-r! 4)))
                 (q2k  (vector-ref '#(0 1360 1986) (next-r! 3)))
                 (q3k  (fx+ q2k (next-r! 1200))))
            (chk! "smooth-pyramid-tier-full-coverage"
                  (if (ewm.smooth-pyramid-tier-full-coverage? q3s? q2s? sm bc nl ne q3k q2k) 1 0)
                  (%lean-cps-smooth-fcov (if q3s? 1 0) (if q2s? 1 0) sm bc nl ne q3k q2k)
                  (list q3s? q2s? sm bc nl ne q3k q2k)))
          ;; 121. `smoothPyramidTierPartitionPacked`
          (let* ((q3s? (not (fx= (next-r! 5) 0)))
                 (q2s? (not (fx= (next-r! 5) 0)))
                 (sm   (next-r! 16000))
                 (bc   (next-r! 32))
                 (nl   (vector-ref '#(0 24 30 40) (next-r! 4)))
                 (ne   (vector-ref '#(16 64 128 256) (next-r! 4)))
                 (tk   (vector-ref '#(2 4 8) (next-r! 3)))
                 (q2k  (vector-ref '#(0 1360 1986) (next-r! 3)))
                 (q3k  (fx+ q2k (next-r! 900)))
                 (q4k  (fx+ q3k (next-r! 900)))
                 (ws   (next-r! 260)))
            (chk! "smooth-pyramid-tier-partition-packed"
                  (ewm.smooth-pyramid-tier-partition-packed q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)
                  (%lean-cps-smooth-part (if q3s? 1 0) (if q2s? 1 0) sm bc nl ne tk q4k q3k q2k ws)
                  (list q3s? q2s? sm bc nl ne tk q4k q3k q2k ws)))
          ;; 122. `runnerAsymBklAttachAdmissible`
          (let* ((hc? (fx= (next-r! 2) 1))
                 (ex? (fx= (next-r! 2) 1))
                 (hd? (fx= (next-r! 2) 1))
                 (df? (fx= (next-r! 2) 1))
                 (tp? (fx= (next-r! 2) 1))
                 (rk  (next-r! 4)))
            (chk! "runner-asym-bkl-attach-admissible"
                  (if (ewm.runner-asym-bkl-attach-admissible? hc? ex? hd? df? tp? rk) 1 0)
                  (%lean-cps-runner-bkl (if hc? 1 0) (if ex? 1 0) (if hd? 1 0) (if df? 1 0) (if tp? 1 0) rk)
                  (list hc? ex? hd? df? tp? rk)))
          ;; 123. `dflashCooldownSkipIncrementAdmissible`
          (let* ((hv? (fx= (next-r! 2) 1))
                 (hc? (fx= (next-r! 2) 1))
                 (zm? (fx= (next-r! 2) 1))
                 (op? (fx= (next-r! 2) 1))
                 (rp? (fx= (next-r! 2) 1))
                 (va  (next-r! 4))
                 (ca  (next-r! 4)))
            (chk! "dflash-cooldown-skip-increment-admissible"
                  (if (ewm.dflash-cooldown-skip-increment-admissible? hv? hc? zm? op? rp? va ca) 1 0)
                  (%lean-cps-cd-skip-inc (if hv? 1 0) (if hc? 1 0) (if zm? 1 0) (if op? 1 0) (if rp? 1 0) va ca)
                  (list hv? hc? zm? op? rp? va ca)))
          ;; 124. `q2SlabMutationGuardPacked`
          (let* ((hp?  (fx= (next-r! 2) 1))
                 (prev (next-r! 130))
                 (dst  (next-r! 130))
                 (cap  (next-r! 130))
                 (rok? (fx= (next-r! 2) 1))
                 (iq4? (fx= (next-r! 2) 1)))
            (chk! "q2-slab-mutation-guard-packed"
                  (ewm.q2-slab-mutation-guard-packed hp? prev dst cap rok? iq4?)
                  (%lean-cps-q2-guard (if hp? 1 0) prev dst cap (if rok? 1 0) (if iq4? 1 0))
                  (list hp? prev dst cap rok? iq4?)))
          ;; 125. `dflashShortlistTauPriorActive`
          (let* ((lane (next-r! 4))
                 (slv? (fx= (next-r! 2) 1))
                 (vsz  (vector-ref '#(0 32000 65536 131072 151936 262144) (next-r! 6)))
                 (kfr  (vector-ref '#(0 8192 16384 32768 65536 88064 262144) (next-r! 7))))
            (chk! "dflash-shortlist-tau-prior-active"
                  (if (ewm.dflash-shortlist-tau-prior-active? lane slv? kfr vsz) 1 0)
                  (%lean-cps-sl-tau-prior lane (if slv? 1 0) kfr vsz)
                  (list lane slv? kfr vsz)))
          ;; 126. `slabCertKindAndFloorRank`
          (let* ((ckc  (next-r! 5))
                 (cks  (vector-ref '#(bounded-kl argmax-invariant zero-ulp-exact custom-q16 unknown-cert) ckc))
                 (flq  (vector-ref '#(0 39322 45430 52428 52429 58982 65535 65536 70000) (next-r! 9))))
            (chk! "slab-cert-kind-and-floor-rank"
                  (ewm.slab-cert-kind-and-floor->rank cks flq)
                  (%lean-cps-slab-cert-rk ckc flq)
                  (list cks flq)))
          ;; 127. `kmajorDoubleBufferAdmissible`
          (let* ((bm   (vector-ref '#(4 8 12 16 32) (next-r! 5)))
                 (sw   (next-r! 4))
                 (ms   (vector-ref '#(4096 6784 8192 8960 11392 13568 16384 32768) (next-r! 8))))
            (chk! "ssw-kmajor-double-buffer-admissible"
                  (if (ewm.kmajor-double-buffer-admissible? bm sw ms) 1 0)
                  (%lean-ssw-kmajor-db bm sw ms)
                  (list bm sw ms)))
          ;; 128. `kmajorQ40NarrowBatchAdmissible`
          (let* ((b    (next-r! 24))
                 (h    (vector-ref '#(0 32 64 128 2816 9728 2817) (next-r! 7)))
                 (n    (vector-ref '#(0 16 32 2816 9728) (next-r! 5))))
            (chk! "ssw-kmajor-q40-narrow-batch-admissible"
                  (if (ewm.kmajor-q40-narrow-batch-admissible? b h n) 1 0)
                  (%lean-ssw-kmajor-q40 b h n)
                  (list b h n)))
          ;; 129. `superwaveCoalescedMoeAdmissible`
          (let* ((cr?  (fx= (next-r! 2) 1))
                 (b    (next-r! 40))
                 (h    (vector-ref '#(0 128 2048 2816) (next-r! 4)))
                 (k    (vector-ref '#(0 2 4 8 12) (next-r! 5)))
                 (ym   (vector-ref '#(0 100000 1441792 2883584 4000000) (next-r! 5))))
            (chk! "ssw-superwave-coalesced-moe-admissible"
                  (if (ewm.superwave-coalesced-moe-admissible? cr? b h k ym) 1 0)
                  (%lean-ssw-coal-admit (if cr? 1 0) b h k ym)
                  (list cr? b h k ym)))
          ;; 130. `superwaveSaturatingUnionCapPct`
          (let* ((b    (next-r! 36))
                 (rk   (next-r! 4))
                 (lhv? (fx= (next-r! 2) 1))
                 (lhm  (next-r! 4000))
                 (bp   (vector-ref '#(0 150 250 325 400 450 500 550) (next-r! 8))))
            (chk! "ssw-saturating-union-cap-pct"
                  (ewm.superwave-saturating-union-cap-pct b rk lhv? lhm bp)
                  (%lean-ssw-ucap-pct b rk (if lhv? 1 0) lhm bp)
                  (list b rk lhv? lhm bp)))
          ;; 131. `superwaveSpeculativeUnionCap`
          (let* ((rf?  (fx= (next-r! 2) 1))
                 (fl   (vector-ref '#(0 45430 52429 65535 65536 70000) (next-r! 6)))
                 (b    (next-r! 36))
                 (k    (vector-ref '#(0 2 4 8 16) (next-r! 5)))
                 (e    (vector-ref '#(0 16 64 128 256 300) (next-r! 6)))
                 (cp   (vector-ref '#(0 100 225 350 450 500 600) (next-r! 7))))
            (chk! "ssw-speculative-union-cap"
                  (ewm.superwave-speculative-union-cap rf? fl b k e cp)
                  (%lean-ssw-spec-ucap (if rf? 1 0) fl b k e cp)
                  (list rf? fl b k e cp)))
          ;; 132. `conditionalDiffusionStepMilli`
          (let* ((pp   (next-r! 1100))
                 (p0   (next-r! 1100))
                 (p1   (next-r! 1100))
                 (ep   (vector-ref '#(0 150 400 700 840 920 980) (next-r! 7)))
                 (dep  (next-r! 16))
                 (zm?  (fx= (next-r! 2) 1)))
            (chk! "ssw-conditional-diffusion-step-milli"
                  (ewm.conditional-diffusion-step-milli pp p0 p1 ep dep zm?)
                  (%lean-ssw-cond-surv pp p0 p1 ep dep (if zm? 1 0))
                  (list pp p0 p1 ep dep zm?)))
          ;; 133. `sunkCostFlatTileFillWidth`
          (let* ((zm?  (fx= (next-r! 2) 1))
                 (bk   (next-r! 17))
                 (ad   (fx+ bk (next-r! (fxmax 1 (fx- 17 bk)))))
                 (tb   (fx+ 1000 (next-r! 3000)))
                 (tc   (fx+ tb (next-r! 400)))
                 (eb   (fx+ 1000 (next-r! 8000)))
                 (ec   (fx+ eb (next-r! 4000)))
                 (co   (next-r! 1000)))
            (chk! "ssw-flat-tile-fill-width"
                  (ewm.sunk-cost-flat-tile-fill-width zm? bk ad tb tc eb ec co)
                  (%lean-ssw-flat-fill (if zm? 1 0) bk ad tb tc eb ec co)
                  (list zm? bk ad tb tc eb ec co)))
          ;; 134. `dualBlockPassMode`
          (let* ((zm?  (fx= (next-r! 2) 1))
                 (ad   (next-r! 18))
                 (fd   (next-r! 8))
                 (p1f  (next-r! 1000))
                 (p2f  (next-r! 600))
                 (ts   (next-r! 1000))
                 (ep   (next-r! 950))
                 (tdf  (next-r! 600))
                 (tv   (next-r! 4000))
                 (mc   (vector-ref '#(8 16 24 32) (next-r! 4)))
                 (t16  (fx+ 1500 (next-r! 2000)))
                 (t32  (fx+ t16 (next-r! 1500))))
            (chk! "ssw-dual-block-pass-mode"
                  (ewm.dual-block-pass-mode zm? ad fd p1f p2f ts ep tdf tv mc t16 t32)
                  (%lean-ssw-dual-mode (if zm? 1 0) ad fd p1f p2f ts ep tdf tv mc t16 t32)
                  (list zm? ad fd p1f p2f ts ep tdf tv mc t16 t32)))
          ;; 135. `superwaveHybridTreeCap`
          (let* ((zm?  (fx= (next-r! 2) 1))
                 (sw?  (fx= (next-r! 2) 1))
                 (dn   (next-r! 20))
                 (al   (next-r! 20))
                 (rm   (next-r! 40)))
            (chk! "ssw-hybrid-tree-cap"
                  (ewm.superwave-hybrid-tree-cap zm? sw? dn al rm)
                  (%lean-ssw-hybrid-cap (if zm? 1 0) (if sw? 1 0) dn al rm)
                  (list zm? sw? dn al rm)))
          ;; 136. `routerProjAmxOccupancyAdmissible`
          (let* ((b    (next-r! 40))
                 (e    (vector-ref '#(0 8 64 128 256 512 1024) (next-r! 7)))
                 (h    (vector-ref '#(0 31 32 64 2816 4096) (next-r! 6))))
            (chk! "ssw-router-amx-occupancy"
                  (if (ewm.router-proj-amx-occupancy-admissible? b e h) 1 0)
                  (%lean-ssw-router-amx b e h)
                  (list b e h)))
          ;; 137. `wideVerifyPk32Admissible`
          (let* ((ig?  (fx= (next-r! 2) 1))
                 (rz?  (fx= (next-r! 2) 1))
                 (b    (next-r! 40))
                 (h    (vector-ref '#(0 32 64 128 2816) (next-r! 5)))
                 (n    (vector-ref '#(0 16 32 2112 4096) (next-r! 5))))
            (chk! "ssw-wide-verify-pk32"
                  (if (ewm.wide-verify-pk32-admissible? ig? rz? b h n) 1 0)
                  (%lean-ssw-wide-pk32 (if ig? 1 0) (if rz? 1 0) b h n)
                  (list ig? rz? b h n)))
          ;; 138. `compressedColdSplitDispatchCount`
          (let* ((eq2? (fx= (next-r! 2) 1))
                 (q3m? (fx= (next-r! 2) 1))
                 (cp?  (fx= (next-r! 2) 1))
                 (b    (next-r! 36)))
            (chk! "ssw-compressed-cold-split-cnt"
                  (ewm.compressed-cold-split-dispatch-count eq2? q3m? cp? b)
                  (%lean-ssw-cold-split-cnt (if eq2? 1 0) (if q3m? 1 0) (if cp? 1 0) b)
                  (list eq2? q3m? cp? b)))
          ;; 139. `residentSunkCostRescueWidth`
          (let* ((zm?  (fx= (next-r! 2) 1))
                 (ps?  (fx= (next-r! 2) 1))
                 (aw   (next-r! 20))
                 (p1   (next-r! 1000))
                 (ep   (next-r! 1000))
                 (cb2  (fx+ 20000 (next-r! 80000)))
                 (t2   (fx+ 900 (next-r! 1500)))
                 (t4   (fx+ t2 (next-r! 1000)))
                 (co   (next-r! 700)))
            (chk! "ssw-resident-sunk-rescue-width"
                  (ewm.resident-sunk-cost-rescue-width zm? ps? aw p1 ep cb2 t2 t4 co)
                  (%lean-ssw-sunk-rescue (if zm? 1 0) (if ps? 1 0) aw p1 ep cb2 t2 t4 co)
                  (list zm? ps? aw p1 ep cb2 t2 t4 co)))
          (lp (fx+ i 1))))
      (displayln "LEAN_SCHEME_C_ABI_DIFFERENTIAL_EQUIVALENCE_OK laws=139 samples_per_law=" samples
                 " total_checks=" total " mismatches=" mismatches)
      total)))

(def (main . args)
  (let ((root (if (pair? args) (car args) ".")))
    (verify-all-lean-scheme-equivalences! root 10000)))
