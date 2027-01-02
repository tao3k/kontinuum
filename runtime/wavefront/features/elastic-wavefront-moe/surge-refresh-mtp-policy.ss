;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/surge-refresh-mtp-policy
;;; Feature:   `(wavefront +elastic-wavefront-moe)` — Bounded Hysteresis In-Place
;;;            Elastic Surge Replacement, Zero-NVMe Tier-2 to Surge GPU Blit
;;;            Promotion, and Dynamic Surge-Coupled Native MTP Wave-Union Policy.
;;;
;;; POO-composed directly on `[SessionOntologySurgePolicy.]` (extending
;;; `AdaptiveElasticResidencyPolicy.` -> `LumiBoundedResidencyContract.` ->
;;; `ShannonSourceChannelContractMixin.`).
;;;
;;; Bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/BeyondTransformerEdvm/SurgeRefreshAndMtpWaveLaw.lean`
;;;   - CBMC:    `dev/proofs/cbmc/surge-refresh-mtp-wave-c11/harness.c`
;;;   - C-ABI:   `DomainEquivalenceOracle.lean` (`kont_eq_srm_*`)
;;;
;;; Strictly pure Gerbil Scheme (`< 160 LOC`, ZERO C/FFI, ZERO hardcoded RAM caps,
;;; ZERO hardcoded model names or domain keywords).

(import (only-in :clan/poo/object .def force-object)
        "./session-ontology-surge-policy.ss")

(export
  SurgeRefreshAndMtpWavePolicy.
  srm-effective-residency
  srm-surge-mtp-turn-admissible?
  srm-dynamic-mtp-slot-action
  srm-surge-replace-budget
  srm-surge-replace-admissible?
  srm-t2-to-surge-blit-admissible?)

(declare (block) (standard-bindings) (extended-bindings))

(.def (SurgeRefreshAndMtpWavePolicy. self [SessionOntologySurgePolicy.])
  feature-name:                    'wavefront-surge-refresh-and-mtp-wave-union
  implementation-name:             'bounded-hysteresis-surge-replacement-t2-blit-and-dynamic-mtp
  surge-replace-hyst-pct:          25
  surge-replace-max-per-layer:     8
  zero-extra-alloc-replace?:       #t
  zero-nvme-t2-to-surge-blit?:     #t
  dynamic-surge-mtp-coupling?:     #t)

(force-object SurgeRefreshAndMtpWavePolicy.)

;; ── Law SRM-1: Surge-Inclusive Effective Residency & MTP Turn Admission ──────

(def (srm-effective-residency
       (base-count : :fixnum) (surge-count : :fixnum) (n-experts : :fixnum)) => :fixnum
  (let ((ne (fxmax 0 n-experts)))
    (fxmin ne (fx+ (fxmax 0 base-count) (fxmax 0 surge-count)))))

(def (srm-surge-mtp-turn-admissible?
       (over-ram? : :boolean) (split-ind-ready? : :boolean)
       (mtp-warm? : :boolean) (mtp-kv-synced? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (base-hot : :fixnum) (surge-live : :fixnum)
       (base-cap : :fixnum) (surge-cap : :fixnum)
       (n-experts : :fixnum) (top-k : :fixnum)) => :boolean
  (cond
    ((not over-ram?) #t)
    ((or (fx> pressure-level 0) (fx> swapout-pps 0)) #f)
    (else
     (let* ((ne     (fxmax 0 n-experts))
            (tk     (fxmax 0 top-k))
            (sl     (fxmax 0 surge-live))
            (eff-h  (srm-effective-residency base-hot sl ne))
            (eff-c  (srm-effective-residency base-cap surge-cap ne)))
       (and split-ind-ready?
            mtp-warm?
            mtp-kv-synced?
            (fx> ne 0)
            (fx> tk 0)
            (or (>= (* eff-h 100) (* ne 30))
                (and (>= (* eff-c 100) (* ne 28))
                     (>= (* eff-h 100) (* ne 15)))
                (and (fx>= sl tk)
                     (>= eff-h (* tk 2))
                     (>= eff-c (* tk 2)))))))))

;; ── Law SRM-2: Dynamic MTP Slot Attach / Detach Lifecycle ────────────────────
;; Returns: `0` = KEEP, `1` = ATTACH, `2` = DETACH.

(def (srm-dynamic-mtp-slot-action
       (has-draft-fn? : :boolean) (over-ram? : :boolean)
       (currently-attached? : :boolean) (roi-admissible? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (cond
    ((not has-draft-fn?) (if currently-attached? 2 0))
    ((and over-ram? (or (fx> pressure-level 0) (fx> swapout-pps 0)))
     (if currently-attached? 2 0))
    (roi-admissible? (if currently-attached? 0 1))
    (else (if currently-attached? 2 0))))

;; ── Law SRM-3: Bounded Hysteresis In-Place Elastic Surge Replacement ─────────

(def (srm-surge-replace-budget
       (surge-cap : :fixnum) (pressure-level : :fixnum) (swapout-pps : :fixnum)) => :fixnum
  (if (or (fx> pressure-level 0) (fx> swapout-pps 0) (fx<= surge-cap 0))
    0
    (fxmin 8 (fxmax 1 (fxquotient surge-cap 4)))))

(def (srm-surge-replace-admissible?
       (in-tier1? : :boolean) (in-surge? : :boolean) (victim-pinned? : :boolean)
       (pressure-level : :fixnum) (swapout-pps : :fixnum)
       (replaced-in-layer : :fixnum) (surge-cap : :fixnum)
       (cand-affinity : :fixnum) (victim-affinity : :fixnum) (hyst-pct : :fixnum)) => :boolean
  (let ((budget (srm-surge-replace-budget surge-cap pressure-level swapout-pps))
        (ca     (max 0 cand-affinity))
        (va     (max 0 victim-affinity))
        (hy     (max 0 hyst-pct)))
    (and (not in-tier1?)
         (not in-surge?)
         (not victim-pinned?)
         (fx> budget 0)
         (fx< replaced-in-layer budget)
         (> ca 0)
         (>= (* ca 100) (* va (+ 100 hy))))))

;; ── Law SRM-4: Zero-NVMe Tier-2 Ring to Elastic Surge GPU Blit Admission ─────

(def (srm-t2-to-surge-blit-admissible?
       (slab-closed? : :boolean) (t2-inflight? : :boolean)
       (surge-cap : :fixnum) (t2-slot : :fixnum) (stage-cap : :fixnum)
       (t2-layer : :fixnum) (target-layer : :fixnum)
       (t2-eid : :fixnum) (target-eid : :fixnum)
       (t2-gpu-ep : :fixnum) (completed-ep : :fixnum)) => :boolean
  (and (not slab-closed?)
       (not t2-inflight?)
       (fx> surge-cap 0)
       (fx>= t2-slot 0)
       (fx< t2-slot stage-cap)
       (fx= t2-layer target-layer)
       (fx= t2-eid target-eid)
       (fx<= t2-gpu-ep completed-ep)))
