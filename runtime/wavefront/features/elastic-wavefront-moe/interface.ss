;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(decode +elastic-wavefront-moe)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss"
        "./coexistent-spacetime-policy.ss"
        "./lumi-bounded-residency-policy.ss"
        "./adaptive-elastic-residency-policy.ss"
        "./session-ontology-surge-policy.ss"
        "./surge-refresh-mtp-policy.ss"
        "./elastic-surge-dflash-policy.ss"
        "./surge-wave-union-dag-policy.ss"
        "./elastic-q2-dual-tier-policy.ss"
        "./adaptive-waterfill-q2-policy.ss"
        "./rate-distortion-q3-surge-policy.ss"
        "./tri-tier-pyramid-policy.ss"
        "./calibrated-pruner-and-resident-dflash-policy.ss"
        "./acceptance-preserving-union-cap-policy.ss"
        "./pyramid-conserving-swap-policy.ss"
        "./entropy-backoff-sanctity-policy.ss"
        "./control-plane-safety-policy.ss"
        "./superwave-roofline-policy.ss"
        "./hardware-roofline-shannon-policy.ss"
        "./register-direct-roofline-shannon-policy.ss"
        "./quad-shuffle-roofline-renewal-policy.ss"
        "./wks-moe-dual-pass-policy.ss"
        "./adaptive-swizzle-and-wave-confidence-policy.ss"
        "./contiguous-q6k-shortlist-and-dual-slot-policy.ss")

(export Feature
        (import: "./types.ss" "./objects.ss" "./coexistent-spacetime-policy.ss"
                 "./lumi-bounded-residency-policy.ss"
                 "./adaptive-elastic-residency-policy.ss"
                 "./session-ontology-surge-policy.ss"
                 "./surge-refresh-mtp-policy.ss"
                 "./elastic-surge-dflash-policy.ss"
                 "./surge-wave-union-dag-policy.ss"
                 "./elastic-q2-dual-tier-policy.ss"
                 "./adaptive-waterfill-q2-policy.ss"
                 "./rate-distortion-q3-surge-policy.ss"
                 "./tri-tier-pyramid-policy.ss"
                 "./calibrated-pruner-and-resident-dflash-policy.ss"
                 "./acceptance-preserving-union-cap-policy.ss"
                 "./pyramid-conserving-swap-policy.ss"
                 "./entropy-backoff-sanctity-policy.ss"
                 "./control-plane-safety-policy.ss"
                 "./superwave-roofline-policy.ss"
                 "./hardware-roofline-shannon-policy.ss"
                 "./register-direct-roofline-shannon-policy.ss"
                 "./quad-shuffle-roofline-renewal-policy.ss"
                 "./wks-moe-dual-pass-policy.ss"
                 "./adaptive-swizzle-and-wave-confidence-policy.ss"
                 "./contiguous-q6k-shortlist-and-dual-slot-policy.ss"))

(.def Feature
  requires: '(wavefront/expert-planner wavefront/wavefront-runtime wavefront/spine-lda-wavefront)
  implied-modules: '()
  refine: EnableDecodeElasticWavefrontMoe
  contract: DecodeElasticWavefrontMoeFeatureContract)
