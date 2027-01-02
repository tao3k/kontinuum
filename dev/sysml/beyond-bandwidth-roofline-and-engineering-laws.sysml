// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Contract — Part II (First-Principles Dimensionless Laws):
// Machine-Agnostic & Model-Agnostic Roofline Physics, Control-Plane Conservation,
// Tile-Occupancy Saturation, and Causal Artifact-Closure Laws (`AR-7..AR-10`).

package KontinuumBeyondBandwidthRooflineAndEngineeringLaws {
  private import ScalarValues::*;

  requirement def AR7a_UniversalDraftOverheadRatio {
    doc /* First-principles dimensionless multi-token net-gain law:
           strictly beating B=1 weight-only roofline on ANY machine and ANY model
           requires 1024 * (wAct + wDraftTot + wKv) < accQ10 * wAct, with
           dimensionless draft overhead 4 * wDraftTot <= wAct (<= 25%). */
    attribute maxDraftToActiveRatioPct : Integer = 25;
    attribute minAcceptedGainPct : Integer = 200;
  }

  requirement def AR7b_UniversalKvToWeightRatio {
    doc /* First-principles dimensionless KV dominance law:
           wKv >= wAct universally halves decode throughput on EVERY machine and model.
           Active KV traffic per pass MUST stay bounded by 4 * wKv <= wAct (<= 25%). */
    attribute maxKvToActiveRatioPct : Integer = 25;
  }

  requirement def AR8_UniversalControlPlaneAuthorityConservation {
    doc /* Parameterized purely by memory deficit (requiredMem > availableMem):
           zero memory deficit MUST run with 0 residency authorities and 0 control tax;
           non-zero memory deficit MUST run with strictly 1 single residency authority. */
    attribute zeroDeficitAuthorities : Integer = 0;
    attribute memoryDeficitMaxAuthorities : Integer = 1;
  }

  requirement def AR9_UniversalMatrixTileOccupancySaturation {
    doc /* For ANY hardware matrix tile width T > 0, expert count E > 0, and top-K routing,
           compute-bound prefill requires dimensionless tile occupancy (B * K) / (E * T) >= 1
           (100%), combined with residentCap >= E, cpuLayerSyncs = 0, and microWaves = 0. */
    attribute minTileOccupancyPct : Integer = 100;
    attribute maxCpuLayerSyncs : Integer = 0;
    attribute maxMicroWaves : Integer = 0;
  }

  requirement def AR10_UniversalCausalDependencyClosureAndFailClosed {
    doc /* Compiled artifact caches MUST satisfy total causal dependency closure
           (trackedDeps == totalDeps, dual src+bin stamp, 0 missing required symbols),
           and strict fast-path contracts MUST reject fail-closed on any missing handle
           across all execution planes (MoE, Attention, SSM/GDN, LMHead). */
    attribute maxUncoveredDeps : Integer = 0;
    attribute maxMissingRequiredSymbols : Integer = 0;
    attribute allowSilentSlowFallbackUnderStrict : Boolean = false;
  }

  part def RooflineEngineeringArchitectureV2 {
    attribute leanProofPath : String =
      "dev/proofs/lean/InferenceContextSystem/BeyondBandwidthRooflineAndEngineeringLawsSafety.lean";
    attribute quintProjectionPath : String =
      "dev/proofs/lean/QuintProjection/IcsRooflineAndEngineeringConstitutionSpec.lean";
    attribute generatedQuintPath : String =
      "dev/proofs/quint/inference-context-system/ics_roofline_and_engineering_constitution_spec.qnt";
    attribute maxFfiAdditions : Integer = 0;
  }
}
