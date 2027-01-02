;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; First-Principles Tile Cost Model, Admissibility Gates & Calibration
;;; (`kernel/tile-schedule/tile-dispatch-cost-model.ss`).
;;;
;;; Pure algebraic cost model extracted from `tile-dispatch-solver.ss`:
;;;   - Calibration record (`tile-solver-calibration`), profile physics snapshot,
;;;     and hard formal admissibility gate (`tile-descriptor-admissible?`);
;;;   - Lean-bound penalty & reread laws (`ST-1`, `ZB-1`, `SQ-3`, `QK-2`, `SL-3`);
;;;   - Smooth Compute/Memory overlap + Little's Law SRAM occupancy predictor
;;;     (`tile-descriptor-predict-us`).

(import (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/s-tile-lang/interface)

(export
  %cdiv
  %dyadic-batch-class
  (struct-out tile-solver-calibration)
  tile-solver-calibration-valid?
  +default-tile-solver-calibration+
  (struct-out profile-physics-snapshot)
  snapshot-profile-physics
  tile-descriptor-admissible?
  tile-solver-lmhead-q6k-spill-penalty
  tile-solver-underoccupancy-penalty
  tile-solver-lmhead-tg-overhead-penalty
  tile-solver-paired-k-divisible?
  tile-solver-q4k-superblock-reread-factor
  tile-solver-narrow-bn16-tg-penalty
  tile-solver-q4k-bk128-bn32-sram-bytes
  tile-solver-q4k-bk128-bn32-admissible?
  tile-solver-mma-epilogue-factor
  tile-solver-zshift-coal-factor
  tile-solver-sram-occupancy-penalty
  tile-descriptor-predict-us)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (unless (and (fx> a 0) (fx> b 0))
    (error "%cdiv: expected positive fixnums" a b))
  (fxquotient (fx+ a (fx- b 1)) b))

;; 1. Solver Calibration & First-Principles Admissibility + Overlap Model
(defstruct tile-solver-calibration
  ((coalesced-narrow-factor : :flonum)
   (zero-shift-factor       : :flonum)
   (fp32-epilogue-factor    : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tile-solver-calibration)

(def (tile-solver-calibration-valid? cal) => :boolean
  (if (and (tile-solver-calibration? cal)
           (let ((cn (tile-solver-calibration-coalesced-narrow-factor cal))
                 (zs (tile-solver-calibration-zero-shift-factor cal))
                 (fe (tile-solver-calibration-fp32-epilogue-factor cal)))
             (and (flonum? cn) (finite? cn) (fl> cn 0.0)
                  (flonum? zs) (finite? zs) (fl> zs 0.0)
                  (flonum? fe) (finite? fe) (fl> fe 0.0))))
    #t
    #f))

(def +default-tile-solver-calibration+
  (make-tile-solver-calibration 0.88 0.78 1.03))

;; Hard formal admissibility gate:
;;   1. Exact symbolic `(op-kind, weight-dtype)` match
;;   2. Batch coverage (`min-batch <= B <= max-batch`)
;;   3. Half-staging capability match
;;   4. SRAM capacity guard (`sram-bytes <= profile.core-sram-bytes`)
;;   5. Register-file zero-spill guard (`live-mma-accumulators <= profile.max-live-mma-tiles`)
;;   6. Multi-layer 0-ULP FP32 accumulator custody guard (exempting single terminal `lm-head`)
(def (%dyadic-batch-class (batch : :fixnum)) => :fixnum
  (cond
    ((fx<= batch 1)  1)
    ((fx<= batch 2)  2)
    ((fx<= batch 4)  4)
    ((fx<= batch 8)  8)
    ((fx<= batch 16) 16)
    ((fx<= batch 32) 32)
    (else            64)))

(defstruct profile-physics-snapshot
  ((mem-rate-gbps   : :flonum)
   (cache-rate-gbps : :flonum)
   (mma-tf          : :flonum)
   (simd-tf         : :flonum)
   (stage-us        : :flonum)
   (ov-res          : :flonum)
   (core-sram-bytes : :fixnum)
   (max-live-tiles  : :fixnum)
   (cus             : :fixnum)
   (min-tgs         : :fixnum)
   (fp16-2x?        : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#profile-physics-snapshot)

(def (tile-descriptor-admissible? (desc : tile-kernel-descriptor) profile
                                  (op-kind : :symbol) (dtype : :symbol) (B : :fixnum)
                                  (sxhalf? : :boolean) (require-0ulp-body? : :boolean))
  => :boolean
  (let ((core-sram  (if (profile-physics-snapshot? profile)
                      (profile-physics-snapshot-core-sram-bytes profile)
                      (.@ profile core-sram-bytes)))
        (max-live   (if (profile-physics-snapshot? profile)
                      (profile-physics-snapshot-max-live-tiles profile)
                      (.@ profile max-live-mma-tiles))))
    (if (and (fx> B 0)
             (fx> core-sram 0)
             (fx> max-live 0)
             (eq? (tile-kernel-descriptor-op-kind desc) op-kind)
             (eq? (tile-kernel-descriptor-weight-dtype desc) dtype)
             (fx>= B (tile-kernel-descriptor-min-batch desc))
             (fx<= B (tile-kernel-descriptor-max-batch desc))
             (or sxhalf? (not (tile-kernel-descriptor-requires-half-staging? desc)))
             (fx<= (tile-kernel-descriptor-sram-bytes desc) core-sram)
             (fx<= (tile-kernel-descriptor-live-mma-accumulators desc) max-live)
             (or (not (and (eq? op-kind 'lm-head) (eq? dtype 'q4_0) (fx<= B 16)))
                 (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp32-zero-ulp))
             (or (not (and (eq? op-kind 'lm-head) (eq? dtype 'q6_k) (fx<= B 4)))
                 (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp32-zero-ulp))
             (or (not require-0ulp-body?)
                 (eq? op-kind 'lm-head)
                 (eq? (tile-kernel-descriptor-accumulator-precision desc) 'fp32-zero-ulp)))
      #t
      #f)))

;; Extract an immutable physics snapshot ONCE per solve cache miss (zero POO lookups in inner loop).
(def (snapshot-profile-physics profile) => profile-physics-snapshot
  (if (profile-physics-snapshot? profile)
    profile
    (let* ((max-live (:- (.@ profile max-live-mma-tiles) :fixnum))
           (bw-gbps  (exact->inexact (max 1 (.@ profile bandwidth-gbps))))
           (l2-gbps  (exact->inexact (max 1 (.@ profile l2-bandwidth-gbps))))
           (mma-tf   (* 0.1 (exact->inexact (max 1 (.@ profile mma-tflops-x10)))))
           (simd-tf  (* 0.1 (exact->inexact (max 1 (.@ profile simd-tflops-x10)))))
           (stage-us (exact->inexact (max 0 (.@ profile mma-stage-overhead-us))))
           (ov-pct   (max 0 (min 100 (.@ profile mem-compute-overlap-pct))))
           (ov-res   (* 0.01 (exact->inexact (- 100 ov-pct))))
           (core-sr  (max 1024 (.@ profile core-sram-bytes)))
           (cus      (max 1 (.@ profile compute-units)))
           (min-tgs  (max 1 (.@ profile min-tgs-per-core)))
           (fp16-2x? (.@ profile fp16-mma-2x?)))
      (make-profile-physics-snapshot
        bw-gbps l2-gbps mma-tf simd-tf stage-us ov-res
        (:- core-sr :fixnum) max-live (:- cus :fixnum) (:- min-tgs :fixnum)
        (and fp16-2x? #t)))))

;; Pure Lean-bound unaligned 210B K-quant non-matrix spill penalty (`ST-1` +
;; `Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean` Section 2):
;; prevents bandwidth-only Syntactic Roofline from under-predicting scalar hoisted
;; `Q6_K` `zshift` LM-Head (`bm>=4`) & Linear (`bm>=2`) while keeping fast 0-ULP
;; `register-specialized-gemv` (`spec_q6_k_m4`) unpenalized.
(def (tile-solver-lmhead-q6k-spill-penalty
       (uses-matrix? : :boolean)
       (op-kind : :symbol)
       (dtype : :symbol)
       (bm : :fixnum)
       (is-zshift? : :boolean := #t)) => :flonum
  (if (and (not uses-matrix?)
           (eq? dtype 'q6_k)
           (or (and (eq? op-kind 'lm-head) is-zshift? (fx>= bm 4))
               (and (eq? op-kind 'linear)  (fx>= bm 2))))
    2.20
    1.0))

;; Pure Lean-bound profile-parameterized under-occupancy penalty (`ZB-1`,
;; `underOccupancyPenaltyPct` in `ZeroBarrierDenseWaveAndKmslSealLaw.lean`).
(def (tile-solver-underoccupancy-penalty
       (N : :fixnum) (bn : :fixnum) (cus : :fixnum) (min-tgs : :fixnum)) => :flonum
  (if (or (fx<= N 0) (fx<= bn 0) (fx<= cus 0) (fx<= min-tgs 0))
    1.0
    (let* ((grid-tgs   (%cdiv N bn))
           (target-tgs (fx* cus min-tgs)))
      (if (fx>= grid-tgs target-tgs)
        1.0
        (let ((pct (fxmin 300 (fxquotient (fx+ (fx* target-tgs 100) (fx- grid-tgs 1)) grid-tgs))))
          (* 0.01 (exact->inexact pct)))))))

;; Pure Lean-bound profile-parameterized wide-vocab `LM-Head` reduction grid law (`SQ-3`):
;; exempts `256t` `BK=128` split-K K-major tiles (`split-k-kmajor? = #t`), whose 8-warp
;; K-major density matches `BN=64` on wide vocabularies.
(def (tile-solver-lmhead-tg-overhead-penalty
       (op-kind : :symbol) (N : :fixnum) (bn : :fixnum) (cus : :fixnum)
       (split-k-kmajor? : :boolean := #f)) => :flonum
  (if (or (not (eq? op-kind 'lm-head)) split-k-kmajor?
          (fx<= N 0) (fx<= bn 0) (fx<= cus 0) (fx>= bn 64))
    1.0
    (if (fx> (%cdiv N bn) (fx* 32 cus))
      1.15
      1.0)))

;; Pure Lean-bound exact Paired-K `K % bk == 0` divisibility guard (`QK-2`).
(def (tile-solver-paired-k-divisible?
       (is-paired-k? : :boolean) (K : :fixnum) (bk : :fixnum)) => :boolean
  (if (not is-paired-k?)
    #t
    (and (fx> bk 0) (fx= (fxmodulo K bk) 0))))

;; Pure Lean-bound physical `Q4_K` superblock header-reread & wide-N X-reuse balance factor
;; (`QK-2` + `Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean` Section 2):
;; covers both linear (`staged-w = 1`) and dual-weight SwiGLU (`staged-w = 2`) when `K % 256 == 0`,
;; while exempting CU-saturated wide-N single-weight `BN >= 64` tiles (`N >= 3 * cus * bn` and `K < N`).
(def (tile-solver-q4k-superblock-reread-factor
       (uses-matrix? : :boolean) (dtype : :symbol) (staged-w : :fixnum)
       (bk : :fixnum) (K : :fixnum)
       (bn : :fixnum := 0) (N : :fixnum := 0) (cus : :fixnum := 0)
       (hoisted-header? : :boolean := #f)) => :flonum
  (let ((wide-n-sat? (and (fx= staged-w 1) (fx>= bn 64) (fx> cus 0)
                          (fx>= N (fx* 3 (fx* cus bn))) (fx< K N))))
    (if (and uses-matrix? (eq? dtype 'q4_k) (fx>= staged-w 1) (fx< bk 128)
             (fx= (bitwise-and K 255) 0) (not wide-n-sat?) (not hoisted-header?))
      1.12
      1.0)))

;; Pure Lean-bound narrow `BN <= 16` threadgroup-fragmentation & redundant-`sX`
;; penalty (`StageSlotClosureAndWideTileAmortizationLaw.lean` Section 2):
;; accounts for `2x` (`staged-w = 1`) and `4x` (`staged-w >= 2`) redundant activation
;; loads and TG scheduling overhead on large `N >= 1024` matrix projections while
;; keeping small-`N` (`N < 1024`) and non-matrix kernels strictly unpenalized.
(def (tile-solver-narrow-bn16-tg-penalty
       (uses-matrix? : :boolean)
       (bn : :fixnum)
       (staged-w : :fixnum)
       (N : :fixnum)) => :flonum
  (if (and uses-matrix? (fx> bn 0) (fx<= bn 16) (fx>= N 1024))
    (if (fx>= staged-w 2) 1.50 1.20)
    1.0))

;; Pure Lean-bound SRAM footprint & admissibility for single-pass `BN=32, BK=128, 4-warp`
;; `Q4_K` linear verify tiles (`10,560 B` SRAM -> `3` TGs/core, zero split-K barrier).
(def (tile-solver-q4k-bk128-bn32-sram-bytes
       (bm : :fixnum) (bn : :fixnum) (bk : :fixnum) (bank-pad : :fixnum)) => :fixnum
  (fx* 2 (fx* (fx+ bm bn) (fx+ bk bank-pad))))

(def (tile-solver-q4k-bk128-bn32-admissible?
       (bm : :fixnum) (bn : :fixnum) (bk : :fixnum) (warps : :fixnum) (K : :fixnum)) => :boolean
  (and (or (fx= bm 8) (fx= bm 16))
       (fx= bn 32) (fx= bk 128) (fx= warps 4)
       (fx> K 0) (fx= (fxmodulo K 128) 0)))

;; Pure Lean-bound Dual-Weight Fused GLU Epilogue Factor (`mmaEpilogueFactorMilli` in
;; `DyadicSplitKCausalTauAndFp32GluLaw.lean`):
;; For fused dual-weight `glu-linear` (`SiLU(gate) * up` evaluated in FP32), `Fp32ZeroUlp`
;; pays `1.0` (zero extra epilogue conversion) while `Fp16HighThroughput` pays `1.08`
;; (silicon-measured half-to-float conversion + barrier overhead); non-GLU ops keep legacy factor.
(def (tile-solver-mma-epilogue-factor
       op-kind (uses-matrix? : :boolean) (staged-w : :fixnum)
       (fp16? : :boolean) (fp32-epi-factor : :flonum)) => :flonum
  (cond
    ((not uses-matrix?) 1.0)
    ((and (eq? op-kind 'gated-linear-unit) (fx>= staged-w 2))
     (if fp16? 1.05 0.94))
    (else
     (if fp16? 1.0 fp32-epi-factor))))

;; Pure Lean-bound Dual-Weight Superblock-Staged Hoisted-GEMV Calibration (`SL-3`).
(def (tile-solver-zshift-coal-factor
       (is-zshift? : :boolean) (staged-w : :fixnum)
       (bm : :fixnum) (bk : :fixnum) (base-factor : :flonum)) => :flonum
  (cond
    ((not is-zshift?) 1.0)
    ((and (fx>= staged-w 2) (fx>= bm 4) (fx>= bk 256)) 1.65)
    (else base-factor)))

;; Pure Lean-bound Little's-Law SRAM Occupancy Factor (`sramOccupancyPenaltyMilli` in
;; `FastCoalescerWideBk128AndIndCacheCloneLaw.lean`):
;; wide `BK >= 128` dual-weight (`staged-w >= 2`) 8-warp (`warps >= 8`) memory-bound tiles
;; saturate per-CU DRAM request queues at `8` warps/CU (`min(min-warps, 8)`) with half the
;; K-loop barriers, while preserving exact occupancy scaling for all other tiles.
(def (tile-solver-sram-occupancy-penalty
       (mma? : :boolean) (staged-w : :fixnum) (bm : :fixnum) (bk : :fixnum)
       (sram : :fixnum) (warps : :fixnum) (tgs-core : :fixnum) (min-warps : :fixnum)) => :flonum
  (let* ((warps-core    (fx* tgs-core warps))
         (eff-min-warps (if (and mma? (fx>= staged-w 2) (fx>= bk 128) (fx>= warps 8))
                          (fxmin min-warps 8)
                          min-warps)))
    (cond
      ((and (fx> sram 0) (fx< warps-core eff-min-warps))
       (/ (exact->inexact eff-min-warps) (exact->inexact (fxmax 1 warps-core))))
      ((and mma? (fx= staged-w 1) (fx<= bm 16) (fx>= tgs-core 4))
       0.94)
      (else 1.0))))

;; Smooth Compute/Memory Overlap + Little's Law SRAM Occupancy + Reuse Model.
;; Every physical coefficient comes exclusively from `AcceleratorProfileContract`!
(def (tile-descriptor-predict-us (desc : tile-kernel-descriptor) profile
                                 (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                 (cal : tile-solver-calibration := +default-tile-solver-calibration+))
  => :flonum
  (unless (and (fx> B 0) (fx> N 0) (fx> K 0))
    (error "tile-descriptor-predict-us: B, N, K must be positive fixnums" B N K))
  (unless (tile-solver-calibration-valid? cal)
    (error "tile-descriptor-predict-us: invalid solver calibration" cal))
  (using ((d desc :- tile-kernel-descriptor)
          (s (snapshot-profile-physics profile) :- profile-physics-snapshot)
          (c cal :- tile-solver-calibration))
    (let* ((fam d.family) (dt d.weight-dtype) (bm d.tile-m) (bn d.tile-n) (bk d.tile-k)
           (sram d.sram-bytes) (mma? d.uses-matrix-engine?)
           (fp16? (eq? d.accumulator-precision 'fp16-high-throughput))
           (w-mult (exact->inexact (max 1 d.staged-weights)))
           (bpw (quant-dtype-bytes-per-weight dt))
           (bw-gbps s.mem-rate-gbps) (l2-gbps s.cache-rate-gbps)
           (mma-tf s.mma-tf) (simd-tf s.simd-tf) (stage-us s.stage-us) (ov-res s.ov-res)
           (core-sr s.core-sram-bytes) (cus s.cus) (min-tgs s.min-tgs) (fp16-2x? s.fp16-2x?)
           (pass-w-i (%cdiv B bm))
           (pass-x-i (%cdiv N bn))
           (pass-w   (exact->inexact pass-w-i))
           (pass-x   (exact->inexact pass-x-i))
           (pad-m    (* pass-w (exact->inexact bm)))
           (pad-n    (* pass-x (exact->inexact bn)))
           (nf       (exact->inexact (max 1 N)))
           (kf       (exact->inexact (max 1 K)))
           (bf       (exact->inexact (max 1 B)))
           (bkf      (exact->inexact (max 32 bk)))
           (row-chunk (* bkf bpw))
           (coal-pen  (cond
                        ((and mma? (fx>= bn 64) (< row-chunk 32.0))
                         (+ 1.0 (* 0.65 (/ (- 32.0 row-chunk) 32.0))))
                        ((and (eq? fam 'zero-shift-hoisted-gemv)
                              (eq? d.op-kind 'lm-head) (eq? dt 'q4_0) (fx>= bm 4))
                         1.22)
                        ((and (eq? fam 'zero-shift-hoisted-gemv)
                              (eq? d.op-kind 'linear) (eq? dt 'q4_0) (fx>= bm 4))
                         1.45)
                        ((and (eq? fam 'zero-shift-hoisted-gemv)
                              (eq? d.op-kind 'lm-head) (eq? dt 'q6_k) (fx>= bm 4))
                         1.0)
                        ((eq? fam 'zero-shift-hoisted-gemv)
                         (tile-solver-zshift-coal-factor #t d.staged-weights bm bk c.zero-shift-factor))
                        ((eq? fam 'coalesced-narrow-mma)         c.coalesced-narrow-factor)
                        ((eq? fam 'coalesced-ktrans-notrans-mma) 0.72)
                        (else 1.0)))
           (rpw       (fxmax 1 (fxquotient bn (max 1 (tile-kernel-descriptor-warps-per-tg desc)))))
           (spill-pen (cond
                        ((and (eq? fam 'bank-free-half-staging-simd)
                              (memq dt '(q5_k q6_k)))
                         1.65)
                        ((and (not mma?)
                              (eq? dt 'q6_k)
                              (or (and (eq? d.op-kind 'lm-head) (fx>= bm 4))
                                  (and (eq? d.op-kind 'linear)  (fx>= bm 2))))
                         (tile-solver-lmhead-q6k-spill-penalty
                           mma? d.op-kind dt bm (eq? fam 'zero-shift-hoisted-gemv)))
                        ((and (eq? fam 'register-specialized-gemv)
                              (not (and (eq? d.op-kind 'lm-head) (eq? dt 'q4_0) (fx<= bm 4)))
                              (not (and (eq? d.op-kind 'lm-head) (eq? dt 'q6_k) (fx<= bm 4)))
                              (not (and (eq? d.op-kind 'linear)  (eq? dt 'q8_0) (fx<= bm 4)))
                              (fx>= (fx* bm rpw) 16))
                         1.65)
                        (else 1.0)))
           (hoisted-q4k? (and (memq d.feature-name '(kmajor-prefetch-q4k-mma kmajor-prefetch-q6k-mma)) #t))
           (sb-reread (tile-solver-q4k-superblock-reread-factor
                        mma? dt d.staged-weights bk K bn N cus hoisted-q4k?))
           (bn16-pen  (tile-solver-narrow-bn16-tg-penalty
                        mma? bn d.staged-weights N))
           (w-bytes   (* w-mult pass-w nf kf bpw coal-pen spill-pen sb-reread bn16-pen))
           (t-w       (/ (* w-bytes 1e-3) bw-gbps))
           (staged?      (tile-kernel-descriptor-requires-half-staging? desc))
           (warps        (max 1 (tile-kernel-descriptor-warps-per-tg desc)))
           (reuse        (max 1 (tile-kernel-descriptor-operand-a-reuse desc)))
           (target-reuse (fxmax 1 (fxquotient 4 (fxmax 1 (tile-kernel-descriptor-staged-weights desc)))))
           (reuse-k      (if (and mma? (fx> B 16) (fx< reuse target-reuse))
                           (/ (exact->inexact target-reuse) (exact->inexact reuse))
                           1.0))
           (act-bytes    (* bf kf 4.0))
           (l1-window    (exact->inexact core-sr))
           (stream-x-k   (if (and (not mma?) (not staged?) (fx>= bm 8))
                           1.15 1.0))
           (x-groups     (if staged?
                           pass-x
                           (exact->inexact (%cdiv N (fxmax 1 (fxquotient bn warps))))))
           (l2-window    (max (* 6.0 l1-window) (* 2.0 (exact->inexact cus) l1-window)))
           (eff-x-groups (cond
                           ((<= act-bytes (* 1.5 l1-window))
                            (min x-groups (max 1.0 (* 16.0 (/ act-bytes l1-window)))))
                           ((<= act-bytes l2-window)
                            (* 0.25 x-groups))
                           (else x-groups)))
           (x-bytes      (* eff-x-groups act-bytes reuse-k stream-x-k))
           (t-x          (/ (* x-bytes 1e-3) l2-gbps))
           (waste-r      (/ pad-m bf))
           (k-scale      (max 0.125 (/ kf (* 64.0 bkf))))
           (t-stage      (cond
                           (mma?    (* stage-us pass-w waste-r k-scale))
                           (staged? (* 0.5 stage-us pass-w waste-r k-scale))
                           (else    0.0)))
           (t-mem        (+ t-w t-x t-stage))
           (eff-tf   (if mma?
                       (if (and fp16? fp16-2x?) (* 2.0 mma-tf) mma-tf)
                       simd-tf))
           (flops    (* w-mult 2.0 pad-m pad-n kf))
           (t-comp   (/ (* flops 1e-6) (max 0.05 eff-tf)))
           (fp32-epi-pen (tile-solver-mma-epilogue-factor
                           d.op-kind mma? d.staged-weights fp16? c.fp32-epilogue-factor))
           (t-smooth (* (+ (max t-mem t-comp) (* ov-res (min t-mem t-comp))) fp32-epi-pen))
           (tgs-core   (if (fx> sram 0) (max 1 (fxquotient core-sr sram)) min-tgs))
           (min-warps  (fx* min-tgs 4))
           (occ-pen    (tile-solver-sram-occupancy-penalty
                         mma? d.staged-weights bm bk sram warps tgs-core min-warps))
           (dual-w-pen
             (if (and (fx>= d.staged-weights 2)
                      (fx> sram (fxquotient core-sr 4))
                      (fx< bk 64))
               1.25
               1.0))
           (tot-tgs    (fx* pass-x-i pass-w-i))
           (tot-warps  (fx* tot-tgs warps))
           (need-warps (fx* cus min-warps))
           (wq-pen     (if (and mma? (fx<= bm 8) (fx>= tot-tgs cus) (fx< tot-tgs (fx* cus 8)))
                         (let ((nw (%cdiv tot-tgs cus)))
                           (+ 1.0 (* 0.55 (- (/ (exact->inexact (fx* nw cus))
                                                (exact->inexact (fxmax 1 tot-tgs)))
                                             1.0))))
                         1.0))
           (starv-pen
             (cond
               ((and mma? (fx< tot-tgs (fx* cus min-tgs)) (fx< tot-warps need-warps))
                (tile-solver-underoccupancy-penalty N bn cus min-tgs))
               ((fx< tot-tgs cus)
                (/ (exact->inexact cus) (exact->inexact (fxmax 1 tot-tgs))))
               ((fx< tot-warps need-warps)
                (+ 1.0 (* 0.35 (/ (exact->inexact (fx- need-warps tot-warps))
                                  (exact->inexact need-warps)))))
               (else 1.0)))
           (lm-tg-pen  (tile-solver-lmhead-tg-overhead-penalty
                         d.op-kind N bn cus
                         (and (eq? fam 'coalesced-ktrans-notrans-mma)
                              (fx>= warps 8) (fx>= bk 128)))))
      (* t-smooth occ-pen dual-w-pen starv-pen wq-pen lm-tg-pen))))
