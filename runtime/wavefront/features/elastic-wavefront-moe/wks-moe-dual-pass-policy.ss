;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Warp-Autonomous K-Split (`WKS`) `Q4_0` Hot-MoE / `BM=16` Dense Roofline
;;; Saturation & Scale-Invariant Dual-Pass Native-`bd=8` -> `B=16` Shannon
;;; Super-Wave Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/wks-moe-dual-pass-policy.ss`).
;;; Bound 1-to-1 with `WarpAutonomousMoeAndDualPassSuperwaveLaw.lean`,
;;; `DeterministicEngineering.Discipline.CodeDiscipline.DesignInvariants`,
;;; SSOT `LeanPoo.Quint.Emit`, CBMC C11 (`wks-moe-dual-pass-superwave-c11`),
;;; and the zero-JSON C-ABI differential oracle.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./quad-shuffle-roofline-renewal-policy.ss"
        "./register-direct-roofline-shannon-policy.ss")

(export
  WksMoeDualPassPolicy.
  wks-hot-moe-sram-bytes
  wks-hot-moe-admissible?
  wks-dense-m16-sram-bytes
  wks-dense-m16-admissible?
  shannon-dual-pass-fork-gain-milli
  shannon-dual-pass-cascade-gain-milli
  shannon-dual-pass-superwave-mode
  shannon-dual-pass-verify-cap
  shannon-dual-pass-effective-velocity-toks-x10)

(.def (WksMoeDualPassPolicy. self [QuadShuffleRooflineRenewalPolicy.])
  feature-name:                  'wks-moe-and-dual-pass-superwave-policy
  implementation-name:           'zero-barrier-wks-q40-moe-m16-and-scale-invariant-dual-pass-b16
  wks-k-loop-tg-barriers:        0
  wks-down-bm8-sram-bytes:       5888
  wks-down-bm16-sram-bytes:      7168
  wks-gu-bm8-sram-bytes:         11776
  wks-gu-bm16-sram-bytes:        14336
  dual-pass-hysteresis-pct:      103)

(force-object WksMoeDualPassPolicy.)

;; Exact SRAM footprint (bytes) of Warp-Autonomous K-Split (`BK=64, BN=32`,
;; `4` K-warps x `16` K-elements) `Q4_0` Hot-MoE (`0` K-loop full-TG barriers).
(def (wks-hot-moe-sram-bytes (is-gu? : :boolean) (bm : :fixnum)) => :fixnum
  (let* ((eff-bm (if (<= (max 0 bm) 8) 8 16))
         (sa1    (* eff-bm 20 2))
         (sb1    (* 16 36 2)))
    (:- (if is-gu? (+ (* 8 sa1) (* 8 sb1)) (+ (* 4 sa1) (* 4 sb1))) :fixnum)))

;; Admission predicate for Warp-Autonomous K-Split `Q4_0` Hot-MoE (`0 B` extra DRAM).
(def (wks-hot-moe-admissible?
       (is-gu? : :boolean) (dtype-id : :fixnum)
       (B : :fixnum) (H : :fixnum) (ff-e : :fixnum)
       (max-sram : :fixnum)) => :boolean
  (let ((dt (max 0 dtype-id))
        (b  (max 0 B))
        (h  (max 0 H))
        (fe (max 0 ff-e))
        (ms (max 0 max-sram)))
    (and (= dt 2)
         (>= b 5) (<= b 16)
         (>= h 64) (= (modulo h 64) 0)
         (>= fe 64) (= (modulo fe 64) 0)
         (<= (wks-hot-moe-sram-bytes is-gu? b) ms))))

;; Exact SRAM footprint (bytes) of `BM=16, BN=32, BK=64` WKS FP16-accum Dense `Q4_0_GPU`.
(def (wks-dense-m16-sram-bytes (is-glu? : :boolean)) => :fixnum
  (if is-glu? 14336 7168))

;; Certificate-gated admission for `WKS-M16` Dense `Q4_0_GPU` FP16-accum kernels:
;; strictly requires `BoundedKl` (`cert-rank = 0`), `B in [9..16]`, `H % 64 == 0`,
;; `N >= 32`, and SRAM within `max-sram`. Strictly fail-closed on `ZeroUlpExact`.
(def (wks-dense-m16-admissible?
       (is-glu? : :boolean) (cert-rank : :fixnum)
       (B : :fixnum) (H : :fixnum) (N : :fixnum)
       (max-sram : :fixnum)) => :boolean
  (let ((rk (max 0 cert-rank))
        (b  (max 0 B))
        (h  (max 0 H))
        (n  (max 0 N))
        (ms (max 0 max-sram)))
    (and (= rk 0)
         (>= b 9) (<= b 16)
         (>= h 64) (= (modulo h 64) 0)
         (>= n 32)
         (<= (wks-dense-m16-sram-bytes is-glu?) ms))))

;; Exact integer expected marginal accepted-token gain (`milli`) from grafting a
;; native `bd=8` prefix-seeded bimodal branch at `fork-depth in [1..5]`.
(def (shannon-dual-pass-fork-gain-milli
       (fork-depth : :fixnum) (p-prefix-milli : :fixnum)
       (p2-fork-milli : :fixnum) (emp-p-milli : :fixnum)
       (bd : :fixnum)) => :fixnum
  (let ((fd (max 0 fork-depth))
        (pp (min 1000 (max 0 p-prefix-milli)))
        (p2 (min 1000 (max 0 p2-fork-milli)))
        (ep (min 1000 (max 0 emp-p-milli)))
        (b  (max 0 bd)))
    (if (or (= fd 0) (>= fd b) (> b 16) (= p2 0))
      0
      (let* ((pfk   (quotient (* pp p2) 1000))
             (rem   (- b fd))
             (br-en (shannon-geometric-expected-accepted-milli rem ep)))
        (:- (quotient (* pfk br-en) 1000) :fixnum)))))

;; Exact integer expected marginal accepted-token gain (`milli`) from running a
;; prefix-seeded `8 -> 16` spine cascade (`ext-len` conditioned tokens `[8..15]`).
(def (shannon-dual-pass-cascade-gain-milli
       (tip-surv-milli : :fixnum) (emp-p-casc-milli : :fixnum)
       (ext-len : :fixnum)) => :fixnum
  (let ((ts  (min 1000 (max 0 tip-surv-milli)))
        (epc (min 1000 (max 0 emp-p-casc-milli)))
        (ext (min 16 (max 0 ext-len))))
    (if (or (= ts 0) (= ext 0))
      0
      (let ((c-en (shannon-geometric-expected-accepted-milli ext epc)))
        (:- (quotient (* ts c-en) 1000) :fixnum)))))

(def (%renewal-gain-admissible?
       (base-rew : :integer) (cand-rew : :integer)
       (base-cost : :integer) (cand-cost : :integer)
       (h-num : :integer) (h-den : :integer)) => :boolean
  (and (> base-cost 0)
       (> cand-cost 0)
       (> h-den 0)
       (>= (* cand-rew base-cost h-den) (* base-rew cand-cost h-num))))

;; Scale-invariant Dual-Pass `B=8 -> B=16` Super-Wave mode selector (`0 | 1 | 2`):
;;   `0` = hold native `bd=8` (`B=8`)
;;   `1` = bimodal subtree-fork (`bd=8` prefix-seeded at `d in 1..5`, grafted into `B <= 16`)
;;   `2` = prefix-seeded `8 -> 16` spine cascade (`bd=16, pfx-n=8`, verify `B=16`)
;; Strictly homogeneous of degree 0 under latency rescaling, `3%` hysteresis,
;; strictly fail-closed (`0`) on `Over-RAM` (`res-zm? = #f`).
(def (shannon-dual-pass-superwave-mode
       (res-zm? : :boolean)
       (bd : :fixnum) (vn : :fixnum) (max-cap : :fixnum) (fork-depth : :fixnum)
       (p-prefix-milli : :fixnum) (p1-fork-milli : :fixnum) (p2-fork-milli : :fixnum)
       (tip-surv-milli : :fixnum) (emp-p-milli : :fixnum) (emp-p-casc-milli : :fixnum)
       (tau8-milli : :fixnum) (tau16-milli : :fixnum)
       (cd1-milli : :fixnum) (cd2-fork-milli : :fixnum) (cd2-casc-milli : :fixnum)) => :fixnum
  (let ((b    (max 0 bd))
        (v    (max 0 vn))
        (mc   (max 0 max-cap))
        (fd   (max 0 fork-depth))
        (pp   (max 0 p-prefix-milli))
        (p1   (max 0 p1-fork-milli))
        (p2   (max 0 p2-fork-milli))
        (ts   (max 0 tip-surv-milli))
        (ep   (max 0 emp-p-milli))
        (epc  (max 0 emp-p-casc-milli))
        (t8   (max 0 tau8-milli))
        (t16  (max 0 tau16-milli))
        (c1   (max 0 cd1-milli))
        (c2f  (max 0 cd2-fork-milli))
        (c2c  (max 0 cd2-casc-milli)))
    (if (or (not res-zm?) (not (= b 8)) (< v 4) (> v 8) (< mc 16) (= t8 0) (= t16 0))
      0
      (let* ((base-en (shannon-geometric-expected-accepted-milli v ep))
             (t-base  (+ t8 c1))
             (fk-gain (shannon-dual-pass-fork-gain-milli fd pp p2 ep b))
             (t-fork  (+ t16 c1 c2f))
             (fk-ok?  (and (>= fd 1) (<= fd 5) (>= p2 180) (<= p1 750) (> fk-gain 0)
                           (%renewal-gain-admissible? base-en (+ base-en fk-gain) t-base t-fork 103 100)))
             (cs-gain (shannon-dual-pass-cascade-gain-milli ts epc 8))
             (t-casc  (+ t16 c1 c2c))
             (cs-ok?  (and (>= ts 220) (>= epc 550) (> cs-gain 0)
                           (%renewal-gain-admissible? base-en (+ base-en cs-gain) t-base t-casc 103 100))))
        (cond
          ((and fk-ok? cs-ok?)
           (if (>= (* (+ base-en fk-gain) t-casc) (* (+ base-en cs-gain) t-fork)) 1 2))
          (fk-ok? 1)
          (cs-ok? 2)
          (else 0))))))

;; Exact verify-tree capacity unlocked by Dual-Pass `B=8 -> B=16` Super-Wave mode
;; (eliminating the legacy `q-ceil(8) = 8` zero-slack trap; fail-closed `<= 4` on Over-RAM).
(def (shannon-dual-pass-verify-cap
       (res-zm? : :boolean) (mode : :fixnum)
       (vn : :fixnum) (max-cap : :fixnum)) => :fixnum
  (let ((m  (max 0 mode))
        (v  (max 0 vn))
        (mc (max 0 max-cap)))
    (cond
      ((not res-zm?) (:- (min (min v mc) 4) :fixnum))
      ((and (or (= m 1) (= m 2)) (>= mc 16)) (:- (min mc 16) :fixnum))
      (else (:- (min v mc) :fixnum)))))

;; Exact combined Roofline -> Shannon effective velocity (`tok/s * 10`).
(def (shannon-dual-pass-effective-velocity-toks-x10
       (base-en-milli : :fixnum) (extra-en-milli : :fixnum)
       (wave-ms-x10 : :fixnum)) => :fixnum
  (roofline-to-shannon-effective-toks-x10
    (+ (max 0 base-en-milli) (max 0 extra-en-milli))
    (max 0 wave-ms-x10)))
