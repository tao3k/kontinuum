;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/slab-residency-core-laws
;;;
;;; Core pure algebraic laws for slab residency bounds, headroom-safe fill caps,
;;; Single-CB admission, Mode-B superblock spans, and over-RAM mmap reserves/clamps.
;;; Re-exported transparently by `slab-residency-single-cb-closure.ss`.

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
  slab-tiered-over-ram-cap-clamp)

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
