;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Stream Super-Wave Execution, Double-Buffered K-Major MMA,
;;; Margin-Aware Conditional Diffusion Survival & Dual-Block Hybrid Tree Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/superwave-roofline-policy.ss`).
;;; Bound 1-to-1 with `SingleStreamSuperwaveRooflineLaw.lean`, live Rust Quint
;;; (`single_stream_superwave.qnt`), and CBMC C11 (`single-stream-superwave-c11`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./control-plane-safety-policy.ss")

(export
  SingleStreamSuperwaveRooflinePolicy.
  kmajor-double-buffer-sram-bytes
  kmajor-double-buffer-admissible?
  kmajor-q40-narrow-batch-admissible?
  superwave-coalesced-moe-admissible?
  superwave-saturating-union-cap-pct
  superwave-speculative-union-cap
  superwave-max-hot-chunks-upper
  legacy-frechet-step-milli
  conditional-diffusion-step-milli
  sunk-cost-flat-tile-fill-width
  dual-block-pass-mode
  superwave-hybrid-tree-cap
  router-proj-amx-occupancy-admissible?
  wide-verify-pk32-admissible?
  compressed-cold-split-admissible?
  compressed-cold-split-dispatch-count
  resident-sunk-cost-rescue-width)

(.def (SingleStreamSuperwaveRooflinePolicy. self [ControlPlaneSafetyPolicy.])
  feature-name:                    'single-stream-superwave-execution-policy
  implementation-name:             'double-buffered-kmajor-mma-superwave32-cond-survival-and-dual-block
  kmajor-double-buffer-sram-safe?: #t
  kmajor-q40-narrow-batch-min:     3
  superwave-max-batch:             32
  superwave-max-bk-product:        256
  superwave-union-cap-max-pct:     500
  conditional-survival-enabled?:   #t
  dual-block-overram-fail-closed?: #t)

(force-object SingleStreamSuperwaveRooflinePolicy.)

;; Shared-memory footprint (bytes) of double-buffered K-major `BK=64, BN=32` MMA:
;; `sA[2][BM][68]` (FP16) + `staged-weights * sB[64][36]` (FP16).
(def (kmajor-double-buffer-sram-bytes
       (bm : :fixnum) (staged-weights : :fixnum)) => :fixnum
  (let ((b (max 0 bm))
        (w (max 0 staged-weights)))
    (:- (+ (* 2 b 68 2) (* w 64 36 2)) :fixnum)))

(def (kmajor-double-buffer-admissible?
       (bm : :fixnum) (staged-weights : :fixnum) (max-sram-bytes : :fixnum)) => :boolean
  (and (or (fx= bm 8) (fx= bm 16))
       (or (fx= staged-weights 1) (fx= staged-weights 2))
       (<= (kmajor-double-buffer-sram-bytes bm staged-weights) (max 0 max-sram-bytes))))

;; Narrow-batch `B = 3..16` admission for `Q4_0` K-major prefetched Linear & GLU MMA.
(def (kmajor-q40-narrow-batch-admissible?
       (B : :fixnum) (H : :fixnum) (N : :fixnum)) => :boolean
  (and (fx>= B 3) (fx<= B 16)
       (fx>= H 64) (fx= (modulo H 64) 0)
       (fx>= N 32)))

;; Super-Wave `B <= 32` coalesced MoE admission (`B * K <= 256`, 32-bit masks, `ym-tmp-bytes`).
(def (superwave-coalesced-moe-admissible?
       (coal-ready? : :boolean)
       (B : :fixnum) (H : :fixnum) (K : :fixnum) (ym-tmp-bytes : :integer)) => :boolean
  (and coal-ready?
       (fx>= B 2) (fx<= B 32)
       (fx> K 0)
       (<= (* B K) 256)
       (>= ym-tmp-bytes (* B K (max 0 H) 4))))

;; Strictly monotone saturating union-cap percentage across `B in 2..32`:
;; preserves `B <= 16` identically and saturates smoothly at `<= 500%` on `B = 17..32`.
(def (superwave-saturating-union-cap-pct
       (B : :fixnum) (cert-rank : :fixnum)
       (live-h-valid? : :boolean) (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (let ((b  (max 0 B))
        (rk (max 0 cert-rank))
        (lh (max 0 live-h-mbits))
        (bp (max 0 base-pct)))
    (if (or (>= rk 2) (= bp 0) (<= b 1) (> b 32))
      0
      (let* ((tier (cond
                     ((and live-h-valid? (<= lh 1500)) 0)
                     ((and live-h-valid? (<= lh 2500)) 1)
                     (else 2)))
             (bfl  (cond
                     ((= b 2)   150)
                     ((<= b 4)  225)
                     ((<= b 8)  (+ 275 (* 25 tier)))
                     ((<= b 16) (+ 350 (* 25 tier)))
                     (else      (+ 425 (* 25 tier)))))
             (rbst (if (= rk 1) 25 0))
             (lim  (if (<= b 16) 450 500)))
        (:- (min lim (max bp (+ bfl rbst))) :fixnum)))))

;; Projection from saturating percentage (`0..500%`) to 8-bit GPU coalescer `u_cap` (`<= min(E, 255)`).
(def (superwave-speculative-union-cap
       (res-full? : :boolean) (fl-spec-q16 : :fixnum)
       (B : :fixnum) (K : :fixnum) (E : :fixnum) (cap-pct : :fixnum)) => :fixnum
  (let ((fl (max 0 fl-spec-q16))
        (b  (max 0 B))
        (k  (max 0 K))
        (e  (max 0 E))
        (cp (max 0 cap-pct)))
    (if (or (not res-full?) (>= fl 65536) (< b 2) (> b 32) (= k 0) (= cp 0))
      0
      (let* ((eff-pct (max 100 (min 500 cp)))
             (raw-cap (quotient (+ (* k eff-pct) 99) 100))
             (min-cap (+ k (if (>= k 4) 2 1)))
             (bounded (max min-cap raw-cap))
             (lim-e   (if (> e 0) (min bounded e) bounded)))
        (:- (min 255 lim-e) :fixnum)))))

;; Exact upper bound on `hot_meta` 16-row chunks across all active experts (`<= 56 <= 64`).
(def (superwave-max-hot-chunks-upper (u-cap : :fixnum) (bk-prod : :fixnum)) => :fixnum
  (:- (+ (max 0 u-cap) (quotient (max 0 bk-prod) 16)) :fixnum))

;; Legacy over-dispersed marginal-clamped Fréchet step (milliprobability `0..1000`).
(def (legacy-frechet-step-milli
       (pi-prev-m : :fixnum) (p0-m : :fixnum) (emp-p-m : :fixnum)) => :fixnum
  (let* ((pp  (min 1000 (max 0 pi-prev-m)))
         (p0  (min 1000 (max 0 p0-m)))
         (ep0 (max 0 emp-p-m))
         (ind (quotient (* pp p0) 1000)))
    (if (= ep0 0)
      (:- ind :fixnum)
      (let* ((ep  (max 250 (min 920 ep0)))
             (cnd (min (quotient (* pp ep) 1000) p0)))
        (:- (min pp (max ind cnd)) :fixnum)))))

;; Margin-aware conditional diffusion survival step (`0..1000`):
;; on `depth >= 2` resident zero-miss regimes, separates clear greedy margin
;; (`p0 >= 120` and `p0 >= 2 * p1`) from bimodal slots (`p0 < 2 * p1`).
(def (conditional-diffusion-step-milli
       (pi-prev-m : :fixnum) (p0-m : :fixnum) (p1-m : :fixnum)
       (emp-p-m : :fixnum) (depth : :fixnum) (res-zm? : :boolean)) => :fixnum
  (let* ((pp  (min 1000 (max 0 pi-prev-m)))
         (p0  (min 1000 (max 0 p0-m)))
         (p1  (min 1000 (max 0 p1-m)))
         (ep0 (max 0 emp-p-m))
         (dep (max 0 depth)))
    (if (or (not res-zm?) (= ep0 0) (<= dep 1))
      (legacy-frechet-step-milli pp p0 ep0)
      (let* ((ep (max 250 (min 920 ep0)))
             (clear-margin? (and (>= p0 120) (>= p0 (* 2 p1)))))
        (if (and clear-margin? (> ep p0))
          (let ((blend-p (min ep (max p0 (quotient (+ (* 2 ep) p0) 3)))))
            (:- (min pp (quotient (* pp blend-p) 1000)) :fixnum))
          (legacy-frechet-step-milli pp p0 ep0))))))

;; Flat-tile sunk-cost quantum promotion across `BM=8` and `B=16` on resident zero-miss
;; regimes when marginal verify overhead is `<= 6%` and renewal reward strictly improves.
(def (sunk-cost-flat-tile-fill-width
       (res-zm? : :boolean)
       (best-k : :fixnum) (added : :fixnum)
       (tau-base-m : :fixnum) (tau-ceil-m : :fixnum)
       (el-base-m : :fixnum) (el-ceil-m : :fixnum) (c-obs-m : :fixnum)) => :fixnum
  (let ((bk (max 0 best-k))
        (ad (max 0 added))
        (tb (max 0 tau-base-m))
        (tc (max 0 tau-ceil-m))
        (eb (max 0 el-base-m))
        (ec (max 0 el-ceil-m))
        (co (max 0 c-obs-m)))
    (if (or (not res-zm?) (< bk 3) (<= ad bk))
      (:- bk :fixnum)
      (let ((q-ceil (cond
                      ((and (< bk 8) (>= ad 8))   8)
                      ((and (< bk 16) (>= ad 16)) 16)
                      (else bk))))
        (if (and (> q-ceil bk)
                 (> tb 0) (> tc 0)
                 (<= (* tc 1000) (* tb 1060))
                 (> (* ec (+ tb co)) (* eb (+ tc co))))
          (:- q-ceil :fixnum)
          (:- bk :fixnum))))))

;; Bellman ROI gate for a 2nd prefix-conditioned dual-block DFlash pass:
;; `0 = single-pass`, `1 = subtree-fork`, `2 = cascade-extend`. Fail-closed on Over-RAM.
(def (dual-block-pass-mode
       (res-zm? : :boolean)
       (added : :fixnum) (fork-depth : :fixnum)
       (p1-fork-m : :fixnum) (p2-fork-m : :fixnum) (tip-surv-m : :fixnum)
       (emp-p-m : :fixnum) (t-df-m : :fixnum) (t-ver-m : :fixnum)
       (max-verify-cap : :fixnum) (tau16-m : :fixnum) (tau32-m : :fixnum)) => :fixnum
  (let ((ad  (max 0 added))
        (fd  (max 0 fork-depth))
        (p1f (max 0 p1-fork-m))
        (p2f (max 0 p2-fork-m))
        (ts  (max 0 tip-surv-m))
        (ep  (max 0 emp-p-m))
        (tdf (max 0 t-df-m))
        (tv  (max 0 t-ver-m))
        (mc  (max 0 max-verify-cap))
        (t16 (max 0 tau16-m))
        (t32 (max 0 tau32-m)))
    (if (or (not res-zm?) (= tv 0) (= tdf 0))
      0
      (let* ((ep-c      (min 920 ep))
             (denom     (- 1000 ep-c))
             (base-toks (+ 1000 (quotient (* ep-c 1000) denom)))
             (cascade-ok?
               (and (>= mc 24) (>= ad 14) (>= ep 780) (>= ts 250)
                    (> t16 0) (>= t32 t16)
                    (let ((extra (min 15000 (quotient (* ts 1000) denom))))
                      (>= (* (+ base-toks extra) (+ t16 tdf) 100)
                          (* base-toks (+ t32 (* 2 tdf)) 108))))))
        (if cascade-ok?
          2
          (let ((fork-ok?
                  (and (>= fd 1) (<= fd 5) (>= p2f 180) (<= p1f 750) (>= ep 500)
                       (let ((fgain (min 7000 (quotient (* p2f 1000) denom))))
                         (>= (* (+ base-toks fgain) (+ tv tdf) 100)
                             (* base-toks (+ tv (* 2 tdf)) 108))))))
            (if fork-ok? 1 0)))))))

;; Unified `B <= 32` hybrid tree cap fusing `DFlash` (`<= 16`) with zero-GPU
;; auxiliary continuations while keeping Over-RAM strictly capped at `<= 4`.
(def (superwave-hybrid-tree-cap
       (res-zm? : :boolean) (sw-ready? : :boolean)
       (df-n : :fixnum) (aux-len : :fixnum) (room : :fixnum)) => :fixnum
  (let ((dn (max 0 df-n))
        (al (max 0 aux-len))
        (rm (max 0 room)))
    (cond
      ((<= rm 1) 1)
      ((not res-zm?)
       (:- (min rm (min 4 (max dn (if (> al 0) (+ 1 al) 1)))) :fixnum))
      ((and sw-ready? (> al 0) (>= dn 2))
       (:- (min rm (min 32 (+ dn al))) :fixnum))
      (else
       (:- (min rm (min 16 (max dn (if (> al 0) (+ 1 al) 1)))) :fixnum)))))

;; Occupancy-aware router AMX admission (`routerProjAmxOccupancyAdmissible`):
;; avoids 4-TG GPU core starvation on narrow `B <= 16, E < 512`, strictly dyadic-class invariant.
(def (router-proj-amx-occupancy-admissible? (B : :fixnum) (E : :fixnum) (H : :fixnum)) => :boolean
  (and (fx> H 0)
       (fx= (fxmodulo H 32) 0)
       (or (fx>= B 17)
           (and (fx>= B 5) (fx>= E 512)))))

;; Super-wave wide-verify `B = 17..32` `pk_v32` admission (`wideVerifyPk32Admissible`):
;; avoids 50% `BM = 32` MMA row waste at `B <= 16`; GLU FP32 is `0-ULP` under all certs.
(def (wide-verify-pk32-admissible?
       (is-glu? : :boolean) (req-zero-ulp? : :boolean)
       (B : :fixnum) (H : :fixnum) (N : :fixnum)) => :boolean
  (and (fx>= B 17) (fx<= B 32)
       (fx>= H 64) (fx= (fxmodulo H 64) 0)
       (fx>= N 32)
       (or is-glu? (not req-zero-ulp?))))

;; Concurrent-DAG 4-bucket compressed cold-split admission & dispatch count (`6 | 8 | 10`).
(def (compressed-cold-split-admissible?
       (emit-q2? : :boolean) (q3-mma-ready? : :boolean) (cold-psos-ready? : :boolean)
       (B : :fixnum)) => :boolean
  (and emit-q2? q3-mma-ready? cold-psos-ready? (fx>= B 2) (fx<= B 16)))

(def (compressed-cold-split-dispatch-count
       (emit-q2? : :boolean) (q3-mma-ready? : :boolean) (cold-psos-ready? : :boolean)
       (B : :fixnum)) => :fixnum
  (cond
    ((not emit-q2?) 6)
    ((compressed-cold-split-admissible? emit-q2? q3-mma-ready? cold-psos-ready? B) 10)
    (q3-mma-ready? 8)
    (else 6)))

;; Resident zero-miss multi-width sunk-cost rescue (`1 | 2 | 4`), fail-closed on Over-RAM.
(def (resident-sunk-cost-rescue-width
       (res-zm? : :boolean) (post-diff-sunk? : :boolean)
       (avail-w : :fixnum) (p1-m : :fixnum) (emp-p-m : :fixnum)
       (cal-b2-q16 : :fixnum) (tau2-m : :fixnum) (tau4-m : :fixnum) (c-obs-m : :fixnum)) => :fixnum
  (let ((aw  (max 0 avail-w))
        (p1  (max 0 p1-m))
        (epm (max 0 emp-p-m))
        (cal (max 0 cal-b2-q16))
        (t2  (max 0 tau2-m))
        (t4  (max 0 tau4-m))
        (co  (max 0 c-obs-m)))
    (if (or (not res-zm?) (not post-diff-sunk?) (< aw 2) (< p1 200) (< t2 1000))
      1
      (let* ((eff-cal (max 32768 (min 81920 cal)))
             (cal-p1  (min 1000 (quotient (* p1 eff-cal) 65536))))
        (if (>= (* (+ 1000 cal-p1) (+ 1000 co)) (* 1020 (+ t2 co)))
          2
          (if (and (>= aw 4) (>= p1 250) (>= epm 550) (>= t4 1000))
            (let* ((ep  (min 920 epm))
                   (s2  (quotient (* cal-p1 ep) 1000))
                   (s3  (quotient (* s2 ep) 1000))
                   (el4 (min 4000 (+ 1000 cal-p1 s2 s3))))
              (if (>= (* el4 (+ 1000 co)) (* 1020 (+ t4 co))) 4 1))
            1))))))
