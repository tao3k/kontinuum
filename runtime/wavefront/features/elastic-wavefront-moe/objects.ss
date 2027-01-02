;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +elastic-wavefront-moe)`.

(import (only-in :clan/poo/object .o object?)
        "./moe.ss"
        "./slab-convergence.ss"
        "./grouped-gemm-policy.ss"
        "./residency-stratum-policy.ss"
        "./inram-strided-policy.ss"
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
        "./superwave-roofline-policy.ss")

(export DecodeElasticWavefrontMoeExports
        EnableDecodeElasticWavefrontMoe)

(def DecodeElasticWavefrontMoeExports
  (.o (feature := 'decode-elastic-wavefront-moe)
      (implementation := 'decode-epistemic-elastic-wavefront-moe-engine)
      (library := 'tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface)
      (elastic-wavefront-moe-iface := (make-elastic-wavefront-moe-iface))
      (EpistemicElasticWavefront. := EpistemicElasticWavefront.)
      (open-wavefront! := open-elastic-wavefront!)
      (close-wavefront! := close-elastic-wavefront!)
      (run-wavefront! := run-elastic-wavefront!)
      (cosine-sim-milli := f32vector-cosine-sim-milli)
      (contract-admitted? := idwr-elastic-wavefront-admitted?)
      (SlabConvergencePolicy. := SlabConvergencePolicy.)
      (WavefrontGroupedGemmPolicy. := WavefrontGroupedGemmPolicy.)
      (WavefrontResidencyStratumPolicy. := WavefrontResidencyStratumPolicy.)
      (WavefrontInRamStridedPolicy. := WavefrontInRamStridedPolicy.)
      (CoexistentElasticMoeSpacetimeProto. := CoexistentElasticMoeSpacetimeProto.)
      (LumiBoundedResidencyContract. := LumiBoundedResidencyContract.)
      (AdaptiveElasticResidencyPolicy. := AdaptiveElasticResidencyPolicy.)
      (SessionOntologySurgePolicy. := SessionOntologySurgePolicy.)
      (SurgeRefreshAndMtpWavePolicy. := SurgeRefreshAndMtpWavePolicy.)
      (ElasticSurgeDflashAndMtpWidthPolicy. := ElasticSurgeDflashAndMtpWidthPolicy.)
      (SurgeWaveUnionDagPolicy. := SurgeWaveUnionDagPolicy.)
      (ElasticQ2DualTierSurgePolicy. := ElasticQ2DualTierSurgePolicy.)
      (AdaptiveWaterfillQ2SpilloverPolicy. := AdaptiveWaterfillQ2SpilloverPolicy.)
      (RateDistortionQ3SurgePolicy. := RateDistortionQ3SurgePolicy.)
      (TriTierZeroMissPyramidPolicy. := TriTierZeroMissPyramidPolicy.)
      (CalibratedPrunerAndResidentDflashPolicy. := CalibratedPrunerAndResidentDflashPolicy.)
      (AcceptancePreservingUnionCapPolicy. := AcceptancePreservingUnionCapPolicy.)
      (PyramidConservingSwapPolicy. := PyramidConservingSwapPolicy.)
      (EntropyBackoffSanctityPolicy. := EntropyBackoffSanctityPolicy.)
      (ControlPlaneSafetyPolicy. := ControlPlaneSafetyPolicy.)
      (SingleStreamSuperwaveRooflinePolicy. := SingleStreamSuperwaveRooflinePolicy.)))

(def (EnableDecodeElasticWavefrontMoe (inherited :~ object?))
  (.o (:: self inherited)
      (elastic-wavefront-moe := DecodeElasticWavefrontMoeExports)))
