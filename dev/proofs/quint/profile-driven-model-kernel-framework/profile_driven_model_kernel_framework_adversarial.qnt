// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `profile_driven_model_kernel_framework`
// (7 negative fault-injection mutants proving every invariant is load-bearing).

module profile_driven_model_kernel_framework_adversarial {
  import profile_driven_model_kernel_framework.* from "./profile_driven_model_kernel_framework"

  // Mutant 1: Kernel dispatch table selects a non-0ULP FastCommodity rule under Audit0ULP.
  action mutantAuditDowngradeRule = all {
    activeRequire0Ulp' = true,
    selectedKernel0UlpOk' = false,
    registeredRoleCount' = registeredRoleCount, maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram,
    floorRequirePoo' = floorRequirePoo, floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows, ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots, pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid, activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets, retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Mutant 2: Kernel Profile admits a tile whose TG SRAM exceeds target ceiling (32 KiB).
  action mutantSramOverflowKernel = all {
    selectedKernelSram' = targetMaxSram + 4096,
    registeredRoleCount' = registeredRoleCount, maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo, floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo, activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows, ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots, pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid, activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets, retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Mutant 3: Lower-tier Runtime/Model override weakens Band-5 Governance Floor.
  action mutantGovernanceFloorWeakening = all {
    floorRequire0Ulp' = true,
    activeRequire0Ulp' = false,
    registeredRoleCount' = registeredRoleCount, maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram, selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo, activeRequirePoo' = activeRequirePoo,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows, ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots, pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid, activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets, retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Mutant 4: 27B speculative SSM ring allocates G=16, w=4 (80 rows) bypassing 512 MiB cap.
  action mutantSsmRingBudgetOverflow = all {
    ssmRingMaxRows' = 80,
    registeredRoleCount' = registeredRoleCount, maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram, selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo, floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo, activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmPoolSlots' = ssmPoolSlots, activeDecodeSlots' = activeDecodeSlots,
    pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid, activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets, retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Mutant 5: Plan Bytecode op references a weight role unbound in WeightBindingTable.
  action mutantUnboundWeightRole = all {
    maxReferencedRole' = registeredRoleCount,
    registeredRoleCount' = registeredRoleCount,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram, selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo, floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo, activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows, ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots, pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid, activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets, retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Mutant 6: Forged ProfileBundle with invalid FNV-64 digest bypasses C11 admission gate.
  action mutantDigestTamperInstall = all {
    bundleDigestValid' = false,
    registeredRoleCount' = registeredRoleCount, maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram, selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo, floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo, activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows, ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots, pinnedSpineSlots' = pinnedSpineSlots,
    activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets, retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Mutant 7: Atomic ProfileBundle hot-swap frees old tables while wave tickets are in-flight.
  action mutantHotSwapInFlightUaf = all {
    inFlightTickets > 0,
    retiredWhileInFlight' = true,
    registeredRoleCount' = registeredRoleCount, maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent, targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram, selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo, floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo, activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes, ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows, ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots, pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid, activeBundleGen' = activeBundleGen,
    inFlightTickets' = inFlightTickets,
  }

  run cleanProfileFrameworkTraceTest =
    init
      .then(registerModelProfile(24, 23, 44))
      .then(selectKernelProfileRule(10368, true))
      .then(selectKernelProfileRule(49152, false))
      .then(composeRuntimeOverride(false, false, 512))
      .then(admitDecodeStreams(80))
      .then(acquireBundleTicket)
      .then(hotSwapVerifiedBundle(true))
      .then(hotSwapVerifiedBundle(false))
      .then(releaseBundleTicket)
      .expect(invAll)

  run mutant1AuditDowngradeCaughtTest =
    init.then(mutantAuditDowngradeRule).expect(not(invAll))

  run mutant2SramOverflowCaughtTest =
    init.then(mutantSramOverflowKernel).expect(not(invAll))

  run mutant3GovernanceFloorWeakeningCaughtTest =
    init.then(mutantGovernanceFloorWeakening).expect(not(invAll))

  run mutant4SsmRingOverflowCaughtTest =
    init.then(mutantSsmRingBudgetOverflow).expect(not(invAll))

  run mutant5UnboundWeightRoleCaughtTest =
    init.then(mutantUnboundWeightRole).expect(not(invAll))

  run mutant6DigestTamperCaughtTest =
    init.then(mutantDigestTamperInstall).expect(not(invAll))

  run mutant7HotSwapUafCaughtTest =
    init.then(acquireBundleTicket).then(mutantHotSwapInFlightUaf).expect(not(invAll))
}
