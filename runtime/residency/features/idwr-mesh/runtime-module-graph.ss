;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/runtime-module-graph
;;;
;;; NixOS-Style Declarative Feature Module Composition for Live IDWR Serving.
;;;
;;; Unifies cross-module coupling across:
;;;   - `inram-strided`        (Full-residency zero-copy 1-CB MoE)
;;;   - `oopp-prefill`         (Pyramidal compaction + 2048 super-wave prefill)
;;;   - `idwr-tape-prewarm`    (B=320 OOPP warm-prime + comp?=#t tape closure)
;;;   - `idwr-context-folding` (ICS Org-GQL folding + bounded archive grounding)
;;;   - `jacobi-lookahead`     (Unified multi-branch speculative wave driver)
;;;   - `native-blk40-mtp`     (Zero-duplicate-weight shared-mmap GGUF MTP)
;;;   - `dflash-speculation`   (Block-diffusion drafter, mutually exclusive with MTP)
;;;   - `wave-cert-governor`   (BoundedKl calm prose + 0-wave ZeroUlp span guard)
;;;   - `dynamical-stability`  (Abliterated phase-space & CJK recurrence guard)
;;;
;;; Bound to Shannon Information Theory formal laws:
;;;   `dev/proofs/lean/ShannonEntropyBpat/ShannonSyntacticRooflineRefutationAndLayerLaw.lean`
;;;   (refuting Syntactic Roofline as a formal counterexample and proving universal
;;;    adaptive host-budget scale invariance & sufficient-statistic folding).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model-name hardcodes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .def .o .@)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in "../bpat-wave-solver/solver.ss"
                 create-bpat-wave-solver
                 bpat-wave-record-telemetry!
                 bpat-wave-solver-stats)
        (only-in "../silence-warm/lifecycle.ss"
                 +silence-warm-phase-idle+
                 +silence-warm-phase-core+
                 +silence-warm-phase-aux+
                 +silence-warm-phase-yielded+
                 +silence-warm-phase-ready+
                 silence-warm-phase-should-yield?
                 silence-warm-request-action
                 silence-warm-perceived-wait-ms
                 silence-warm-post-turn-resume-admissible?)
        :tao3k/kontinuum/std/protocols/syntax)

(export
  +idwr-os-floor-bps+
  +idwr-emuu-cap-bps+
  +idwr-emuu-max-bps+
  +idwr-warm-headroom-bps+
  +idwr-mtp-shared-headroom-bps+
  +idwr-default-staging-slots+
  +idwr-decoupled-mtp-kv-floor-mib+
  +idwr-oopp-tail-len+
  +idwr-cold-topology-options+
  +silence-warm-phase-idle+
  +silence-warm-phase-core+
  +silence-warm-phase-aux+
  +silence-warm-phase-yielded+
  +silence-warm-phase-ready+
  silence-warm-phase-should-yield?
  silence-warm-request-action
  silence-warm-perceived-wait-ms
  silence-warm-post-turn-resume-admissible?
  silence-warm-lossless-prime-batch
  idwr-plan-silence-warm-enabled?
  idwr-plan-silence-boot-autowarm?
  idwr-plan-silence-yield-on-live-turn?
  idwr-plan-silence-resume-after-turn?
  adaptive-ratio-mib
  adaptive-os-floor-mib
  adaptive-emuu-cap-mib
  adaptive-emuu-max-mib
  adaptive-stage-mib
  adaptive-warm-headroom-mib
  four-stratum-ledger-feasible?
  four-stratum-avail-for-s2-mib
  four-stratum-use-inram?
  four-stratum-stage-mib
  four-stratum-hot-core-mib
  four-stratum-cbf-margin-mib
  idwr-expert-tile-density-min-gg-batch
  four-stratum-fisher-boundary-cap
  four-stratum-fisher-middle-cap
  four-stratum-fisher-layer-caps
  four-stratum-warm-prime-batch
  oopp-compile-only-prewarm-required?
  adaptive-arena-floor-mib
  routed-full-mib-from-file-and-dense
  quiescent-cold-stream-dflash-attach-admissible?
  emuu-kv-lend-mib
  elastic-pool-concurrency-cap
  elastic-vmm-auto-admissible?
  elastic-vmm-expected-cold-misses
  elastic-vmm-optimal-concurrency
  idwr-runtime-graph-hot-reload-decision
  build-idwr-runtime-module-specs
  resolve-idwr-runtime-module-plan
  publish-active-idwr-runtime-module-plan!
  active-idwr-runtime-module-plan
  active-idwr-runtime-module-plan-gen
  active-idwr-runtime-module-plan-history-depth
  idwr-runtime-graph-hot-reload-check
  idwr-runtime-graph-apply!
  idwr-runtime-graph-rollback!
  idwr-plan-warm-prime-batch
  idwr-plan-effective-warm-prime-batch
  idwr-plan-oopp-compile-only-prewarm?
  idwr-plan-min-verify-gg-batch
  idwr-plan-fisher-boundary-cap
  idwr-plan-fisher-middle-cap
  idwr-plan-prewarm-oopp-compacted?
  idwr-plan-prefill-chunk-cap
  idwr-plan-prewarm-moe-tmp-batch
  idwr-plan-prewarm-token-batch-cap
  idwr-plan-mtp-min-avail-mib
  idwr-plan-aux-drafter-kind
  idwr-plan-decode-cert-floor-rank
  idwr-plan-warm-full-splitk?
  idwr-plan-decouple-slab-cert-bridge?
  idwr-plan-stratum2-regime
  idwr-plan-elastic-vmm-pool?
  idwr-plan-vmm-lend-free-kv?
  idwr-plan-bpat-cold-miss-prune?
  idwr-plan-cold-tail-simd-max-load
  idwr-plan-online-gamma-fit?
  idwr-plan-cbf-min-os-headroom-mib
  idwr-plan-hot-core-mib
  idwr-plan-staging-mib
  idwr-plan-cbf-margin-mib
  idwr-plan-bpat-wave-solver?
  idwr-plan-bpat-max-observer-bps
  active-idwr-bpat-wave-solver
  idwr-bpat-wave-solver-observe-wave!
  idwr-bpat-wave-solver-stats
  idwr-plan-hot-reload-safe?
  idwr-plan->summary-alist
  IdwrRuntimeModuleGraph.)

;; Strictly dimensionless ratios & architectural constants (`constant_hardcode_always_refuted`):
;; ZERO machine-specific RAM/bandwidth literals (all host budgets scale dynamically from live OS probe!).
(def +idwr-os-floor-bps+             1875) ;; 18.75% of live host UMA (refined by OS gpu-working-set-cap)
(def +idwr-emuu-cap-bps+             75)   ;; 0.75% of live host UMA for Stratum-3 EMUU-KV algebraic state
(def +idwr-emuu-max-bps+             200)  ;; 2.00% hard ceiling on Stratum-3 state budget
(def +idwr-warm-headroom-bps+        1250) ;; 12.50% of live host UMA swap-free warm-prime margin
(def +idwr-mtp-shared-headroom-bps+  1250) ;; 12.50% of live host UMA for shared-mmap auxiliary drafter
(def +idwr-default-staging-slots+    16)   ;; Pre-wired Stratum-2 transient capsule ring slot count
(def +idwr-decoupled-mtp-kv-floor-mib+ 256)
(def +idwr-oopp-tail-len+            256)
(def +idwr-cold-topology-options+
  '(stratum2-regime engram-resident-mib capsule-coalesce-kb))

;; Pure Lean-bound Adaptive-Only Dimensionless Scalers (`adaptive_ratio_satisfies_adaptive_law`):
;; Strictly satisfies `IsAdaptiveHostBudget` across ALL host RAMs `umaMib >= 2048` (`2 GiB .. ∞`).
(def (adaptive-ratio-mib (uma-mib : :fixnum) (bps : :fixnum)) => :fixnum
  (fxmax 1 (:- (quotient (* (max 1 uma-mib) (max 0 bps)) 10000) :fixnum)))

(def (adaptive-os-floor-mib (uma-mib : :fixnum) (gpu-cap-mib : :fixnum := 0)
                            (os-floor-bps : :fixnum := +idwr-os-floor-bps+)) => :fixnum
  (let* ((u    (fxmax 1 uma-mib))
         (half (fxmax 1 (fxquotient u 2)))
         (prop (adaptive-ratio-mib u os-floor-bps)))
    (if (and (fx> gpu-cap-mib 0) (fx< gpu-cap-mib u))
      (fxmin half (fxmax prop (fx- u gpu-cap-mib)))
      (fxmin half prop))))

(def (adaptive-emuu-cap-mib (uma-mib : :fixnum)
                            (emuu-bps : :fixnum := +idwr-emuu-cap-bps+)) => :fixnum
  (fxmax 16 (:- (quotient (* (max 1 uma-mib) (max 0 emuu-bps)) 10000) :fixnum)))

(def (adaptive-emuu-max-mib (uma-mib : :fixnum)) => :fixnum
  (adaptive-emuu-cap-mib uma-mib +idwr-emuu-max-bps+))

(def (adaptive-stage-mib (avail-s2-mib : :fixnum)
                         (staging-slots : :fixnum := +idwr-default-staging-slots+)
                         (slice-bytes : :integer := 2097152)) => :fixnum
  (let* ((phys-b (* (max 0 staging-slots) (max 0 slice-bytes)))
         (phys-m (:- (quotient (+ phys-b 1048575) 1048576) :fixnum)))
    (fxmin (fxmax 0 avail-s2-mib) phys-m)))

(def (adaptive-warm-headroom-mib (uma-mib : :fixnum)
                                 (headroom-bps : :fixnum := +idwr-warm-headroom-bps+)) => :fixnum
  (adaptive-ratio-mib uma-mib headroom-bps))

;; Live OS probe helper: resolves `(values total-ram-mib effective-avail-mib gpu-working-set-cap-mib)`
;; dynamically from the host without any static machine fallback.
(def (%probe-live-host-uma)
  (let* ((tel  (host-os-detailed-memory-telemetry))
         (tram (fxmax 2048 (host-memory-telemetry-total-ram-mib tel)))
         (eav  (fxmax 0 (host-memory-telemetry-effective-avail-mib tel)))
         (gcap (fxmax 0 (host-memory-telemetry-gpu-working-set-cap-mib tel))))
    (values tram eav gcap)))

;; Pure Lean-bound Four-Stratum Thermodynamic Ledger & Discrete CBF `h(x_t) >= 0`
;; (1-to-1 with `four_stratum_thermodynamic_cbf_and_stratum2_dispatch_sound`):
;;   - Stratum 0: `spine-mib` (pinned attention + shared experts + FP32 GDN gates + LM-head)
;;   - Stratum 1: `engram-resident-mib = 0` (Zero-RAM N-gram Engram / cold PLE row gather)
;;   - Stratum 3: `emuu-cap-mib <= 240` (EMUU-KV + OOPP + GDN Tree-WY algebraic cap)
;;   - Stratum 2: switches cleanly between `inram-strided` (`0` staging!) when full routed
;;     experts fit `uma-ceiling - (os-floor + spine + emuu)` and `overram-capsule-ring`
;;     (`<= 128 MiB` 16-slot ExpertCapsule staging + Fisher Hot-Core waterfill) otherwise.
(def (four-stratum-ledger-feasible?
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)) => :boolean
  (fx<= (fx+ os-floor-mib (fx+ spine-mib emuu-mib)) uma-mib))

(def (four-stratum-avail-for-s2-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)) => :fixnum
  (let ((base (fx+ os-floor-mib (fx+ spine-mib emuu-mib))))
    (if (fx<= base uma-mib) (fx- uma-mib base) 0)))

(def (four-stratum-use-inram?
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)) => :boolean
  (and (four-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
       (fx> routed-full-mib 0)
       (fx<= routed-full-mib (four-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib))))

(def (four-stratum-stage-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)
       (staging-slots : :fixnum := +idwr-default-staging-slots+)
       (slice-bytes : :integer := 2097152)) => :fixnum
  (cond
    ((four-stratum-use-inram? uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib) 0)
    ((four-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
     (adaptive-stage-mib
       (four-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib)
       staging-slots slice-bytes))
    (else 0)))

(def (four-stratum-hot-core-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)
       (staging-slots : :fixnum := +idwr-default-staging-slots+)
       (slice-bytes : :integer := 2097152)) => :fixnum
  (cond
    ((four-stratum-use-inram? uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib) routed-full-mib)
    ((four-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
     (fx- (four-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib)
          (four-stratum-stage-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib staging-slots slice-bytes)))
    (else 0)))

(def (four-stratum-cbf-margin-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)
       (staging-slots : :fixnum := +idwr-default-staging-slots+)
       (slice-bytes : :integer := 2097152)) => :fixnum
  (fx- uma-mib
       (fx+ os-floor-mib
            (fx+ spine-mib
                 (fx+ emuu-mib
                      (fx+ (four-stratum-hot-core-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib staging-slots slice-bytes)
                           (four-stratum-stage-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib staging-slots slice-bytes)))))))

;; Pure Lean-bound Expert-Tile Density Pareto Split (`expert_tile_density_min_gg_batch_sound`):
;; requires active-expert load factor `(B * K) / E >= 0.25`, clamped to `[base-min, 16]`.
(def (idwr-expert-tile-density-min-gg-batch
       (n-experts : :fixnum) (top-k : :fixnum) (base-min : :fixnum := 8)) => :fixnum
  (let* ((eff-k    (if (fx<= top-k 0) 1 top-k))
         (num      (fx* (fxmax 0 n-experts) 25))
         (den      (fx* eff-k 100))
         (dens-min (fxquotient (fx+ num (fx- den 1)) den)))
    (fxmin 16 (fxmax base-min dens-min))))

;; Pure Lean-bound Lagrangian Fisher Cross-Layer Non-Uniform Hot-Core Waterfilling
;; (`four_stratum_fisher_waterfill_caps_sound`):
;; assigns `5:4` (`1.25x`) sensitivity weight to high-sensitivity boundary layers
;; while mathematically guaranteeing `topK <= middleCap <= boundaryCap <= nExperts`
;; and `nB * boundaryCap + nM * middleCap <= hotCoreSlots` (`CBF h(x_t) >= 0`, `top1Dropped == 0`).
(def (four-stratum-fisher-boundary-cap
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (hot-core-slots : :fixnum) (boundary-layers : :fixnum := 4)) => :fixnum
  (cond
    ((or (fx<= n-layers 0) (fx<= n-experts 0)) 0)
    ((fx>= hot-core-slots (fx* n-layers n-experts)) n-experts)
    ((fx< hot-core-slots (fx* n-layers top-k))
     (fxmin n-experts (fxquotient (fxmax 0 hot-core-slots) n-layers)))
    (else
     (let* ((n-b   (fxmin n-layers (fx* 2 (fxmax 0 boundary-layers))))
            (n-m   (fx- n-layers n-b))
            (extra (fx- hot-core-slots (fx* n-layers top-k)))
            (denom (fx+ (fx* 5 n-b) (fx* 4 n-m)))
            (d-b   (fxmin (fx- n-experts top-k) (fxquotient (fx* 5 extra) denom))))
       (fx+ top-k d-b)))))

(def (four-stratum-fisher-middle-cap
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (hot-core-slots : :fixnum) (boundary-layers : :fixnum := 4)) => :fixnum
  (cond
    ((or (fx<= n-layers 0) (fx<= n-experts 0)) 0)
    ((fx>= hot-core-slots (fx* n-layers n-experts)) n-experts)
    ((fx< hot-core-slots (fx* n-layers top-k))
     (fxmin n-experts (fxquotient (fxmax 0 hot-core-slots) n-layers)))
    (else
     (let* ((n-b   (fxmin n-layers (fx* 2 (fxmax 0 boundary-layers))))
            (n-m   (fx- n-layers n-b))
            (extra (fx- hot-core-slots (fx* n-layers top-k)))
            (denom (fx+ (fx* 5 n-b) (fx* 4 n-m)))
            (d-b   (fxmin (fx- n-experts top-k) (fxquotient (fx* 5 extra) denom)))
            (rem   (fx- extra (fx* n-b d-b)))
            (d-m   (if (fx= n-m 0)
                     d-b
                     (fxmin d-b (fxmin (fx- n-experts top-k) (fxquotient rem n-m))))))
       (fx+ top-k d-m)))))

(def (four-stratum-fisher-layer-caps
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (hot-core-slots : :fixnum) (boundary-layers : :fixnum := 4)) => :vector
  (let* ((nl (fxmax 0 n-layers))
         (bl (fxmax 0 boundary-layers))
         (bc (four-stratum-fisher-boundary-cap nl n-experts top-k hot-core-slots bl))
         (mc (four-stratum-fisher-middle-cap nl n-experts top-k hot-core-slots bl))
         (v  (make-vector nl mc)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (when (or (fx< l bl) (fx>= l (fx- nl bl)))
        (vector-set! v l bc)))))

;; Pure Lean-bound Adaptive Swap-Free Warm-Prime & Compile-Only OOPP Prewarm
;; (`adaptive_four_stratum_universal_scale_invariance_sound`):
;; uses dimensionless `warm-headroom-bps` of host UMA (ZERO hardcoded MiB constants!).
(def (four-stratum-warm-prime-batch
       (inram? : :boolean) (oopp? : :boolean)
       (min-gg : :fixnum) (cbf-margin-mib : :fixnum)
       (avail-mib : :fixnum) (routed-mib : :fixnum)
       (uma-mib : :fixnum := 0)
       (headroom-bps : :fixnum := +idwr-warm-headroom-bps+)) => :fixnum
  (let* ((eff-u (if (fx> uma-mib 0)
                  uma-mib
                  (let-values (((tram _eav _gcap) (%probe-live-host-uma))) tram)))
         (hroom (adaptive-warm-headroom-mib eff-u headroom-bps)))
    (cond
      ((not inram?) 4)
      ((or (fx< cbf-margin-mib hroom) (fx< avail-mib (fx+ routed-mib hroom))) (fxmax 4 min-gg))
      (oopp? (fxmax 320 min-gg))
      (else  (fxmin 16 (fxmax 8 min-gg))))))

;; Pure adaptive lossless warm-prime batch (refutes hardcoded `pb = 64` SSD page-fault storms);
;; Silence Warm phase state machine lives canonically in `runtime/residency/features/silence-warm/lifecycle.ss`.
(def (silence-warm-lossless-prime-batch
       (inram? : :boolean)
       (min-gg : :fixnum)
       (cbf-margin-mib : :fixnum)
       (avail-mib : :fixnum)
       (routed-mib : :fixnum)
       (uma-mib : :fixnum := 0)) => :fixnum
  (four-stratum-warm-prime-batch inram? #f min-gg cbf-margin-mib avail-mib routed-mib uma-mib))

(def (oopp-compile-only-prewarm-required?
       (inram? : :boolean) (oopp? : :boolean)
       (warm-pb : :fixnum) (tail-len : :fixnum := +idwr-oopp-tail-len+)) => :boolean
  (and inram? oopp? (fx<= warm-pb tail-len)))

;; Pure Lean-bound Adaptive Arena Floor (`adaptive_arena_floor_universal_scale_invariance`,
;; `hardcoded_constant_budget_always_refuted`):
;; proportional `25%` of live host UMA (`>= 1024 MiB`), eliminating hardcoded `8192` MiB arena floors!
(def (adaptive-arena-floor-mib (total-ram-mib : :fixnum := 0)) => :fixnum
  (let ((eff-u (if (fx> total-ram-mib 0)
                 total-ram-mib
                 (let-values (((tram _eav _gcap) (%probe-live-host-uma))) tram))))
    (fxmax 1024 (adaptive-ratio-mib eff-u 2500))))

;; Pure Lean-bound routed-expert MiB extraction (prevents double-counting dense spine in warm-prime-batch).
(def (routed-full-mib-from-file-and-dense (file-mib : :fixnum) (dense-mib : :fixnum)) => :fixnum
  (let* ((fm (fxmax 1 file-mib))
         (dm (fxmin (fxmax 0 dense-mib) (fxquotient fm 2))))
    (fxmax 1 (fx- fm dm))))

;; Pure Lean-bound SB-14 quiescent cold-stream DFlash attachment admissibility:
;; NEVER blocks live turns (`active-turns > 0`), strictly idempotent once attached.
(def (quiescent-cold-stream-dflash-attach-admissible?
       (active-turns : :fixnum) (dflash-already-attached? : :boolean)
       (plan-selects-dflash? : :boolean) (has-ckpt? : :boolean)) => :boolean
  (and (fx= active-turns 0) (not dflash-already-attached?) plan-selects-dflash? has-ckpt?))

;; Pure Lean-bound EMUU-KV constant-state lending & BigRabbit concurrency capacity
;; (`elastic_vmm_auto_cbf_cas_apply_and_gamma_lending_sound`).
(def (emuu-kv-lend-mib (linear-kv-mib : :fixnum) (folded-emuu-mib : :fixnum)) => :fixnum
  (fxmax 0 (fx- (fxmax 0 linear-kv-mib) (fxmax 0 folded-emuu-mib))))

(def (elastic-pool-concurrency-cap (pool-mib : :fixnum) (state-per-req-mib : :fixnum)) => :fixnum
  (fxquotient (fxmax 0 pool-mib) (fxmax 1 state-per-req-mib)))

;; Pure Lean-bound automatic CBF-guarded Elastic Over-RAM selection:
;; Over-RAM (`not inram?`) + EMUU-KV folded (`ics?`) + `delta-swapouts == 0` + `avail >= cbf-os-floor`.
(def (elastic-vmm-auto-admissible?
       (inram? : :boolean) (ics? : :boolean)
       (delta-swaps : :fixnum) (avail-mib : :fixnum) (cbf-os-floor : :fixnum)) => :boolean
  (and (not inram?) ics? (fx= delta-swaps 0) (fx>= avail-mib cbf-os-floor)))

;; Pure Lean-bound BigRabbit two-parameter miss-law `X(k, C) = max(0, U - C)`:
;; strictly decreases monotonically as EMUU-KV page lending expands `hot-cap`.
(def (elastic-vmm-expected-cold-misses (unique-demand : :fixnum) (hot-cap : :fixnum)) => :fixnum
  (fxmax 0 (fx- (fxmax 0 unique-demand) (fxmax 0 hot-cap))))

;; Pure Lean-bound optimal concurrency `k* = min(max-batch, floor(pool-mib / max(1, emuu-state-mib)))`.
(def (elastic-vmm-optimal-concurrency
       (pool-mib : :fixnum) (emuu-state-mib : :fixnum) (max-batch : :fixnum := 64)) => :fixnum
  (fxmin (fxmax 1 max-batch)
         (fxquotient (fxmax 0 pool-mib) (fxmax 1 emuu-state-mib))))

;; Pure Lean-bound domain hot-reload-check decision (`live_runtime_graph_hot_reload_diff_sound`):
;; returns `'no-active-plan | 'candidate-rejected | 'cold-option-tainted | 'hot-reload-safe`.
(def (idwr-runtime-graph-hot-reload-decision
       (has-active? : :boolean) (eval-ok? : :boolean) (tainted-count : :fixnum)) => :symbol
  (cond
    ((not has-active?) 'no-active-plan)
    ((not eval-ok?) 'candidate-rejected)
    ((fx> tainted-count 0) 'cold-option-tainted)
    (else 'hot-reload-safe)))

;; Lock-free generational live publication cell + bounded rollback ring (`<= 16` plans).
(def +idwr-plan-history-max+ 16)
(def *active-idwr-runtime-plan-box* (make-atomic-box #f))
(def *active-idwr-runtime-plan-gen* (make-atomic-fxbox 0))
(def *active-idwr-runtime-plan-hist-box* (make-atomic-box '()))
(def *active-idwr-runtime-plan-gate* (make-completion-fifo-gate 'idwr-runtime-plan-gate))

(def (%take-at-most (xs : :list) (n : :fixnum)) => :list
  (if (or (null? xs) (fx<= n 0))
    '()
    (cons (car xs) (%take-at-most (cdr xs) (fx- n 1)))))

(def (publish-active-idwr-runtime-module-plan! (plan : feature-module-plan)) => :fixnum
  (with-completion-fifo-gate *active-idwr-runtime-plan-gate*
    (let ((prev (atomic-box-ref *active-idwr-runtime-plan-box*)))
      (when (feature-module-plan? prev)
        (let ((hist (atomic-box-ref *active-idwr-runtime-plan-hist-box*)))
          (atomic-box-set! *active-idwr-runtime-plan-hist-box*
                           (%take-at-most (cons prev hist) +idwr-plan-history-max+))))
      (atomic-box-set! *active-idwr-runtime-plan-box* plan)
      (fx+ (atomic-fxbox-fetch-add! *active-idwr-runtime-plan-gen* 1 (memory-order acquire-release)) 1))))

(def (active-idwr-runtime-module-plan)
  (atomic-box-ref *active-idwr-runtime-plan-box*))

(def (active-idwr-runtime-module-plan-gen) => :fixnum
  (atomic-fxbox-ref *active-idwr-runtime-plan-gen* (memory-order acquire)))

(def (active-idwr-runtime-module-plan-history-depth) => :fixnum
  (length (atomic-box-ref *active-idwr-runtime-plan-hist-box*)))

;; Pure transport-agnostic hot-reload evaluator:
;; returns `(values verdict active-gen plan-or-reason tainted-keys)` with ZERO HTTP status codes
;; or wire-format JSON dicts inside `runtime/`.
(def (idwr-runtime-graph-hot-reload-check (candidate-specs : :list))
  (let ((cur (active-idwr-runtime-module-plan))
        (gen (active-idwr-runtime-module-plan-gen)))
    (if (not (feature-module-plan? cur))
      (values 'no-active-plan gen #f '())
      (let-values (((ok? cand) (eval-feature-module-graph candidate-specs)))
        (if (not ok?)
          (values 'candidate-rejected gen (feature-module-plan-error-reason cand) '())
          (let* ((tainted (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ cur cand))
                 (dec     (idwr-runtime-graph-hot-reload-decision #t #t (length tainted))))
            (values dec gen cand tainted)))))))

;; Pure transport-agnostic optimistic-CAS atomic `apply!` (`elastic_vmm_auto_cbf_cas_apply_and_gamma_lending_sound`):
;; serializes shadow eval + `expected-gen` check + cold-option firewall + atomic publication + history push.
;; Returns `(values verdict gen-after plan-or-reason tainted-keys)` — NEVER mutates active gen on failure!
(def (idwr-runtime-graph-apply! (candidate-specs : :list)
                                (expected-gen : :fixnum := 0)
                                (allow-cold-switch? : :boolean := #f))
  (with-completion-fifo-gate *active-idwr-runtime-plan-gate*
    (let ((cur (atomic-box-ref *active-idwr-runtime-plan-box*))
          (gen (atomic-fxbox-ref *active-idwr-runtime-plan-gen* (memory-order acquire))))
      (if (not (feature-module-plan? cur))
        (values 'no-active-plan gen #f '())
        (let-values (((ok? cand) (eval-feature-module-graph candidate-specs)))
          (cond
            ((not ok?)
             (values 'candidate-rejected gen (feature-module-plan-error-reason cand) '()))
            ((and (fx> expected-gen 0) (not (fx= expected-gen gen)))
             (values 'gen-conflict gen cur '()))
            (else
             (let ((tainted (if allow-cold-switch?
                              '()
                              (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ cur cand))))
               (if (pair? tainted)
                 (values 'cold-option-tainted gen cand tainted)
                 (let ((hist (atomic-box-ref *active-idwr-runtime-plan-hist-box*)))
                   (atomic-box-set! *active-idwr-runtime-plan-hist-box*
                                    (%take-at-most (cons cur hist) +idwr-plan-history-max+))
                   (atomic-box-set! *active-idwr-runtime-plan-box* cand)
                   (let ((ng (fx+ (atomic-fxbox-fetch-add! *active-idwr-runtime-plan-gen* 1 (memory-order acquire-release)) 1)))
                     (values 'applied ng cand '()))))))))))))

;; Pure transport-agnostic O(1) atomic `rollback!` (`nixos-rebuild --rollback` semantics):
;; restores previous verified plan from bounded history ring with monotonic generation bump.
(def (idwr-runtime-graph-rollback!)
  (with-completion-fifo-gate *active-idwr-runtime-plan-gate*
    (let ((hist (atomic-box-ref *active-idwr-runtime-plan-hist-box*))
          (gen  (atomic-fxbox-ref *active-idwr-runtime-plan-gen* (memory-order acquire))))
      (if (or (null? hist) (not (feature-module-plan? (car hist))))
        (values 'no-history gen #f)
        (let ((prev (car hist)))
          (atomic-box-set! *active-idwr-runtime-plan-hist-box* (cdr hist))
          (atomic-box-set! *active-idwr-runtime-plan-box* prev)
          (let ((ng (fx+ (atomic-fxbox-fetch-add! *active-idwr-runtime-plan-gen* 1 (memory-order acquire-release)) 1)))
            (values 'rolled-back ng prev)))))))

;; Build the canonical NixOS-style list of `feature-module-spec` declarations for
;; ANY host & model: every omitted hardware budget (`#f`) is probed live from the OS
;; and derived via dimensionless ratios (`constant_hardcode_always_refuted`).
(def (build-idwr-runtime-module-specs
       inram-strided?:    (inram? : :boolean := #f)
       elastic-vmm-pool?: (elastic-pool? #f)
       oopp-enabled?:     (oopp? : :boolean := #t)
       prewarm-enabled?:  (prewarm? : :boolean := #t)
       ics-enabled?:      (ics? : :boolean := #t)
       jacobi-enabled?:   (jacobi? : :boolean := #t)
       has-nextn-mtp?:    (has-mtp? : :boolean := #f)
       has-dflash-ckpt?:  (has-df? : :boolean := #f)
       mtp-slice-mmap?:   (mtp-slice? : :boolean := #t)
       avail-ram-mib:     (avail-opt #f)
       swap-used-mib:     (swap-mib : :fixnum := 0)
       delta-swapouts:    (delta-swaps : :fixnum := 0)
       pressure-level:    (prs : :fixnum := 0)
       abliterated?:      (ablit? : :boolean := #f)
       mtp-min-avail-mib: (mtp-min : :fixnum := +idwr-decoupled-mtp-kv-floor-mib+)
       default-pf-cap:    (def-pf-cap : :fixnum := 512)
       min-gg-batch:      (min-gg : :fixnum := 8)
       uma-ceiling-mib:   (uma-opt #f)
       gpu-cap-mib:       (gcap-opt #f)
       os-floor-mib:      (os-floor-opt #f)
       cbf-min-os-headroom-mib: (cbf-os-opt #f)
       cold-tail-host-simd-max-load: (cold-tail-max : :fixnum := 0)
       spine-mib:         (spine-opt #f)
       emuu-cap-mib:      (emuu-opt #f)
       routed-full-mib:   (routed-opt #f)
       engram-disk-mib:   (engram-m : :fixnum := 0)
       n-layers:          (n-lays : :fixnum := 40)
       n-experts:         (n-exps : :fixnum := 128)
       top-k:             (tk : :fixnum := 8)
       boundary-layers:   (b-lays : :fixnum := 4)
       staging-slots:     (stg-slots : :fixnum := +idwr-default-staging-slots+)
       slice-bytes:       (sbytes : :integer := 2097152)) => :list
  (let-values (((live-tram live-avail live-gcap)
                (if (and (fixnum? uma-opt) (fixnum? avail-opt) (fixnum? os-floor-opt))
                  (values (:- uma-opt :fixnum) (:- avail-opt :fixnum) (if (fixnum? gcap-opt) (:- gcap-opt :fixnum) 0))
                  (%probe-live-host-uma))))
    (let* ((uma-mib     (if (and (fixnum? uma-opt) (fx> (:- uma-opt :fixnum) 0))
                          (:- uma-opt :fixnum) live-tram))
           (gcap-mib    (if (and (fixnum? gcap-opt) (fx> (:- gcap-opt :fixnum) 0))
                          (:- gcap-opt :fixnum) live-gcap))
           (avail-mib   (if (fixnum? avail-opt) (:- avail-opt :fixnum) live-avail))
           (os-floor    (if (and (fixnum? os-floor-opt) (fx>= (:- os-floor-opt :fixnum) 0))
                          (:- os-floor-opt :fixnum)
                          (adaptive-os-floor-mib uma-mib gcap-mib +idwr-os-floor-bps+)))
           (emuu-max    (adaptive-emuu-max-mib uma-mib))
           (emuu-m      (if (and (fixnum? emuu-opt) (fx>= (:- emuu-opt :fixnum) 0))
                          (fxmin emuu-max (:- emuu-opt :fixnum))
                          (adaptive-emuu-cap-mib uma-mib +idwr-emuu-cap-bps+)))
           (spine-m     (if (and (fixnum? spine-opt) (fx>= (:- spine-opt :fixnum) 0))
                          (:- spine-opt :fixnum)
                          (adaptive-ratio-mib uma-mib 800)))
           (routed-m    (if (and (fixnum? routed-opt) (fx>= (:- routed-opt :fixnum) 0))
                          (:- routed-opt :fixnum)
                          (fxmax 1 (:- (quotient (+ (* n-lays n-exps (max 1 sbytes)) 1048575) 1048576) :fixnum))))
           (shared-mtp-min (adaptive-ratio-mib uma-mib +idwr-mtp-shared-headroom-bps+))
           (eff-mtp-min (if mtp-slice?
                          (fxmax +idwr-decoupled-mtp-kv-floor-mib+ mtp-min)
                          shared-mtp-min))
           (mtp-on?     (and jacobi? has-mtp? mtp-slice?
                             (fx< prs 2)
                             (fx>= avail-mib eff-mtp-min)))
           (dflash-on?  (and jacobi? has-df? (not mtp-on?)))
           ;; Adaptive CBF OS floor & cold-tail SIMD max-load (ZERO hardcoded 4096 or 1!):
           ;; explicit caller overrides take explicit priority over adaptive derived defaults.
           (eff-cbf-os  (if (and (fixnum? cbf-os-opt) (fx> (:- cbf-os-opt :fixnum) 0))
                          (:- cbf-os-opt :fixnum)
                          os-floor))
           (elastic-on? (cond
                          ((eq? elastic-pool? 'auto)
                           (elastic-vmm-auto-admissible? inram? ics? delta-swaps avail-mib eff-cbf-os))
                          (else (and (not inram?) (and elastic-pool? #t)))))
           (capsule-on? (and (not inram?) (not elastic-on?)))
           (eff-ct-load (if (fx> cold-tail-max 0)
                          cold-tail-max
                          (fxmax 1 (fxmin 8 (fxquotient (fxmax 1 (:- (quotient (+ sbytes 524287) 524288) :fixnum)) 1)))))
           (warm-pb     (cond
                          ((and inram? oopp?) (fxmax 320 min-gg))
                          (inram?             (fxmax 64 min-gg))
                          (else               4)))
           (pf-cap      (cond
                          (inram?
                           (if (fx<= prs 1)
                             (if oopp? 2048 1024)
                             64))
                          (else
                           (if (fx= prs 0) def-pf-cap 64))))
           (moe-tmp-b   (if inram? (fxmin 1024 (fxmax 64 pf-cap)) 64)))
      (list
      ;; 1. Core In-RAM Zero-Copy Contiguous Strided 1-CB MoE
      (make-feature-module-spec
        'inram-strided inram? '() '(elastic-overram-vmm-pool overram-capsule-ring)
        `((decode-cert-floor-rank ,+feature-opt-prio-derived+ 0)
          (prefill-chunk-cap      ,+feature-opt-prio-default+ 1024)
          (prewarm-moe-tmp-batch  ,+feature-opt-prio-derived+ ,moe-tmp-b)
          (prewarm-token-cap      ,+feature-opt-prio-default+ 1024)
          (warm-prime-batch       ,+feature-opt-prio-default+ ,(fxmax 64 min-gg))
          (warm-full-splitk       ,+feature-opt-prio-derived+ #t)
          (decouple-slab-cert-bridge ,+feature-opt-prio-derived+ #t))
        '())

      ;; 1b. Elastic Over-RAM VMM Expert Pool (Four-Stratum continuum, EMUU-KV lending +
      ;;     0-ULP cold-byte BPAT tree pruning + adaptive cold-tail Host SIMD split;
      ;;     strictly adaptive OS headroom & `delta-swapouts == 0`, ZERO hardcoded 4096!).
      (make-feature-module-spec
        'elastic-overram-vmm-pool elastic-on? '(idwr-context-folding) '(inram-strided overram-capsule-ring)
        `((vmm-lend-free-kv-to-experts  ,+feature-opt-prio-derived+ #t)
          (expert-capsule-coalesce-kb   ,+feature-opt-prio-default+ 16)
          (bpat-cold-miss-prune-tree    ,+feature-opt-prio-derived+ #t)
          (cold-tail-host-simd-max-load ,(if (fx> cold-tail-max 0) +feature-opt-prio-explicit+ +feature-opt-prio-derived+)
                                        ,eff-ct-load)
          (online-gamma-concurrency-fit ,+feature-opt-prio-default+ #t)
          (cbf-min-os-headroom-mib      ,(if (and (fixnum? cbf-os-opt) (fx> (:- cbf-os-opt :fixnum) 0))
                                           +feature-opt-prio-explicit+ +feature-opt-prio-derived+)
                                        ,eff-cbf-os)
          (decode-cert-floor-rank       ,+feature-opt-prio-default+ 0)
          (prefill-chunk-cap            ,+feature-opt-prio-default+ ,pf-cap)
          (prewarm-moe-tmp-batch        ,+feature-opt-prio-default+ 64)
          (prewarm-token-cap            ,+feature-opt-prio-default+ 64)
          (warm-prime-batch             ,+feature-opt-prio-default+ 4))
        `((cbf-zero-delta-swap-guard
            ,(lambda (p)
               (and (fx= delta-swaps 0)
                    (fx>= avail-mib
                          (:- (feature-module-plan-option p 'cbf-min-os-headroom-mib os-floor) :fixnum))))
            "elastic-overram-vmm-pool requires delta_swapouts == 0 and live avail >= adaptive CBF OS headroom")
          (bpat-tree-requires-context-folding
            ,(lambda (p) (feature-module-plan-enabled? p 'idwr-context-folding))
            "elastic-overram-vmm-pool requires idwr-context-folding to bound per-request state")))

      ;; 2. Bounded Over-RAM Capsule Ring (CBF-degraded fallback when host swap/folding disallows elastic pool)
      (make-feature-module-spec
        'overram-capsule-ring capsule-on? '() '(inram-strided elastic-overram-vmm-pool)
        `((decode-cert-floor-rank ,+feature-opt-prio-default+ 1)
          (prefill-chunk-cap      ,+feature-opt-prio-default+ ,pf-cap)
          (prewarm-moe-tmp-batch  ,+feature-opt-prio-default+ 64)
          (prewarm-token-cap      ,+feature-opt-prio-default+ 64)
          (warm-prime-batch       ,+feature-opt-prio-default+ 4))
        '())

      ;; 3. OOPP Pyramidal Prefill Compaction & 2048 Super-Wave Coupling
      (make-feature-module-spec
        'oopp-prefill oopp? '() '()
        (if inram?
          `((prefill-chunk-cap      ,+feature-opt-prio-derived+ ,pf-cap)
            (prewarm-token-cap      ,+feature-opt-prio-derived+ 2048)
            (prewarm-oopp-compacted ,+feature-opt-prio-derived+ #t)
            (warm-prime-batch       ,+feature-opt-prio-derived+ ,warm-pb))
          `((prewarm-oopp-compacted ,+feature-opt-prio-default+ #f)))
        `((oopp-inram-superwave-cap
            ,(lambda (p)
               (let ((cap (:- (feature-module-plan-option p 'prefill-chunk-cap 64) :fixnum))
                     (mt  (:- (feature-module-plan-option p 'prewarm-moe-tmp-batch 64) :fixnum)))
                 (and (fx<= cap 2048) (fx<= mt 1024))))
            "prefill-chunk-cap <= 2048 and moe-tmp-batch <= 1024")))

      ;; 4. Compile-Only Zero-Recompile Tape Prewarm (coupled to In-RAM + OOPP!)
      (make-feature-module-spec
        'idwr-tape-prewarm prewarm? '() '()
        `((prewarm-oopp-compacted ,+feature-opt-prio-default+ #f))
        `((prewarm-oopp-4k-closure
            ,(lambda (p)
               (or (not (and (feature-module-plan-enabled? p 'inram-strided)
                             (feature-module-plan-enabled? p 'oopp-prefill)))
                   (and (fx> (:- (feature-module-plan-option p 'warm-prime-batch 4) :fixnum) +idwr-oopp-tail-len+)
                        (and (feature-module-plan-option p 'prewarm-oopp-compacted #f) #t))))
            "inram-strided + oopp-prefill requires warm-prime-batch > 256 and comp?=#t tape prewarm")))

      ;; 5. ICS Org-GQL Context Folding & Bounded Salient Archive Grounding
      (make-feature-module-spec
        'idwr-context-folding ics? '() '()
        `((ics-archive-max-snippets ,+feature-opt-prio-default+ 3)
          (ics-archive-max-chars    ,+feature-opt-prio-default+ 2048))
        `((ics-ring-floor
            ,(lambda (p) (fx>= (:- (feature-module-plan-option p 'prefill-chunk-cap 64) :fixnum) 64))
            "ICS context folding requires prefill-chunk-cap >= 64")))

      ;; 6. Unified Jacobi / Tree-Grammar Speculative Wave Session
      (make-feature-module-spec
        'jacobi-lookahead jacobi? '() '()
        `((aux-drafter-kind  ,+feature-opt-prio-default+ none)
          (mtp-min-avail-mib ,+feature-opt-prio-default+ ,shared-mtp-min))
        '())

      ;; 7. Decoupled `bit-62` Per-Tensor Zero-Copy MMap Native `blk.40` MTP (`RED-NEG-PRDV-35A`):
      ;;    maps strictly MTP's ~22 active tensors (0 whole-file ResidencySet wiring, ~49 MiB KV+scratch!).
      (make-feature-module-spec
        'native-blk40-mtp mtp-on? '(jacobi-lookahead) '(dflash-speculation)
        `((aux-drafter-kind  ,+feature-opt-prio-derived+ native-blk40-mtp)
          (mtp-min-avail-mib ,+feature-opt-prio-derived+ ,eff-mtp-min)
          (mtp-slice-mmap    ,+feature-opt-prio-force+   #t)
          (mtp-rollout-cap   ,+feature-opt-prio-derived+ 2))
        `((mtp-slice-isolated-mmap
            ,(lambda (p)
               (let ((mm (:- (feature-module-plan-option p 'mtp-min-avail-mib shared-mtp-min) :fixnum)))
                 (and (feature-module-plan-option p 'mtp-slice-mmap #f)
                      (fx< prs 2)
                      (fx>= mm +idwr-decoupled-mtp-kv-floor-mib+)
                      (fx>= avail-mib mm))))
            "native-blk40-mtp requires bit-62 slice-isolated MMap, non-critical pressure, and >= 256 MiB KV scratch")))

      ;; 8. Block-Diffusion DFlash Drafter (mutually exclusive with native MTP)
      (make-feature-module-spec
        'dflash-speculation dflash-on? '(jacobi-lookahead) '(native-blk40-mtp)
        `((aux-drafter-kind ,+feature-opt-prio-derived+ dflash-speculation))
        '())

      ;; 9. Closed-Loop Entropy Certificate Governor (protected spans always ZeroUlpExact = 2)
      (make-feature-module-spec
        'wave-cert-governor #t '() '()
        `((protected-span-cert-rank ,+feature-opt-prio-force+ 2))
        `((protected-span-zero-ulp
            ,(lambda (p) (fx= (:- (feature-module-plan-option p 'protected-span-cert-rank 0) :fixnum) 2))
            "protected spans must strictly enforce ZeroUlpExact (rank 2)")))

      ;; 10. Profile-Driven Dynamical Stability (auto-enabled for abliterated/uncensored models)
      (make-feature-module-spec
        'dynamical-stability ablit? '() '()
        `((abliterated-loop-guard ,+feature-opt-prio-derived+ #t))
        '())

      ;; 11. Four-Stratum Thermodynamic Residency & Discrete CBF (`h(x_t) >= 0`) Open-Recursion Module
      (make-feature-module-spec
        'four-stratum-ledger #t '() '()
        `((uma-ceiling-mib        ,+feature-opt-prio-default+ ,uma-mib)
          (os-floor-mib           ,+feature-opt-prio-default+ ,os-floor)
          (spine-mib              ,+feature-opt-prio-default+ ,spine-m)
          (emuu-cap-mib           ,+feature-opt-prio-default+ ,emuu-m)
          (routed-full-mib        ,+feature-opt-prio-default+ ,routed-m)
          (engram-disk-mib        ,+feature-opt-prio-default+ ,engram-m)
          (engram-resident-mib    ,+feature-opt-prio-force+   0)
          (capsule-coalesce-kb    ,+feature-opt-prio-default+ 16)
          (stratum2-regime        ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (cond
                  ((four-stratum-use-inram?
                     (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                     (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                     (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                     (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                     (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum))
                   'inram-strided)
                  ((feature-module-plan-enabled? p 'elastic-overram-vmm-pool)
                   'elastic-overram-vmm-pool)
                  (else
                   'overram-capsule-ring)))))
          (stratum2-staging-mib   ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-stage-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  stg-slots sbytes))))
          (stratum2-hot-core-mib  ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-hot-core-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  stg-slots sbytes))))
          (cbf-margin-mib         ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-cbf-margin-mib
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)
                  (:- (feature-module-plan-option p 'os-floor-mib os-floor) :fixnum)
                  (:- (feature-module-plan-option p 'spine-mib spine-m) :fixnum)
                  (:- (feature-module-plan-option p 'emuu-cap-mib emuu-m) :fixnum)
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  stg-slots sbytes))))
          (min-verify-gg-batch    ,+feature-opt-prio-derived+
           ,(idwr-expert-tile-density-min-gg-batch n-exps tk min-gg))
          (effective-warm-prime-batch ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (four-stratum-warm-prime-batch
                  inram? oopp?
                  (:- (feature-module-plan-option p 'min-verify-gg-batch min-gg) :fixnum)
                  (:- (feature-module-plan-option p 'cbf-margin-mib 0) :fixnum)
                  avail-mib
                  (:- (feature-module-plan-option p 'routed-full-mib routed-m) :fixnum)
                  (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)))))
          (oopp-compile-only-prewarm ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (oopp-compile-only-prewarm-required?
                  inram? oopp?
                  (:- (feature-module-plan-option p 'effective-warm-prime-batch 4) :fixnum)
                  +idwr-oopp-tail-len+))))
          (fisher-boundary-cap    ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (let* ((hm    (:- (feature-module-plan-option p 'stratum2-hot-core-mib 0) :fixnum))
                       (sb    (max 1 sbytes))
                       (slots (:- (quotient (* hm 1048576) sb) :fixnum)))
                  (four-stratum-fisher-boundary-cap n-lays n-exps tk slots b-lays)))))
          (fisher-middle-cap      ,+feature-opt-prio-derived+
           ,(make-feature-option-derived
              (lambda (p)
                (let* ((hm    (:- (feature-module-plan-option p 'stratum2-hot-core-mib 0) :fixnum))
                       (sb    (max 1 sbytes))
                       (slots (:- (quotient (* hm 1048576) sb) :fixnum)))
                  (four-stratum-fisher-middle-cap n-lays n-exps tk slots b-lays))))))
        `((four-stratum-cbf-no-swap
            ,(lambda (p)
               (let ((u (:- (feature-module-plan-option p 'uma-ceiling-mib uma-mib) :fixnum)))
                 (and (fx= (:- (feature-module-plan-option p 'engram-resident-mib 1) :fixnum) 0)
                      (fx<= (:- (feature-module-plan-option p 'emuu-cap-mib (fx+ emuu-max 1)) :fixnum)
                            (adaptive-emuu-max-mib u))
                      (fx>= (:- (feature-module-plan-option p 'cbf-margin-mib -1) :fixnum) 0))))
            "Four-Stratum ledger must satisfy engram-resident=0, emuu<=adaptive-emuu-max, and discrete CBF h(x_t)>=0")
          (oopp-turn0-prewarm-closure
            ,(lambda (p)
               (or (not (and (feature-module-plan-enabled? p 'inram-strided)
                             (feature-module-plan-enabled? p 'oopp-prefill)))
                   (fx> (:- (feature-module-plan-option p 'effective-warm-prime-batch 4) :fixnum) +idwr-oopp-tail-len+)
                   (and (feature-module-plan-option p 'oopp-compile-only-prewarm #f) #t)))
            "inram-strided + oopp-prefill must either live-prime > 256 or run compile-only OOPP PSO prewarm")))

      ;; 12. SRFI-230 + SRFI-226 Joint Concurrency-Peak & Minimax Cold-Tail BPAT Wave Solver
      (make-feature-module-spec
        'bpat-wave-solver #t '(four-stratum-ledger) '()
        `((bpat-solver-plan-word-bits   ,+feature-opt-prio-force+   60)
          (bpat-solver-max-observer-bps ,+feature-opt-prio-derived+ 900)
          (bpat-solver-qsbr-tri-domain  ,+feature-opt-prio-force+   #t))
        `((bpat-solver-atomic-and-observer-law
            ,(lambda (p)
               (and (fx= (:- (feature-module-plan-option p 'bpat-solver-plan-word-bits 0) :fixnum) 60)
                    (fx<= (:- (feature-module-plan-option p 'bpat-solver-max-observer-bps 10000) :fixnum) 900)
                    (and (feature-module-plan-option p 'bpat-solver-qsbr-tri-domain #f) #t)))
            "bpat-wave-solver requires 60-bit tear-free atomic plan word, <= 900 bps observer budget, and tri-domain QSBR")))

      ;; 13. Silence Preemptible Background Warm-Up & Single-Flight Boot Coalescing
      (make-feature-module-spec
        'silence-background-warm #t '(four-stratum-ledger) '()
        `((silence-boot-autowarm        ,+feature-opt-prio-default+ #t)
          (silence-yield-on-live-turn   ,+feature-opt-prio-force+   #t)
          (silence-resume-after-turn    ,+feature-opt-prio-default+ #t))
        `((silence-yield-safety
            ,(lambda (p)
               (and (feature-module-plan-option p 'silence-yield-on-live-turn #f) #t))
            "silence-background-warm must yield Phase-2 optional warm whenever a live user turn arrives")))))))

(def (resolve-idwr-runtime-module-plan
       inram-strided?:    (inram? : :boolean := #f)
       elastic-vmm-pool?: (elastic-pool? #f)
       oopp-enabled?:     (oopp? : :boolean := #t)
       prewarm-enabled?:  (prewarm? : :boolean := #t)
       ics-enabled?:      (ics? : :boolean := #t)
       jacobi-enabled?:   (jacobi? : :boolean := #t)
       has-nextn-mtp?:    (has-mtp? : :boolean := #f)
       has-dflash-ckpt?:  (has-df? : :boolean := #f)
       mtp-slice-mmap?:   (mtp-slice? : :boolean := #t)
       avail-ram-mib:     (avail-opt #f)
       swap-used-mib:     (swap-mib : :fixnum := 0)
       delta-swapouts:    (delta-swaps : :fixnum := 0)
       pressure-level:    (prs : :fixnum := 0)
       abliterated?:      (ablit? : :boolean := #f)
       mtp-min-avail-mib: (mtp-min : :fixnum := +idwr-decoupled-mtp-kv-floor-mib+)
       default-pf-cap:    (def-pf-cap : :fixnum := 512)
       min-gg-batch:      (min-gg : :fixnum := 8)
       uma-ceiling-mib:   (uma-opt #f)
       gpu-cap-mib:       (gcap-opt #f)
       os-floor-mib:      (os-floor-opt #f)
       cbf-min-os-headroom-mib: (cbf-os-opt #f)
       cold-tail-host-simd-max-load: (cold-tail-max : :fixnum := 0)
       spine-mib:         (spine-opt #f)
       emuu-cap-mib:      (emuu-opt #f)
       routed-full-mib:   (routed-opt #f)
       engram-disk-mib:   (engram-m : :fixnum := 0)
       n-layers:          (n-lays : :fixnum := 40)
       n-experts:         (n-exps : :fixnum := 128)
       top-k:             (tk : :fixnum := 8)
       boundary-layers:   (b-lays : :fixnum := 4)
       staging-slots:     (stg-slots : :fixnum := +idwr-default-staging-slots+)
       slice-bytes:       (sbytes : :integer := 2097152)) => feature-module-plan
  (eval-feature-module-graph!
    (build-idwr-runtime-module-specs
      inram-strided?: inram?
      elastic-vmm-pool?: elastic-pool?
      oopp-enabled?: oopp?
      prewarm-enabled?: prewarm?
      ics-enabled?: ics?
      jacobi-enabled?: jacobi?
      has-nextn-mtp?: has-mtp?
      has-dflash-ckpt?: has-df?
      mtp-slice-mmap?: mtp-slice?
      avail-ram-mib: avail-opt
      swap-used-mib: swap-mib
      delta-swapouts: delta-swaps
      pressure-level: prs
      abliterated?: ablit?
      mtp-min-avail-mib: mtp-min
      default-pf-cap: def-pf-cap
      min-gg-batch: min-gg
      uma-ceiling-mib: uma-opt
      gpu-cap-mib: gcap-opt
      os-floor-mib: os-floor-opt
      cbf-min-os-headroom-mib: cbf-os-opt
      cold-tail-host-simd-max-load: cold-tail-max
      spine-mib: spine-opt
      emuu-cap-mib: emuu-opt
      routed-full-mib: routed-opt
      engram-disk-mib: engram-m
      n-layers: n-lays
      n-experts: n-exps
      top-k: tk
      boundary-layers: b-lays
      staging-slots: stg-slots
      slice-bytes: sbytes)))

(def (idwr-plan-warm-prime-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'warm-prime-batch 4) :fixnum))

(def (idwr-plan-effective-warm-prime-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'effective-warm-prime-batch
        (idwr-plan-warm-prime-batch plan)) :fixnum))

(def (idwr-plan-oopp-compile-only-prewarm? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'oopp-compile-only-prewarm #f) #t))

(def (idwr-plan-min-verify-gg-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'min-verify-gg-batch 8) :fixnum))

(def (idwr-plan-fisher-boundary-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'fisher-boundary-cap 0) :fixnum))

(def (idwr-plan-fisher-middle-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'fisher-middle-cap 0) :fixnum))

(def (idwr-plan-prewarm-oopp-compacted? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'prewarm-oopp-compacted #f) #t))

(def (idwr-plan-prefill-chunk-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prefill-chunk-cap 512) :fixnum))

(def (idwr-plan-prewarm-moe-tmp-batch (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prewarm-moe-tmp-batch 64) :fixnum))

(def (idwr-plan-prewarm-token-batch-cap (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'prewarm-token-cap 64) :fixnum))

(def (idwr-plan-mtp-min-avail-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'mtp-min-avail-mib +idwr-decoupled-mtp-kv-floor-mib+) :fixnum))

(def (idwr-plan-aux-drafter-kind (plan : feature-module-plan)) => :symbol
  (:- (feature-module-plan-option plan 'aux-drafter-kind 'none) :symbol))

(def (idwr-plan-decode-cert-floor-rank (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'decode-cert-floor-rank 1) :fixnum))

;; Pure Lean-bound In-RAM Split-K prewarm decoupling (`inram_warm_full_splitk_and_hook_order_closure_sound`):
;; returns `#t` whenever `inram-strided` is enabled OR `allow-sync-pack?` is `#t`.
(def (idwr-plan-warm-full-splitk? (plan : feature-module-plan) (allow-sync-pack? : :boolean := #f)) => :boolean
  (or allow-sync-pack?
      (and (feature-module-plan-option plan 'warm-full-splitk #f) #t)))

;; Pure Lean-bound In-RAM slab cert-bridge decoupling (`inram_decoupled_slab_bridge_and_dflash_tau_priors_sound`):
;; In-RAM Strided models hold 100% of experts resident in UMA (0 Tier-2 staging copies);
;; decoupling `slab-drv-opt` in non-thinking `BoundedKl` mode avoids 20-30x benign prose morphs,
;; `+35` `ind-cache` misses, and `DFlash` canary starvation while keeping thinking/ZeroUlp coupled.
(def (idwr-plan-decouple-slab-cert-bridge?
       (plan : feature-module-plan)
       (thinking? : :boolean := #f)
       (caller-floor-rank : :fixnum := 0)) => :boolean
  (and (feature-module-plan-option plan 'decouple-slab-cert-bridge #f)
       (not thinking?)
       (fx= caller-floor-rank 0)))

(def (idwr-plan-stratum2-regime (plan : feature-module-plan)) => :symbol
  (:- (feature-module-plan-option plan 'stratum2-regime 'overram-capsule-ring) :symbol))

(def (idwr-plan-elastic-vmm-pool? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'elastic-overram-vmm-pool))

(def (idwr-plan-vmm-lend-free-kv? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'vmm-lend-free-kv-to-experts #f) #t))

(def (idwr-plan-bpat-cold-miss-prune? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'bpat-cold-miss-prune-tree #f) #t))

(def (idwr-plan-cold-tail-simd-max-load (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cold-tail-host-simd-max-load 0) :fixnum))

(def (idwr-plan-online-gamma-fit? (plan : feature-module-plan)) => :boolean
  (and (feature-module-plan-option plan 'online-gamma-concurrency-fit #f) #t))

(def (idwr-plan-cbf-min-os-headroom-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cbf-min-os-headroom-mib
        (feature-module-plan-option plan 'os-floor-mib 0)) :fixnum))

(def (idwr-plan-hot-core-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'stratum2-hot-core-mib 0) :fixnum))

(def (idwr-plan-staging-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'stratum2-staging-mib 0) :fixnum))

(def (idwr-plan-cbf-margin-mib (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'cbf-margin-mib 0) :fixnum))

(def (idwr-plan-bpat-wave-solver? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'bpat-wave-solver))

(def (idwr-plan-bpat-max-observer-bps (plan : feature-module-plan)) => :fixnum
  (:- (feature-module-plan-option plan 'bpat-solver-max-observer-bps 900) :fixnum))

(def (idwr-plan-silence-warm-enabled? (plan : feature-module-plan)) => :boolean
  (feature-module-plan-enabled? plan 'silence-background-warm))

(def (idwr-plan-silence-boot-autowarm? (plan : feature-module-plan)) => :boolean
  (and (idwr-plan-silence-warm-enabled? plan)
       (and (feature-module-plan-option plan 'silence-boot-autowarm #t) #t)))

(def (idwr-plan-silence-yield-on-live-turn? (plan : feature-module-plan)) => :boolean
  (and (idwr-plan-silence-warm-enabled? plan)
       (and (feature-module-plan-option plan 'silence-yield-on-live-turn #t) #t)))

(def (idwr-plan-silence-resume-after-turn? (plan : feature-module-plan)) => :boolean
  (and (idwr-plan-silence-warm-enabled? plan)
       (and (feature-module-plan-option plan 'silence-resume-after-turn #t) #t)))

;; Process-scoped SRFI-230 BpatWaveSolver telemetry hub (zero-lock relaxed wave counters).
(def *active-idwr-bpat-wave-solver* (create-bpat-wave-solver))

(def (active-idwr-bpat-wave-solver)
  *active-idwr-bpat-wave-solver*)

(def (idwr-bpat-wave-solver-observe-wave!
       (cold-misses : :fixnum) (dma-experts : :fixnum)
       (simd-experts : :fixnum) (simd-toks : :fixnum)
       (simd-us : :fixnum) (dma-us : :fixnum)
       (acc-mtok : :fixnum) (obs-bytes : :fixnum := 64)) => :void
  (bpat-wave-record-telemetry!
    *active-idwr-bpat-wave-solver*
    cold-misses dma-experts simd-experts simd-toks simd-us dma-us acc-mtok obs-bytes))

(def (idwr-bpat-wave-solver-stats) => :list
  (bpat-wave-solver-stats *active-idwr-bpat-wave-solver*))

(def (idwr-plan-hot-reload-safe?
       (old-plan : feature-module-plan)
       (new-plan : feature-module-plan)) => :boolean
  (null? (feature-module-plan-cold-tainted-keys +idwr-cold-topology-options+ old-plan new-plan)))

(def (idwr-plan->summary-alist (plan : feature-module-plan)) => :list
  `((enabled-modules . ,(feature-module-plan-enabled-ids plan))
    (aux-drafter-kind . ,(idwr-plan-aux-drafter-kind plan))
    (prefill-chunk-cap . ,(idwr-plan-prefill-chunk-cap plan))
    (warm-prime-batch . ,(idwr-plan-warm-prime-batch plan))
    (effective-warm-prime-batch . ,(idwr-plan-effective-warm-prime-batch plan))
    (oopp-compile-only-prewarm? . ,(idwr-plan-oopp-compile-only-prewarm? plan))
    (min-verify-gg-batch . ,(idwr-plan-min-verify-gg-batch plan))
    (fisher-boundary-cap . ,(idwr-plan-fisher-boundary-cap plan))
    (fisher-middle-cap . ,(idwr-plan-fisher-middle-cap plan))
    (warm-full-splitk? . ,(idwr-plan-warm-full-splitk? plan #f))
    (decouple-slab-cert-bridge? . ,(idwr-plan-decouple-slab-cert-bridge? plan #f 0))
    (prewarm-oopp-compacted? . ,(idwr-plan-prewarm-oopp-compacted? plan))
    (stratum2-regime . ,(idwr-plan-stratum2-regime plan))
    (elastic-vmm-pool? . ,(idwr-plan-elastic-vmm-pool? plan))
    (vmm-lend-free-kv? . ,(idwr-plan-vmm-lend-free-kv? plan))
    (bpat-cold-miss-prune? . ,(idwr-plan-bpat-cold-miss-prune? plan))
    (cold-tail-host-simd-max-load . ,(idwr-plan-cold-tail-simd-max-load plan))
    (online-gamma-concurrency-fit? . ,(idwr-plan-online-gamma-fit? plan))
    (cbf-min-os-headroom-mib . ,(idwr-plan-cbf-min-os-headroom-mib plan))
    (stratum2-hot-core-mib . ,(idwr-plan-hot-core-mib plan))
    (stratum2-staging-mib . ,(idwr-plan-staging-mib plan))
    (cbf-margin-mib . ,(idwr-plan-cbf-margin-mib plan))
    (bpat-wave-solver? . ,(idwr-plan-bpat-wave-solver? plan))
    (bpat-max-observer-bps . ,(idwr-plan-bpat-max-observer-bps plan))
    (silence-background-warm? . ,(idwr-plan-silence-warm-enabled? plan))
    (silence-boot-autowarm? . ,(idwr-plan-silence-boot-autowarm? plan))
    (silence-yield-on-live-turn? . ,(idwr-plan-silence-yield-on-live-turn? plan))
    (silence-resume-after-turn? . ,(idwr-plan-silence-resume-after-turn? plan))))

(.def (IdwrRuntimeModuleGraph. self [])
  role:                   'nixos-declarative-idwr-module-graph
  build-specs:            build-idwr-runtime-module-specs
  resolve-plan:           resolve-idwr-runtime-module-plan
  publish-active-plan!:   publish-active-idwr-runtime-module-plan!
  active-plan:            active-idwr-runtime-module-plan
  active-plan-gen:        active-idwr-runtime-module-plan-gen
  hot-reload-check:       idwr-runtime-graph-hot-reload-check
  warm-prime-batch:       idwr-plan-warm-prime-batch
  effective-warm-prime-batch: idwr-plan-effective-warm-prime-batch
  oopp-compile-only-prewarm?: idwr-plan-oopp-compile-only-prewarm?
  min-verify-gg-batch:    idwr-plan-min-verify-gg-batch
  fisher-boundary-cap:    idwr-plan-fisher-boundary-cap
  fisher-middle-cap:      idwr-plan-fisher-middle-cap
  fisher-layer-caps:      four-stratum-fisher-layer-caps
  prewarm-oopp-compacted?: idwr-plan-prewarm-oopp-compacted?
  prefill-chunk-cap:      idwr-plan-prefill-chunk-cap
  prewarm-moe-tmp-batch:  idwr-plan-prewarm-moe-tmp-batch
  prewarm-token-batch-cap: idwr-plan-prewarm-token-batch-cap
  mtp-min-avail-mib:      idwr-plan-mtp-min-avail-mib
  aux-drafter-kind:       idwr-plan-aux-drafter-kind
  decode-cert-floor-rank: idwr-plan-decode-cert-floor-rank
  warm-full-splitk?:      idwr-plan-warm-full-splitk?
  decouple-slab-cert-bridge?: idwr-plan-decouple-slab-cert-bridge?
  stratum2-regime:        idwr-plan-stratum2-regime
  hot-core-mib:           idwr-plan-hot-core-mib
  staging-mib:            idwr-plan-staging-mib
  cbf-margin-mib:         idwr-plan-cbf-margin-mib
  bpat-wave-solver?:      idwr-plan-bpat-wave-solver?
  bpat-max-observer-bps:  idwr-plan-bpat-max-observer-bps
  silence-warm-enabled?:  idwr-plan-silence-warm-enabled?
  silence-boot-autowarm?: idwr-plan-silence-boot-autowarm?
  silence-yield-on-live-turn?: idwr-plan-silence-yield-on-live-turn?
  silence-resume-after-turn?:  idwr-plan-silence-resume-after-turn?
  hot-reload-safe?:       idwr-plan-hot-reload-safe?
  plan->summary-alist:    idwr-plan->summary-alist)
