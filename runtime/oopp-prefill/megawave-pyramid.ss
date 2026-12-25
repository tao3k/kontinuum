;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Standalone Semantic POO Policy for O(B) Linear-Time Half-Core
;;; Radix-Histogram Mega-Wave Pyramidal Compaction (`REQ-EMMU-68..69`,
;;; `runtime/oopp-prefill/megawave-pyramid.ss`).
;;;
;;; Strictly platform-agnostic & zero closed-cardinality naming:
;;;   - Strictly decoupled from low-level FFI bridges and HTTP serving layers.
;;;   - Parameterized POO prototype slots (zero hardcoded numeric suffixes).

(import :clan/poo/object
        (only-in "objects.ss"
                 OoppEpistemicBypassPolicy.
                 MegaWaveAmortizationPolicy.
                 SerpentineSlcSchedulePolicy.))

(export MegaWavePyramidCurvePolicy.
        plan-megawave-pyramid-schedule)

(.def MegaWavePyramidCurvePolicy.
  shallow-end-layer: 4
  mid-end-layer: 10
  radix-bins: 256
  pinned-sentinel-bin: 255
  radix-sram-bytes: 2112
  half-core-sram-cap: 16384
  hard-floor-bps: 2500
  bypass-policy: OoppEpistemicBypassPolicy.
  megawave-policy: MegaWaveAmortizationPolicy.
  serpentine-policy: SerpentineSlcSchedulePolicy.
  .sram-ok?:
    (lambda (pol)
      (<= (.@ pol radix-sram-bytes) (.@ pol half-core-sram-cap)))
  .layer-tokens:
    (lambda (pol mega-batch layer-idx min-surv-bps pinned-tokens)
      (let* ((eff-floor (min 10000 (max (.@ pol hard-floor-bps) min-surv-bps)))
             (sh-end (.@ pol shallow-end-layer))
             (md-end (.@ pol mid-end-layer))
             (q-deep (cond ((>= eff-floor 10000) 4)
                           ((>= eff-floor 7500)  3)
                           ((>= eff-floor 5000)  2)
                           (else 1)))
             (q-mid  (cond ((>= eff-floor 10000) 4)
                           ((>= eff-floor 7500)  3)
                           (else 2)))
             (raw    (cond ((>= layer-idx md-end) (quotient (* mega-batch q-deep) 4))
                           ((>= layer-idx sh-end) (quotient (* mega-batch q-mid) 4))
                           (else mega-batch))))
        (min mega-batch (max 1 (max raw pinned-tokens)))))
  .build-curve:
    (lambda (pol mega-batch n-layers wave-surprisal-bps pinned-tokens)
      (let* ((bp (.@ pol bypass-policy))
             (surv-bps (.call OoppEpistemicBypassPolicy. .adaptive-survival-bps bp wave-surprisal-bps)))
        (let lp ((li 0) (acc '()))
          (if (>= li n-layers)
            (reverse acc)
            (let ((lt (.call MegaWavePyramidCurvePolicy. .layer-tokens
                             pol mega-batch li surv-bps pinned-tokens)))
              (lp (+ li 1) (cons lt acc))))))))

(def (plan-megawave-pyramid-schedule (prompt-tokens : :fixnum)
                                     (n-layers : :fixnum)
                                     (top-k : :fixnum)
                                     (n-experts : :fixnum)
                                     (hidden-dim : :fixnum)
                                     (ffn-dim : :fixnum)
                                     (wave-surprisal-bps : :fixnum)
                                     (pinned-tokens : :fixnum)
                                     (live-avail-mib : :fixnum)
                                     (pressure-level : :symbol)
                                     (wave-parity : :fixnum)
                                     (pol MegaWavePyramidCurvePolicy.))
  (unless (and (> prompt-tokens 0) (> n-layers 0) (<= n-layers 64)
               (> top-k 0) (<= top-k 16) (> n-experts 0) (<= n-experts 512))
    (error "plan-megawave-pyramid-schedule: invalid bounds" prompt-tokens n-layers))
  (let* ((mw-pol (.@ pol megawave-policy))
         (slc-pol (.@ pol serpentine-policy))
         (bp (.@ pol bypass-policy))
         (wf (.call MegaWaveAmortizationPolicy. .choose-waves-fused
                    mw-pol prompt-tokens top-k n-experts hidden-dim ffn-dim live-avail-mib pressure-level))
         (mb (* wf (.@ mw-pol base-wave-tokens)))
         (eff-pin (min mb (max 0 pinned-tokens)))
         (surv-bps (.call OoppEpistemicBypassPolicy. .adaptive-survival-bps bp wave-surprisal-bps))
         (curve (.call MegaWavePyramidCurvePolicy. .build-curve pol mb n-layers wave-surprisal-bps eff-pin))
         (tot-toks (apply + curve))
         (flat-toks (* mb n-layers))
         (eff-ratio-bps (quotient (* tot-toks 10000) (max 1 flat-toks)))
         (hph (.call SerpentineSlcSchedulePolicy. .phase-for-expert #t wave-parity)))
    (.o waves-fused: wf
        mega-batch-tokens: mb
        adaptive-survival-bps: surv-bps
        pinned-tokens: eff-pin
        layer-tokens: curve
        effective-compute-ratio-bps: eff-ratio-bps
        radix-sram-bytes: (.@ pol radix-sram-bytes)
        hot-expert-phase: hph
        register-shuffle-multitile?: (.@ slc-pol enable-register-shuffle?))))
