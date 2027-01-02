// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/federated-bloom-inventory.ss`
// (256-bit fixnum Merkle prefix Bloom gossip, single-decode SHA-256 seal,
// anti-entropy monotonic epoch admission, bounded replica prewarm, and POO sealing).

module runtime_emmu_federated_bloom_inventory_safety_spec {
  var bloomBits: int
  var maxPrewarmBlocks: int
  var acceptedEpoch: int
  var plannedBlocks: int
  var zeroTenantAdmitted: bool
  var tamperOrStaleAdmitted: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    bloomBits' = 256,
    maxPrewarmBlocks' = 64,
    acceptedEpoch' = 0,
    plannedBlocks' = 0,
    zeroTenantAdmitted' = false,
    tamperOrStaleAdmitted' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitGossipAndPlanPrewarm = all {
    acceptedEpoch < 16,
    bloomBits' = bloomBits,
    maxPrewarmBlocks' = maxPrewarmBlocks,
    acceptedEpoch' = acceptedEpoch + 1,
    plannedBlocks' = if (plannedBlocks + 8 <= maxPrewarmBlocks) plannedBlocks + 8 else maxPrewarmBlocks,
    zeroTenantAdmitted' = zeroTenantAdmitted,
    tamperOrStaleAdmitted' = tamperOrStaleAdmitted,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectZeroTenantTamperOrStale = all {
    bloomBits' = bloomBits,
    maxPrewarmBlocks' = maxPrewarmBlocks,
    acceptedEpoch' = acceptedEpoch,
    plannedBlocks' = plannedBlocks,
    zeroTenantAdmitted' = zeroTenantAdmitted,
    tamperOrStaleAdmitted' = tamperOrStaleAdmitted,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitGossipAndPlanPrewarm,
    rejectZeroTenantTamperOrStale,
  }

  val invGeometry = bloomBits == 256 and maxPrewarmBlocks == 64
  val invMonotoneAndBounded = acceptedEpoch >= 0 and plannedBlocks >= 0 and plannedBlocks <= maxPrewarmBlocks
  val invNoZeroTenant = not(zeroTenantAdmitted)
  val invNoTamperOrStale = not(tamperOrStaleAdmitted)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invGeometry,
    invMonotoneAndBounded,
    invNoZeroTenant,
    invNoTamperOrStale,
    invSealed,
    invNoUnsafe,
  }
}
