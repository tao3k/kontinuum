;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/adaptive-waterfill-q2-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Demand-Adaptive Exact Integer
;;;            Water-Filling Dual-Tier (`Q4` + `Q2_0_OPT`) Partition, Zero-NVMe
;;;            Tier-1 Eviction-to-`Q2` Spillover & Promotion Blit Source, Sensorless
;;;            Entropy-Latch Guard & Surge DFlash Transient-Miss Shield, IEEE-754
;;;            `half2` Magic-Bias Exact Decode, and Split-GU Bit-63 Isolation (`AQS-1..AQS-5`).
;;;
;;; POO-composed directly on `[ElasticQ2DualTierSurgePolicy.]`.
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/AdaptiveWaterfillQ2SpilloverLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/adaptive-waterfill-q2-spillover-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_aqs_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 180 LOC`, ZERO C/FFI, ZERO hardcoded RAM caps,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        "./elastic-q2-dual-tier-policy.ss")

(export
  AdaptiveWaterfillQ2SpilloverPolicy.
  aqs-waterfill-dual-tier-partition
  aqs-waterfill-dual-tier-partition-packed
  aqs-t1-evict-q2-spill-action
  aqs-t1-promote-source
  aqs-pruner-entropy-feed-admissible?
  aqs-surge-dflash-transient-miss-burst?
  aqs-q2-half2-magic-decode-signed
  aqs-split-gu-q2-slice-kib
  aqs-split-ind-bit63-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(.def (AdaptiveWaterfillQ2SpilloverPolicy. self [ElasticQ2DualTierSurgePolicy.])
  feature-name:                    'wavefront-adaptive-waterfill-q2-spillover
  implementation-name:             'demand-adaptive-waterfill-t1-spillover-and-split-gu-q2
  compact-pure-q4-fidelity?:       #t
  t1-evict-zero-nvme-q2-spill?:    #t
  q4-surge-to-t1-zero-nvme-blit?:  #t
  corouter-empty-q2-backfill?:     #t
  sensorless-pruner-latch-guard?:  #t
  half2-magic-bias-q2-vectorized?: #t
  split-gu-q2-dual-tier-enabled?:  #t
  t1-spill-max-per-wave:           6)

(force-object AdaptiveWaterfillQ2SpilloverPolicy.)

;; ── Law AQS-1: Demand-Adaptive Exact Integer Water-Filling Partition ─────────
;; Provably globally `Q4`-optimal subject to fitting `min(ws-need, max-dual)`
;; inside `surge-extra-mib * 1024 KiB`:
;;   - Compact working set (`want <= q4-only`): `100%` exact `Q4`, `q2 = 0`.
;;   - Wide working set (`want > q4-only`): minimal `Q4 -> Q2` conversion
;;     maximizing exact `Q4` slots while strictly respecting calm RAM budget.

(def (aqs-waterfill-dual-tier-partition
       (q2-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (q2-slice-kib : :fixnum)
       (ws-need : :fixnum))
  (let* ((sm  (max 0 surge-extra-mib))
         (bc  (max 0 base-cap))
         (nl  (max 0 n-layers))
         (ne  (max 0 n-experts))
         (tk  (max 0 top-k))
         (q4s (max 0 q4-slice-kib))
         (q2s (max 0 q2-slice-kib))
         (ws  (max 0 ws-need))
         (rem (if (> ne bc) (- ne bc) 0))
         (q4l (* nl q4s))
         (q2l (* nl q2s))
         (bud (* sm 1024)))
    (if (or (= sm 0) (= nl 0) (= rem 0) (= q4l 0) (= ws 0))
      (values 0 0)
      (let* ((q4-only (min rem (quotient bud q4l)))
             (want    (min rem ws)))
        (if (or (not q2-supported?) (= q2l 0) (>= q2l q4l) (<= want q4-only))
          (values (:- (min want q4-only) :fixnum) 0)
          (let* ((q4-cmin   (min q4-only (min rem (max (max 1 tk) (quotient q4-only 2)))))
                 (rem-bud0  (- bud (* q4-cmin q4l)))
                 (q2-at-cm  (min (- rem q4-cmin) (quotient rem-bud0 q2l)))
                 (max-dual  (+ q4-cmin q2-at-cm))
                 (target    (min want max-dual)))
            (if (<= target q4-only)
              (values (:- target :fixnum) 0)
              (let* ((diff   (- q4l q2l))
                     (q4-opt (min q4-only (quotient (- bud (* target q2l)) diff))))
                (values (:- q4-opt :fixnum)
                        (:- (- target q4-opt) :fixnum))))))))))

(def (aqs-waterfill-dual-tier-partition-packed
       (q2-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (q2-slice-kib : :fixnum)
       (ws-need : :fixnum)) => :integer
  (let-values (((q4c q2c)
                (aqs-waterfill-dual-tier-partition
                  q2-supported? surge-extra-mib base-cap n-layers n-experts top-k
                  q4-slice-kib q2-slice-kib ws-need)))
    (+ (min 65535 q4c) (* (min 65535 q2c) 65536))))

;; ── Law AQS-2: Zero-NVMe Tier-1 Eviction-to-`Q2` Spillover & Promote Source ─
;; Spill returns: `0` = NOOP, `1` = SPILL_T1_TO_Q2_FREE, `2` = SPILL_T1_TO_Q2_REPLACE_COLD.

(def (aqs-t1-evict-q2-spill-action
       (slab-closed? : :boolean) (is-prefill? : :boolean) (q2-supported? : :boolean)
       (cert-rank : :fixnum) (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (old-valid? : :boolean) (in-q4-surge? : :boolean) (in-q2-surge? : :boolean)
       (q2-cap : :fixnum) (q2-live : :fixnum)
       (wave-spills : :fixnum) (max-wave-spills : :fixnum)
       (old-aff : :fixnum) (q2-vic-aff : :fixnum) (hyst-pct : :fixnum)) => :fixnum
  (let ((rk  (fxmax 0 cert-rank))
        (prs (fxmax 0 pressure-level))
        (swp (fxmax 0 swapout-pps))
        (q2c (fxmax 0 q2-cap))
        (q2l (fxmax 0 q2-live))
        (ws  (fxmax 0 wave-spills))
        (ms  (fxmax 0 max-wave-spills))
        (oa  (max 0 old-aff))
        (va  (max 0 q2-vic-aff))
        (hy  (max 0 hyst-pct)))
    (cond
      ((or slab-closed? is-prefill? (not q2-supported?) (fx>= rk 2)
           (fx> prs 0) (fx> swp 0)
           (not old-valid?) in-q4-surge? in-q2-surge?
           (fx= q2c 0) (fx>= ws ms))
       0)
      ((fx< q2l q2c) 1)
      ((and (fx>= q2c 8) (> oa 0) (>= (* oa 100) (* va (+ 100 hy)))) 2)
      (else 0))))

;; Promote source: `2` = BLIT_FROM_Q4_SURGE, `1` = BLIT_FROM_T2, `0` = NVME_NOCACHE.
(def (aqs-t1-promote-source (in-t2? : :boolean) (in-q4-surge? : :boolean)) => :fixnum
  (cond
    (in-q4-surge? 2)
    (in-t2? 1)
    (else 0)))

;; ── Law AQS-3: Sensorless Entropy-Latch Guard & Surge DFlash Miss Shield ───

(def (aqs-pruner-entropy-feed-admissible?
       (has-logit-sensor? : :boolean) (pruner-fresh? : :boolean)) => :boolean
  (and has-logit-sensor? pruner-fresh?))

(def (aqs-surge-dflash-transient-miss-burst?
       (inram-strided? : :boolean) (surge-fastpath? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (sbm-delta : :fixnum) (healed-delta : :fixnum)) => :boolean
  (and (not inram-strided?)
       surge-fastpath?
       (fx= (fxmax 0 pressure-level) 0)
       (fx= (fxmax 0 swapout-pps) 0)
       (fx> sbm-delta 0)
       (fx> healed-delta 0)))

;; ── Law AQS-4: IEEE-754 `half2` Magic-Bias `0x6400` Exact `Q2_0_OPT` Decode ──

(def (aqs-q2-half2-magic-decode-signed (c : :fixnum)) => :fixnum
  (let ((bits (fx+ #x6400 (fx* 2 (fxmodulo (fxmax 0 c) 4)))))
    (fx- (fx+ (fx- bits #x6400) 1024) 1027)))

;; ── Law AQS-5: Split-GU `Q2_0_OPT` Footprint & Bit-63 Isolation ────────────

(def (aqs-split-gu-q2-slice-kib (H : :fixnum) (ff-e : :fixnum)) => :fixnum
  (if (or (fx<= H 0) (fx<= ff-e 0)
          (not (fx= (fxand H 31) 0))
          (not (fx= (fxand ff-e 31) 0)))
    0
    (let* ((g-b  (* ff-e (quotient H 32) 10))
           (u-b  (* ff-e (quotient H 32) 10))
           (dn-b (* H (quotient ff-e 32) 10)))
      (:- (quotient (+ g-b u-b dn-b 1023) 1024) :fixnum))))

(def (aqs-split-ind-bit63-admissible?
       (ag-nz? : :boolean) (au-nz? : :boolean)
       (ag-q2? : :boolean) (au-q2? : :boolean)
       (floor-q16 : :fixnum)) => :boolean
  (cond
    ((or (not ag-nz?) (not au-nz?) (not (eq? ag-q2? au-q2?))) #f)
    ((fx>= floor-q16 65536) (not ag-q2?))
    (else #t)))
