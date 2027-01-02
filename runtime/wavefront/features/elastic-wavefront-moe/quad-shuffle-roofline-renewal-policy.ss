;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Aligned `uint32` Quad-Shuffle `Q4_0` Hot-MoE Roofline Saturation,
;;; Single-Barrier FP32 Hot-MoE Upgrade, Hyper-Calm Shannon Union/Shortlist
;;; Contraction, & Scale-Invariant Exact Geometric Renewal-Reward Super-Wave Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/quad-shuffle-roofline-renewal-policy.ss`).
;;; Bound 1-to-1 with `QuadShuffleRooflineAndRenewalVelocityLaw.lean`
;;; (backed by `DeterministicEngineering.Discipline.CodeDiscipline` &
;;; `AbiAndIsaExtractors` + transitive `LeanPoo`), SSOT `LeanPoo.Quint.Emit`,
;;; CBMC C11 (`quad-shuffle-roofline-renewal-c11`), and the zero-JSON C-ABI oracle.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./hardware-roofline-shannon-policy.ss"
        "./register-direct-roofline-shannon-policy.ss")

(export
  QuadShuffleRooflineRenewalPolicy.
  q40-quad-shuffle-loads-per-row
  q40-quad-shuffle-admissible?
  hot-moe-fp32-single-barrier-admissible?
  shannon-hyper-calm-union-cap-pct
  shannon-hyper-calm-frspec-k
  shannon-geometric-expected-accepted-milli
  shannon-renewal-superwave-block
  shannon-renewal-velocity-toks-x10)

(.def (QuadShuffleRooflineRenewalPolicy. self [RegisterDirectRooflineShannonPolicy.])
  feature-name:                    'quad-shuffle-roofline-renewal-velocity-policy
  implementation-name:             'aligned-u32-quad-shuffle-q40-hyper-calm-and-scale-invariant-renewal
  quad-shuffle-u32-loads-per-row:  9
  legacy-u16-loads-per-row:        24
  hyper-calm-h-max-mbits:          350
  hyper-calm-ucap-emp-p-min:       820
  hyper-calm-frspec-emp-p-min:     850
  renewal-promote-hyst-pct:        103)

(force-object QuadShuffleRooflineRenewalPolicy.)

;; Exact per-row global memory load instruction count for a `36 B` `K = 64` `Q4_0` pair:
;; `9` aligned `uint32` quad loads (`4 + 4 + 1` via warp-shuffle) vs `24` legacy `ushort` loads.
(def (q40-quad-shuffle-loads-per-row (is-quad? : :boolean)) => :fixnum
  (if is-quad? 9 24))

;; Admission predicate for `0 B`-extra-SRAM aligned `uint32` quad-load + warp-shuffle `Q4_0`
;; Hot-MoE loader: strictly requires `Q4_0` (`dtype-id = 2`), `K >= 64` multiple of `64`,
;; `4`-byte aligned base address (`addr-align-mod4 = 0`), and `v16` hot-MoE kernel family.
(def (q40-quad-shuffle-admissible?
       (dtype-id : :fixnum) (K : :fixnum)
       (addr-align-mod4 : :fixnum) (is-v16-hot? : :boolean)) => :boolean
  (let ((dt (max 0 dtype-id))
        (k  (max 0 K))
        (am (max 0 addr-align-mod4)))
    (and is-v16-hot?
         (= dt 2)
         (>= k 64) (= (modulo k 64) 0)
         (= (modulo am 4) 0))))

;; Admission predicate routing `ZeroUlpExact` & `ArgmaxInvariant` `B in [5..16]` `Q4_0`
;; Hot-MoE onto 1-barrier double-buffered `sA` `v16_f32` kernels (`88 -> 45` barriers/layer,
;; `0-ULP` FP32 accumulation, `0 B` extra SRAM).
(def (hot-moe-fp32-single-barrier-admissible?
       (dtype-id : :fixnum) (B : :fixnum) (H : :fixnum) (ff-e : :fixnum)) => :boolean
  (let ((dt (max 0 dtype-id))
        (b  (max 0 B))
        (h  (max 0 H))
        (fe (max 0 ff-e)))
    (and (= dt 2)
         (>= b 5) (<= b 16)
         (>= h 64) (= (modulo h 64) 0)
         (>= fe 64) (= (modulo fe 64) 0))))

;; Hyper-calm Shannon speculative MoE union-cap percentage (`0..500%`):
;; Row `0` retains `100%` exact `Q4_0`; strictly tightens `B=8 -> 125%` (`10` experts)
;; and `B=16 -> 150%` (`12` experts) iff resident zero-miss `BoundedKl` with
;; `liveH <= 350` mbits & `empP >= 820`, strictly fail-closed on `ZeroUlpExact`,
;; `ArgmaxInvariant`, `Over-RAM`, elevated entropy, or lower acceptance.
(def (shannon-hyper-calm-union-cap-pct
       (B : :fixnum) (cert-rank : :fixnum)
       (res-zm? : :boolean) (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum) (emp-p-milli : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (let ((b  (max 0 B))
        (rk (max 0 cert-rank))
        (lh (max 0 live-h-mbits))
        (ep (max 0 emp-p-milli))
        (bp (max 0 base-pct)))
    (if (or (>= rk 2) (= bp 0) (<= b 1) (> b 32))
      0
      (let ((ul (shannon-ultra-low-entropy-union-cap-pct b rk res-zm? live-h-valid? lh ep bp)))
        (if (and res-zm? (= rk 0) live-h-valid? (<= lh 350) (>= ep 820))
          (let ((hc (cond
                      ((= b 2)   125)
                      ((<= b 4)  125)
                      ((<= b 8)  125)
                      ((<= b 16) 150)
                      (else      225))))
            (:- (min ul hc) :fixnum))
          ul)))))

;; Hyper-calm Shannon `FR-Spec` frequency-sorted shortlist prefix (`0 B` repack):
;; extends `shannon-adaptive-frspec-k` (`65K -> 32K -> 16K`) down to `8192` strictly
;; under `BoundedKl` (`certRank = 0`), zero OOV (`recentOov = 0`), `liveH <= 350` mbits,
;; and `empP >= 850`; strictly fail-closed on `ZeroUlpExact`, `ArgmaxInvariant`, or any OOV.
(def (shannon-hyper-calm-frspec-k
       (cert-rank : :fixnum) (live-h-mbits : :fixnum)
       (emp-p-milli : :fixnum) (recent-oov : :fixnum)
       (base-k : :fixnum)) => :fixnum
  (let ((rk  (max 0 cert-rank))
        (lh  (max 0 live-h-mbits))
        (ep  (max 0 emp-p-milli))
        (oov (max 0 recent-oov))
        (bk  (max 0 base-k)))
    (cond
      ((or (>= rk 2) (> oov 0) (<= bk 8192))
       (:- bk :fixnum))
      ((and (= rk 0) (<= lh 350) (>= ep 850))
       (:- (min bk 8192) :fixnum))
      (else
       (shannon-adaptive-frspec-k rk lh ep oov bk)))))

;; Exact integer finite geometric expected accepted tokens per wave (`milli`, `0..32000`):
;; `E[N(W, p)] = sum_{k=0}^{W-1} p^k` via exact integer truncation recurrence
;; (`term_0 = 1000`, `term_{k+1} = (term_k * p) / 1000`), clamping `W <= 32` and `p <= 1000`.
(def (shannon-geometric-expected-accepted-milli
       (width : :fixnum) (emp-p-milli : :fixnum)) => :fixnum
  (let ((w (min 32 (max 0 width)))
        (p (min 1000 (max 0 emp-p-milli))))
    (if (= w 0)
      0
      (let lp ((rem (- w 1)) (term 1000) (acc 1000))
        (if (<= rem 0)
          (:- acc :fixnum)
          (let ((nxt (quotient (* term p) 1000)))
            (lp (- rem 1) nxt (+ acc nxt))))))))

;; Scale-invariant renewal-reward super-wave width governor (`blk = 8 <-> 16`, Over-RAM `<= 4`):
;; Eliminates hardcoded `tau16 <= 1950` ceilings by comparing exact expected throughput ratios:
;;   - Promote `16`: `E[N(16, p)] * (t8 + cd8) * 100 >= E[N(8, p)] * (t16 + cd16) * 103`
;;     (`>= 3%` hysteresis margin) with `res-zm? && max-blk >= 16 && emp-p >= 780`.
;;   - Self-healing demote `16 -> 8`: whenever `E[N(16, p)] * (t8 + cd8) <= E[N(8, p)] * (t16 + cd16)`.
;;   - Strictly invariant under uniform rescaling `(t8, t16, cd8, cd16) -> c * (t8, t16, cd8, cd16)`.
(def (shannon-renewal-superwave-block
       (res-zm? : :boolean)
       (cur-blk : :fixnum) (max-blk : :fixnum)
       (emp-p-milli : :fixnum)
       (tau-b8-milli : :fixnum) (tau-b16-milli : :fixnum)
       (cd-b8-milli : :fixnum) (cd-b16-milli : :fixnum)) => :fixnum
  (let* ((cb     (max 0 cur-blk))
         (mb     (max 0 max-blk))
         (ep     (min 1000 (max 0 emp-p-milli)))
         (t8     (max 0 tau-b8-milli))
         (t16    (max 0 tau-b16-milli))
         (c8     (+ t8 (max 0 cd-b8-milli)))
         (c16    (+ t16 (max 0 cd-b16-milli)))
         (capped (min cb mb))
         (en8    (shannon-geometric-expected-accepted-milli 8 ep))
         (en16   (shannon-geometric-expected-accepted-milli 16 ep)))
    (cond
      ((not res-zm?)
       (:- (min capped 4) :fixnum))
      ((and (>= mb 16) (>= ep 780) (> t8 0) (> t16 0) (> c8 0) (> c16 0)
            (>= (* en16 c8 100) (* en8 c16 103)))
       16)
      ((and (>= mb 8) (> capped 8) (> t8 0) (> t16 0) (> c8 0) (> c16 0)
            (<= (* en16 c8) (* en8 c16)))
       8)
      ((and (>= mb 8) (> capped 8) (< ep 780))
       8)
      ((and (>= mb 8) (< capped 8) (>= ep 400))
       8)
      (else
       (:- capped :fixnum)))))

;; Exact combined Roofline -> Shannon renewal velocity (`tok/s * 10`) from wave width,
;; geometric acceptance probability `emp-p-milli`, and wave duration `wave-ms-x10`.
(def (shannon-renewal-velocity-toks-x10
       (width : :fixnum) (emp-p-milli : :fixnum) (wave-ms-x10 : :fixnum)) => :fixnum
  (roofline-to-shannon-effective-toks-x10
    (shannon-geometric-expected-accepted-milli width emp-p-milli)
    wave-ms-x10))
