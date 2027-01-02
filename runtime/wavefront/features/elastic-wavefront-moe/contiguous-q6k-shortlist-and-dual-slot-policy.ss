;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lossless Contiguous `Q6_K_GPU` Shortlist Arena, Width-Normalized
;;; Geometric-Mean Confidence Blending, Quiescent Swizzle Refresh &
;;; Contiguous-Roofline `B=16` Velocity Policy
;;; (`runtime/wavefront/features/elastic-wavefront-moe/contiguous-q6k-shortlist-and-dual-slot-policy.ss`).
;;;
;;; Bound 1-to-1 with `ContiguousQ6kShortlistAndDualSlotRooflineLaw.lean`,
;;; `DeterministicEngineering.Discipline.CodeDiscipline.DesignInvariants`,
;;; SSOT `LeanPoo.Quint.Spec`, CBMC C11 (`contiguous-q6k-shortlist-c11`),
;;; and the zero-JSON Lean-Scheme C-ABI differential oracle.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./register-direct-roofline-shannon-policy.ss"
        "./adaptive-swizzle-and-wave-confidence-policy.ss")

(export
  ContiguousQ6kShortlistPolicy.
  +q6k-gpu-tile-bytes+
  q6k-gpu-shortlist-arena-bytes
  q6k-gpu-shortlist-arena-admissible?
  q6k-gpu-lmhead-sram-bytes
  q6k-gpu-lmhead-dispatch-admissible?
  shannon-pow1000-milli
  shannon-width-normalized-confidence-lb
  shannon-width-normalized-effective-confidence-milli
  quiescent-swizzle-refresh-admissible?
  shannon-contiguous-lmhead-tau16-prior-milli
  shannon-contiguous-roofline-velocity-toks-x10)

(def +q6k-gpu-tile-bytes+ 1792)

(.def (ContiguousQ6kShortlistPolicy. self [AdaptiveSwizzleAndWaveConfidencePolicy.])
  feature-name:                    'contiguous-q6k-shortlist-and-dual-slot-policy
  implementation-name:             'lossless-128b-q6kgpu-shortlist-width-norm-conf-and-quiescent-refresh
  q6k-gpu-tile-bytes:              1792
  q6k-gpu-lmhead-bm8-sram-bytes:   10304
  q6k-gpu-lmhead-bm16-sram-bytes:  11392
  q6k-gpu-headroom-floor-mib:      3072
  q6k-gpu-headroom-share-pct:      30
  swizzle-refresh-min-delta-obs:   30720
  swizzle-refresh-max-count:       2)

(force-object ContiguousQ6kShortlistPolicy.)

;; Exact byte footprint of a contiguous `128 B`-aligned `Q6_K_GPU` shortlist arena
;; (`32 rows x 64 K-weights` -> `1,792 B` = `14 x 128 B` cache lines, `0-ULP` lossless).
(def (q6k-gpu-shortlist-arena-bytes (k-fr : :fixnum) (H : :fixnum)) => :integer
  (let ((kf (max 0 k-fr))
        (h  (max 0 H)))
    (if (or (= kf 0) (< h 64))
      0
      (* (quotient (+ kf 31) 32) (quotient h 64) +q6k-gpu-tile-bytes+))))

;; Adaptive UMA-headroom admission for the lossless contiguous `Q6_K_GPU` shortlist arena:
;; strictly `#f` (`0 B`) on `Over-RAM` (`res-zm? = #f`), non-`Q6_K` (`lm-dtype != 14`),
;; unaligned geometry, any OS memory pressure, active swapouts, or insufficient headroom.
(def (q6k-gpu-shortlist-arena-admissible?
       (res-zm? : :boolean) (lm-dtype : :fixnum) (H : :fixnum) (k-fr : :fixnum)
       (avail-mib : :fixnum) (floor-mib : :fixnum) (share-pct : :fixnum)
       (pressure-level : :fixnum) (swapouts-per-s : :fixnum)) => :boolean
  (let ((dt  (max 0 lm-dtype))
        (h   (max 0 H))
        (kf  (max 0 k-fr))
        (av  (max 0 avail-mib))
        (fl  (max 0 floor-mib))
        (sp  (max 0 share-pct))
        (prs (max 0 pressure-level))
        (swp (max 0 swapouts-per-s)))
    (if (or (not res-zm?) (not (= dt 14))
            (< h 256) (not (= (modulo h 256) 0))
            (< kf 64) (not (= (modulo kf 64) 0))
            (> prs 0) (> swp 0) (<= av fl) (= sp 0))
      #f
      (let* ((capped-sp  (min sp 100))
             (usable-b   (quotient (* (* (- av fl) 1048576) capped-sp) 100))
             (arena-b    (q6k-gpu-shortlist-arena-bytes kf h)))
        (and (> arena-b 0) (<= arena-b usable-b))))))

;; Exact threadgroup SRAM footprint (bytes) of `mg_lmhead_q6kgpu_frspec_m{8,16}`.
(def (q6k-gpu-lmhead-sram-bytes (bm : :fixnum)) => :fixnum
  (if (<= (max 0 bm) 8) 10304 11392))

;; Certificate-neutral dispatch admission for lossless `0-ULP` FP32-accum
;; `mg_lmhead_q6kgpu_frspec_m{8,16}` (admissible on both `BoundedKl` and `ZeroUlpExact`).
(def (q6k-gpu-lmhead-dispatch-admissible?
       (enable-sl? : :boolean) (sl-buf-ok? : :boolean) (q6-buf-ok? : :boolean)
       (sl-len : :fixnum) (q6-len : :fixnum) (V : :fixnum)
       (lm-dtype : :fixnum) (H : :fixnum) (lmB : :fixnum)) => :boolean
  (let ((sl (max 0 sl-len))
        (ql (max 0 q6-len))
        (vv (max 0 V))
        (dt (max 0 lm-dtype))
        (h  (max 0 H))
        (b  (max 0 lmB)))
    (and enable-sl? sl-buf-ok? q6-buf-ok?
         (= dt 14)
         (>= h 256) (= (modulo h 256) 0)
         (>= sl 64) (= (modulo sl 64) 0)
         (<= sl ql) (<= sl vv)
         (>= b 2) (<= b 32))))

;; Exact integer milli-unit power `p^n` (`0..1000` scale, matching `DesignInvariants.pow1000Milli`).
(def (shannon-pow1000-milli (p-milli : :fixnum) (span : :fixnum)) => :fixnum
  (let ((cp (min 1000 (max 0 p-milli)))
        (sp (max 0 span)))
    (let lp ((k 0) (acc 1000))
      (if (>= k sp)
        (:- acc :fixnum)
        (lp (+ k 1) (quotient (* acc cp) 1000))))))

;; Width-normalized geometric-mean survival confidence floor (`0 | 710 | 760 | 860`):
;; eliminates the exponential `p^7 >= 0.40` (`p >= 0.88`) threshold cliff on `bd = 8`.
(def (shannon-width-normalized-confidence-lb
       (live-h-mbits : :fixnum) (ts-milli : :fixnum) (spine-len : :fixnum)) => :fixnum
  (let ((lh  (max 0 live-h-mbits))
        (cts (min 1000 (max 0 ts-milli)))
        (sp  (max 0 spine-len)))
    (cond
      ((= sp 0) 0)
      ((and (<= lh 350) (<= (shannon-pow1000-milli 820 sp) cts)) 860)
      ((and (<= lh 350) (<= (shannon-pow1000-milli 760 sp) cts)) 760)
      ((and (<= lh 600) (<= (shannon-pow1000-milli 710 sp) cts)) 710)
      (else 0))))

;; Fail-closed width-normalized instantaneous-vs-EWMA confidence blender (`0..1000`).
(def (shannon-width-normalized-effective-confidence-milli
       (res-zm? : :boolean) (cert-rank : :fixnum) (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum) (emp-p-milli : :fixnum)
       (ts-milli : :fixnum) (spine-len : :fixnum) (recent-oov : :fixnum)) => :fixnum
  (let* ((rk      (max 0 cert-rank))
         (lh      (max 0 live-h-mbits))
         (ep      (max 0 emp-p-milli))
         (ts      (max 0 ts-milli))
         (sp      (max 0 spine-len))
         (oov     (max 0 recent-oov))
         (base    (min ep 1000))
         (gate?   (and res-zm? (= rk 0) live-h-valid? (= oov 0) (>= sp 3)))
         (inst-lb (shannon-width-normalized-confidence-lb lh ts sp)))
    (if (or (not gate?) (< base 250))
      (:- base :fixnum)
      (:- (min 1000 (max base inst-lb)) :fixnum))))

;; Quiescent steady-state hot-expert swizzle refresh gate (strictly forbids
;; active turns, OS pressure, swapouts, or unbounded refresh storms).
(def (quiescent-swizzle-refresh-admissible?
       (res-zm? : :boolean) (populated? : :boolean)
       (active-turns : :fixnum) (obs-total : :fixnum) (last-refresh-obs : :fixnum)
       (min-delta-obs : :fixnum) (refresh-count : :fixnum) (max-refreshes : :fixnum)
       (pressure-level : :fixnum) (swapouts-per-s : :fixnum)) => :boolean
  (let ((act  (max 0 active-turns))
        (obs  (max 0 obs-total))
        (lobs (max 0 last-refresh-obs))
        (md   (max 0 min-delta-obs))
        (rc   (max 0 refresh-count))
        (mr   (max 0 max-refreshes))
        (prs  (max 0 pressure-level))
        (swp  (max 0 swapouts-per-s)))
    (and res-zm? populated?
         (= act 0) (= prs 0) (= swp 0)
         (> md 0) (< rc mr)
         (>= obs (+ lobs md)))))

;; Scale-invariant initial `tau(16)` prior coupling under contiguous shortlist + coalesced MoE.
(def (shannon-contiguous-lmhead-tau16-prior-milli
       (res-zm? : :boolean) (coal-ready? : :boolean) (has-contig-sl? : :boolean)
       (b8-init-milli : :fixnum) (b16-init-milli : :fixnum)) => :fixnum
  (let ((b8  (max 0 b8-init-milli))
        (b16 (max 0 b16-init-milli)))
    (if (and res-zm? coal-ready? has-contig-sl? (> b8 0) (> b16 0))
      (:- (min b16 (quotient (* b8 135) 100)) :fixnum)
      (:- b16 :fixnum))))

;; Combined contiguous-roofline -> Shannon velocity (`tok/s * 10`).
(def (shannon-contiguous-roofline-velocity-toks-x10
       (en-milli : :fixnum) (body-ms-x10 : :fixnum) (lm-ms-x10 : :fixnum)) => :fixnum
  (roofline-to-shannon-effective-toks-x10
    (max 0 en-milli)
    (+ (max 0 body-ms-x10) (max 0 lm-ms-x10))))
