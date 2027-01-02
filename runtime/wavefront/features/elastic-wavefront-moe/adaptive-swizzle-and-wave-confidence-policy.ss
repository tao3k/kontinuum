;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adaptive Top-K Hot-Expert `Q4_0_GPU` `128 B`-Aligned Swizzle Arena Budget,
;;; Zero-Barrier `WKS-M8`/`DFlash` Dense Roofline Admission, Instantaneous
;;; Wave-Confidence Blending, & Dyadic `B=16` Super-Wave Fill Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/adaptive-swizzle-and-wave-confidence-policy.ss`).
;;;
;;; Bound 1-to-1 with `AdaptiveSwizzleAndWaveConfidenceLaw.lean`,
;;; `DeterministicEngineering.Discipline.CodeDiscipline.DesignInvariants`,
;;; SSOT `LeanPoo.Quint.Emit`, CBMC C11 (`adaptive-swizzle-wave-confidence-c11`),
;;; and the zero-JSON Lean-Scheme C-ABI differential oracle.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./register-direct-roofline-shannon-policy.ss"
        "./wks-moe-dual-pass-policy.ss")

(export
  AdaptiveSwizzleAndWaveConfidencePolicy.
  adaptive-hot-expert-swizzle-slots-per-layer
  swizzle-wks-hot-moe-sram-bytes
  swizzle-wks-hot-moe-admissible?
  wks-dense-m8-f16-admissible?
  dflash-wks-dispatch-admissible?
  shannon-wave-instantaneous-confidence-lb
  shannon-wave-effective-confidence-milli
  shannon-dyadic-superwave-fill-target
  shannon-swizzled-roofline-velocity-toks-x10)

(.def (AdaptiveSwizzleAndWaveConfidencePolicy. self [WksMoeDualPassPolicy.])
  feature-name:                   'adaptive-swizzle-and-wave-confidence-policy
  implementation-name:            'uma-waterfill-q4gpu-hot-moe-swizzle-wks-m8-and-wave-confidence
  swizzle-gu-shared-sram-bytes:   14336
  swizzle-down-shared-sram-bytes: 7168
  wks-dense-m8-sram-bytes:        5888
  wave-conf-min-baseline-milli:   250
  dyadic-superwave-target-width:  16)

(force-object AdaptiveSwizzleAndWaveConfidencePolicy.)

;; Adaptive UMA-headroom Top-K Hot-Expert `Q4_0_GPU` swizzle slot count per layer (`0..E`):
;; strictly `0` (`0 B` allocated) on `Over-RAM` (`res-zm? = #f`), any OS memory pressure,
;; active swapouts, insufficient headroom above `floor-mib`, or zero layer/expert geometry.
(def (adaptive-hot-expert-swizzle-slots-per-layer
       (res-zm? : :boolean)
       (avail-mib : :fixnum) (floor-mib : :fixnum) (share-pct : :fixnum)
       (per-expert-bytes : :integer) (nl : :fixnum) (E : :fixnum)
       (pressure-level : :fixnum) (swapouts-per-s : :fixnum)) => :fixnum
  (let ((av  (max 0 avail-mib))
        (fl  (max 0 floor-mib))
        (sp  (max 0 share-pct))
        (pe  (max 0 per-expert-bytes))
        (n   (max 0 nl))
        (ne  (max 0 E))
        (prs (max 0 pressure-level))
        (swp (max 0 swapouts-per-s)))
    (if (or (not res-zm?) (> prs 0) (> swp 0) (<= av fl)
            (= sp 0) (= pe 0) (= n 0) (= ne 0))
      0
      (let* ((capped-sp    (min sp 100))
             (headroom-b   (* (- av fl) 1048576))
             (usable-b     (quotient (* headroom-b capped-sp) 100))
             (per-slot-b   (* n pe)))
        (:- (min ne (quotient usable-b per-slot-b)) :fixnum)))))

;; Exact shared-union SRAM footprint (bytes) of Hybrid Swizzled `WKS Q4_0_GPU` /
;; Quad-Shuffle `Q4_0` Hot-MoE kernels (`14,336 B <= 16 KiB` GU, `7,168 B <= 8 KiB` Down).
(def (swizzle-wks-hot-moe-sram-bytes (is-gu? : :boolean)) => :fixnum
  (if is-gu? 14336 7168))

;; Admission predicate for Hybrid Swizzled `WKS Q4_0_GPU` Hot-MoE (`Q4_0`, `B in [2..16]`).
(def (swizzle-wks-hot-moe-admissible?
       (is-gu? : :boolean) (dtype-id : :fixnum)
       (B : :fixnum) (H : :fixnum) (ff-e : :fixnum)
       (max-sram : :fixnum)) => :boolean
  (let ((dt (max 0 dtype-id))
        (b  (max 0 B))
        (h  (max 0 H))
        (fe (max 0 ff-e))
        (ms (max 0 max-sram)))
    (and (= dt 2)
         (>= b 2) (<= b 16)
         (>= h 64) (= (modulo h 64) 0)
         (>= fe 64) (= (modulo fe 64) 0)
         (<= (swizzle-wks-hot-moe-sram-bytes is-gu?) ms))))

;; Certificate-gated admission for zero-barrier `WKS-M8` Dense `Q4_0_GPU` FP16-accum
;; (`mg_qmm_q4gpu_wks_m8_f16`, `128t`, `5,888 B <= 8 KiB` SRAM): strictly fail-closed
;; on `ZeroUlpExact` (`cert-rank = 2`) and `ArgmaxInvariant` (`cert-rank = 1`).
(def (wks-dense-m8-f16-admissible?
       (cert-rank : :fixnum) (B : :fixnum)
       (H : :fixnum) (N : :fixnum) (max-sram : :fixnum)) => :boolean
  (let ((rk (max 0 cert-rank))
        (b  (max 0 B))
        (h  (max 0 H))
        (n  (max 0 N))
        (ms (max 0 max-sram)))
    (and (= rk 0)
         (>= b 5) (<= b 8)
         (>= h 64) (= (modulo h 64) 0)
         (>= n 32)
         (<= 5888 ms))))

;; Admission predicate for zero-barrier `WKS-M8`/`WKS-M16` inside `DFlash` drafter.
(def (dflash-wks-dispatch-admissible?
       (packed-q4gpu? : :boolean) (bd : :fixnum)
       (K : :fixnum) (N : :fixnum) (max-sram : :fixnum)) => :boolean
  (let ((b  (max 0 bd))
        (k  (max 0 K))
        (n  (max 0 N))
        (ms (max 0 max-sram)))
    (and packed-q4gpu?
         (or (= b 8) (= b 16))
         (>= k 64) (= (modulo k 64) 0)
         (>= n 32)
         (<= (if (= b 8) 5888 7168) ms))))

;; Instantaneous calm-wave confidence floor (`0 | 710 | 760 | 860` milli) from Pass-1
;; Shannon entropy `live-h-mbits` and Pass-1 spine tip survival `wave-tip-surv-milli`.
(def (shannon-wave-instantaneous-confidence-lb
       (live-h-mbits : :fixnum) (wave-tip-surv-milli : :fixnum)) => :fixnum
  (let ((lh (max 0 live-h-mbits))
        (ts (max 0 wave-tip-surv-milli)))
    (cond
      ((and (<= lh 350) (>= ts 400)) 860)
      ((and (<= lh 350) (>= ts 200)) 760)
      ((and (<= lh 600) (>= ts 120)) 710)
      (else 0))))

;; Fail-closed instantaneous-vs-EWMA confidence blender (`0..1000` milli):
;; breaks stale `emp-p-ewma` lag on calm resident `BoundedKl` waves while staying
;; strictly fail-closed on `Over-RAM`, `ZeroUlpExact`, `ArgmaxInvariant`, recent OOV,
;; short waves (`wave-vn < 4`), or low baseline (`emp-p-milli < 250`).
(def (shannon-wave-effective-confidence-milli
       (res-zm? : :boolean) (cert-rank : :fixnum) (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum) (emp-p-milli : :fixnum)
       (wave-tip-surv-milli : :fixnum) (wave-vn : :fixnum) (recent-oov : :fixnum)) => :fixnum
  (let* ((rk     (max 0 cert-rank))
         (lh     (max 0 live-h-mbits))
         (ep     (max 0 emp-p-milli))
         (ts     (max 0 wave-tip-surv-milli))
         (vn     (max 0 wave-vn))
         (oov    (max 0 recent-oov))
         (base   (min ep 1000))
         (gate?  (and res-zm? (= rk 0) live-h-valid? (= oov 0) (>= vn 4)))
         (inst-lb (shannon-wave-instantaneous-confidence-lb lh ts)))
    (if (or (not gate?) (< base 250))
      (:- base :fixnum)
      (:- (min 1000 (max base inst-lb)) :fixnum))))

;; Dyadic `B=16` Super-Wave verify fill target (`0` cold compiles on `B in [9..15]`,
;; strictly fail-closed `<= 4` on `Over-RAM`).
(def (shannon-dyadic-superwave-fill-target
       (res-zm? : :boolean) (cur-n : :fixnum) (cap-eff : :fixnum)) => :fixnum
  (let ((cn (max 0 cur-n))
        (ce (max 0 cap-eff)))
    (cond
      ((not res-zm?) (:- (min (min cn ce) 4) :fixnum))
      ((and (> cn 8) (>= ce 16)) (:- (min ce 16) :fixnum))
      (else (:- (min cn ce) :fixnum)))))

;; Combined Roofline -> Shannon effective velocity (`tok/s * 10`).
(def (shannon-swizzled-roofline-velocity-toks-x10
       (en-milli : :fixnum) (wave-ms-x10 : :fixnum)) => :fixnum
  (roofline-to-shannon-effective-toks-x10 (max 0 en-milli) (max 0 wave-ms-x10)))
