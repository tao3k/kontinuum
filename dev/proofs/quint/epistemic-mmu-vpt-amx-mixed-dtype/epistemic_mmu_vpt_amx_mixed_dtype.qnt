// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for:
//   - REQ-EMMU-30: Open-Dtype GPU VPT Direct On-Chip Mixed-Precision Decoding (Q4_0 + Q2_0_EMMU)
//   - REQ-EMMU-31: Metal 3 simdgroup_matrix AMX Tile-Shared Multi-Strata Dispatch Safety

module epistemic_mmu_vpt_amx_mixed_dtype {

  pure val STRATA_IDS = Set(0, 1, 2)
  pure val EXPERT_IDS = Set(0, 1, 2, 3)
  pure val DTYPE_Q4   = 0
  pure val DTYPE_Q2   = 1

  pure def blockBytes(dt: int): int =
    if (dt == DTYPE_Q4) 18 else if (dt == DTYPE_Q2) 10 else 0

  // Scaled toy slice bytes: 2 blocks per expert (36 B for Q4_0, 20 B for Q2_0_EMMU)
  pure def expectedSliceBytes(dt: int): int = 2 * blockBytes(dt)

  type StratumRec = {
    active: bool,
    baseVa: int,
    byteLen: int
  }

  type PteRec = {
    stratumId: int,
    va: int,
    bytes: int,
    dtype: int,
    generation: int
  }

  var strata: int -> StratumRec
  var bank0: int -> PteRec
  var bank1: int -> PteRec
  var activeBank: int
  var gpuEpoch: int
  var gpuSafeEpoch: int
  var bankInFlight: int -> int
  var cpuReexpandOps: int
  var dramBytesSaved: int
  var dtypeViolations: int
  var amxWavesDispatched: int

  pure def bankOf(b: int, b0: int -> PteRec, b1: int -> PteRec): int -> PteRec =
    if (b == 0) b0 else b1

  pure def pteDtypeSafe(p: PteRec, s: StratumRec): bool =
    s.active and
    (p.dtype == DTYPE_Q4 or p.dtype == DTYPE_Q2) and
    p.bytes >= expectedSliceBytes(p.dtype) and
    p.va >= s.baseVa and
    (p.va + p.bytes) <= (s.baseVa + s.byteLen)

  action init = all {
    strata' = Map(
      0 -> { active: true, baseVa: 1000, byteLen: 400 },
      1 -> { active: true, baseVa: 2000, byteLen: 400 },
      2 -> { active: true, baseVa: 3000, byteLen: 400 }
    ),
    bank0' = EXPERT_IDS.mapBy(e => {
      stratumId: 0,
      va: 1000 + e * 64,
      bytes: if (e < 2) 36 else 20,
      dtype: if (e < 2) DTYPE_Q4 else DTYPE_Q2,
      generation: 1
    }),
    bank1' = EXPERT_IDS.mapBy(e => {
      stratumId: 0,
      va: 1000 + e * 64,
      bytes: if (e < 2) 36 else 20,
      dtype: if (e < 2) DTYPE_Q4 else DTYPE_Q2,
      generation: 1
    }),
    activeBank' = 0,
    gpuEpoch' = 1,
    gpuSafeEpoch' = 1,
    bankInFlight' = Map(0 -> 1, 1 -> 0),
    cpuReexpandOps' = 0,
    dramBytesSaved' = 0,
    dtypeViolations' = 0,
    amxWavesDispatched' = 0
  }

  // Dispatch one Metal 3 AMX simdgroup_matrix wave directly reading mixed Q4_0 & Q2_0_EMMU PTEs.
  action dispatchMixedAmxWave = all {
    val bm = bankOf(activeBank, bank0, bank1)
    val allSafe = EXPERT_IDS.forall(e => {
      val p = bm.get(e)
      pteDtypeSafe(p, strata.get(p.stratumId))
    })
    val q2Count = EXPERT_IDS.fold(0, (acc, e) =>
      if (bm.get(e).dtype == DTYPE_Q2) acc + 1 else acc)
    val nextEp = gpuEpoch + 1
    all {
      gpuEpoch' = nextEp,
      bankInFlight' = bankInFlight.set(activeBank, nextEp),
      dtypeViolations' = if (allSafe) dtypeViolations else dtypeViolations + 1,
      dramBytesSaved' = dramBytesSaved + q2Count * (36 - 20),
      amxWavesDispatched' = amxWavesDispatched + 1,
      // Direct GPU on-chip Q2 decoding performs ZERO CPU re-expansions!
      cpuReexpandOps' = cpuReexpandOps,
      strata' = strata,
      bank0' = bank0,
      bank1' = bank1,
      activeBank' = activeBank,
      gpuSafeEpoch' = gpuSafeEpoch
    }
  }

  action gpuComplete = all {
    gpuSafeEpoch < gpuEpoch,
    gpuSafeEpoch' = gpuSafeEpoch + 1,
    strata' = strata,
    bank0' = bank0,
    bank1' = bank1,
    activeBank' = activeBank,
    gpuEpoch' = gpuEpoch,
    bankInFlight' = bankInFlight,
    cpuReexpandOps' = cpuReexpandOps,
    dramBytesSaved' = dramBytesSaved,
    dtypeViolations' = dtypeViolations,
    amxWavesDispatched' = amxWavesDispatched
  }

  // Plane-2 live hot-swap: change an expert's physical stratum AND/OR precision (Q4_0 <-> Q2_0_EMMU).
  action hotSwapPrecisionOrStratum = {
    nondet e = oneOf(EXPERT_IDS)
    nondet dstSid = oneOf(STRATA_IDS)
    nondet dstDt = oneOf(Set(DTYPE_Q4, DTYPE_Q2))
    val staging = if (activeBank == 0) 1 else 0
    val s = strata.get(dstSid)
    val curBm = bankOf(activeBank, bank0, bank1)
    val newBytes = expectedSliceBytes(dstDt)
    val newPte = {
      stratumId: dstSid,
      va: s.baseVa + e * 64,
      bytes: newBytes,
      dtype: dstDt,
      generation: curBm.get(e).generation + 1
    }
    all {
      s.active,
      bankInFlight.get(staging) <= gpuSafeEpoch,
      pteDtypeSafe(newPte, s),
      val nextStaging = curBm.set(e, newPte)
      all {
        bank0' = if (staging == 0) nextStaging else bank0,
        bank1' = if (staging == 1) nextStaging else bank1,
        activeBank' = staging,
        strata' = strata,
        gpuEpoch' = gpuEpoch,
        gpuSafeEpoch' = gpuSafeEpoch,
        bankInFlight' = bankInFlight,
        cpuReexpandOps' = cpuReexpandOps,
        dramBytesSaved' = dramBytesSaved,
        dtypeViolations' = dtypeViolations,
        amxWavesDispatched' = amxWavesDispatched
      }
    }
  }

  action step = any {
    dispatchMixedAmxWave,
    gpuComplete,
    hotSwapPrecisionOrStratum
  }

  val invZeroDtypeViolations = (dtypeViolations == 0)
  val invZeroCpuReexpand = (cpuReexpandOps == 0)
  val invDramSavedNonNeg = (dramBytesSaved >= 0)
  val invEpochOrder = (gpuSafeEpoch <= gpuEpoch)
  val invBank0Safe = EXPERT_IDS.forall(e => pteDtypeSafe(bank0.get(e), strata.get(bank0.get(e).stratumId)))
  val invBank1Safe = EXPERT_IDS.forall(e => pteDtypeSafe(bank1.get(e), strata.get(bank1.get(e).stratumId)))

  val invAll = and {
    invZeroDtypeViolations,
    invZeroCpuReexpand,
    invDramSavedNonNeg,
    invEpochOrder,
    invBank0Safe,
    invBank1Safe
  }
}
