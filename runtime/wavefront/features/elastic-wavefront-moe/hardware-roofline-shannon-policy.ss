;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware Bandwidth Ceiling Saturation, Certificate-Gated Dual-Rate AMX,
;;; & Shannon Adaptive Shortlist / Union-Cap Breakthrough Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/hardware-roofline-shannon-policy.ss`).
;;; Bound 1-to-1 with `HardwareRooflineAndShannonBreakthroughLaw.lean`,
;;; `LeanPoo.Quint.Emit` SSOT model, CBMC C11 (`hardware-roofline-shannon-c11`),
;;; and the zero-JSON Lean-Scheme C-ABI differential equivalence oracle.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./superwave-roofline-policy.ss")

(export
  HardwareRooflineShannonPolicy.
  q4gpu-arena-effective-min-batch
  wks-multi3-sram-bytes
  wks-glu-sram-bytes
  wks-kernel-admissible?
  fp16-amx-speculative-admissible?
  shannon-entropy-mbits-from-probs
  shannon-adaptive-frspec-k
  shannon-roofline-union-cap-pct
  shannon-superwave-promote-block-size)

(.def (HardwareRooflineShannonPolicy. self [SingleStreamSuperwaveRooflinePolicy.])
  feature-name:                    'hardware-roofline-shannon-breakthrough-policy
  implementation-name:             'wks-zero-barrier-dualrate-amx-and-shannon-frspec-union
  q4gpu-moe-min-batch:             3
  wks-multi3-sram-bytes:           5888
  wks-glu-sram-bytes:              11776
  fp16-amx-zero-ulp-fail-closed?:  #t
  shannon-frspec-oov-fail-closed?: #t)

(force-object HardwareRooflineShannonPolicy.)

;; Effective minimum batch for pre-swizzled `Q4_0_GPU` weight arena dispatch:
;; preserves `122 GB/s` zero-barrier `zshift` GEMV at `B = 1..2` on MoE graphs (`3`),
;; `2` on dense recurrent graphs, and `1` on pure dense graphs.
(def (q4gpu-arena-effective-min-batch
       (has-recurrent? : :boolean) (has-moe? : :boolean)) => :fixnum
  (cond
    (has-moe?       3)
    (has-recurrent? 2)
    (else           1)))

;; Shared-memory footprint (bytes) of warp-autonomous K-split `Q4_0_GPU` `Multi3` (`128t`).
(def (wks-multi3-sram-bytes (bm : :fixnum)) => :fixnum
  (let ((b (max 0 bm)))
    (:- (+ (* 4 b 20 2) (* 4 576 2)) :fixnum)))

;; Shared-memory footprint (bytes) of warp-autonomous K-split `Q4_0_GPU` Dual-Stream GLU (`256t`).
(def (wks-glu-sram-bytes (bm : :fixnum)) => :fixnum
  (let ((b (max 0 bm)))
    (:- (+ (* 8 b 20 2) (* 8 576 2)) :fixnum)))

;; Occupancy firewall gate enforcing `BM = 8` and strict `<= max-sram-bytes` (`<= 12,288 B`).
(def (wks-kernel-admissible?
       (is-glu? : :boolean) (bm : :fixnum) (max-sram-bytes : :fixnum)) => :boolean
  (and (fx= bm 8)
       (<= (if is-glu? (wks-glu-sram-bytes bm) (wks-multi3-sram-bytes bm))
           (max 0 max-sram-bytes))))

;; Certificate-gated FP16-accumulator AMX admission (`6.8 TFLOPS`):
;; strictly confined to speculative body projections (`not is-lmhead?`, `B >= 5`)
;; under `BoundedKl` (`cert-rank == 0`).
(def (fp16-amx-speculative-admissible?
       (cert-rank : :fixnum) (B : :fixnum) (is-lmhead? : :boolean)) => :boolean
  (and (fx= cert-rank 0)
       (fx>= B 5)
       (not is-lmhead?)))

;; Monotone integer Shannon entropy estimator (millibits, `0..4000`) from live top-2
;; draft probabilities `(p1-milli, p2-milli)` (`0..1000`).
(def (shannon-entropy-mbits-from-probs
       (p1-milli : :fixnum) (p2-milli : :fixnum)) => :fixnum
  (let* ((p1    (min 1000 (max 0 p1-milli)))
         (p2    (min (- 1000 p1) (max 0 p2-milli)))
         (baseH (cond
                  ((>= p1 950) 250)
                  ((>= p1 880) 600)
                  ((>= p1 800) 950)
                  ((>= p1 700) 1200)
                  ((>= p1 580) 1650)
                  ((>= p1 450) 2250)
                  (else        3200)))
         (boost (if (and (<= p1 750) (>= p2 180)) 450 0)))
    (:- (min 4000 (+ baseH boost)) :fixnum)))

;; Shannon-guided adaptive `FR-Spec` frequency-sorted shortlist prefix (`0 B` repack):
;; fail-closed to full `base-k` on `ZeroUlpExact` (`cert-rank >= 2`) or any OOV (`recent-oov > 0`).
(def (shannon-adaptive-frspec-k
       (cert-rank : :fixnum) (live-h-mbits : :fixnum)
       (emp-p-milli : :fixnum) (recent-oov : :fixnum)
       (base-k : :fixnum)) => :fixnum
  (let ((rk  (max 0 cert-rank))
        (lh  (max 0 live-h-mbits))
        (ep  (max 0 emp-p-milli))
        (oov (max 0 recent-oov))
        (bk  (max 0 base-k)))
    (cond
      ((or (>= rk 2) (> oov 0) (<= bk 16384))
       (:- bk :fixnum))
      ((and (= rk 0) (<= lh 1200) (>= ep 650))
       (:- (min bk 16384) :fixnum))
      ((and (= rk 0) (<= lh 2000) (>= ep 450))
       (:- (min bk 32768) :fixnum))
      (else
       (:- bk :fixnum)))))

;; Shannon-tight speculative MoE union-cap percentage (`0..500%`):
;; preserves `100%` Row-0 exactness and `ZeroUlpExact = 0`; tightens speculative
;; union floor on verified low-entropy `BoundedKl` (`H <= 1200` mbits).
(def (shannon-roofline-union-cap-pct
       (B : :fixnum) (cert-rank : :fixnum)
       (live-h-valid? : :boolean) (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (let ((b  (max 0 B))
        (rk (max 0 cert-rank))
        (lh (max 0 live-h-mbits))
        (bp (max 0 base-pct)))
    (if (or (>= rk 2) (= bp 0) (<= b 1) (> b 32))
      0
      (let ((sw (superwave-saturating-union-cap-pct b rk live-h-valid? lh bp)))
        (if (and (= rk 0) live-h-valid? (<= lh 1200))
          (let* ((tf  (cond
                        ((= b 2)   150)
                        ((<= b 4)  175)
                        ((<= b 8)  200)
                        ((<= b 16) 275)
                        (else      350)))
                 (lim (if (<= b 16) 450 500)))
            (:- (min lim (min (max bp tf) sw)) :fixnum))
          sw)))))

;; Renewal-reward `blk = 8 <-> 16` super-wave promotion & self-healing demotion policy
;; (Over-RAM fail-closed `<= 4`).
(def (shannon-superwave-promote-block-size
       (res-zm? : :boolean)
       (cur-blk : :fixnum) (max-blk : :fixnum)
       (emp-p-milli : :fixnum) (tau-b8-milli : :fixnum) (tau-b16-milli : :fixnum)) => :fixnum
  (let* ((cb     (max 0 cur-blk))
         (mb     (max 0 max-blk))
         (ep     (max 0 emp-p-milli))
         (t8     (max 0 tau-b8-milli))
         (t16    (max 0 tau-b16-milli))
         (capped (min cb mb)))
    (cond
      ((not res-zm?)
       (:- (min capped 4) :fixnum))
      ((and (>= mb 16) (>= ep 800) (> t8 0) (> t16 0)
            (<= t16 1950) (<= (* 100 t16) (* 120 t8)))
       16)
      ((and (>= mb 8) (> capped 8) (> t16 0))
       8)
      ((and (>= mb 8) (< capped 8) (>= ep 400))
       8)
      (else
       (:- capped :fixnum)))))
