// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdSubstrateResidencyPortCapSafety {
  requirement def StdSubstrateResidencyPortCapSafetyReq {
    doc /* Tier-1 POO CLOS-MOP substrate residency and offload capability ports
           enforce fail-closed non-negative budgets, bounded pressure levels,
           zero-alloc hermetic admission verdicts, and sealed 5-slice registry. */
  }
  part def SubstrateResidencyPortCap {
    attribute sourceModule = "std/contracts/substrate-residency-port-capability.ss";
    attribute quintSpec = "dev/proofs/quint/std_substrate_residency_port_cap_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/StdAlgorithmsSingleStreamConvergenceSafety.lean";
    attribute residencySliceCount = 5;
  }
}
