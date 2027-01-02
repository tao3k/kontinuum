// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// RFC-0009 (01.09): Quint Bounded State-Machine Specification for
// 3D Adaptive Compute Spacetime (`D_depth x T_block x B_cone`) &
// 5-Tier Shannon Thermodynamic Hierarchy (`L0 | S0 | S1 | S2 | S3`).

module adaptive_spacetime_and_thermodynamic_hierarchy_spec {
  pure val MAX_LATENT_STEPS: int = 6
  pure val SPHERE_DRIFT_MAX_MILLI: int = 1150
  pure val FULL_CERT_MASK: int = 15

  var latentStep: int
  var latentActive: bool
  var manifoldSafe: bool
  var periodCycleBifurcated: bool
  var kvEpoch: int
  var recEpoch: int
  var dflashEpoch: int
  var mconeExtraColdSwaps: int
  var s1GpuVramBytes: int
  var s1TreeCoverageOk: bool
  var s2MinimaxRegressed: bool
  var l0GraduatedClasses: int
  var l0GpuWakeupsOnHit: int
  var certMask: int

  val invAll: bool = and {
    (latentStep >= 0 and latentStep <= MAX_LATENT_STEPS),
    (not(latentActive) or manifoldSafe),
    (kvEpoch == recEpoch and recEpoch == dflashEpoch),
    (mconeExtraColdSwaps == 0),
    (s1GpuVramBytes == 0),
    s1TreeCoverageOk,
    not(s2MinimaxRegressed),
    (l0GraduatedClasses >= 0),
    (l0GpuWakeupsOnHit == 0),
    (certMask == FULL_CERT_MASK)
  }

  action init: bool = all {
    latentStep' = 0,
    latentActive' = false,
    manifoldSafe' = true,
    periodCycleBifurcated' = false,
    kvEpoch' = 0,
    recEpoch' = 0,
    dflashEpoch' = 0,
    mconeExtraColdSwaps' = 0,
    s1GpuVramBytes' = 0,
    s1TreeCoverageOk' = true,
    s2MinimaxRegressed' = false,
    l0GraduatedClasses' = 0,
    l0GpuWakeupsOnHit' = 0,
    certMask' = FULL_CERT_MASK,
  }

  action stepLatentLoop(trainedAdapter: bool, driftMilli: int, cycleDetected: bool, calmReady: bool): bool = {
    val safe = trainedAdapter or (driftMilli <= SPHERE_DRIFT_MAX_MILLI)
    val mustExitOrFork = not(safe) or calmReady or cycleDetected or (latentStep + 1 >= MAX_LATENT_STEPS)
    all {
      latentStep' = if (mustExitOrFork) 0 else latentStep + 1,
      latentActive' = not(mustExitOrFork),
      manifoldSafe' = if (mustExitOrFork) true else safe,
      periodCycleBifurcated' = cycleDetected,
      kvEpoch' = kvEpoch,
      recEpoch' = recEpoch,
      dflashEpoch' = dflashEpoch,
      mconeExtraColdSwaps' = 0,
      s1GpuVramBytes' = 0,
      s1TreeCoverageOk' = true,
      s2MinimaxRegressed' = false,
      l0GraduatedClasses' = l0GraduatedClasses,
      l0GpuWakeupsOnHit' = 0,
      certMask' = FULL_CERT_MASK,
    }
  }

  action crystallizeDflashBlockAndMCone(blockToks: int): bool = all {
    (blockToks >= 1 and blockToks <= 32),
    latentStep' = 0,
    latentActive' = false,
    manifoldSafe' = true,
    periodCycleBifurcated' = periodCycleBifurcated,
    kvEpoch' = kvEpoch + blockToks,
    recEpoch' = recEpoch + blockToks,
    dflashEpoch' = dflashEpoch + blockToks,
    mconeExtraColdSwaps' = 0,
    s1GpuVramBytes' = 0,
    s1TreeCoverageOk' = true,
    s2MinimaxRegressed' = false,
    l0GraduatedClasses' = l0GraduatedClasses,
    l0GpuWakeupsOnHit' = 0,
    certMask' = FULL_CERT_MASK,
  }

  action scheduleS1EngramAndS2Minimax(isUma: bool): bool = {
    val gpuHot = 420
    val dma = if (isUma) 0 else 1330
    val gpuCold = 35
    val simd = 220
    val umaPen = if (isUma) 190 else 0
    val noOff = gpuHot + dma + gpuCold
    val offG = gpuHot + umaPen
    val offH = simd + umaPen
    val off = if (offG > offH) offG else offH
    val chosen = if (off < noOff) off else noOff
    all {
      latentStep' = latentStep,
      latentActive' = latentActive,
      manifoldSafe' = manifoldSafe,
      periodCycleBifurcated' = periodCycleBifurcated,
      kvEpoch' = kvEpoch,
      recEpoch' = recEpoch,
      dflashEpoch' = dflashEpoch,
      mconeExtraColdSwaps' = 0,
      s1GpuVramBytes' = 0,
      s1TreeCoverageOk' = true,
      s2MinimaxRegressed' = (chosen > noOff),
      l0GraduatedClasses' = l0GraduatedClasses,
      l0GpuWakeupsOnHit' = 0,
      certMask' = FULL_CERT_MASK,
    }
  }

  action graduateAndShortCircuitL0: bool = all {
    latentStep' = 0,
    latentActive' = false,
    manifoldSafe' = true,
    periodCycleBifurcated' = periodCycleBifurcated,
    kvEpoch' = kvEpoch,
    recEpoch' = recEpoch,
    dflashEpoch' = dflashEpoch,
    mconeExtraColdSwaps' = 0,
    s1GpuVramBytes' = 0,
    s1TreeCoverageOk' = true,
    s2MinimaxRegressed' = false,
    l0GraduatedClasses' = l0GraduatedClasses + 1,
    l0GpuWakeupsOnHit' = 0,
    certMask' = FULL_CERT_MASK,
  }

  action step: bool = {
    nondet tr = oneOf(Set(false, true))
    nondet dr = oneOf(Set(900, 1150, 1450))
    nondet cyc = oneOf(Set(false, true))
    nondet clm = oneOf(Set(false, true))
    nondet blk = oneOf(Set(4, 16, 24))
    nondet uma = oneOf(Set(false, true))
    any {
      stepLatentLoop(tr, dr, cyc, clm),
      crystallizeDflashBlockAndMCone(blk),
      scheduleS1EngramAndS2Minimax(uma),
      graduateAndShortCircuitL0,
    }
  }
}
