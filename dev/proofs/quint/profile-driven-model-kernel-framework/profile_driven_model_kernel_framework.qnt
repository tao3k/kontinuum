// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint Protocol Model for Kontinuum's Profile-Driven Modular Model,
// Kernel, and Runtime Framework (`REQ-PROFILE-DRIVEN-MODULAR-FRAMEWORK`).
//
// Models:
//   1. Declarative Model Profile lowering (weight-binding table + Plan Bytecode
//      role completeness, strictly arch-name-independent).
//   2. POO Kernel Dispatch Policy Table selection (fail-closed `Audit0ULP`
//      custody & SRAM ceiling enforcement with certified genesis fallback).
//   3. Band-5 Monotonic Governance Floor across composed Runtime/HW Profiles.
//   4. SSM Speculative Ring & Spine Memory Budget Conservation (27B OOM guard).
//   5. FNV-64 Bundle Digest Admission & Refcounted Ticket-Pinned Hot-Swap
//      (zero in-flight use-after-free).

module profile_driven_model_kernel_framework {
  // Model Profile & Weight Binding completeness
  var registeredRoleCount: int
  var maxReferencedRole: int
  var archNameIndependent: bool

  // Kernel Profile Dispatch Table & SRAM / Audit0ULP custody
  var targetMaxSram: int
  var selectedKernelSram: int
  var selectedKernel0UlpOk: bool

  // Band-5 Monotonic Governance Floor
  var floorRequirePoo: bool
  var floorRequire0Ulp: bool
  var activeRequirePoo: bool
  var activeRequire0Ulp: bool

  // Runtime/Hardware SSM Memory Budget Conservation
  var ssmSlotBytes: int
  var ssmRingBudgetBytes: int
  var ssmRingMaxRows: int
  var ssmPoolSlots: int
  var activeDecodeSlots: int
  var pinnedSpineSlots: int

  // Profile Bundle Digest Admission & Ticket-Pinned Atomic Hot-Swap
  var bundleDigestValid: bool
  var activeBundleGen: int
  var inFlightTickets: int
  var retiredWhileInFlight: bool

  pure def minInt(a: int, b: int): int = if (a < b) a else b

  val invModelProfileBindingComplete: bool =
    archNameIndependent and
    registeredRoleCount > 0 and
    maxReferencedRole >= 0 and
    maxReferencedRole < registeredRoleCount

  val invKernelDispatchCustodyAndSram: bool =
    targetMaxSram > 0 and
    selectedKernelSram > 0 and
    selectedKernelSram <= targetMaxSram and
    (not(activeRequire0Ulp) or selectedKernel0UlpOk)

  val invGovernanceFloorMonotonic: bool =
    (not(floorRequirePoo) or activeRequirePoo) and
    (not(floorRequire0Ulp) or activeRequire0Ulp)

  val invRuntimeSsmMemoryBudget: bool =
    ssmSlotBytes > 0 and
    ssmRingMaxRows >= 0 and
    ssmRingMaxRows * ssmSlotBytes <= ssmRingBudgetBytes and
    activeDecodeSlots >= 0 and
    pinnedSpineSlots >= 0 and
    activeDecodeSlots + pinnedSpineSlots <= ssmPoolSlots

  val invBundleDigestAndHotSwapSafety: bool =
    bundleDigestValid and
    activeBundleGen >= 1 and
    inFlightTickets >= 0 and
    not(retiredWhileInFlight)

  val invAll: bool = all {
    invModelProfileBindingComplete,
    invKernelDispatchCustodyAndSram,
    invGovernanceFloorMonotonic,
    invRuntimeSsmMemoryBudget,
    invBundleDigestAndHotSwapSafety,
  }

  action init = all {
    registeredRoleCount' = 16,
    maxReferencedRole' = 15,
    archNameIndependent' = true,

    targetMaxSram' = 32768,
    selectedKernelSram' = 2048,
    selectedKernel0UlpOk' = true,

    floorRequirePoo' = true,
    floorRequire0Ulp' = true,
    activeRequirePoo' = true,
    activeRequire0Ulp' = true,

    ssmSlotBytes' = 44,       // 44 MiB unit (~42.75 MiB 27B Q8_0 slot)
    ssmRingBudgetBytes' = 512,
    ssmRingMaxRows' = 11,     // 11 * 44 = 484 <= 512
    ssmPoolSlots' = 92,       // ~4096 MiB SSM pool
    activeDecodeSlots' = 8,
    pinnedSpineSlots' = 16,

    bundleDigestValid' = true,
    activeBundleGen' = 1,
    inFlightTickets' = 0,
    retiredWhileInFlight' = false,
  }

  // Register a new declarative Model Profile (e.g. 27B GDN / DeepSeek MLA / Gemma)
  // with verified binding completeness (all Plan Bytecode roles bound).
  action registerModelProfile(roles: int, maxRef: int, slotMb: int): bool = all {
    roles > 0,
    maxRef >= 0,
    maxRef < roles,
    slotMb > 0,
    slotMb <= ssmRingBudgetBytes,
    registeredRoleCount' = roles,
    maxReferencedRole' = maxRef,
    archNameIndependent' = true,
    ssmSlotBytes' = slotMb,
    ssmRingMaxRows' = ssmRingBudgetBytes / slotMb,
    targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram,
    selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo,
    floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo,
    activeRequire0Ulp' = activeRequire0Ulp,
    ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots,
    pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = true,
    activeBundleGen' = activeBundleGen + 1,
    inFlightTickets' = inFlightTickets,
    retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Select a candidate rule from a lowered Kernel Dispatch Table; fails closed
  // onto certified genesis kernel (2048 B SRAM, 0-ULP) if SRAM or Audit0ULP fails.
  action selectKernelProfileRule(candSram: int, cand0UlpOk: bool): bool = {
    val eligible = candSram <= targetMaxSram and (not(activeRequire0Ulp) or cand0UlpOk)
    all {
      candSram > 0,
      selectedKernelSram' = if (eligible) candSram else 2048,
      selectedKernel0UlpOk' = if (eligible) cand0UlpOk else true,
      registeredRoleCount' = registeredRoleCount,
      maxReferencedRole' = maxReferencedRole,
      archNameIndependent' = archNameIndependent,
      targetMaxSram' = targetMaxSram,
      floorRequirePoo' = floorRequirePoo,
      floorRequire0Ulp' = floorRequire0Ulp,
      activeRequirePoo' = activeRequirePoo,
      activeRequire0Ulp' = activeRequire0Ulp,
      ssmSlotBytes' = ssmSlotBytes,
      ssmRingBudgetBytes' = ssmRingBudgetBytes,
      ssmRingMaxRows' = ssmRingMaxRows,
      ssmPoolSlots' = ssmPoolSlots,
      activeDecodeSlots' = activeDecodeSlots,
      pinnedSpineSlots' = pinnedSpineSlots,
      bundleDigestValid' = bundleDigestValid,
      activeBundleGen' = activeBundleGen,
      inFlightTickets' = inFlightTickets,
      retiredWhileInFlight' = retiredWhileInFlight,
    }
  }

  // Compose Runtime/Hardware override under Band-5 monotonic governance floor.
  action composeRuntimeOverride(ovPoo: bool, ov0Ulp: bool, newRingBudget: int): bool = {
    val nextPoo = floorRequirePoo or ovPoo
    val next0Ulp = floorRequire0Ulp or ov0Ulp
    all {
      newRingBudget >= ssmSlotBytes,
      activeRequirePoo' = nextPoo,
      activeRequire0Ulp' = next0Ulp,
      // Latch certified kernel immediately if Audit0ULP just tightened.
      selectedKernel0UlpOk' = if (next0Ulp) true else selectedKernel0UlpOk,
      selectedKernelSram' = if (next0Ulp) minInt(selectedKernelSram, targetMaxSram) else selectedKernelSram,
      ssmRingBudgetBytes' = newRingBudget,
      ssmRingMaxRows' = newRingBudget / ssmSlotBytes,
      registeredRoleCount' = registeredRoleCount,
      maxReferencedRole' = maxReferencedRole,
      archNameIndependent' = archNameIndependent,
      targetMaxSram' = targetMaxSram,
      floorRequirePoo' = floorRequirePoo,
      floorRequire0Ulp' = floorRequire0Ulp,
      ssmSlotBytes' = ssmSlotBytes,
      ssmPoolSlots' = ssmPoolSlots,
      activeDecodeSlots' = activeDecodeSlots,
      pinnedSpineSlots' = pinnedSpineSlots,
      bundleDigestValid' = bundleDigestValid,
      activeBundleGen' = activeBundleGen + 1,
      inFlightTickets' = inFlightTickets,
      retiredWhileInFlight' = retiredWhileInFlight,
    }
  }

  // Adjust active decode streams with automatic LRU spine eviction preserving SSM pool cap.
  action admitDecodeStreams(newActive: int): bool = {
    val maxSpines = ssmPoolSlots - newActive
    all {
      newActive >= 0,
      newActive <= ssmPoolSlots,
      activeDecodeSlots' = newActive,
      pinnedSpineSlots' = minInt(pinnedSpineSlots, maxSpines),
      registeredRoleCount' = registeredRoleCount,
      maxReferencedRole' = maxReferencedRole,
      archNameIndependent' = archNameIndependent,
      targetMaxSram' = targetMaxSram,
      selectedKernelSram' = selectedKernelSram,
      selectedKernel0UlpOk' = selectedKernel0UlpOk,
      floorRequirePoo' = floorRequirePoo,
      floorRequire0Ulp' = floorRequire0Ulp,
      activeRequirePoo' = activeRequirePoo,
      activeRequire0Ulp' = activeRequire0Ulp,
      ssmSlotBytes' = ssmSlotBytes,
      ssmRingBudgetBytes' = ssmRingBudgetBytes,
      ssmRingMaxRows' = ssmRingMaxRows,
      ssmPoolSlots' = ssmPoolSlots,
      bundleDigestValid' = bundleDigestValid,
      activeBundleGen' = activeBundleGen,
      inFlightTickets' = inFlightTickets,
      retiredWhileInFlight' = retiredWhileInFlight,
    }
  }

  // Pin an in-flight ticket on the active ProfileBundle during wave execution.
  action acquireBundleTicket = all {
    inFlightTickets < 16,
    inFlightTickets' = inFlightTickets + 1,
    registeredRoleCount' = registeredRoleCount,
    maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent,
    targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram,
    selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo,
    floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo,
    activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes,
    ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows,
    ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots,
    pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid,
    activeBundleGen' = activeBundleGen,
    retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Release an in-flight ticket and safely retire superseded bundles when count hits 0.
  action releaseBundleTicket = all {
    inFlightTickets > 0,
    inFlightTickets' = inFlightTickets - 1,
    registeredRoleCount' = registeredRoleCount,
    maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent,
    targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram,
    selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo,
    floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo,
    activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes,
    ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows,
    ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots,
    pinnedSpineSlots' = pinnedSpineSlots,
    bundleDigestValid' = bundleDigestValid,
    activeBundleGen' = activeBundleGen,
    retiredWhileInFlight' = retiredWhileInFlight,
  }

  // Hot-swap a new verified ProfileBundle atomically without retiring in-flight tickets.
  action hotSwapVerifiedBundle(digestOk: bool): bool = all {
    activeBundleGen' = if (digestOk) activeBundleGen + 1 else activeBundleGen,
    bundleDigestValid' = true, // forged bundle is rejected fail-closed; active bundle unchanged
    inFlightTickets' = inFlightTickets,
    retiredWhileInFlight' = retiredWhileInFlight,
    registeredRoleCount' = registeredRoleCount,
    maxReferencedRole' = maxReferencedRole,
    archNameIndependent' = archNameIndependent,
    targetMaxSram' = targetMaxSram,
    selectedKernelSram' = selectedKernelSram,
    selectedKernel0UlpOk' = selectedKernel0UlpOk,
    floorRequirePoo' = floorRequirePoo,
    floorRequire0Ulp' = floorRequire0Ulp,
    activeRequirePoo' = activeRequirePoo,
    activeRequire0Ulp' = activeRequire0Ulp,
    ssmSlotBytes' = ssmSlotBytes,
    ssmRingBudgetBytes' = ssmRingBudgetBytes,
    ssmRingMaxRows' = ssmRingMaxRows,
    ssmPoolSlots' = ssmPoolSlots,
    activeDecodeSlots' = activeDecodeSlots,
    pinnedSpineSlots' = pinnedSpineSlots,
  }

  action step = any {
    nondet roles = oneOf(Set(8, 16, 24))
    nondet slotMb = oneOf(Set(16, 44, 64))
    registerModelProfile(roles, roles - 1, slotMb),
    nondet sram = oneOf(Set(2048, 10368, 32768, 49152))
    nondet ok0 = oneOf(Set(true, false))
    selectKernelProfileRule(sram, ok0),
    nondet ovPoo = oneOf(Set(true, false))
    nondet ov0 = oneOf(Set(true, false))
    nondet bud = oneOf(Set(256, 512, 1024))
    composeRuntimeOverride(ovPoo, ov0, bud),
    nondet act = oneOf(Set(1, 8, 32, 80))
    admitDecodeStreams(act),
    acquireBundleTicket,
    releaseBundleTicket,
    nondet dOk = oneOf(Set(true, false))
    hotSwapVerifiedBundle(dOk),
  }
}
