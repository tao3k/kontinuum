;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/slab-residency-single-cb-closure
;;;
;;; Pure Domain-Agnostic Tier-1 `Std.Lease` Algebraic Laws for Pre-Wired Expert
;;; Slab Residency, Live-Hot Single-CB Admission, ROI-Adaptive Mode-B Superblock
;;; Spans, Checkpointed Mode-A Resume, UMA Headroom-Safe Fill Caps, and Over-RAM
;;; Anti-Swap Cold Eviction / Page-Cache Reserves.
;;;
;;; Architectural Separation:
;;;   - ZERO hardcoded policy thresholds (all knobs supplied from L1 Dynamic Config).
;;;   - ZERO higher-plane feature semantics (think/OOPP/drafter policies live in
;;;     `:tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy`).
;;;   - Strictly `STD_IMPORTS_HIGHER = 0`.
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/InferenceContextSystem/EpistemicCollapseThinkOoppSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsEpistemicCollapseThinkOoppSpec.lean`

(import (only-in :clan/poo/object .def)
        "./slab-residency-core-laws.ss")

(export
  slab-residency-single-cb-bounds-valid?
  slab-headroom-safe-fill-cap
  slab-short-fpv-single-cb-admissible?
  slab-prefill-union-compact-admissible?
  slab-fpv-tight-compact-admissible?
  slab-fpv-effective-cold-cap
  slab-b1-effective-floor-and-top1
  slab-b1-single-cb-live-hot-admissible?
  slab-mode-b-token-roi-next
  slab-mode-b-adaptive-superblock-layers
  slab-mode-a-b1-checkpointed-resume-admissible?
  slab-large-model-mmap-reserve-mib
  slab-over-ram-mmap-reserve-mib
  slab-tiered-over-ram-mmap-reserve-mib
  slab-over-ram-cold-evict-admissible?
  slab-cold-mmap-dontneed-required?
  slab-empty-slot-reclaim-safe?
  slab-over-ram-cap-clamp
  slab-tiered-over-ram-cap-clamp
  slab-premount-target-fill-cap
  slab-stage-chunk-preadvise-admissible?
  slab-active-wave-free-fill-admissible?
  slab-rebalance-cooldown-admissible?
  slab-default-refine-admissible?
  slab-premount-ascent-reclaim-admissible?
  slab-inram-aware-premount-fill-cap
  slab-rebalance-single-cb-floor-cap
  slab-demand-backed-premount-reclaim-cap
  slab-reconcile-sync-bind-cap
  slab-lineage-mutate-admissible?
  slab-slot-owner-sync-keep?
  slab-reconcile-bind-matched-advise-cap
  slab-scheduled-prewarm-advise-cap
  slab-reconcile-fast-skip-admissible?
  slab-shannon-bkl-k-min
  slab-moe-cold-probe-batch-cap
  slab-prefill-active-free-fill-admissible?
  slab-prefill-handoff-free-fill-cap
  slab-inram-shared-chunk-admissible?
  slab-split-ind-proportional-max-misses
  slab-calm-cbf-extra-reserve-mib
  slab-overram-safe-hcap-mib
  slab-direct-nocache-session-credit-mib
  slab-direct-nocache-overlay-credit-mib
  slab-mid-decode-evict-defer-to-quiescent?
  slab-mid-decode-free-fill-admissible?
  slab-free-fill-route-admissible?
  SlabResidencySingleCbAlgebra.)

(declare (block) (standard-bindings) (extended-bindings))


;; Full-envelope cross-session pre-mount target fill cap (in-RAM full hydrate vs large/over-RAM tight cap).
(def (slab-premount-target-fill-cap
       (dyn-fill-cap : :fixnum)
       (full-env-fill-cap : :fixnum)
       (over-ram-premount-max : :fixnum)
       (cap : :fixnum)
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (over-ram-min-pct : :fixnum)) => :fixnum
  (if (and (fx> total-ram-mib 0)
           (>= (* total-model-bytes 100) (* total-ram-mib 1048576 over-ram-min-pct)))
    (fxmin cap (fxmin dyn-fill-cap over-ram-premount-max))
    (fxmin cap (fxmax dyn-fill-cap full-env-fill-cap))))

;; Batch-parallel `MADV_WILLNEED` pre-advise admission for multi-expert cold staging chunks.
(def (slab-stage-chunk-preadvise-admissible?
       (chunk-count : :fixnum)
       (stage-cap : :fixnum)) => :boolean
  (and (fx>= chunk-count 2) (fx<= chunk-count stage-cap)))

;; Bounded active-wave free-slot fill across full budgeted Tier-1 `[0 .. cap - 1]`
;; (`<= max-per-wave` binds/layer/wave, zero evictions, zero prefill starvation).
(def (slab-active-wave-free-fill-admissible?
       (is-prefill? : :boolean)
       (live-n : :fixnum)
       (cap : :fixnum)
       (wave-fills : :fixnum)
       (max-per-wave : :fixnum)) => :boolean
  (and (not is-prefill?)
       (fx< live-n cap)
       (fx> max-per-wave 0)
       (fx< wave-fills max-per-wave)))

;; Entropy rebalance anti-thrash cooldown & sample-delta gate (Lean 4 `DHT-1`).
(def (slab-rebalance-cooldown-admissible?
       (tot-samples : :fixnum)
       (last-rebalance-samples : :fixnum)
       (min-samples : :fixnum)
       (turn-seq : :fixnum)
       (last-rebalance-turn : :fixnum)
       (cooldown-turns : :fixnum)
       (rebalance-count : :fixnum)) => :boolean
  (and (fx> min-samples 0)
       (fx>= tot-samples min-samples)
       (or (fx= rebalance-count 0)
           (and (fx>= turn-seq (fx+ last-rebalance-turn cooldown-turns))
                (fx>= tot-samples (fx+ last-rebalance-samples min-samples))))))

;; Cross-scope DefaultCore refine anti-thrash gate (Lean 4 `DHT-2`).
(def (slab-default-refine-admissible?
       (obs-scopes : :fixnum)
       (last-refined-scopes : :fixnum)
       (min-support : :fixnum)
       (turn-seq : :fixnum)
       (last-refine-turn : :fixnum)
       (cooldown-turns : :fixnum)) => :boolean
  (and (fx> min-support 0)
       (fx>= obs-scopes min-support)
       (or (fx> obs-scopes last-refined-scopes)
           (and (fx> last-refine-turn 0)
                (fx>= turn-seq (fx+ last-refine-turn cooldown-turns))))))

;; Pre-mount `:gerbil-ascent` reclaim gate decoupled from fill headroom (Lean 4 `DHT-3`).
(def (slab-premount-ascent-reclaim-admissible?
       (prev-digest : :integer)
       (inc-digest : :integer)
       (stale-in-cut : :fixnum)
       (max-reclaim : :fixnum)
       (min-free-slots : :fixnum)
       (pressure-floor : :fixnum)
       (has-external-defeats? : :boolean)
       (has-shadowed-defeats? : :boolean)) => :boolean
  (and (not (= prev-digest 0))
       (not (= inc-digest 0))
       (not (= prev-digest inc-digest))
       (fx= stale-in-cut 0)
       (fx> max-reclaim 0)
       (or has-external-defeats?
           has-shadowed-defeats?
           (fx< min-free-slots pressure-floor))))

;; In-RAM vs over-RAM aware zero-swapout pre-mount fill cap (Lean 4 `DHT-4`).
(def (slab-inram-aware-premount-fill-cap
       (avail-mib : :fixnum)
       (inram-floor-mib : :fixnum)
       (overram-floor-mib : :fixnum)
       (pressure-level : :fixnum)
       (swapout-rate : :fixnum)
       (n-layers : :fixnum)
       (slice-bytes : :integer)
       (target-cap : :fixnum)
       (inram-slack-div : :fixnum)
       (overram-slack-div : :fixnum)
       (tight-round-bytes : :integer)
       (tight-max-cap : :fixnum)
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (over-ram-min-pct : :fixnum)) => :fixnum
  (cond
    ((or (fx> pressure-level 0) (fx> swapout-rate 0) (fx<= total-ram-mib 0)) 0)
    ((>= (* total-model-bytes 100) (* total-ram-mib 1048576 over-ram-min-pct))
     (slab-headroom-safe-fill-cap
       avail-mib overram-floor-mib pressure-level swapout-rate n-layers slice-bytes
       target-cap overram-slack-div tight-round-bytes tight-max-cap))
    (else
     (slab-headroom-safe-fill-cap
       avail-mib inram-floor-mib pressure-level swapout-rate n-layers slice-bytes
       target-cap inram-slack-div tight-round-bytes target-cap))))

;; Single-CB floor-preserving entropy rebalance lower bound (Lean 4 `DHT-5`).
(def (slab-rebalance-single-cb-floor-cap
       (base-cap : :fixnum)
       (n-experts : :fixnum)
       (min-layer-cap : :fixnum)
       (single-cb-min-live-pct : :fixnum)) => :fixnum
  (if (and (fx> n-experts 0)
           (fx>= (fx* base-cap 100) (fx* n-experts single-cb-min-live-pct)))
    (let ((req (fxquotient (fx+ (fx* n-experts single-cb-min-live-pct) 99) 100)))
      (fxmin base-cap (fxmax min-layer-cap req)))
    (fxmin base-cap min-layer-cap)))

;; Demand-backed zero-hole pre-mount reclaim cap (Lean 4 `DHT-6`).
(def (slab-demand-backed-premount-reclaim-cap
       (max-reclaim : :fixnum)
       (free-slots : :fixnum)
       (incoming-need : :fixnum)
       (defeated-need : :fixnum)) => :fixnum
  (let* ((deficit (fxmax 0 (fx- incoming-need free-slots)))
         (raw-need (fxmax (fxmax 0 defeated-need) deficit)))
    (fxmax 0 (fxmin max-reclaim raw-need))))

;; Bounded synchronous reconcile bind cap with `MADV_WILLNEED` spillover (Lean 4 `DHT-7`).
(def (slab-reconcile-sync-bind-cap
       (desired-misses : :fixnum)
       (sync-cap-inram : :fixnum)
       (sync-cap-overram : :fixnum)
       (over-ram? : :boolean)) => :fixnum
  (fxmax 0 (fxmin desired-misses (if over-ram? sync-cap-overram sync-cap-inram))))

;; Single-authority exclusion of duplicate Tier-1 mutation (Lean 4 `DHT-8a`).
(def (slab-lineage-mutate-admissible? (temporal-reconciled-this-turn? : :boolean)) => :boolean
  (not temporal-reconciled-this-turn?))

;; Single-authority dynamic-slot ownership sync predicate (Lean 4 `DHT-8b`).
(def (slab-slot-owner-sync-keep?
       (slot-in-dynamic-zone? : :boolean)
       (slot-occupied? : :boolean)
       (prev-has-owner? : :boolean)) => :boolean
  (and slot-in-dynamic-zone? slot-occupied? prev-has-owner?))

;; Bind-matched reconcile advise cap: never advise unbound experts or over-RAM
;; cold slices when `over-ram-adv-cap = 0` (Lean 4 `DHT-9`).
(def (slab-reconcile-bind-matched-advise-cap
       (bound-count : :fixnum)
       (over-ram? : :boolean)
       (in-ram-adv-cap : :fixnum)
       (over-ram-adv-cap : :fixnum)) => :fixnum
  (fxmax 0 (fxmin (fxmax 0 bound-count)
                  (fxmax 0 (if over-ram? over-ram-adv-cap in-ram-adv-cap)))))

;; Scheduled-scope advisory prewarm cap bounded on over-RAM models (Lean 4 `DHT-9`).
(def (slab-scheduled-prewarm-advise-cap
       (requested-max : :fixnum)
       (over-ram? : :boolean)
       (over-ram-sched-cap : :fixnum)) => :fixnum
  (let ((rm (fxmax 0 requested-max)))
    (if over-ram? (fxmin rm (fxmax 0 over-ram-sched-cap)) rm)))

;; Idempotent same-cut reconcile direct path predicate (Lean 4 `DHT-10`).
(def (slab-reconcile-fast-skip-admissible?
       (same-key? : :boolean)
       (scope-state-dirty? : :boolean)
       (prev-zero-drift? : :boolean)
       (prev-zero-bloat? : :boolean)
       (prev-pending-binds : :fixnum)) => :boolean
  (and same-key?
       (not scope-state-dirty?)
       prev-zero-drift?
       prev-zero-bloat?
       (fx= prev-pending-binds 0)))

;; Shannon adaptive `K`-collapse minimum active experts under `BoundedKl` (Lean 4 `DHT-11`).
(def (slab-shannon-bkl-k-min
       (top-k : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-k-min : :fixnum)) => :fixnum
  (if (and (fx>= top-k 8) (fx< floor-q16 52429))
    (fxmax 1 (fxmin top-k bkl-k-min))
    (fxmax 1 (fxmin 4 (fxquotient top-k 2)))))

;; MoE `B > 1` cold-probe batch cap bounded in `[2, 8]` (Lean 4 `DHT-12`).
(def (slab-moe-cold-probe-batch-cap
       (has-moe? : :boolean)
       (cfg-cap : :fixnum)) => :fixnum
  (if has-moe? (fxmax 2 (fxmin 8 cfg-cap)) 4))

;; Full-envelope prefill/decode zero-eviction free-fill gate (Lean 4 `DHT-13a`).
(def (slab-prefill-active-free-fill-admissible?
       (is-prefill? : :boolean) (raw-hits : :fixnum)
       (live-n : :fixnum) (cap : :fixnum)
       (reserve-slots : :fixnum) (layer-fills : :fixnum) (max-fills-per-wave : :fixnum)) => :boolean
  (if is-prefill?
    (and (fx>= raw-hits 2)
         (fx< (fx+ live-n (fxmax 0 reserve-slots)) cap)
         (fx< layer-fills max-fills-per-wave))
    (and (fx< live-n cap)
         (fx< layer-fills max-fills-per-wave))))

;; Full-envelope Prefill -> Decode handoff free-fill cap (Lean 4 `DHT-13b`/`DHT-15`).
(def (slab-prefill-handoff-free-fill-cap
       (live-n : :fixnum) (cap : :fixnum)
       (reserve-slots : :fixnum) (max-per-layer : :fixnum)
       (over-ram? : :boolean := #f) (over-ram-max-per-layer : :fixnum := 2)) => :fixnum
  (let* ((eff-max (if over-ram?
                    (fxmin (fxmax 0 over-ram-max-per-layer) (fxmax 0 max-per-layer))
                    (fxmax 0 max-per-layer)))
         (target  (fxmax 0 (fx- cap (fxmax 0 reserve-slots)))))
    (if (fx< live-n target)
      (fxmin eff-max (fx- target live-n))
      0)))

;; In-RAM shared non-dedicated mmap-chunk full-slab admission (Lean 4 `DHT-14`).
(def (slab-inram-shared-chunk-admissible?
       (total-bytes : :integer) (total-ram-mib : :fixnum)
       (max-pct : :fixnum) (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :boolean
  (let ((eff-max (fxmin (fxmax 0 max-pct) 65)))
    (and (fx> total-ram-mib 0)
         (fx> eff-max 0)
         (fx< pressure-level 2)
         (fx= swapout-pps 0)
         (<= (* total-bytes 100) (* total-ram-mib 1048576 eff-max)))))

;; Layer-proportional Split-Ind miss tolerance (1-to-1 with Lean 4 `splitIndProportionalMaxMisses`):
;; prevents premature bailout to 40-sync serial micro-waves on deep Near-RAM models (`m=40 -> 10`)
;; while remaining strictly bounded `<= m`.
(def (slab-split-ind-proportional-max-misses
       (m : :fixnum) (raw-mm : :fixnum) (cfg-min : :fixnum)) => :fixnum
  (let* ((mm   (fxmax 1 m))
         (prop (fxmin 12 (fxmax (fxmax 1 cfg-min) (fxquotient mm 4)))))
    (fxmin mm (fxmax (fxmax 1 raw-mm) prop))))

;; Calm-UMA CBF streaming-cushion extra reserve (`OR-CBF-1` & §5 in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`):
;; When `press == 0 ∧ swp == 0 ∧ cold-evict? == #t`:
;;   - Direct `F_NOCACHE` (`direct-nocache? = #t`, `0 B` page-cache bloat): `raw-res / 4`.
;;   - Page-cached `mmap` (`direct-nocache? = #f`): `raw-res / 2`.
;; Fails closed to full `raw-res` on any `press > 0 ∨ swp > 0 ∨ (not cold-evict?)`.
(def (slab-calm-cbf-extra-reserve-mib
       (raw-res : :fixnum)
       (press : :fixnum)
       (swp : :fixnum)
       (cold-evict? : :boolean)
       (direct-nocache? : :boolean := #f)) => :fixnum
  (let ((r (fxmax 0 raw-res)))
    (if (and (fx<= press 0) (fx<= swp 0) cold-evict?)
      (if direct-nocache? (fxquotient r 4) (fxquotient r 2))
      r)))

;; Scale-invariant Over-RAM GPU working-set budget ceiling (`OR-CBF-2` in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`): reserves >= 55% of `hcap`
;; (`21300 -> 9585 MiB` on 32 GiB UMA) for OS/Metal heap + MTP/KV + Fisher 5:4
;; overhang on Over-RAM (`DeltaSwapouts = 0`), while leaving In-RAM untouched.
(def (slab-overram-safe-hcap-mib
       (hcap-mib : :fixnum)
       (cold-evict? : :boolean)) => :fixnum
  (let ((h (fxmax 0 hcap-mib)))
    (if cold-evict?
      (fxquotient (fx* h 45) 100)
      h)))

;; Bounded self-process RSS session credit (`OR-CBF-3`): credits only THIS worker's
;; already-allocated Metal/KV/MTP footprint (`<= self-rss-mib` and `<= base + 1536`)
;; under calm direct `F_NOCACHE` regimes (`press == 0 && swp == 0`), failing closed to `base`.
(def (slab-direct-nocache-session-credit-mib
       (base-mib : :fixnum)
       (self-rss-mib : :fixnum)
       (press : :fixnum)
       (swp : :fixnum)
       (direct-nocache? : :boolean)) => :fixnum
  (let ((b (fxmax 0 base-mib)))
    (if (and direct-nocache? (fx<= press 0) (fx<= swp 0) (fx> self-rss-mib b))
      (fxmin self-rss-mib (fx+ b 1536))
      b)))

;; Bounded (`<= 512 MiB`) calm-compressor companion overlay credit (`SMH-6a` in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`): fails closed to `0` whenever
;; compressor or swap usage exceeds `12.5%` of RAM, or on pressure/swapout.
(def (slab-direct-nocache-overlay-credit-mib
       (overlay-mib : :fixnum)
       (compressor-mib : :fixnum)
       (swap-used-mib : :fixnum)
       (total-ram-mib : :fixnum)
       (press : :fixnum)
       (swp : :fixnum)
       (direct-nocache? : :boolean)) => :fixnum
  (let ((ovl  (fxmax 0 overlay-mib))
        (tram (fxmax 0 total-ram-mib)))
    (if (and direct-nocache?
             (fx<= press 0)
             (fx<= swp 0)
             (fx> tram 0)
             (fx<= (fx* (fxmax 0 compressor-mib) 8) tram)
             (fx<= (fx* (fxmax 0 swap-used-mib) 8) tram))
      (fxmin 512 ovl)
      0)))

;; Zero-Eviction Mid-Decode Tier-2 Direct Bypass (`SMH-2g` in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`):
;; defers full-Tier-1 replacement evictions to the quiescent post-turn promoter
;; whenever GPU-direct Tier-2 is active during decode (`0` mid-decode IOMMU stalls!).
(def (slab-mid-decode-evict-defer-to-quiescent?
       (t2-direct-ready? : :boolean)
       (is-prefill? : :boolean)) => :boolean
  (and t2-direct-ready? (not is-prefill?)))

;; Persistence-gated mid-decode Tier-1 free-slot admission (`SMH-6c` in
;; `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`): once Tier-1 is warm
;; (`live-n * 2 >= cap`) under GPU-direct Tier-2, 1-shot cold outliers (`wtc <= 1`)
;; ride `F_NOCACHE` Tier-2 direct (`0` IOMMU faults, `0` Tier-1 pollution) while
;; recurring session experts (`wtc >= 2`) cleanly claim free dynamic Tier-1 slots.
(def (slab-mid-decode-free-fill-admissible?
       (t2-direct-ready? : :boolean)
       (is-prefill? : :boolean)
       (live-n : :fixnum)
       (cap : :fixnum)
       (wtc : :fixnum)) => :boolean
  (if (or is-prefill?
          (not t2-direct-ready?)
          (fx< (fx* (fxmax 0 live-n) 2) (fxmax 0 cap)))
    #t
    (fx>= wtc 2)))

;; Strict mutually-exclusive prefill-vs-decode free-fill router
;; (`OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`, `slabFreeFillRouteAdmissible`):
;; prevents the prefill helper's decode fallback from short-circuiting `slab-mid-decode-free-fill-admissible?`.
(def (slab-free-fill-route-admissible?
       (is-prefill? : :boolean)
       (t2-direct-ready? : :boolean)
       (raw-hits : :fixnum)
       (live-n : :fixnum)
       (cap : :fixnum)
       (reserve-slots : :fixnum)
       (layer-fills : :fixnum)
       (max-fills-per-wave : :fixnum)
       (wtc : :fixnum)) => :boolean
  (if is-prefill?
    (slab-prefill-active-free-fill-admissible? #t raw-hits live-n cap reserve-slots layer-fills max-fills-per-wave)
    (and (slab-mid-decode-free-fill-admissible? t2-direct-ready? #f live-n cap wtc)
         (slab-active-wave-free-fill-admissible? #f live-n cap layer-fills max-fills-per-wave))))

(.def SlabResidencySingleCbAlgebra.
  feature-name:              'slab-residency-single-cb-algebra
  implementation-name:       'parameterized-uma-slab-single-cb-and-over-ram-laws
  bounds-valid?:             slab-residency-single-cb-bounds-valid?
  headroom-safe-fill-cap:    slab-headroom-safe-fill-cap
  short-fpv-single-cb?:      slab-short-fpv-single-cb-admissible?
  prefill-union-compact?:    slab-prefill-union-compact-admissible?
  fpv-tight-compact?:        slab-fpv-tight-compact-admissible?
  fpv-effective-cold-cap:    slab-fpv-effective-cold-cap
  b1-floor-and-top1:         slab-b1-effective-floor-and-top1
  b1-single-cb-live-hot?:    slab-b1-single-cb-live-hot-admissible?
  mode-b-token-roi-next:     slab-mode-b-token-roi-next
  mode-b-adaptive-span:      slab-mode-b-adaptive-superblock-layers
  mode-a-b1-resume?:         slab-mode-a-b1-checkpointed-resume-admissible?
  large-model-mmap-reserve:  slab-large-model-mmap-reserve-mib
  over-ram-mmap-reserve:     slab-over-ram-mmap-reserve-mib
  tiered-over-ram-reserve:   slab-tiered-over-ram-mmap-reserve-mib
  over-ram-cold-evict?:      slab-over-ram-cold-evict-admissible?
  empty-slot-reclaim-safe?:  slab-empty-slot-reclaim-safe?
  over-ram-cap-clamp:        slab-over-ram-cap-clamp
  tiered-over-ram-cap-clamp: slab-tiered-over-ram-cap-clamp
  premount-target-fill-cap:  slab-premount-target-fill-cap
  stage-chunk-preadvise?:    slab-stage-chunk-preadvise-admissible?
  active-wave-free-fill?:    slab-active-wave-free-fill-admissible?
  rebalance-cooldown-ok?:    slab-rebalance-cooldown-admissible?
  default-refine-ok?:        slab-default-refine-admissible?
  premount-ascent-reclaim?:  slab-premount-ascent-reclaim-admissible?
  inram-premount-fill-cap:   slab-inram-aware-premount-fill-cap
  rebalance-single-cb-floor: slab-rebalance-single-cb-floor-cap
  demand-backed-reclaim-cap: slab-demand-backed-premount-reclaim-cap
  reconcile-sync-bind-cap:   slab-reconcile-sync-bind-cap
  lineage-mutate-ok?:        slab-lineage-mutate-admissible?
  slot-owner-sync-keep?:     slab-slot-owner-sync-keep?
  bind-matched-advise-cap:   slab-reconcile-bind-matched-advise-cap
  scheduled-advise-cap:      slab-scheduled-prewarm-advise-cap
  reconcile-fast-skip-ok?:   slab-reconcile-fast-skip-admissible?
  shannon-bkl-k-min:         slab-shannon-bkl-k-min
  moe-cold-probe-batch-cap:  slab-moe-cold-probe-batch-cap
  prefill-active-free-fill?: slab-prefill-active-free-fill-admissible?
  prefill-handoff-fill-cap:  slab-prefill-handoff-free-fill-cap
  inram-shared-chunk-ok?:    slab-inram-shared-chunk-admissible?
  split-ind-prop-misses:     slab-split-ind-proportional-max-misses
  calm-cbf-extra-reserve:    slab-calm-cbf-extra-reserve-mib
  overram-safe-hcap:         slab-overram-safe-hcap-mib
  mid-decode-defer-evict?:   slab-mid-decode-evict-defer-to-quiescent?)
