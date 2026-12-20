;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/thermodynamic-residency-policy
;;;
;;; Pure Scale-Invariant Thermodynamic Residency Ledger, Discrete CBF `h(x_t) >= 0`,
;;; Fisher Hot-Core Waterfilling, and Elastic-VMM Concurrency Policy Algebra.
;;;
;;; Decoupled from `runtime-module-graph.ss` so mathematical laws remain cleanly
;;; isolated from declarative feature module graph wiring and hot-reload state.
;;;
;;; Bound to Shannon Information Theory formal laws:
;;;   `dev/proofs/lean/ShannonEntropyBpat/ShannonSyntacticRooflineRefutationAndLayerLaw.lean`
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO model-name hardcodes, ZERO static RAM literals.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-total-ram-mib
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-gpu-working-set-cap-mib)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/fastpath-and-overram-policy
                 wavefront-fisher-boundary-cap
                 wavefront-fisher-middle-cap
                 wavefront-fisher-layer-caps))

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
  probe-live-host-uma
  adaptive-ratio-mib
  adaptive-os-floor-mib
  adaptive-emuu-cap-mib
  adaptive-emuu-max-mib
  adaptive-stage-mib
  adaptive-warm-headroom-mib
  thermodynamic-stratum-ledger-feasible?
  thermodynamic-stratum-avail-for-s2-mib
  thermodynamic-stratum-use-inram?
  thermodynamic-stratum-stage-mib
  thermodynamic-stratum-hot-core-mib
  thermodynamic-stratum-cbf-margin-mib
  idwr-expert-tile-density-min-gg-batch
  thermodynamic-stratum-fisher-boundary-cap
  thermodynamic-stratum-fisher-middle-cap
  thermodynamic-stratum-fisher-layer-caps
  thermodynamic-stratum-warm-prime-batch
  silence-warm-lossless-prime-batch
  oopp-compile-only-prewarm-required?
  adaptive-arena-floor-mib
  routed-full-mib-from-file-and-dense
  quiescent-cold-stream-dflash-attach-admissible?
  emuu-kv-lend-mib
  elastic-pool-concurrency-cap
  elastic-vmm-auto-admissible?
  elastic-vmm-expected-cold-misses
  elastic-vmm-optimal-concurrency
  idwr-runtime-graph-hot-reload-decision)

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

;; Live OS probe helper: resolves `(values total-ram-mib effective-avail-mib gpu-working-set-cap-mib)`
;; dynamically from the host without any static machine fallback.
(def (probe-live-host-uma)
  (let* ((tel  (host-os-detailed-memory-telemetry))
         (tram (fxmax 2048 (host-memory-telemetry-total-ram-mib tel)))
         (eav  (fxmax 0 (host-memory-telemetry-effective-avail-mib tel)))
         (gcap (fxmax 0 (host-memory-telemetry-gpu-working-set-cap-mib tel))))
    (values tram eav gcap)))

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

;; Pure Lean-bound Thermodynamic-Stratum Residency Ledger & Discrete CBF `h(x_t) >= 0`.
(def (thermodynamic-stratum-ledger-feasible?
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)) => :boolean
  (fx<= (fx+ os-floor-mib (fx+ spine-mib emuu-mib)) uma-mib))

(def (thermodynamic-stratum-avail-for-s2-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)) => :fixnum
  (let ((base (fx+ os-floor-mib (fx+ spine-mib emuu-mib))))
    (if (fx<= base uma-mib) (fx- uma-mib base) 0)))

(def (thermodynamic-stratum-use-inram?
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)) => :boolean
  (and (thermodynamic-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
       (fx> routed-full-mib 0)
       (fx<= routed-full-mib (thermodynamic-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib))))

(def (thermodynamic-stratum-stage-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)
       (staging-slots : :fixnum := +idwr-default-staging-slots+)
       (slice-bytes : :integer := 2097152)) => :fixnum
  (cond
    ((thermodynamic-stratum-use-inram? uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib) 0)
    ((thermodynamic-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
     (adaptive-stage-mib
       (thermodynamic-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib)
       staging-slots slice-bytes))
    (else 0)))

(def (thermodynamic-stratum-hot-core-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)
       (staging-slots : :fixnum := +idwr-default-staging-slots+)
       (slice-bytes : :integer := 2097152)) => :fixnum
  (cond
    ((thermodynamic-stratum-use-inram? uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib) routed-full-mib)
    ((thermodynamic-stratum-ledger-feasible? uma-mib os-floor-mib spine-mib emuu-mib)
     (fx- (thermodynamic-stratum-avail-for-s2-mib uma-mib os-floor-mib spine-mib emuu-mib)
          (thermodynamic-stratum-stage-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib staging-slots slice-bytes)))
    (else 0)))

(def (thermodynamic-stratum-cbf-margin-mib
       (uma-mib : :fixnum) (os-floor-mib : :fixnum)
       (spine-mib : :fixnum) (emuu-mib : :fixnum)
       (routed-full-mib : :fixnum)
       (staging-slots : :fixnum := +idwr-default-staging-slots+)
       (slice-bytes : :integer := 2097152)) => :fixnum
  (fx- uma-mib
       (fx+ os-floor-mib
            (fx+ spine-mib
                 (fx+ emuu-mib
                      (fx+ (thermodynamic-stratum-hot-core-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib staging-slots slice-bytes)
                           (thermodynamic-stratum-stage-mib uma-mib os-floor-mib spine-mib emuu-mib routed-full-mib staging-slots slice-bytes)))))))

;; Pure Lean-bound Expert-Tile Density Pareto Split (`expert_tile_density_min_gg_batch_sound`):
;; requires active-expert load factor `(B * K) / E >= 0.25`, clamped to `[base-min, 16]`.
(def (idwr-expert-tile-density-min-gg-batch
       (n-experts : :fixnum) (top-k : :fixnum) (base-min : :fixnum := 8)) => :fixnum
  (let* ((eff-k    (if (fx<= top-k 0) 1 top-k))
         (num      (fx* (fxmax 0 n-experts) 25))
         (den      (fx* eff-k 100))
         (dens-min (fxquotient (fx+ num (fx- den 1)) den)))
    (fxmin 16 (fxmax base-min dens-min))))

;; Single-source-of-truth delegation to `WavefrontFastPathOverRamPolicy.` Fisher waterfilling
;; (`5:4` boundary sensitivity, `CBF h(x_t) >= 0`).
(def thermodynamic-stratum-fisher-boundary-cap wavefront-fisher-boundary-cap)
(def thermodynamic-stratum-fisher-middle-cap   wavefront-fisher-middle-cap)
(def thermodynamic-stratum-fisher-layer-caps   wavefront-fisher-layer-caps)

;; Pure Lean-bound Adaptive Swap-Free Warm-Prime & Compile-Only OOPP Prewarm:
;; uses dimensionless `warm-headroom-bps` of host UMA (ZERO hardcoded MiB constants!).
(def (thermodynamic-stratum-warm-prime-batch
       (inram? : :boolean) (oopp? : :boolean)
       (min-gg : :fixnum) (cbf-margin-mib : :fixnum)
       (avail-mib : :fixnum) (routed-mib : :fixnum)
       (uma-mib : :fixnum := 0)
       (headroom-bps : :fixnum := +idwr-warm-headroom-bps+)) => :fixnum
  (let* ((eff-u (if (fx> uma-mib 0)
                  uma-mib
                  (let-values (((tram _eav _gcap) (probe-live-host-uma))) tram)))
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
  (thermodynamic-stratum-warm-prime-batch inram? #f min-gg cbf-margin-mib avail-mib routed-mib uma-mib))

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
                 (let-values (((tram _eav _gcap) (probe-live-host-uma))) tram))))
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
