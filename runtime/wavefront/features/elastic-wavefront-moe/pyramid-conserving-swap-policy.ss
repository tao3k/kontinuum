;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pyramid-Conserving Bijective `T1 <-> Q3/Q2` Swap, Unbiased `tau16` Calibration,
;;; Compact OOV-Backed Draft `FR-Spec` Shortlist & Topic-Shift Calibration Hygiene
;;; (`PCS-1..PCS-4`).
;;; Bound 1-to-1 with `PyramidConservingSwapAndUnbiasedTau16Law.lean` and CBMC C11.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        "./acceptance-preserving-union-cap-policy.ss")

(export
  PyramidConservingSwapPolicy.
  pcs-t1-q3-atomic-swap-action
  pcs-unbiased-tau16-observe-milli
  pcs-compact-draft-frspec-k
  pcs-topic-shift-cal-reset-required?)

(.def (PyramidConservingSwapPolicy. self [AcceptancePreservingUnionCapPolicy.])
  feature-name:                   'wavefront-pyramid-conserving-swap
  implementation-name:            'bijective-t1-q3-swap-and-unbiased-tau16
  bijective-t1-q3-swap?:          #t
  unbiased-tau16-calibration?:    #t
  compact-oov-draft-frspec?:      #t
  topic-shift-header-cal-reset?:  #t)

(force-object PyramidConservingSwapPolicy.)

;; PCS-1: Bijective `T1 <-> Q3/Q2` atomic swap action gated on persistent
;; `caller-floor-rank < 2` and zero OS memory/swap pressure.
;; Returns:
;;   0 = NOOP (fail-closed / already resident / no destination slot)
;;   1 = ATOMIC_SWAP_INTO_INCOMING_Q2_SLOT (conserves full `E/E` pyramid!)
;;   2 = SPILL_INTO_FREE_Q2_SLOT
(def (pcs-t1-q3-atomic-swap-action
       (slab-closed? : :boolean)
       (is-prefill? : :boolean)
       (q2-supported? : :boolean)
       (caller-floor-rank : :fixnum)
       (pressure-level : :fixnum)
       (swapout-pps : :fixnum)
       (old-valid? : :boolean)
       (in-q4? : :boolean)
       (in-q2? : :boolean)
       (q2-cap : :fixnum)
       (q2-live : :fixnum)
       (incoming-in-q2? : :boolean)
       (incoming-q2-slot : :fixnum)
       (has-free-q2? : :boolean)) => :fixnum
  (let ((cfrk (fxmax 0 caller-floor-rank))
        (prs  (fxmax 0 pressure-level))
        (swp  (fxmax 0 swapout-pps))
        (q2c  (fxmax 0 q2-cap))
        (q2l  (fxmax 0 q2-live))
        (islt (fxmax 0 incoming-q2-slot)))
    (cond
      ((or slab-closed? (not q2-supported?)
           (fx>= cfrk 2) (fx> prs 0) (fx> swp 0)
           (not old-valid?) in-q4? in-q2? (fx= q2c 0))
       0)
      ((and incoming-in-q2? (fx< islt q2c))
       1)
      ((and (not is-prefill?) (fx< q2l q2c) has-free-q2?)
       2)
      (else 0))))

;; PCS-2: Unbiased outlier-damped `tau16` observation (`milli` scale `1000..6000`).
;; Accepts fast silicon immediately (`obs <= t16`), damps upward `first16?` ramp
;; spikes to `<= t16 + 200`, and converges asymmetrically (50/50 down, 75/25 up).
(def (pcs-unbiased-tau16-observe-milli
       (first16? : :boolean)
       (cur-tau8-milli : :fixnum)
       (cur-tau16-milli : :fixnum)
       (obs-ratio-milli : :fixnum)) => :fixnum
  (let* ((t8  (fxmin 6000 (fxmax 1000 (fxmax 0 cur-tau8-milli))))
         (t16 (fxmin 6000 (fxmax t8 (fxmax 0 cur-tau16-milli))))
         (obs (fxmin 6000 (fxmax t8 (fxmax 0 obs-ratio-milli)))))
    (if first16?
      (if (fx<= obs t16)
        obs
        (fxquotient (fx+ t16 (fxmin obs (fx+ t16 400))) 2))
      (if (fx< obs t16)
        (fxquotient (fx+ t16 obs) 2)
        (fxquotient (fx+ (fx* 3 t16) (fxmin obs (fx+ t16 350))) 4)))))

;; PCS-3: Coverage-ratio-preserving (`>= V/4`, 64-aligned) OOV-backed draft `FR-Spec`
;; shortlist: preserves `65536` on `262K` vocab (preventing `B=16` OOV compounding collapse)
;; while compacting `151K` vocab to `38016` (`-42%`) and `131K` vocab to `32768` (`-50%`).
(def (pcs-compact-draft-frspec-k
       (has-dynamic-oov? : :boolean)
       (k-target : :fixnum)
       (vocab-size : :fixnum)
       (base-draft-cap : :fixnum)) => :fixnum
  (let* ((kt        (fxmax 0 k-target))
         (vs        (fxmax 0 vocab-size))
         (bc        (fxmax 0 base-draft-cap))
         (clamp-cap (fxmax 16384 (fxmin 65536 bc)))
         (eff-cap0  (fx* (fxquotient clamp-cap 64) 64))
         (qv        (fxquotient (fx+ vs 3) 4))
         (v-floor   (fxmax 32768 (fx* (fxquotient (fx+ qv 63) 64) 64)))
         (eff-cap   (if (and has-dynamic-oov? (fx>= vs 131072) (fx>= kt 32768))
                      (fxmin eff-cap0 (fxmin 65536 v-floor))
                      eff-cap0))
         (bounded   (fxmin kt vs))
         (aligned   (fx* (fxquotient bounded 64) 64)))
    (cond
      ((fx< aligned 256) (fxmin bounded eff-cap))
      ((fx<= aligned eff-cap) aligned)
      (else eff-cap))))

;; PCS-4: Template-header-aware fresh topic-shift calibration reset gate.
;; Resets per-turn `emp-p-ewma` / `diff-cal` / `eblk` backoff on zero-overlap OR
;; boilerplate-only chat-template overlap (`saved <= 8 && newPos >= 16 && 4*saved <= newPos`).
(def (pcs-topic-shift-cal-reset-required?
       (saved-toks : :fixnum)
       (old-pos : :fixnum)
       (new-pos : :fixnum)) => :boolean
  (let ((st (fxmax 0 saved-toks))
        (op (fxmax 0 old-pos))
        (np (fxmax 0 new-pos)))
    (and (fx> op 0)
         (or (fx= st 0)
             (and (fx<= st 8)
                  (fx>= np 16)
                  (fx<= (fx* st 4) np))))))
