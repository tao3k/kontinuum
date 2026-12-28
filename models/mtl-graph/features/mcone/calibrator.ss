;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/models/mtl-graph/features/mcone/calibrator
;;; Feature:   Mcone (`Models.MtlGraph` Yuanxu Feature)
;;;
;;; Pure-Scheme `O(1)` integer/bps Shannon EWMA speculative acceptance
;;; calibrator (`ewma-bps in [0, 10000]`). Dynamically refines `:clan/poo`
;;; adaptive tree policies via `.cc` to shift slot allocation between deep
;;; speculative chains (`depth <= 4` GDN / `6` Attn) and multi-candidate
;;; fan-out (`c_0, c_1` under `r_0`) while strictly preserving `K >= 2` roots,
;;; hardware slot ceilings, and exact `B = 1` equivalence.

(import (only-in :clan/poo/object .@ .cc object?)
        "../../func.ss"
        "./types.ss")

(export
  (struct-out mcone-calibrator-state)
  mcone-ewma-update-bps
  mcone-calibrator-regime
  new-mcone-calibrator-state
  mcone-calibrator-observe!
  mcone-calibrator-effective-policy
  mcone-calibrator-stats)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct mcone-calibrator-state
  ((ewma-bps      : :fixnum)
   (observations  : :fixnum)
   (deep-hits     : :fixnum)
   (deep-misses   : :fixnum)
   (fanout-hits   : :fixnum)
   (fanout-misses : :fixnum)
   (policy        : :t))
  final: #t)

;; Exact integer/bps EWMA update closed on `[0, 10000]` (matching Lean 4 & C11).
(def (mcone-ewma-update-bps (cur-bps : :fixnum) (obs-bps : :fixnum) (alpha-bps : :fixnum)) => :fixnum
  (let* ((c (clamp-fixnum cur-bps 0 10000))
         (o (clamp-fixnum obs-bps 0 10000))
         (a (clamp-fixnum alpha-bps 1000 8000)))
    (quotient (fx+ (fx* (fx- 10000 a) c) (fx* a o)) 10000)))

;; Classify current EWMA bps into an adaptive speculative regime symbol.
(def (mcone-calibrator-regime (cal : mcone-calibrator-state)) => :symbol
  (let* ((pol  (mcone-calibrator-state-policy cal))
         (ewma (mcone-calibrator-state-ewma-bps cal))
         (low  (clamp-fixnum (as-fixnum-or (.@ pol low-accept-bps) 2500) 0 9999))
         (high (clamp-fixnum (as-fixnum-or (.@ pol high-accept-bps) 5000) (fx+ low 1) 10000)))
    (cond
     ((fx>= ewma high) 'aggressive-deep)
     ((fx<  ewma low)  'fanout-guard)
     (else             'balanced-adaptive))))

(def (new-mcone-calibrator-state policy: (policy :~ object? := MconeCalibratorPolicy.))
  => mcone-calibrator-state
  (let ((init (clamp-fixnum (as-fixnum-or (.@ policy init-accept-bps) 4000) 0 10000)))
    (make-mcone-calibrator-state init 0 0 0 0 0 policy)))

;; Observe one evaluated wave (`committed-len >= 1`, `mode-tag` symbol) in `O(1)`.
(def (mcone-calibrator-observe!
       (cal : mcone-calibrator-state) (committed-len : :fixnum) (mode-tag : :symbol))
  => :fixnum
  (let* ((pol   (mcone-calibrator-state-policy cal))
         (alpha (clamp-fixnum (as-fixnum-or (.@ pol alpha-bps) 3000) 1000 8000))
         (obs   (cond ((fx>= committed-len 3) 10000)
                      ((fx=  committed-len 2) 7500)
                      (else 0)))
         (next  (mcone-ewma-update-bps (mcone-calibrator-state-ewma-bps cal) obs alpha)))
    (set! (mcone-calibrator-state-ewma-bps cal) next)
    (set! (mcone-calibrator-state-observations cal)
          (fx+ (mcone-calibrator-state-observations cal) 1))
    (cond
     ((eq? mode-tag 'adaptive-deep-spine)
      (if (fx>= committed-len 2)
        (set! (mcone-calibrator-state-deep-hits cal) (fx+ (mcone-calibrator-state-deep-hits cal) 1))
        (set! (mcone-calibrator-state-deep-misses cal) (fx+ (mcone-calibrator-state-deep-misses cal) 1))))
     ((eq? mode-tag 'adaptive-fanout)
      (if (fx>= committed-len 2)
        (set! (mcone-calibrator-state-fanout-hits cal) (fx+ (mcone-calibrator-state-fanout-hits cal) 1))
        (set! (mcone-calibrator-state-fanout-misses cal) (fx+ (mcone-calibrator-state-fanout-misses cal) 1)))))
    next))

;; Produce a `.cc`-refined `:clan/poo` policy strictly bounded by hardware depth
;; and slot caps. Non-adaptive base policies pass through untouched.
(def (mcone-calibrator-effective-policy
       (cal : mcone-calibrator-state) (base-policy :~ object?) (is-recurrent? : :boolean))
  (if (not (and (.@ base-policy adaptive-tree?) #t))
    base-policy
    (let* ((pol     (mcone-calibrator-state-policy cal))
           (reg     (mcone-calibrator-regime cal))
           (hw-dcap (mcone-policy-depth-cap base-policy is-recurrent?))
           (base-d  (fxmin hw-dcap (as-fixnum-or (.@ base-policy max-spec-depth) hw-dcap)))
           (low-dt  (as-flonum-or (.@ pol low-deep-margin-thresh) 1.8))
           (high-dt (as-flonum-or (.@ pol high-deep-margin-thresh) 3.8))
           (low-ft  (as-flonum-or (.@ pol low-fanout-margin-thresh) 0.6))
           (guard-d (fxmin base-d (clamp-fixnum (as-fixnum-or (.@ pol guard-max-depth) 3) 2 hw-dcap))))
      (case reg
       ((aggressive-deep)
        (.cc base-policy
             deep-margin-thresh: (flmin (as-flonum-or (.@ base-policy deep-margin-thresh) 2.5) low-dt)
             max-spec-depth:     base-d))
       ((fanout-guard)
        (.cc base-policy
             deep-margin-thresh:   (flmax (as-flonum-or (.@ base-policy deep-margin-thresh) 2.5) high-dt)
             fanout-margin-thresh: (flmin (as-flonum-or (.@ base-policy fanout-margin-thresh) 1.2) low-ft)
             max-spec-depth:       guard-d))
       (else base-policy)))))

(def (mcone-calibrator-stats (cal : mcone-calibrator-state))
  (hash ("ewma_accept_bps" (mcone-calibrator-state-ewma-bps cal))
        ("regime"          (symbol->string (mcone-calibrator-regime cal)))
        ("observations"    (mcone-calibrator-state-observations cal))
        ("deep_hits"       (mcone-calibrator-state-deep-hits cal))
        ("deep_misses"     (mcone-calibrator-state-deep-misses cal))
        ("fanout_hits"     (mcone-calibrator-state-fanout-hits cal))
        ("fanout_misses"   (mcone-calibrator-state-fanout-misses cal))))
