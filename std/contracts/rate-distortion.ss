;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Rate-Distortion First-Law POO Base Contract
;;; (`std/contracts/rate-distortion.ss`).
;;;
;;; Encodes Kontinuum's Shannon First Law ONCE in the base contract layer as a
;;; composable POO prototype (`RateDistortionContractMixin.`), eliminating
;;; repetitive per-namespace `shannon-*` procedural functions across wavefront,
;;; residency, decoding, and collapse subsystems.
;;;
;;; Bound 1-to-1 with `ShannonEntropySplitIndResidencyLaw.lean` (`A1`/`A2`):
;;;   - `ZeroUlpExact` (`>= 65536`) & `ArgmaxInvariant` (`>= 52429`): strictly immune.
;;;   - `BoundedKl` (`< 52429`): 3 discrete entropy strata (`<= ultra-calm`,
;;;     `<= calm`, `> calm`/uncalibrated) -> bounded tape-cache cardinality (`<= 3`).
;;;   - Recurrent Row-0 Sanctity: `admit-root-k-min >= min-recurrent-k >= 2`
;;;     for every `K >= 2` (ZERO single-expert GDN drift).
;;;   - Decoupled Execution Floor: `keep-floor-q16 >= 39322` (`60%`), preserving
;;;     100% of already-resident Tier-1 experts on calm zero-halt waves.

(import (only-in :clan/poo/object .def .@ .call force-object)
        "protocols.ss")

(export
  RateDistortionContractMixin.
  rate-distortion-contract-valid?)

(declare (block) (standard-bindings) (extended-bindings))

(def (rate-distortion-contract-valid? obj) => :boolean
  (let ((uc-h  (:- (.@ obj ultra-calm-h-mbits) :fixnum))
        (cm-h  (:- (.@ obj calm-h-mbits) :fixnum))
        (uc-fl (:- (.@ obj ultra-calm-root-floor-q16) :fixnum))
        (cm-fl (:- (.@ obj calm-root-floor-q16) :fixnum))
        (ac-fl (:- (.@ obj active-root-floor-q16) :fixnum))
        (sp-fl (:- (.@ obj calm-spec-floor-q16) :fixnum))
        (min-k (:- (.@ obj min-recurrent-k) :fixnum))
        (kp-fl (:- (.@ obj keep-floor-min-q16) :fixnum))
        (min-m (:- (.@ obj min-calm-margin-milli) :fixnum)))
    (and (fx>= uc-h 0)
         (fx<= uc-h cm-h)
         (fx>= uc-fl 16384)
         (fx<= uc-fl cm-fl)
         (fx<= cm-fl ac-fl)
         (fx< ac-fl 52429)
         (fx>= sp-fl 16384)
         (fx<= sp-fl ac-fl)
         (fx>= min-k 2)
         (fx>= kp-fl 39322)
         (fx>= min-m 0))))

(.def (RateDistortionContractMixin. self [ContractProtocolMixin.])
  ultra-calm-h-mbits:        600
  calm-h-mbits:              1800
  ultra-calm-root-floor-q16: 32768
  calm-root-floor-q16:       36045
  active-root-floor-q16:     39322
  calm-spec-floor-q16:       16384
  min-recurrent-k:           2
  keep-floor-min-q16:        39322
  min-calm-margin-milli:     250
  gdn-zero-blit-cap:         8
  pure-attn-tree-cap:        16

  ;; Margin-guarded live entropy projection (`MarginGuardedEntropyResidencyAndWarmMtpLaw.lean`):
  ;; Projects live silicon `(fresh?, h-mbits, margin-milli)` with 0-wave fail-closed
  ;; snap to `-1` (`'active`) on any stale reading, invalid entropy, or narrow ambiguous
  ;; top1-top2 logit margin (`< min-calm-margin-milli`).
  effective-live-entropy-mbits:
    (lambda ((fresh? : :boolean) (h-mbits : :fixnum) (margin-milli : :fixnum))
      (if (and fresh?
               (fx>= h-mbits 0)
               (fx>= margin-milli (:- (.@ self min-calm-margin-milli) :fixnum)))
        h-mbits
        -1))

  entropy-stratum:
    (lambda ((raw-floor-q16 : :fixnum) (live-h-valid? : :boolean) (live-h-mbits : :fixnum))
      (cond
        ((fx>= raw-floor-q16 65536) 'zero-ulp-exact)
        ((fx>= raw-floor-q16 52429) 'argmax-invariant)
        ((or (not live-h-valid?) (fx> live-h-mbits (:- (.@ self calm-h-mbits) :fixnum))) 'active)
        ((fx<= live-h-mbits (:- (.@ self ultra-calm-h-mbits) :fixnum)) 'ultra-calm)
        (else 'calm)))

  admit-root-floor-q16:
    (lambda ((raw-floor-q16 : :fixnum) (live-h-valid? : :boolean) (live-h-mbits : :fixnum))
      (case (.call self entropy-stratum raw-floor-q16 live-h-valid? live-h-mbits)
        ((zero-ulp-exact)   65536)
        ((argmax-invariant) raw-floor-q16)
        ((ultra-calm)       (:- (.@ self ultra-calm-root-floor-q16) :fixnum))
        ((calm)             (:- (.@ self calm-root-floor-q16) :fixnum))
        (else               (:- (.@ self active-root-floor-q16) :fixnum))))

  admit-spec-floor-q16:
    (lambda ((raw-floor-q16 : :fixnum) (live-h-valid? : :boolean) (live-h-mbits : :fixnum))
      (case (.call self entropy-stratum raw-floor-q16 live-h-valid? live-h-mbits)
        ((zero-ulp-exact)   65536)
        ((argmax-invariant) raw-floor-q16)
        ((ultra-calm calm)  (:- (.@ self calm-spec-floor-q16) :fixnum))
        (else               (:- (.@ self active-root-floor-q16) :fixnum))))

  admit-root-k-min:
    (lambda ((K : :fixnum) (raw-floor-q16 : :fixnum)
             (live-h-valid? : :boolean) (live-h-mbits : :fixnum))
      (let ((mk (:- (.@ self min-recurrent-k) :fixnum)))
        (case (.call self entropy-stratum raw-floor-q16 live-h-valid? live-h-mbits)
          ((zero-ulp-exact)   K)
          ((argmax-invariant) (fxmin K (fxmax mk (fxquotient K 2))))
          ((ultra-calm calm)  (fxmin K mk))
          (else               (fxmin K (fxmax mk 3))))))

  keep-floor-q16:
    (lambda ((admit-floor-q16 : :fixnum))
      (fxmax admit-floor-q16 (:- (.@ self keep-floor-min-q16) :fixnum)))

  ;; Multi-source wavefront collapse width (`MultiSourceWavefrontCollapseLaw.lean`):
  ;; Capability-derived 1-CB verification width separating neural draft rollout from
  ;; zero-GPU multi-source verification capacity (`<= 8` on recurrent GDN Zero-Blit Tree-WY).
  wavefront-verify-width-cap:
    (lambda ((is-recurrent? : :boolean)
             (split-ind-ready? : :boolean)
             (in-ram? : :boolean)
             (room : :fixnum)
             (hw-zero-blit-cap : :fixnum))
      (let* ((arch-cap (if is-recurrent?
                         (:- (.@ self gdn-zero-blit-cap) :fixnum)
                         (:- (.@ self pure-attn-tree-cap) :fixnum)))
             (eff-hw   (fxmin hw-zero-blit-cap arch-cap)))
        (if (or split-ind-ready? in-ram?)
          (fxmax 1 (fxmin eff-hw room))
          (fxmax 1 (fxmin 2 room)))))

  wavefront-spine-tail-extend-count:
    (lambda ((base-n : :fixnum) (ext-len : :fixnum) (verify-cap : :fixnum))
      (if (and (fx>= base-n 2) (fx>= ext-len 2) (fx< base-n verify-cap))
        (fxmin ext-len (fx- verify-cap base-n))
        0))

  wavefront-aux-graft-budget:
    (lambda ((cur-n : :fixnum) (verify-cap : :fixnum))
      (fxmax 0 (fx- verify-cap cur-n)))

  assert-rate-distortion-contract!:
    (lambda ()
      (unless (rate-distortion-contract-valid? self)
        (error "RateDistortionContractMixin.: invalid First-Law contract bounds" self))
      self))

(force-object RateDistortionContractMixin.)
(.call RateDistortionContractMixin. assert-rate-distortion-contract!)
