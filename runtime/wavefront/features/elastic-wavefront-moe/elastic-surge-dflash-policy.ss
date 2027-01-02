;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/elastic-surge-dflash-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Machine-Adaptive DFlash
;;;            Elastic Admission, Fused-MoE K-Scaled Shannon Working-Set
;;;            Single-CB, Surge-Backed DFlash Speculative Fastpath, and
;;;            Partial-Surge Split-Ind MTP Width Cap (`ESD-1..ESD-4`).
;;;
;;; POO-composed directly on `[SurgeRefreshAndMtpWavePolicy.]` (extending
;;; `SessionOntologySurgePolicy.` -> `AdaptiveElasticResidencyPolicy.` ->
;;; `LumiBoundedResidencyContract.` -> `ShannonSourceChannelContractMixin.`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/ElasticSurgeDflashAndMtpWidthLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/elastic-surge-dflash-mtp-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_esd_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 140 LOC`, ZERO C/FFI, ZERO hardcoded RAM caps,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        "./surge-refresh-mtp-policy.ss")

(export
  ElasticSurgeDflashAndMtpWidthPolicy.
  esd-dflash-load-admissible?
  esd-fused-surge-single-cb-admissible?
  esd-surge-dflash-fastpath-admissible?
  esd-surge-mtp-rollout-cap
  esd-mtp-preserve-ewma-on-begin-turn?
  esd-surge-working-set-slot-target)

(declare (block) (standard-bindings) (extended-bindings))

(.def (ElasticSurgeDflashAndMtpWidthPolicy. self [SurgeRefreshAndMtpWavePolicy.])
  feature-name:                     'wavefront-elastic-surge-dflash-and-mtp-width
  implementation-name:              'adaptive-dflash-fused-surge-1cb-and-partial-surge-mtp-cap
  dflash-os-reserve-ram-pct:        10
  fused-surge-max-batch:            16
  partial-surge-mtp-pct-threshold:  25
  zero-hardcoded-dflash-floor?:     #t
  zero-throughput-regression?:      #t)

(force-object ElasticSurgeDflashAndMtpWidthPolicy.)

;; ── Law ESD-1: Machine-Adaptive DFlash Elastic Admission ────────────────────

(def (esd-dflash-load-admissible?
       (has-ckpt? : :boolean)
       (total-ram-mib : :fixnum) (avail-mib : :fixnum)
       (base-floor-mib : :fixnum) (dflash-ram-mib : :fixnum)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :boolean
  (let* ((tram   (max 0 total-ram-mib))
         (av     (max 0 avail-mib))
         (bf     (max 0 base-floor-mib))
         (df     (max 0 dflash-ram-mib))
         (hw-saf (quotient (* tram 65) 100))
         (os-res (quotient (* tram 10) 100)))
    (and has-ckpt?
         (fx= pressure-level 0)
         (fx= swapout-pps 0)
         (> tram 0)
         (> df 0)
         (<= (+ bf df) hw-saf)
         (<= (+ df os-res) av))))

;; ── Law ESD-2: Fused-MoE K-Scaled Shannon Working-Set Single-CB Admission ───

(def (esd-fused-surge-single-cb-admissible?
       (closed? : :boolean) (has-recurrent? : :boolean) (t2-ready? : :boolean)
       (batch : :fixnum) (max-batch : :fixnum) (cooldown : :fixnum)
       (surge-live : :fixnum) (eff-live : :fixnum)
       (n-experts : :fixnum) (top-k : :fixnum)) => :boolean
  (let ((ne (max 0 n-experts))
        (tk (max 0 top-k))
        (sl (max 0 surge-live))
        (ef (max 0 eff-live)))
    (and (not closed?)
         (not has-recurrent?)
         t2-ready?
         (fx>= batch 1)
         (fx<= batch (fxmin 16 max-batch))
         (fx= cooldown 0)
         (> sl 0)
         (> ne 0)
         (> tk 0)
         (>= ef tk)
         (or (>= (* ef 100) (* ne 25))
             (and (>= sl tk)
                  (>= ef (* tk 2)))))))

;; ── Law ESD-3: Surge-Backed DFlash Speculative Fastpath Admission ───────────

(def (esd-surge-dflash-fastpath-admissible?
       (inram-strided? : :boolean) (t2-ready? : :boolean) (coal-ready? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (surge-live : :fixnum) (eff-live : :fixnum)
       (n-experts : :fixnum) (top-k : :fixnum)) => :boolean
  (or inram-strided?
      (let ((ne (max 0 n-experts))
            (tk (max 0 top-k))
            (sl (max 0 surge-live))
            (ef (max 0 eff-live)))
        (and t2-ready?
             coal-ready?
             (fx= pressure-level 0)
             (fx= swapout-pps 0)
             (> ne 0)
             (> tk 0)
             (>= sl tk)
             (>= ef (* tk 2))))))

;; ── Law ESD-4: Partial-Surge MTP Rollout Cap & Cross-Turn EWMA Retention ────

(def (esd-surge-mtp-rollout-cap
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (cfg-roll : :fixnum) (ent-roll : :fixnum)
       (surge-live : :fixnum) (eff-live : :fixnum)
       (n-experts : :fixnum)) => :fixnum
  (let ((cfg (fxmax 0 cfg-roll))
        (ent (fxmax 0 ent-roll))
        (sl  (max 0 surge-live))
        (ef  (max 0 eff-live))
        (ne  (max 0 n-experts)))
    (cond
      ((not over-ram?) ent)
      ((not split-ind-ready?) (fxmin ent 1))
      ((and (> sl 0) (> ne 0) (< (* ef 100) (* ne 25)))
       (fxmin (fxmax 1 ent) 1))
      (else
       (fxmax ent (fxmin cfg 2))))))

(def (esd-mtp-preserve-ewma-on-begin-turn?
       (residency-improved? : :boolean) (recal-pending? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :boolean
  (and residency-improved?
       (not recal-pending?)
       (fx= pressure-level 0)
       (fx= swapout-pps 0)))

;; ── Law ESD-5: K-Scaled Shannon Working-Set Surge Slot Target ───────────────

(def (esd-surge-working-set-slot-target
       (scap : :fixnum) (base-cap : :fixnum) (n-experts : :fixnum)
       (top-k : :fixnum) (observed-max-c : :fixnum)) => :fixnum
  (let ((sc (max 0 scap))
        (bc (max 0 base-cap))
        (ne (max 0 n-experts))
        (tk (max 0 top-k))
        (ob (max 0 observed-max-c)))
    (if (or (= sc 0) (= ob 0))
      0
      (let* ((k-min   (if (= tk 0) 1 tk))
             (obs-n   (+ ob k-min))
             (k-ws    (* k-min 3))
             (q-floor (quotient (+ (* ne 25) 99) 100))
             (q-extra (if (< bc q-floor) (- q-floor bc) 0))
             (target  (max obs-n (max k-ws q-extra))))
        (:- (min sc target) :fixnum)))))
