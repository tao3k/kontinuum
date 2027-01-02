// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint State Machine for the 4-Cut Architectural Constitution
// (`AR-1..AR-6`): Hardware-Roofline `B > 1` Necessity, In-RAM vs Over-RAM
// Zero-Churn Bifurcation, GPU-Native 1-CB `simdgroup_matrix` Grouped-GEMM
// Prefill, Zero-Rollback `B > 1` Verification, `.kmsl` Dual-Stamp + Manifest
// Coherence, Fail-Closed Fast-Path Hard Contract, and Thin Blind Actuator.

module in_ram_roofline_and_fast_path_architecture_spec {
  // Regime tags: 0 = uninitialized, 1 = InRamFullResident, 2 = OverRamWindowed
  // FastPath outcome tags: 0 = okSingleCb, 1 = rejectedFailClosed, 2 = silentDegraded
  var totalRamMib: int
  var availRamMib: int
  var pressureLevel: int
  var swapoutsPerSec: int
  var modelTotalMib: int
  var kvScratchMib: int
  var nLayers: int
  var nExperts: int
  var regime: int
  var residentExperts: int
  var slabsPerLayer: int
  var bit62PerExpertBufs: int
  var tier1Misses: int
  var tier2StagingCopies: int
  var reconcileMutations: int
  var prefillCmdBufs: int
  var prefillCpuSyncs: int
  var prefillMicroWaves: int
  var prefillUsesAmx: bool
  var verifyBatch: int
  var verifyRollbacks: int
  var kmslSrcMatch: bool
  var kmslBinMatch: bool
  var kmslManifestOk: bool
  var kmslAdmitted: bool
  var requireFastPath: bool
  var psoAndGatedOk: bool
  var fastPathOutcome: int
  var ffiAdditions: int
  var bwMbPerSec: int
  var activeMbPerPass: int
  var acceptedPerPass: int
  var unsafeObserved: bool

  pure def inRamAdmissible(tram: int, avail: int, prs: int, swp: int, modMib: int, kvMib: int): bool =
    tram > 0 and prs == 0 and swp == 0 and
    (modMib + kvMib) * 100 <= tram * 70 and
    (modMib + kvMib + 2048) <= avail

  pure def rooflineMaxTps(bw: int, act: int, acc: int): int =
    if (act <= 0) 0 else (bw * acc) / act

  action init = all {
    totalRamMib' = 32768,
    availRamMib' = 24576,
    pressureLevel' = 0,
    swapoutsPerSec' = 0,
    modelTotalMib' = 16384,
    kvScratchMib' = 1024,
    nLayers' = 30,
    nExperts' = 128,
    regime' = 1,
    residentExperts' = 128,
    slabsPerLayer' = 2,
    bit62PerExpertBufs' = 0,
    tier1Misses' = 0,
    tier2StagingCopies' = 0,
    reconcileMutations' = 0,
    prefillCmdBufs' = 1,
    prefillCpuSyncs' = 0,
    prefillMicroWaves' = 0,
    prefillUsesAmx' = true,
    verifyBatch' = 4,
    verifyRollbacks' = 0,
    kmslSrcMatch' = true,
    kmslBinMatch' = true,
    kmslManifestOk' = true,
    kmslAdmitted' = true,
    requireFastPath' = true,
    psoAndGatedOk' = true,
    fastPathOutcome' = 0,
    ffiAdditions' = 0,
    bwMbPerSec' = 200000,
    activeMbPerPass' = 2300,
    acceptedPerPass' = 2,
    unsafeObserved' = false,
  }

  // Valid transition 1: Clean In-RAM 26B model with GPU 1-CB AMX prefill & B=4 zero-rollback decode
  action stepInRam26B = all {
    totalRamMib' = 32768,
    availRamMib' = 24576,
    pressureLevel' = 0,
    swapoutsPerSec' = 0,
    modelTotalMib' = 16384,
    kvScratchMib' = 1024,
    nLayers' = 30,
    nExperts' = 128,
    regime' = 1,
    residentExperts' = 128,
    slabsPerLayer' = 2,
    bit62PerExpertBufs' = 0,
    tier1Misses' = 0,
    tier2StagingCopies' = 0,
    reconcileMutations' = 0,
    prefillCmdBufs' = 1,
    prefillCpuSyncs' = 0,
    prefillMicroWaves' = 0,
    prefillUsesAmx' = true,
    verifyBatch' = 4,
    verifyRollbacks' = 0,
    kmslSrcMatch' = true,
    kmslBinMatch' = true,
    kmslManifestOk' = true,
    kmslAdmitted' = true,
    requireFastPath' = true,
    psoAndGatedOk' = true,
    fastPathOutcome' = 0,
    ffiAdditions' = 0,
    bwMbPerSec' = 200000,
    activeMbPerPass' = 2300,
    acceptedPerPass' = 2,
    unsafeObserved' = false,
  }

  // Valid transition 2: Over-RAM 34 GiB 35B model safely routed to OverRamWindowed (no swap storm)
  action stepOverRam35BSafe = all {
    totalRamMib' = 32768,
    availRamMib' = 24576,
    pressureLevel' = 0,
    swapoutsPerSec' = 0,
    modelTotalMib' = 34816,
    kvScratchMib' = 1024,
    nLayers' = 40,
    nExperts' = 256,
    regime' = 2,
    residentExperts' = 64,
    slabsPerLayer' = 3,
    bit62PerExpertBufs' = 64,
    tier1Misses' = 0,
    tier2StagingCopies' = 0,
    reconcileMutations' = 2,
    prefillCmdBufs' = 1,
    prefillCpuSyncs' = 0,
    prefillMicroWaves' = 0,
    prefillUsesAmx' = false,
    verifyBatch' = 1,
    verifyRollbacks' = 0,
    kmslSrcMatch' = true,
    kmslBinMatch' = true,
    kmslManifestOk' = true,
    kmslAdmitted' = true,
    requireFastPath' = true,
    psoAndGatedOk' = true,
    fastPathOutcome' = 0,
    ffiAdditions' = 0,
    bwMbPerSec' = 200000,
    activeMbPerPass' = 2000,
    acceptedPerPass' = 1,
    unsafeObserved' = false,
  }

  // Valid transition 3: Stale .kmsl old-binary entry cleanly rejected & regenerated
  action stepKmslRejectStale = all {
    totalRamMib' = totalRamMib,
    availRamMib' = availRamMib,
    pressureLevel' = pressureLevel,
    swapoutsPerSec' = swapoutsPerSec,
    modelTotalMib' = modelTotalMib,
    kvScratchMib' = kvScratchMib,
    nLayers' = nLayers,
    nExperts' = nExperts,
    regime' = regime,
    residentExperts' = residentExperts,
    slabsPerLayer' = slabsPerLayer,
    bit62PerExpertBufs' = bit62PerExpertBufs,
    tier1Misses' = tier1Misses,
    tier2StagingCopies' = tier2StagingCopies,
    reconcileMutations' = reconcileMutations,
    prefillCmdBufs' = prefillCmdBufs,
    prefillCpuSyncs' = prefillCpuSyncs,
    prefillMicroWaves' = prefillMicroWaves,
    prefillUsesAmx' = prefillUsesAmx,
    verifyBatch' = verifyBatch,
    verifyRollbacks' = verifyRollbacks,
    kmslSrcMatch' = true,
    kmslBinMatch' = false,
    kmslManifestOk' = false,
    kmslAdmitted' = false,
    requireFastPath' = true,
    psoAndGatedOk' = true,
    fastPathOutcome' = 0,
    ffiAdditions' = 0,
    bwMbPerSec' = bwMbPerSec,
    activeMbPerPass' = activeMbPerPass,
    acceptedPerPass' = acceptedPerPass,
    unsafeObserved' = false,
  }

  // Valid transition 4: Missing gated PSO under FastPathHardContract fails closed (never silent 10x fallback)
  action stepFastPathFailClosed = all {
    totalRamMib' = totalRamMib,
    availRamMib' = availRamMib,
    pressureLevel' = pressureLevel,
    swapoutsPerSec' = swapoutsPerSec,
    modelTotalMib' = modelTotalMib,
    kvScratchMib' = kvScratchMib,
    nLayers' = nLayers,
    nExperts' = nExperts,
    regime' = regime,
    residentExperts' = residentExperts,
    slabsPerLayer' = slabsPerLayer,
    bit62PerExpertBufs' = bit62PerExpertBufs,
    tier1Misses' = tier1Misses,
    tier2StagingCopies' = tier2StagingCopies,
    reconcileMutations' = reconcileMutations,
    prefillCmdBufs' = prefillCmdBufs,
    prefillCpuSyncs' = prefillCpuSyncs,
    prefillMicroWaves' = prefillMicroWaves,
    prefillUsesAmx' = prefillUsesAmx,
    verifyBatch' = verifyBatch,
    verifyRollbacks' = verifyRollbacks,
    kmslSrcMatch' = kmslSrcMatch,
    kmslBinMatch' = kmslBinMatch,
    kmslManifestOk' = kmslManifestOk,
    kmslAdmitted' = kmslAdmitted,
    requireFastPath' = true,
    psoAndGatedOk' = false,
    fastPathOutcome' = 1,
    ffiAdditions' = 0,
    bwMbPerSec' = bwMbPerSec,
    activeMbPerPass' = activeMbPerPass,
    acceptedPerPass' = acceptedPerPass,
    unsafeObserved' = false,
  }

  action step = any {
    stepInRam26B,
    stepOverRam35BSafe,
    stepKmslRejectStale,
    stepFastPathFailClosed,
  }

  // Invariants corresponding 1:1 to Lean 4 Laws AR-1..AR-6
  val Inv_AR1_RooflinePhysics =
    (acceptedPerPass == 1 and activeMbPerPass * 100 > bwMbPerSec)
      implies (rooflineMaxTps(bwMbPerSec, activeMbPerPass, acceptedPerPass) < 100)

  val Inv_AR2_RegimeBifurcationAndZeroChurn =
    (regime == 1 implies (
      inRamAdmissible(totalRamMib, availRamMib, pressureLevel, swapoutsPerSec, modelTotalMib, kvScratchMib) and
      residentExperts == nExperts and
      slabsPerLayer <= 3 and
      bit62PerExpertBufs == 0 and
      tier1Misses == 0 and
      tier2StagingCopies == 0 and
      reconcileMutations == 0
    )) and
    ((not(inRamAdmissible(totalRamMib, availRamMib, pressureLevel, swapoutsPerSec, modelTotalMib, kvScratchMib)))
      implies (regime == 2))

  val Inv_AR3_GpuNativePrefill1CB =
    (regime == 1) implies (
      prefillCmdBufs == 1 and
      prefillCpuSyncs == 0 and
      prefillMicroWaves == 0 and
      prefillUsesAmx
    )

  val Inv_AR4_ZeroRollbackBgt1 =
    (regime == 1 and verifyBatch >= 2) implies (verifyRollbacks == 0)

  val Inv_AR5_KmslAndFastPathHardContract =
    (kmslAdmitted implies (kmslSrcMatch and kmslBinMatch and kmslManifestOk)) and
    ((requireFastPath and not(psoAndGatedOk)) implies (fastPathOutcome == 1)) and
    (not(requireFastPath and fastPathOutcome == 2))

  val Inv_AR6_ThinBlindActuatorBoundary =
    ffiAdditions == 0 and not(unsafeObserved)

  val Inv_AllArchitecturalLaws =
    Inv_AR1_RooflinePhysics and
    Inv_AR2_RegimeBifurcationAndZeroChurn and
    Inv_AR3_GpuNativePrefill1CB and
    Inv_AR4_ZeroRollbackBgt1 and
    Inv_AR5_KmslAndFastPathHardContract and
    Inv_AR6_ThinBlindActuatorBoundary
}
