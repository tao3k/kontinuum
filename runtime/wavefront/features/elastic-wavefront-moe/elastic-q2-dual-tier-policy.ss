;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-q2-dual-tier-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Elastic Dual-Tier (`Q4` Hot
;;;            Core + `Q2_0_OPT` Warm Tail) Quantized Surge Partition, Bit-63
;;;            Zero-ULP Exact Isolation, Retained-Turn Dynamic Surge Expansion,
;;;            Protected-Span Asymmetric Anti-Cliff, and Dual-Tier Speculative
;;;            Wave-Union Fidelity (`EQD-1..EQD-5`).
;;;
;;; POO-composed directly on `[SurgeWaveUnionDagPolicy.]` (extending
;;; `ElasticSurgeDflashAndMtpWidthPolicy.` -> `SurgeRefreshAndMtpWavePolicy.` ->
;;; `SessionOntologySurgePolicy.` -> `AdaptiveElasticResidencyPolicy.` ->
;;; `LumiBoundedResidencyContract.` -> `ShannonSourceChannelContractMixin.`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/ElasticQ2DualTierSurgeLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/elastic-q2-dual-tier-surge-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_eqd_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 230 LOC`, ZERO C/FFI, ZERO hardcoded RAM caps,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        "./surge-wave-union-dag-policy.ss")

(export
  +eqd-q2-block-weights+
  +eqd-q2-block-bytes+
  +eqd-q2-addr-tag+
  ElasticQ2DualTierSurgePolicy.
  eqd-q2-slice-kib
  eqd-dual-tier-surge-partition
  eqd-dual-tier-surge-partition-packed
  eqd-tagged-addr-admissible?
  eqd-midturn-dual-tier-blit-action
  eqd-retained-surge-resize-action
  eqd-partial-surge-span-cert-override-admissible?
  eqd-protected-span-cert-next-state
  eqd-protected-span-cert-next-packed
  eqd-dual-tier-spec-union-cap
  eqd-surge-coalesced-root-floor-q16)

(declare (block) (standard-bindings) (extended-bindings))

(def +eqd-q2-block-weights+ 32)
(def +eqd-q2-block-bytes+   10)
;; Bit 63 (`1ULL << 63`) tags `Q2_0_OPT` warm-tail GPU addresses inside `e2addr`.
;; Strictly disjoint from 40..48-bit physical/virtual Metal GPU addresses and
;; mathematically rejected by `ZeroUlpExact` (`floor_q16 >= 65536`).
(def +eqd-q2-addr-tag+      #x8000000000000000)

(.def (ElasticQ2DualTierSurgePolicy. self [SurgeWaveUnionDagPolicy.])
  feature-name:                    'wavefront-elastic-q2-dual-tier-surge
  implementation-name:             'shannon-waterfilling-q4-hot-q2-warm-tail-surge
  q2-block-weights:                32
  q2-block-bytes:                  10
  q4-hot-core-ram-share-pct:       50
  zero-ulp-q2-strict-isolation?:   #t
  zero-nvme-q4-to-q2-demotion?:    #t
  retained-turn-expand-min-delta:  8)

(force-object ElasticQ2DualTierSurgePolicy.)

;; Exact per-layer `Q2_0_OPT` (`10 B / 32 weights`) byte footprint in KiB for one
;; MoE expert (`gate + up + down = 3 * H * ff_e` weights, `H % 32 == 0 ∧ ff_e % 32 == 0`).
(def (eqd-q2-slice-kib (H : :fixnum) (ff-e : :fixnum)) => :fixnum
  (if (or (fx<= H 0) (fx<= ff-e 0)
          (not (fx= (fxand H 31) 0))
          (not (fx= (fxand ff-e 31) 0)))
    0
    (let* ((gu-b (* 2 ff-e (quotient H 32) 10))
           (dn-b (* H (quotient ff-e 32) 10)))
      (:- (quotient (+ gu-b dn-b 1023) 1024) :fixnum))))

;; ── Law EQD-1: Shannon Water-Filling Dual-Tier (`Q4` + `Q2_0_OPT`) Partition ──

(def (eqd-dual-tier-surge-partition
       (q2-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (q2-slice-kib : :fixnum))
  (let* ((sm  (max 0 surge-extra-mib))
         (bc  (max 0 base-cap))
         (nl  (max 0 n-layers))
         (ne  (max 0 n-experts))
         (tk  (max 0 top-k))
         (q4s (max 0 q4-slice-kib))
         (q2s (max 0 q2-slice-kib))
         (rem (if (> ne bc) (- ne bc) 0))
         (q4l (* nl q4s))
         (q2l (* nl q2s))
         (bud (* sm 1024)))
    (if (or (= sm 0) (= nl 0) (= rem 0) (= q4l 0))
      (values 0 0)
      (let ((q4-only (min rem (quotient bud q4l))))
        (if (or (not q2-supported?) (= q2l 0) (>= q2l q4l) (>= q4-only rem))
          (values (:- q4-only :fixnum) 0)
          (let* ((q4-half  (quotient (quotient (* bud 50) 100) q4l))
                 (q4-cmin  (min q4-only (min rem (max 1 tk))))
                 (q4-init  (min q4-only (max q4-half q4-cmin)))
                 (rem-kib0 (- bud (* q4-init q4l)))
                 (q2-init  (min (- rem q4-init) (quotient rem-kib0 q2l)))
                 (used-kib (+ (* q4-init q4l) (* q2-init q2l)))
                 (spare    (- bud used-kib))
                 (diff     (- q4l q2l))
                 (upg      (if (and (>= (+ q4-init q2-init) rem) (> diff 0))
                             (min q2-init (quotient spare diff))
                             0)))
            (values (:- (+ q4-init upg) :fixnum)
                    (:- (- q2-init upg) :fixnum))))))))

(def (eqd-dual-tier-surge-partition-packed
       (q2-supported? : :boolean)
       (surge-extra-mib : :fixnum) (base-cap : :fixnum)
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (q4-slice-kib : :fixnum) (q2-slice-kib : :fixnum)) => :integer
  (let-values (((q4c q2c)
                (eqd-dual-tier-surge-partition
                  q2-supported? surge-extra-mib base-cap n-layers n-experts top-k
                  q4-slice-kib q2-slice-kib)))
    (+ (min 65535 q4c) (* (min 65535 q2c) 65536))))

;; ── Law EQD-2: Bit-63 Zero-ULP Isolation & Dual-Tier Mid-Turn Blit Routing ──

(def (eqd-tagged-addr-admissible?
       (addr-non-zero? : :boolean) (addr-is-q2? : :boolean) (floor-q16 : :fixnum)) => :boolean
  (if (fx>= floor-q16 65536)
    (and addr-non-zero? (not addr-is-q2?))
    addr-non-zero?))

;; Returns: `0` = NOOP, `1` = BLIT_Q4_FREE, `2` = BLIT_Q4_REPLACE_DEMOTE_Q2,
;;          `3` = REQUANT_T2_TO_Q2_FREE, `4` = REQUANT_T2_TO_Q2_REPLACE_COLD.
(def (eqd-midturn-dual-tier-blit-action
       (slab-closed? : :boolean) (is-prefill? : :boolean)
       (in-tier1? : :boolean) (in-q4-surge? : :boolean)
       (in-q2-surge? : :boolean) (t2-inflight? : :boolean)
       (cert-rank : :fixnum) (batch : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (q4-cap : :fixnum) (q4-live : :fixnum)
       (q2-cap : :fixnum) (q2-live : :fixnum)
       (t2-slot : :fixnum) (stage-cap : :fixnum)
       (t2-gpu-ep : :fixnum) (comp-ep : :fixnum)
       (wave-blits : :fixnum) (max-wave-blits : :fixnum)
       (cand-aff : :fixnum) (q4-vic-aff : :fixnum) (q2-vic-aff : :fixnum)
       (hyst-pct : :fixnum)) => :fixnum
  (let ((rk  (fxmax 0 cert-rank))
        (q4c (fxmax 0 q4-cap))
        (q4l (fxmax 0 q4-live))
        (q2c (fxmax 0 q2-cap))
        (q2l (fxmax 0 q2-live))
        (wb  (fxmax 0 wave-blits))
        (mb  (fxmax 0 max-wave-blits))
        (ca  (max 0 cand-aff))
        (va4 (max 0 q4-vic-aff))
        (va2 (max 0 q2-vic-aff))
        (hy  (max 0 hyst-pct)))
    (cond
      ((or slab-closed? is-prefill? in-tier1? in-q4-surge? t2-inflight?
           (fx< batch 1) (fx> batch 8)
           (fx> pressure-level 0) (fx> swapout-pps 0)
           (fx< t2-slot 0) (fx>= t2-slot stage-cap)
           (fx< comp-ep t2-gpu-ep)
           (fx>= wb mb))
       0)
      ((and (fx> q4c 0) (fx< q4l q4c)) 1)
      ((and (not in-q2-surge?) (fx< rk 2) (fx> q2c 0) (fx< q2l q2c)) 3)
      ((and (fx>= q4c 8)
            (fx< wb (fxmin 2 mb))
            (> ca 0)
            (>= (* ca 100) (* va4 (+ 100 hy))))
       2)
      ((and (not in-q2-surge?) (fx< rk 2) (fx>= q2c 8)
            (fx< wb (fxmin 2 mb))
            (> ca 0)
            (>= (* ca 100) (* va2 (+ 100 hy))))
       4)
      (else 0))))

;; ── Law EQD-3: Retained-Turn Dynamic Dual-Tier Surge Expansion Hysteresis ───
;; Returns: `0` = CONTRACT_OR_NOOP, `1` = IN_PLACE_REFRESH, `2` = EXPAND_REMOUNT.

(def (eqd-retained-surge-resize-action
       (slab-closed? : :boolean) (active-surge? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (cur-total-cap : :fixnum) (want-total-cap : :fixnum)) => :fixnum
  (let ((cur (fxmax 0 cur-total-cap))
        (wnt (fxmax 0 want-total-cap)))
    (cond
      ((or slab-closed? (fx> pressure-level 0) (fx> swapout-pps 0) (fx= wnt 0)) 0)
      ((not active-surge?) 2)
      ((fx>= wnt (fx+ cur (fxmax 8 (fxquotient cur 4)))) 2)
      (else 1))))

;; ── Law EQD-4: Protected-Span Asymmetric Anti-Cliff on Dual-Tier Surge ──────

(def (eqd-partial-surge-span-cert-override-admissible?
       (asym-root-exact? : :boolean) (partial-surge? : :boolean)
       (caller-floor-rank : :fixnum)) => :boolean
  (and asym-root-exact?
       partial-surge?
       (fx< (fxmax 0 caller-floor-rank) 2)))

(def (eqd-protected-span-cert-next-state
       (cur-gov-rank : :fixnum) (caller-floor-rank : :fixnum)
       (calm-dwell : :fixnum) (in-protected-span? : :boolean)
       (fresh? : :boolean) (h-mbits : :fixnum) (margin-milli : :fixnum))
  (let ((c  (fxmax 0 (fxmin 2 cur-gov-rank)))
        (f  (fxmax 0 (fxmin 2 caller-floor-rank)))
        (dw (fxmax 0 calm-dwell)))
    (cond
      ((or (not fresh?) (fx< h-mbits 0))
       (values 2 2 0))
      (in-protected-span?
       (cond
         ((or (fx> h-mbits 1800) (fx< margin-milli 750))
          (let ((tgt (fxmax f 1))) (values tgt tgt 0)))
         ((or (fx> h-mbits 1500) (fx< margin-milli 1000))
          (let ((tgt (fxmax f c))) (values tgt tgt 0)))
         ((fx<= c f)
          (values f f (fx+ dw 1)))
         ((fx>= dw 1)
          (let ((nxt (fxmax f (fx- c 1)))) (values nxt nxt 0)))
         (else
          (values c (fxmax f c) (fx+ dw 1)))))
      (else
       (swu-partial-surge-cert-next-state
         cur-gov-rank caller-floor-rank calm-dwell fresh? h-mbits margin-milli)))))

(def (eqd-protected-span-cert-next-packed
       (asym-root-exact? : :boolean) (partial-surge? : :boolean)
       (in-protected-span? : :boolean) (fresh? : :boolean)
       (cur-gov-rank : :fixnum) (caller-floor-rank : :fixnum)
       (calm-dwell : :fixnum) (h-mbits : :fixnum) (margin-milli : :fixnum)) => :fixnum
  (if (not (eqd-partial-surge-span-cert-override-admissible?
             asym-root-exact? partial-surge? caller-floor-rank))
    65535
    (let-values (((ng ne nd)
                  (eqd-protected-span-cert-next-state
                    cur-gov-rank caller-floor-rank calm-dwell in-protected-span?
                    fresh? h-mbits margin-milli)))
      (fx+ ng (fx+ (fx* ne 4) (fx* (fxmin 255 nd) 16))))))

;; ── Law EQD-5: Dual-Tier Surge Speculative Wave-Union Fidelity Cap ──────────

(def (eqd-dual-tier-spec-union-cap
       (surge-1cb? : :boolean)
       (fl-spec-q16 : :fixnum) (batch : :fixnum) (top-k : :fixnum)
       (eff-cap : :fixnum) (q2-live : :fixnum)
       (n-experts : :fixnum) (cap-pct : :fixnum)) => :fixnum
  (if (or (not surge-1cb?)
          (fx>= fl-spec-q16 65536)
          (fx< batch 2) (fx> batch 16)
          (fx<= top-k 0) (fx<= eff-cap 0)
          (fx<= n-experts 0) (fx<= cap-pct 0))
    0
    (let ((base-cap (swu-surge-spec-union-cap
                      #t fl-spec-q16 batch top-k eff-cap n-experts cap-pct)))
      (if (and (fx> q2-live 0) (>= (* eff-cap 100) (* n-experts 50)))
        (let* ((fid-pct  (fxmax 200 (fxmin 250 (fx+ cap-pct 50))))
               (raw-fid  (fxquotient (fx+ (fx* top-k fid-pct) 99) 100))
               (b-step   (fxquotient (fx+ top-k 1) 2))
               (b-budget (fx+ top-k (fx* (fx- batch 1) b-step)))
               (target   (fxmax base-cap (fxmin raw-fid b-budget))))
          (fxmin 255 (fxmin target (fxmin eff-cap n-experts))))
        base-cap))))

(def (eqd-surge-coalesced-root-floor-q16
       (surge-1cb? : :boolean)
       (cert-rank : :fixnum) (res-floor-q16 : :fixnum)
       (batch : :fixnum) (eff-cap : :fixnum) (n-experts : :fixnum)) => :fixnum
  (let ((rk (fxmax 0 cert-rank))
        (fl (fxmax 0 res-floor-q16)))
    (cond
      ((or (fx>= rk 2) (fx>= fl 65536)) 65536)
      ((or (not surge-1cb?) (fx< batch 2) (fx> batch 16) (fx>= eff-cap n-experts))
       (if (fx>= batch 2) 65536 fl))
      ((or (fx= rk 1) (fx>= fl 52429)) 45875)
      (else 39322))))
