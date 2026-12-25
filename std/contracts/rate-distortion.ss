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
        (as-fl (:- (.@ obj active-spec-floor-q16) :fixnum))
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
         (fx<= sp-fl as-fl)
         (fx<= as-fl ac-fl)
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
  active-spec-floor-q16:     26214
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

  ;; Closed-set grammar shortlist entropy projection (`HandoffShortlistSpineAndLookaheadLaw.lean`):
  ;; Under `BoundedKl` (`raw-floor-q16 < 52429`), a closed-set grammar shortlist
  ;; (`0 < shortlist-len <= 1024`, matching `nd-shortlist-stride-padded-len` 16-stride
  ;; padding for 2..64 enum tokens and excluding wide `> 1024` FR-Spec vocab shortlists)
  ;; has bounded conditional entropy and deterministic R1 collapse, preventing stale
  ;; open-prose entropy from forcing conservative strata. Strictly immune on
  ;; `ZeroUlpExact` and `ArgmaxInvariant`.
  effective-shortlist-entropy-mbits:
    (lambda ((raw-floor-q16 : :fixnum) (shortlist-len : :fixnum) (live-h-mbits : :fixnum))
      (if (and (fx< raw-floor-q16 52429)
               (fx> shortlist-len 0)
               (fx<= shortlist-len 1024))
        0
        live-h-mbits))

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
        (else               (:- (.@ self active-spec-floor-q16) :fixnum))))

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

  ;; Entropy-coupled MTP rollout cap (`CoupledRateDistortionPhaseTransitionLaw.lean`):
  ;; Expands speculative rollout width monotonically as Shannon entropy drops
  ;; (`ultra-calm <= 3`, `calm <= 2`, `active/uncalibrated <= 1`), bounded in `[1, base-cap]`.
  mtp-rollout-cap:
    (lambda ((raw-floor-q16 : :fixnum) (live-h-valid? : :boolean)
             (live-h-mbits : :fixnum) (base-cap : :fixnum))
      (let ((eff-base (fxmax 1 base-cap)))
        (case (.call self entropy-stratum raw-floor-q16 live-h-valid? live-h-mbits)
          ((ultra-calm) (fxmin eff-base 3))
          ((calm)       (fxmin eff-base 2))
          (else         (fxmin eff-base 1)))))

  ;; Cooldown-gated MTP sidecar pre-sync & post-sync (`CoupledRateDistortionPhaseTransitionLaw.lean`):
  ;; Suppresses zombie synchronous Over-RAM sidecar `blk.N` command buffers across all
  ;; cooldown waves while preserving exact inductive alignment when MTP is active.
  mtp-b1-presync-admissible?:
    (lambda ((has-slot? : :boolean) (mtp-in-cooldown? : :boolean))
      (and has-slot? (not mtp-in-cooldown?)))

  mtp-non-mtp-postsync-admissible?:
    (lambda ((has-slot? : :boolean) (mtp-in-cooldown? : :boolean)
             (n-acc : :fixnum) (non-compact? : :boolean))
      (and has-slot? (not mtp-in-cooldown?) (fx>= n-acc 2) (not non-compact?)))

  ;; Asymmetric neural-vs-zero-GPU cooldown decoupling (`CoupledRateDistortionPhaseTransitionLaw.lean`):
  ;; Under Split-Ind batch verification, an Over-RAM neural sidecar failing ROI on its own
  ;; draft latency MUST NOT poison zero-GPU CPU structural drafters (`StreamingAst`/`Suffix`/`Trace-JIT`).
  mtp-cooldown-propagates-to-zero-gpu-aux?:
    (lambda ((split-ind-batch-ready? : :boolean))
      (not split-ind-batch-ready?))

  ;; Open-span recurrent snapshot elision (`CoupledRateDistortionPhaseTransitionLaw.lean`):
  ;; Single-token (`eff-vn <= 1`) open-span waves cannot overshoot, requiring 0 GDN blit CBs.
  open-span-recur-snapshot-required?:
    (lambda ((has-rec? : :boolean) (eff-vn : :fixnum))
      (and has-rec? (fx>= eff-vn 2)))

  ;; Shannon Joint Source-Channel Gain & Degenerate-Roofline Subsumption
  ;; (`EfficiencyCeilingHaltingSafety.lean` Theorems 1, 2 & 5; `CrossSiliconShannonChannelLaw.lean` `SIL-0a`):
  ;; Classical Roofline corresponds strictly to `shannon-compression-gain == 1.0` (information-blind
  ;; dense transfers). Whenever Shannon rate-distortion pruning achieves `G_Shannon > 1.0`, effective
  ;; epistemic throughput breaks directly through uncompressed physical channel capacity.
  logical-unfused-bytes:           0
  entropy-floor-bytes:             0
  logical-bits-per-elem:           32.0
  shannon-headroom-eps:            0.10
  degenerate-roofline-coding-gain: 1.0

  shannon-coding-gain:
    (lambda (bits-per-elem)
      (let* ((b-eff (flmax 1.0 (exact->inexact bits-per-elem)))
             (b-ref (flmax b-eff (exact->inexact (.@ self logical-bits-per-elem)))))
        (fl/ b-ref b-eff)))

  shannon-compression-gain:
    (lambda (logical-unfused-bytes physical-bytes)
      (let ((unf  (max 0 logical-unfused-bytes))
            (phys (max 0 physical-bytes)))
        (if (and (> phys 0) (>= unf phys))
          (flmax 1.0 (fl/ (exact->inexact unf) (exact->inexact phys)))
          1.0)))

  shannon-effective-bandwidth-gb-s:
    (lambda (logical-unfused-bytes physical-bytes achieved-gb-s)
      (fl* (.call self shannon-compression-gain logical-unfused-bytes physical-bytes)
           (exact->inexact achieved-gb-s)))

  shannon-source-channel-gain-multiplier:
    (lambda (logical-unfused-bytes physical-bytes achieved-gb-s peak-dram-bw-gb-s)
      (fl/ (.call self shannon-effective-bandwidth-gb-s logical-unfused-bytes physical-bytes achieved-gb-s)
           (flmax 1e-6 (exact->inexact peak-dram-bw-gb-s))))

  shannon-super-roofline-multiplier:
    (lambda (logical-unfused-bytes physical-bytes achieved-gb-s peak-dram-bw-gb-s)
      (.call self shannon-source-channel-gain-multiplier
             logical-unfused-bytes physical-bytes achieved-gb-s peak-dram-bw-gb-s))

  shannon-channel-efficiency-pct:
    (lambda (entropy-floor-bytes physical-bytes)
      (let ((h-min (max 0 entropy-floor-bytes))
            (phys  (max 0 physical-bytes)))
        (if (and (> phys 0) (> h-min 0))
          (flmin 100.0 (fl* 100.0 (fl/ (exact->inexact (min phys h-min)) (exact->inexact phys))))
          100.0)))

  shannon-headroom:
    (lambda (entropy-floor-bytes physical-bytes)
      (let ((h-min (max 0 entropy-floor-bytes))
            (phys  (max 0 physical-bytes)))
        (if (and (> phys 0) (> h-min 0) (> phys h-min))
          (flmax 0.0 (flmin 1.0 (fl/ (exact->inexact (- phys h-min)) (exact->inexact phys))))
          0.0)))

  rate-distortion-admissible?:
    (lambda (max-abs-err distortion-budget nan-inf-count)
      (let ((err (exact->inexact max-abs-err))
            (bud (exact->inexact distortion-budget)))
        (if (and (fx= nan-inf-count 0) (finite? err) (fl<= err bud))
          #t #f)))

  ;; Bounded multi-hop corouter `MADV_WILLNEED` lookahead guard
  ;; (`CoupledRateDistortionPhaseTransitionLaw.lean` `corouterAdviseAdmissible`):
  ;; strictly disabled under Deep Over-RAM (`cold-dontneed? = #t`), skips Tier-1/Tier-2
  ;; and already-advised experts, and enforces `issued < prefetch-k` (`ΔSwapouts = 0`).
  corouter-lookahead-advise-admissible?:
    (lambda ((cold-dontneed? : :boolean) (in-t1? : :boolean) (in-t2? : :boolean)
             (already-advised? : :boolean) (issued : :fixnum) (prefetch-k : :fixnum))
      (and (not cold-dontneed?) (not in-t1?) (not in-t2?) (not already-advised?) (fx< issued prefetch-k)))

  assert-rate-distortion-contract!:
    (lambda ()
      (unless (rate-distortion-contract-valid? self)
        (error "RateDistortionContractMixin.: invalid First-Law contract bounds" self))
      self))

(force-object RateDistortionContractMixin.)
(.call RateDistortionContractMixin. assert-rate-distortion-contract!)
