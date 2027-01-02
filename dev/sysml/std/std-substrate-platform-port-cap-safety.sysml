// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdSubstratePlatformPortCapSafety {
  requirement def StdSubstratePlatformPortCapSafetyReq {
    doc /* Tier-1 POO CLOS-MOP substrate platform, catalog, and profile-bundle capability
           ports enforce sealed 8-slice hermetic world binding, CAS-COW fail-closed
           generation/parameter installation, typed slice override guards, and zero-alloc auditing. */
  }
  part def SubstratePlatformPortCap {
    attribute sourceModule = "std/contracts/substrate-platform-port-capability.ss";
    attribute quintSpec = "dev/proofs/quint/std_substrate_platform_port_cap_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/GraphKvCodedDelivery.lean";
    attribute sliceCount = 8;
  }
}
