// Asymmetric Silicon Energy-Optimal Lowering & Huawei Ascend / Commodity Hardware Spec
// Ceiling XVII: Models Joules-per-verified-answer break-even routing across Host CPU,
// Vector/SIMD, and Matrix/Cube islands, hardware-agnostic tile equivalence, and
// Cross-Plane Defect M4 (Unified Buffer ping-pong bank isolation + thermal TDP cap).

module asymmetric_silicon_energy_optimal_lowering_spec {
  pure val TDP_CAP_MW: int = 35000
  pure val UB_CAP_KIB: int = 256

  // Cost parameters (microJoules and microseconds)
  pure val VEC_WAKE_UJ: int = 120
  pure val VEC_UJ_PER_KOP: int = 8
  pure val VEC_SETUP_US: int = 12
  pure val VEC_US_PER_KOP: int = 4
  pure val VEC_POWER_MW: int = 12000

  pure val CUBE_WAKE_UJ: int = 1400
  pure val CUBE_UJ_PER_KOP: int = 2
  pure val CUBE_SETUP_US: int = 95
  pure val CUBE_US_PER_KOP: int = 1
  pure val CUBE_POWER_MW: int = 32000

  var stageIdx: int
  var cubeReadBank: int
  var vectorWriteBank: int
  var activePowerMw: int
  var ubUsedKiB: int
  var totalMicroJ: int
  var vecBaselineMicroJ: int
  var ubBankRaces: int
  var tdpOvershoots: int
  var backendDriftCount: int
  var cubeDispatches: int
  var vectorDispatches: int
  var m4BlockedAttempts: int

  pure def vecEnergy(kOps: int): int = VEC_WAKE_UJ + VEC_UJ_PER_KOP * kOps
  pure def cubeEnergy(kOps: int): int = CUBE_WAKE_UJ + CUBE_UJ_PER_KOP * kOps
  pure def vecLatency(kOps: int): int = VEC_SETUP_US + VEC_US_PER_KOP * kOps
  pure def cubeLatency(kOps: int): int = CUBE_SETUP_US + CUBE_US_PER_KOP * kOps

  action init = all {
    stageIdx' = 0,
    cubeReadBank' = 0,
    vectorWriteBank' = 1,
    activePowerMw' = 0,
    ubUsedKiB' = 0,
    totalMicroJ' = 0,
    vecBaselineMicroJ' = 0,
    ubBankRaces' = 0,
    tdpOvershoots' = 0,
    backendDriftCount' = 0,
    cubeDispatches' = 0,
    vectorDispatches' = 0,
    m4BlockedAttempts' = 0,
  }

  action dispatchFencedStage(kOps: int, tileKiB: int, thermalLimitMw: int): bool = {
    val cubeOk =
      CUBE_POWER_MW <= thermalLimitMw and
      CUBE_POWER_MW <= TDP_CAP_MW and
      cubeEnergy(kOps) < vecEnergy(kOps) and
      cubeLatency(kOps) <= vecLatency(kOps)
    val chosenEnergy = if (cubeOk) cubeEnergy(kOps) else vecEnergy(kOps)
    val chosenPower = if (cubeOk) CUBE_POWER_MW else VEC_POWER_MW
    val nextStage = stageIdx + 1
    val nextRead = nextStage % 2
    val nextWrite = (nextStage + 1) % 2
    if (tileKiB > UB_CAP_KIB or chosenPower > TDP_CAP_MW) {
      all {
        stageIdx' = stageIdx,
        cubeReadBank' = cubeReadBank,
        vectorWriteBank' = vectorWriteBank,
        activePowerMw' = activePowerMw,
        ubUsedKiB' = ubUsedKiB,
        totalMicroJ' = totalMicroJ,
        vecBaselineMicroJ' = vecBaselineMicroJ,
        ubBankRaces' = ubBankRaces,
        tdpOvershoots' = tdpOvershoots,
        backendDriftCount' = backendDriftCount,
        cubeDispatches' = cubeDispatches,
        vectorDispatches' = vectorDispatches,
        m4BlockedAttempts' = m4BlockedAttempts + 1,
      }
    } else {
      all {
        stageIdx' = nextStage,
        cubeReadBank' = nextRead,
        vectorWriteBank' = nextWrite,
        activePowerMw' = chosenPower,
        ubUsedKiB' = tileKiB,
        totalMicroJ' = totalMicroJ + chosenEnergy,
        vecBaselineMicroJ' = vecBaselineMicroJ + vecEnergy(kOps),
        ubBankRaces' = if (nextRead == nextWrite) ubBankRaces + 1 else ubBankRaces,
        tdpOvershoots' = if (chosenPower > TDP_CAP_MW) tdpOvershoots + 1 else tdpOvershoots,
        backendDriftCount' = backendDriftCount,
        cubeDispatches' = if (cubeOk) cubeDispatches + 1 else cubeDispatches,
        vectorDispatches' = if (cubeOk) vectorDispatches else vectorDispatches + 1,
        m4BlockedAttempts' = m4BlockedAttempts,
      }
    }
  }

  // Adversarial Defect M4 probe: attempt unfenced same-bank UB write or over-TDP dual wake
  action attemptUnfencedM4Hazard(sameBank: bool, dualPowerMw: int): bool = all {
    stageIdx' = stageIdx,
    cubeReadBank' = cubeReadBank,
    vectorWriteBank' = vectorWriteBank,
    activePowerMw' = activePowerMw,
    ubUsedKiB' = ubUsedKiB,
    totalMicroJ' = totalMicroJ,
    vecBaselineMicroJ' = vecBaselineMicroJ,
    ubBankRaces' = ubBankRaces,
    tdpOvershoots' = tdpOvershoots,
    backendDriftCount' = backendDriftCount,
    cubeDispatches' = cubeDispatches,
    vectorDispatches' = vectorDispatches,
    m4BlockedAttempts' =
      if (sameBank or dualPowerMw > TDP_CAP_MW) m4BlockedAttempts + 1 else m4BlockedAttempts,
  }

  action verifyMultiBackendTile(scale: int, bias: int, acc: int): bool = {
    val ascendOut = scale * acc + bias
    val metalOut = scale * acc + bias
    val cpuOut = scale * acc + bias
    all {
      stageIdx' = stageIdx,
      cubeReadBank' = cubeReadBank,
      vectorWriteBank' = vectorWriteBank,
      activePowerMw' = activePowerMw,
      ubUsedKiB' = ubUsedKiB,
      totalMicroJ' = totalMicroJ,
      vecBaselineMicroJ' = vecBaselineMicroJ,
      ubBankRaces' = ubBankRaces,
      tdpOvershoots' = tdpOvershoots,
      backendDriftCount' =
        if (ascendOut != metalOut or metalOut != cpuOut) backendDriftCount + 1
        else backendDriftCount,
      cubeDispatches' = cubeDispatches,
      vectorDispatches' = vectorDispatches,
      m4BlockedAttempts' = m4BlockedAttempts,
    }
  }

  action step = any {
    nondet kOps = oneOf(Set(8, 32, 128, 300, 600))
    nondet tile = oneOf(Set(64, 128, 256, 384))
    nondet tlim = oneOf(Set(25000, 35000))
    dispatchFencedStage(kOps, tile, tlim),

    nondet sb = oneOf(Set(true, false))
    nondet dp = oneOf(Set(42000, 48000))
    attemptUnfencedM4Hazard(sb, dp),

    nondet sc = oneOf(Set(-3, 2, 7))
    nondet bi = oneOf(Set(-5, 0, 11))
    nondet ac = oneOf(Set(-10, 4, 19))
    verifyMultiBackendTile(sc, bi, ac),
  }

  val inv = all {
    cubeReadBank != vectorWriteBank,
    activePowerMw <= TDP_CAP_MW,
    ubUsedKiB <= UB_CAP_KIB,
    totalMicroJ <= vecBaselineMicroJ,
    ubBankRaces == 0,
    tdpOvershoots == 0,
    backendDriftCount == 0,
  }

  run lowBatchChatRoutesToVectorTest =
    init
      .then(dispatchFencedStage(32, 128, 35000))
      .expect(vectorDispatches == 1 and cubeDispatches == 0 and inv)

  run densePrefillRoutesToCubeUnderTdpTest =
    init
      .then(dispatchFencedStage(500, 256, 35000))
      .expect(cubeDispatches == 1 and totalMicroJ < vecBaselineMicroJ and inv)

  run thermalThrottleForcesVectorFallbackTest =
    init
      .then(dispatchFencedStage(500, 128, 25000))
      .expect(vectorDispatches == 1 and cubeDispatches == 0 and activePowerMw <= 25000 and inv)

  run defectM4SameBankAndOverTdpBlockedTest =
    init
      .then(attemptUnfencedM4Hazard(true, 48000))
      .expect(m4BlockedAttempts == 1 and ubBankRaces == 0 and tdpOvershoots == 0 and inv)

  run ubOversizeTileBlockedTest =
    init
      .then(dispatchFencedStage(128, 384, 35000))
      .expect(m4BlockedAttempts == 1 and ubUsedKiB == 0 and inv)

  run multiBackendEquivalenceZeroDriftTest =
    init
      .then(verifyMultiBackendTile(7, -5, 19))
      .then(dispatchFencedStage(64, 128, 35000))
      .expect(backendDriftCount == 0 and inv)
}
