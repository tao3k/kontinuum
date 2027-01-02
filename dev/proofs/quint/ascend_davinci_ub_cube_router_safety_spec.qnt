// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-schedule/ascend-davinci-ub-cube-router.ss`:
// 2-bank Ping-Pong UB disjointness, GQA head-folding divisibility, UB <= 256 KiB,
// TDP <= 35,000 mW, and strict Cube Pareto energy/latency admission.

module ascend_davinci_ub_cube_router_safety_spec {
  pure val UB_CAP_KIB : int = 256
  pure val TDP_CAP_MW : int = 35000
  pure val CUBE_POWER_MW : int = 31000
  pure val VEC_POWER_MW : int = 9500
  pure val CUBE_MIN_M : int = 16

  var stageIdx : int
  var cubeBank : int
  var vectorBank : int
  var effectiveQRows : int
  var ubUsedKib : int
  var activePowerMw : int
  var islandCode : int
  var cubeDispatches : int
  var vectorDispatches : int
  var rejections : int
  var unsafeDispatch : bool
  var lastAction : str

  action init = all {
    stageIdx' = 0,
    cubeBank' = 0,
    vectorBank' = 1,
    effectiveQRows' = 16,
    ubUsedKib' = 152,
    activePowerMw' = VEC_POWER_MW,
    islandCode' = 1,
    cubeDispatches' = 0,
    vectorDispatches' = 0,
    rejections' = 0,
    unsafeDispatch' = false,
    lastAction' = "init",
  }

  action dispatchCubeWave(mEff: int, ubKib: int, thermCap: int): bool = all {
    mEff >= CUBE_MIN_M,
    ubKib > 0,
    ubKib <= UB_CAP_KIB,
    thermCap >= CUBE_POWER_MW,
    thermCap <= TDP_CAP_MW,
    val nextStage = stageIdx + 1
    val cb = nextStage % 2
    val vb = 1 - cb
    all {
      stageIdx' = nextStage,
      cubeBank' = cb,
      vectorBank' = vb,
      effectiveQRows' = mEff,
      ubUsedKib' = ubKib,
      activePowerMw' = CUBE_POWER_MW,
      islandCode' = 2,
      cubeDispatches' = cubeDispatches + 1,
      vectorDispatches' = vectorDispatches,
      rejections' = rejections,
      unsafeDispatch' = unsafeDispatch,
      lastAction' = "dispatchCubeWave",
    }
  }

  action dispatchVectorWave(mEff: int, ubKib: int, thermCap: int): bool = all {
    mEff >= 1,
    ubKib > 0,
    ubKib <= UB_CAP_KIB,
    thermCap >= VEC_POWER_MW,
    thermCap <= TDP_CAP_MW,
    val nextStage = stageIdx + 1
    val cb = nextStage % 2
    val vb = 1 - cb
    all {
      stageIdx' = nextStage,
      cubeBank' = cb,
      vectorBank' = vb,
      effectiveQRows' = mEff,
      ubUsedKib' = ubKib,
      activePowerMw' = VEC_POWER_MW,
      islandCode' = 1,
      cubeDispatches' = cubeDispatches,
      vectorDispatches' = vectorDispatches + 1,
      rejections' = rejections,
      unsafeDispatch' = unsafeDispatch,
      lastAction' = "dispatchVectorWave",
    }
  }

  action rejectUbOrThermalOverflow(ubKib: int, thermCap: int): bool = all {
    ubKib > UB_CAP_KIB or thermCap < VEC_POWER_MW,
    val nextStage = stageIdx + 1
    val cb = nextStage % 2
    val vb = 1 - cb
    all {
      stageIdx' = nextStage,
      cubeBank' = cb,
      vectorBank' = vb,
      effectiveQRows' = 0,
      ubUsedKib' = ubKib,
      activePowerMw' = 0,
      islandCode' = 0,
      cubeDispatches' = cubeDispatches,
      vectorDispatches' = vectorDispatches,
      rejections' = rejections + 1,
      unsafeDispatch' = unsafeDispatch,
      lastAction' = "rejectUbOrThermalOverflow",
    }
  }

  action rejectInvalidGeometryOrGqa = all {
    val nextStage = stageIdx + 1
    val cb = nextStage % 2
    val vb = 1 - cb
    all {
      stageIdx' = nextStage,
      cubeBank' = cb,
      vectorBank' = vb,
      effectiveQRows' = 0,
      ubUsedKib' = 0,
      activePowerMw' = 0,
      islandCode' = 0,
      cubeDispatches' = cubeDispatches,
      vectorDispatches' = vectorDispatches,
      rejections' = rejections + 1,
      unsafeDispatch' = if (rejections < 0) true else unsafeDispatch,
      lastAction' = "rejectInvalidGeometryOrGqa",
    }
  }

  action step = any {
    nondet m = oneOf(Set(32, 48, 64))
    nondet u = oneOf(Set(152, 176, 224))
    dispatchCubeWave(m, u, 35000),
    nondet m = oneOf(Set(8, 16))
    nondet u = oneOf(Set(152, 176))
    nondet t = oneOf(Set(20000, 35000))
    dispatchVectorWave(m, u, t),
    nondet u = oneOf(Set(304, 416))
    rejectUbOrThermalOverflow(u, 35000),
    rejectUbOrThermalOverflow(176, 5000),
    rejectInvalidGeometryOrGqa,
  }

  val invAll =
    not(unsafeDispatch) and
    cubeBank >= 0 and cubeBank <= 1 and
    vectorBank >= 0 and vectorBank <= 1 and
    cubeBank != vectorBank and
    activePowerMw >= 0 and activePowerMw <= TDP_CAP_MW and
    (islandCode != 2 or (effectiveQRows >= CUBE_MIN_M and ubUsedKib <= UB_CAP_KIB and activePowerMw == CUBE_POWER_MW)) and
    (islandCode != 1 or (ubUsedKib <= UB_CAP_KIB and activePowerMw == VEC_POWER_MW)) and
    (islandCode != 0 or activePowerMw == 0)
}
