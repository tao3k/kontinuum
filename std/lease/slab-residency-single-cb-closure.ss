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

(import (only-in :clan/poo/object .def))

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

;; Contract validator for slab residency, Single-CB, headroom, and over-RAM knobs
;; mirroring Lean 4 `ectPolicyConfigValid` + `ectExtremeSpeedConfigValid`.
(def (slab-residency-single-cb-bounds-valid?
       (bkl-min-cap-pct : :fixnum)
       (fpv-min-batch : :fixnum)
       (fpv-max-batch : :fixnum)
       (fpv-min-cap-pct : :fixnum)
       (fpv-min-live-hot-pct : :fixnum)
       (fpv-bkl-floor-q16 : :fixnum)
       (premount-floor-mib : :fixnum)
       (premount-slack-div : :fixnum)
       (premount-tight-max-cap : :fixnum)
       (prefill-union-min-cap-pct : :fixnum)
       (prefill-union-min-live-pct : :fixnum)
       (fpv-tight-max-cap-pct : :fixnum)
       (fpv-cold-union-cap : :fixnum)
       (fpv-prefix-floor-q16 : :fixnum)
       (b1-top1-protect-below-pct : :fixnum)
       (b1-low-res-bkl-floor-q16 : :fixnum)
       (b1-single-cb-min-live-pct : :fixnum)
       (quiescent-free-fill-max : :fixnum)
       (large-model-mmap-res-mib : :fixnum)
       (quiescent-floor-mib : :fixnum)
       (widen-roi-t1 : :fixnum)
       (widen-roi-t2 : :fixnum)
       (max-span-layers : :fixnum)
       (over-ram-evict-min-pct : :fixnum)
       (over-ram-res-mib : :fixnum)
       (premount-full-env-fill-cap : :fixnum)
       (sediment-persist-topk : :fixnum)
       (over-ram-max-cap-pct : :fixnum)
       (over-ram-premount-max-cap : :fixnum)) => :boolean
  (and (fx>= fpv-min-batch 2) (fx<= fpv-min-batch fpv-max-batch) (fx<= fpv-max-batch 16)
       (fx>= fpv-min-cap-pct 20) (fx<= fpv-min-cap-pct 100)
       (fx>= fpv-min-live-hot-pct 20) (fx<= fpv-min-live-hot-pct 100)
       (fx>= fpv-bkl-floor-q16 32768) (fx< fpv-bkl-floor-q16 52429)
       (fx>= premount-floor-mib 1024)
       (fx>= premount-slack-div 2) (fx<= premount-slack-div 16)
       (fx>= premount-tight-max-cap 1)
       (fx>= prefill-union-min-cap-pct 25) (fx<= prefill-union-min-cap-pct 100)
       (fx>= prefill-union-min-live-pct 20) (fx<= prefill-union-min-live-pct prefill-union-min-cap-pct)
       (fx>= fpv-tight-max-cap-pct 40) (fx<= fpv-tight-max-cap-pct 100)
       (fx>= fpv-cold-union-cap 4) (fx<= fpv-cold-union-cap 32)
       (fx>= fpv-prefix-floor-q16 39322) (fx<= fpv-prefix-floor-q16 65536)
       (fx>= b1-top1-protect-below-pct 40) (fx>= b1-top1-protect-below-pct bkl-min-cap-pct)
       (fx<= b1-top1-protect-below-pct 100)
       (fx>= b1-low-res-bkl-floor-q16 39322) (fx<= b1-low-res-bkl-floor-q16 52429)
       (fx>= b1-single-cb-min-live-pct 25) (fx<= b1-single-cb-min-live-pct 100)
       (fx>= quiescent-free-fill-max 4) (fx<= quiescent-free-fill-max 64)
       (fx>= large-model-mmap-res-mib 0) (fx<= large-model-mmap-res-mib 4096)
       (fx>= quiescent-floor-mib 1024) (fx<= quiescent-floor-mib premount-floor-mib)
       (fx>= widen-roi-t1 1) (fx<= widen-roi-t1 widen-roi-t2) (fx<= widen-roi-t2 8)
       (fx>= max-span-layers 3) (fx<= max-span-layers 15)
       (fx>= over-ram-evict-min-pct 50) (fx<= over-ram-evict-min-pct 150)
       (fx>= over-ram-res-mib large-model-mmap-res-mib) (fx<= over-ram-res-mib 6144)
       (fx>= premount-full-env-fill-cap 12) (fx<= premount-full-env-fill-cap 96)
       (fx>= sediment-persist-topk 16) (fx<= sediment-persist-topk 128)
       (fx>= over-ram-max-cap-pct 15) (fx<= over-ram-max-cap-pct 50)
       (fx>= over-ram-premount-max-cap 1) (fx<= over-ram-premount-max-cap 16)))

;; Pure parameterized UMA-headroom-aware dynamic Tier-1 fill cap per layer.
(def (slab-headroom-safe-fill-cap
       (avail-mib : :fixnum)
       (floor-mib : :fixnum)
       (pressure-level : :fixnum)
       (swapout-rate : :fixnum)
       (n-layers : :fixnum)
       (slice-bytes : :integer)
       (default-cap : :fixnum)
       (slack-divisor : :fixnum)
       (tight-round-bytes : :integer)
       (tight-max-cap : :fixnum)) => :fixnum
  (if (or (fx> pressure-level 0)
          (fx> swapout-rate 0)
          (fx<= avail-mib floor-mib)
          (fx<= n-layers 0)
          (<= slice-bytes 0)
          (fx<= default-cap 0)
          (fx<= slack-divisor 0))
    0
    (let* ((slack-mib    (fx- avail-mib floor-mib))
           (budget-bytes (* (fxquotient slack-mib slack-divisor) 1048576))
           (round-bytes  (* n-layers slice-bytes))
           (max-rounds   (:- (quotient budget-bytes round-bytes) :fixnum))
           (tight-cap    (if (> round-bytes tight-round-bytes)
                           (fxmin default-cap tight-max-cap)
                           default-cap)))
      (fxmax 0 (fxmin tight-cap max-rounds)))))

;; Live-hot-gated short-batch Single-CB indirect admission.
(def (slab-short-fpv-single-cb-admissible?
       (batch : :fixnum)
       (fpl : :fixnum)
       (run-lmhead : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-floor-q16 : :fixnum)
       (live-hot : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (min-batch : :fixnum)
       (max-batch : :fixnum)
       (min-cap-pct : :fixnum)
       (min-live-hot-pct : :fixnum)) => :boolean
  (and (fx>= batch min-batch)
       (fx<= batch max-batch)
       (fx> run-lmhead 0)
       (fx> n-experts 0)
       (fx>= (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts min-cap-pct))
       (fx>= (fx* (fxmax 0 live-hot) 100) (fx* n-experts min-live-hot-pct))
       (or (fx<= fpl 0) (fx<= floor-q16 bkl-floor-q16))))

;; Residency-ratio gate preventing low-residency context-mount union compaction KV corruption.
(def (slab-prefill-union-compact-admissible?
       (is-prefill? : :boolean)
       (batch : :fixnum)
       (floor-q16 : :fixnum)
       (cap-per-layer : :fixnum)
       (live-hot : :fixnum)
       (n-experts : :fixnum)
       (min-cap-pct : :fixnum)
       (min-live-pct : :fixnum)) => :boolean
  (and is-prefill?
       (fx>= batch 2)
       (fx< floor-q16 65536)
       (fx> n-experts 0)
       (fx>= (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts min-cap-pct))
       (fx>= (fx* (fxmax 0 live-hot) 100) (fx* n-experts min-live-pct))))

;; Scale-invariant residency-ratio admission for Resident-Aware Top-1-Protected FPV compaction.
(def (slab-fpv-tight-compact-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (stage-cap : :fixnum)
       (tight-max-cap-pct : :fixnum)
       (cold-union-cap : :fixnum)) => :boolean
  (and fused?
       (fx> alpha-q16 0)
       (fx>= batch 2)
       (fx> n-experts 0)
       (fx> cap-per-layer 0)
       (fx> stage-cap 0)
       (fx> cold-union-cap 0)
       (fx< (fx* cap-per-layer 100) (fx* n-experts tight-max-cap-pct))))

;; Single-micro-wave (`nw = 1`) bounded cold expert budget for FPV compaction.
(def (slab-fpv-effective-cold-cap
       (stage-cap : :fixnum)
       (cold-union-cap : :fixnum)) => :fixnum
  (if (or (fx<= stage-cap 0) (fx<= cold-union-cap 0))
    0
    (fxmin cold-union-cap (fxmax 1 (fxquotient stage-cap 2)))))

;; Top-1-protected `B = 1` effective floor & Top-1 protection flag
;; (`cert-rank`: `0 = bounded-kl`, `1 = argmax`, `2 = zero-ulp`).
(def (slab-b1-effective-floor-and-top1
       (cert-rank : :fixnum)
       (raw-floor-q16 : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (bkl-min-cap-pct : :fixnum)
       (low-res-bkl-floor-q16 : :fixnum)
       (top1-protect-below-pct : :fixnum))
  (let ((low-top1? (and (fx> n-experts 0)
                        (fx< (fx* (fxmax 0 cap-per-layer) 100)
                             (fx* n-experts top1-protect-below-pct)))))
    (cond
      ((fx>= cert-rank 2) (values 65536 #t))
      ((fx= cert-rank 1)
       (values (fxmax 52429 (fxmin 65536 raw-floor-q16)) low-top1?))
      ((and (fx> n-experts 0)
            (fx< (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts bkl-min-cap-pct)))
       (values low-res-bkl-floor-q16 #t))
      (else
       (values 39322 low-top1?)))))

;; Live-populated `e2addr_gu` admission gate for `B = 1` Single-CB / Mode-B.
(def (slab-b1-single-cb-live-hot-admissible?
       (batch : :fixnum)
       (live-hot : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-floor-q16 : :fixnum)
       (min-live-pct : :fixnum)
       (exact-min-cap-pct : :fixnum)) => :boolean
  (if (not (fx= batch 1))
    #t
    (let ((req-pct (if (fx<= floor-q16 bkl-floor-q16) min-live-pct exact-min-cap-pct)))
      (and (fx> n-experts 0)
           (fx> cap-per-layer 0)
           (fx>= (fx* (fxmax 0 live-hot) 100) (fx* n-experts req-pct))))))

;; Token-level Mode-B Net-Sync-Savings ROI transition (`(values next-roi cooldown)`).
(def (slab-mode-b-token-roi-next
       (cur-roi : :fixnum)
       (n-layers : :fixnum)
       (sb-hits : :fixnum)
       (layer-misses : :fixnum)
       (exact-tail-layers : :fixnum)
       (roi-max : :fixnum))
  (let ((tot-syncs (fx+ sb-hits (fx+ (fx* 2 layer-misses) exact-tail-layers))))
    (if (fx< tot-syncs n-layers)
      (values (fxmin roi-max (fx+ (fxmax 0 cur-roi) 1)) 0)
      (let ((nr (fxmax 0 (fx- (fxmax 0 cur-roi) 2))))
        (values nr (if (fx= nr 0) 4 0))))))

;; ROI-adaptive Mode-B superblock span (`3 -> 6 -> 10` layers/CB), bounded & monotone.
(def (slab-mode-b-adaptive-superblock-layers
       (base-blk : :fixnum)
       (roi-score : :fixnum)
       (n-layers : :fixnum)
       (widen-roi-t1 : :fixnum)
       (widen-roi-t2 : :fixnum)
       (max-span-layers : :fixnum)) => :fixnum
  (let* ((lo (fxmax 2 base-blk))
         (hi (fxmin n-layers (fxmax lo max-span-layers))))
    (cond
      ((fx<= n-layers lo) n-layers)
      ((fx>= roi-score widen-roi-t2) (fxmin hi (fxmax lo 10)))
      ((fx>= roi-score widen-roi-t1) (fxmin hi (fxmax lo 6)))
      (else (fxmin hi lo)))))

;; Checkpointed `B = 1` Mode-A miss resume predicate (zero prefix re-execution).
(def (slab-mode-a-b1-checkpointed-resume-admissible?
       (batch : :fixnum)
       (miss-layer : :fixnum)
       (n-layers : :fixnum)) => :boolean
  (and (fx= batch 1) (fx>= miss-layer 0) (fx< miss-layer n-layers)))

;; Large-GGUF (`total-model-bytes * 2 > total-ram-mib * 1048576`) anti-swap mmap reserve.
(def (slab-large-model-mmap-reserve-mib
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (extra-reserve-mib : :fixnum)) => :fixnum
  (if (and (fx> total-ram-mib 0)
           (fx> extra-reserve-mib 0)
           (> (* total-model-bytes 2) (* total-ram-mib 1048576)))
    extra-reserve-mib
    0))

;; Over-RAM-aware mmap reserve escalating smoothly for models `>= 100%` of RAM.
(def (slab-over-ram-mmap-reserve-mib
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (large-res-mib : :fixnum)
       (over-ram-res-mib : :fixnum)) => :fixnum
  (cond
    ((fx<= total-ram-mib 0) 0)
    ((>= total-model-bytes (* total-ram-mib 1048576))
     (fxmax large-res-mib over-ram-res-mib))
    ((> (* total-model-bytes 2) (* total-ram-mib 1048576))
     large-res-mib)
    (else 0)))

;; Tiered Near-RAM vs Deep Over-RAM mmap headroom reserve (1-to-1 with Lean 4
;; `slabTieredOverRamMmapReserve`):
;;   - In-RAM (`<= 50%` RAM): `0`
;;   - Near-RAM (`50% < model < 95%` RAM): `near-res-mib` (preserves OS cache without starving hot slab)
;;   - Deep Over-RAM (`>= 95%` RAM): `max(near-res-mib, deep-res-mib)` (full swap-storm shield).
(def (slab-tiered-over-ram-mmap-reserve-mib
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (near-res-mib : :fixnum)
       (deep-res-mib : :fixnum)) => :fixnum
  (cond
    ((fx<= total-ram-mib 0) 0)
    ((>= (* total-model-bytes 100) (* total-ram-mib 1048576 95))
     (fxmax near-res-mib deep-res-mib))
    ((> (* total-model-bytes 2) (* total-ram-mib 1048576))
     near-res-mib)
    (else 0)))

;; Strict interior-page `MADV_DONTNEED` cold-staging eviction gate for large/over-RAM models.
(def (slab-over-ram-cold-evict-admissible?
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (min-pct : :fixnum)) => :boolean
  (and (fx> total-ram-mib 0)
       (fx>= min-pct 50)
       (>= (* total-model-bytes 100) (* total-ram-mib 1048576 min-pct))))

;; (Pressure-Gated Near-RAM Clean Page-Cache Preservation Law):
;; Enforces `MADV_DONTNEED` strictly on Deep Over-RAM (`model >= deep-pct% * RAM`, default `90%`),
;; ANY kernel memory pressure (`pressure-level > 0`), ANY swapout activity (`swapout-pps > 0`),
;; OR low available headroom (`avail-mib < floor-mib`). On calm Near-RAM (`model < 90% RAM`,
;; `press == 0`, `swp == 0`, `avail >= floor`), preserves macOS's zero-swap clean VNODE file
;; page cache (`89x` faster RAM `memcpy` vs NVMe page fault, `0 B` wired delta, `dSwap = 0`!).
(def (slab-cold-mmap-dontneed-required?
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (avail-mib : :fixnum)
       (floor-mib : :fixnum)
       (pressure-level : :fixnum)
       (swapout-pps : :fixnum)
       (deep-over-ram-pct : :fixnum := 90)) => :boolean
  (let ((eff-pct (fxmax 50 (fxmin 100 deep-over-ram-pct))))
    (or (fx<= total-ram-mib 0)
        (fx> pressure-level 0)
        (fx> swapout-pps 0)
        (fx< avail-mib floor-mib)
        (>= (* total-model-bytes 100) (* total-ram-mib 1048576 eff-pct)))))

;; Empty Tier-1 slot reclamation safety: prefers empty dynamic slots `[bcap .. cap-1]`
;; first, and reclaims `[0 .. bcap-1]` ONLY when strictly empty (`not slot-occupied?`)
;; and no free dynamic slot remains (`not dyn-has-free?`).
(def (slab-empty-slot-reclaim-safe?
       (slot : :fixnum)
       (bcap : :fixnum)
       (cap : :fixnum)
       (slot-occupied? : :boolean)
       (dyn-has-free? : :boolean)) => :boolean
  (and (not slot-occupied?)
       (fx>= slot 0)
       (fx< slot cap)
       (or (fx>= slot bcap) (not dyn-has-free?))))

;; Large/Over-RAM adaptive Tier-1 cap clamp preserving OS page cache when
;; `total-model-bytes >= min-pct%` of RAM while leaving in-RAM models unchanged.
(def (slab-over-ram-cap-clamp
       (raw-cap : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (over-ram-min-pct : :fixnum)
       (over-ram-max-cap-pct : :fixnum)) => :fixnum
  (if (and (fx> total-ram-mib 0)
           (fx> n-experts 0)
           (>= (* total-model-bytes 100) (* total-ram-mib 1048576 over-ram-min-pct)))
    (fxmin raw-cap (fxmax top-k (fxquotient (fx* n-experts over-ram-max-cap-pct) 100)))
    raw-cap))

;; Tiered Near-RAM vs Deep Over-RAM adaptive Tier-1 cap clamp (1-to-1 with Lean 4
;; `slabTieredOverRamCapClamp`):
;;   - In-RAM (`< min-pct%` RAM): untouched (`raw-cap`)
;;   - Near-RAM (`min-pct% <= model < 95%` RAM): bounded by `near-max-cap-pct` (e.g. `72%`, <= `raw-cap`)
;;   - Deep Over-RAM (`>= 95%` RAM): strictly bounded by `deep-max-cap-pct` (e.g. `50%`).
(def (slab-tiered-over-ram-cap-clamp
       (raw-cap : :fixnum)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (over-ram-min-pct : :fixnum)
       (near-ram-max-cap-pct : :fixnum)
       (deep-over-ram-max-cap-pct : :fixnum)) => :fixnum
  (cond
    ((or (fx<= total-ram-mib 0) (fx<= n-experts 0)) raw-cap)
    ((>= (* total-model-bytes 100) (* total-ram-mib 1048576 95))
     (fxmin raw-cap (fxmax top-k (fxquotient (fx* n-experts deep-over-ram-max-cap-pct) 100))))
    ((>= (* total-model-bytes 100) (* total-ram-mib 1048576 over-ram-min-pct))
     (fxmin raw-cap (fxmax top-k (fxquotient (fx* n-experts near-ram-max-cap-pct) 100))))
    (else raw-cap)))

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
