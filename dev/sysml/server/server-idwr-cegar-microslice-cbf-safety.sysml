// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrCegarMicrosliceCbfSafety {
  requirement def ServerIdwrCegarMicrosliceCbfSafetyReq {
    doc /* Pure-Scheme CEGAR microslice tail escalation, discrete Lyapunov
           contraction gate, and Control-Barrier Function residency controller
           enforce valid wave geometry, positive damping/contraction bounds,
           non-negative barrier budgets, and fail-closed contract admission. */
  }
  part def CegarMicrosliceCbf {
    attribute sourceModule = "server/http-plane/features/cluster-gateway/cegar-microslice-cbf.ss";
    attribute quintSpec = "dev/proofs/quint/server_idwr_cegar_microslice_cbf_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/UnifiedHttpServingDispatchSafety.lean";
    attribute maxWaveTokens = 32;
  }
}
