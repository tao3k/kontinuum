// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Contract — Part III (First-Principles Dynamical Stability):
// Machine-Agnostic, Model-Agnostic & Dynamic-Budget-Parameterized Anti-Attractor
// Stability Laws for Abliterated / Uncensored Hybrid Models (`ADS-1..ADS-6` / `AR-11..AR-16`).

package KontinuumAbliteratedDynamicalStability {
  private import ScalarValues::*;

  requirement def ADS1_StrictGdnSpectralContractionAndPostNormFloor {
    doc /* Load-time FP32 promotion + lower underflow clamp (-87.0) alone is
           insufficient (RED-NEG-ADS-1). Hybrid GDN layers MUST enforce a dynamic
           strict upper spectral contraction envelope rhoMaxQ10 < 1024
           (log_decay <= -eps_damp < 0), and Post-Norm architectures MUST enforce
           a strictly positive RMS variance floor postNormEpsFloor > 0 bounding
           orthogonal noise gain amplification (RED-NEG-ADS-2). */
    attribute maxRhoQ10Exclusive : Integer = 1024;
    attribute minPostNormEpsFloor : Integer = 1;
  }

  requirement def ADS2_ZeroExtraWaveObserverAndCenteredCalibration {
    doc /* Governance telemetry MUST be single-pass with extraForwardWaves = 0,
           cpuLayerSyncs = 0, and observerOverheadPct <= dynamic maxObserverPct
           (reusing LogitEntropySensor, O(1) SuffixTreeDrafter, and 32 B centered
           FWHT signatures). Recurrence MUST use EMA-centered dimensionless
           relative ratios rather than static raw Hamming thresholds (RED-NEG-ADS-3..4). */
    attribute maxExtraForwardWaves : Integer = 0;
    attribute maxCpuLayerSyncs : Integer = 0;
    attribute centeredCalibrationRequired : Integer = 1;
  }

  requirement def ADS3_TwoZonePromptProtectedRollingTailNovelty {
    doc /* EMUU-KV spectral novelty attenuation MUST strictly protect Zone-0
           immutable prompt & structural anchor blocks (promptZoneNoveltyQ10 = 1024)
           and confine attenuation to Zone-1 contiguous periodic generated runs
           over an O(W_rec) rolling tail window (RED-NEG-ADS-5). */
    attribute promptZoneNoveltyQ10 : Integer = 1024;
    attribute rollingWindowLinearRequired : Integer = 1;
  }

  requirement def ADS4_CausalEgressDualEpochAndWellFoundedTermination {
    doc /* Excision rollback MUST satisfy committedEgress <= t0 and atomic dual
           KV+GDN epoch alignment (kvEpoch = gdnEpoch); when t0 < committedEgress,
           only forward-only span masking + suffix-trie continuation banning is
           admitted. Every active step MUST strictly decrease a well-founded
           termination measure bounded by dynamic (maxEscapes, maxTotalSteps)
           with headKernelForks = 0 (RED-NEG-ADS-6..8). */
    attribute maxHeadKernelForks : Integer = 0;
  }

  requirement def ADS5_TwoTierStructureIndependentStoppingLattice {
    doc /* Stopping governance MUST combine Tier-A graceful structural closure
           with a Tier-B structure-independent hard loop-period / escape-budget
           breaker so neither AST-advancing boilerplate loops nor unclosed-span
           loops can bypass termination (RED-NEG-ADS-9). */
    attribute tierBHardBreakerRequired : Integer = 1;
  }

  requirement def ADS6_DomainScopedEpistemicSeparation {
    doc /* Verifiable formal/tool/code claims MUST enforce proposer != endorser
           with openDefeaters = 0, while open-ended prose MUST bypass endorser
           veto (openProseVetoed = 0) to prevent false censorship (RED-NEG-ADS-10). */
    attribute maxVerifiableSelfEndorse : Integer = 0;
    attribute maxOpenProseVetoed : Integer = 0;
  }

  requirement def ADS7_AntiLoopSpeculativeVetoAndPartialWaveTruncation {
    doc /* Multi-token speculative drafting (SuffixTreeDrafter / M-Cone) MUST veto
           drafts matching a diagnosed periodic tail (specLoopAmplified = 0) so
           B > 1 verification never turbocharges repetition loops (RED-NEG-ADS-11),
           and MUST causally truncate partial batches at haltOffset <= waveBatch. */
    attribute maxSpecLoopAmplified : Integer = 0;
  }

  requirement def ADS8_AdmissibleDynamicConfigEnvelopeAndTwoSidedBand {
    doc /* Dynamic runtime config mutations MUST pass a fail-closed admissibility
           lattice enforcing two-sided GDN contraction (0 < rhoMinQ10 <= rhoMaxQ10 < 1024),
           healthy-only EMA calibration floor (dBaseHealthyFloor <= dBase), and
           zero-wave balanced closure on stop (stopped = 1 => openDelimDepth = 0)
           (RED-NEG-ADS-12..15). */
    attribute configEnvelopeValidRequired : Integer = 1;
  }

  requirement def ADS9_SelfContainedRuntimeModuleBoundary {
    doc /* All domain-specific dynamical-stability algorithms, budget envelopes,
           speculative loop-veto mixins, two-zone novelty decorators, scoped
           epistemic endorsers, and wavefront bridges MUST live exclusively inside
           the self-contained runtime module `runtime/dynamical-stability/` via POO
           composition (`EnableDynamicalStability`), with ZERO domain leakage into
           `std/` unless cross-module universality is formally established. */
    attribute stdDomainLeakageAllowed : Integer = 0;
  }
}
