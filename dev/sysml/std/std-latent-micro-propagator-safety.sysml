// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdLatentMicroPropagatorSafety {
  requirement def StdLatentMicroPropagatorSafetyReq {
    doc /* Latent micro-propagator enforces fail-closed slice-sketch bounds
           before unsafe inner unrolling, positive prefix-spine tree and
           buffer guards, finite temperature Gumbel ranking, and single-shift
           context ring updates. */
  }
  part def LatentMicroPropagator {
    attribute sourceModule = "std/algorithms/latent-micro-propagator.ss";
    attribute quintSpec = "dev/proofs/quint/std_latent_micro_propagator_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/WaveTwelveZeroCCoreSafety.lean";
    attribute defaultDim = 64;
  }
}
