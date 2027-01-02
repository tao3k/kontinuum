// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsHermeticWorldCapSafety {
  requirement def HermeticWorldCapabilitySafety {
    doc /* Unified 17-slice physical / 27-slice total hermetic world POO capability
           enforces fail-closed constructor parameters, eager multicore slice materialization,
           O(1) slice-membership LUTs, and exact LIFO dynamic-wind restoration. */
  }
  part def HermeticWorldCapability {
    attribute sourceModule = "std/contracts/hermetic-world-capability.ss";
    attribute quintSpec = "dev/proofs/quint/std_contracts_hermetic_world_cap_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SingleHostSeqlockLineageAndSimdSamplerSafety.lean";
    attribute totalSlices = 27;
  }
}
