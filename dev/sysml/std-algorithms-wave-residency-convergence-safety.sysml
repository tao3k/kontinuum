// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdAlgorithmsWaveResidencyConvergenceSafety {
  requirement def WaveResidencyConvergenceReq {
    doc /* Domain-agnostic Tier-1 Sparse-MoE wave residency convergence, Dynamic Config
         * driven Single-CB admission & prefill staging-fit compaction, O(M+N) prefix
         * subset reuse, breaker-harmonic envelope budget, and eager POO sealing. */
  }
  part def WaveResidencyConvergenceComponent {
    attribute sourcePath  = "std/algorithms/wave-residency-convergence.ss";
    attribute quintSpec   = "dev/proofs/quint/std_algorithms_wave_residency_convergence_safety_spec.qnt";
    attribute leanProof   = "dev/proofs/lean/AscentTenantHealthGovernanceCanonicalTimelineSealingAndWavefiveEmmuHardeningSafety.lean";
    attribute bklFloorQ16 = 39322;
  }
}
