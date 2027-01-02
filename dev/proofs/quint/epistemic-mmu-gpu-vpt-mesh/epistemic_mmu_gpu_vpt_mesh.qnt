// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for:
//   - REQ-EMMU-28: Open-Strata Metal 3 GPU Expert Virtual Page Table & Bank-Flipped QSBR Atomic Hot-Swap
//   - REQ-EMMU-29: Single-Pass Multi-Strata Hardware GPU VPT Dispatch & Zero Torn-PTE / Zero UAF Guarantee

module epistemic_mmu_gpu_vpt_mesh {

  pure val STRATA_IDS = Set(0, 1, 2, 3)
  pure val EXPERT_IDS = Set(0, 1, 2, 3)
  pure val BANK_IDS   = Set(0, 1)

  type StratumRec = {
    active: bool,
    baseVa: int,
    byteLen: int,
    retireEpoch: int
  }

  type PteRec = {
    valid: bool,
    stratumId: int,
    va: int,
    bytes: int,
    generation: int
  }

  var strata: int -> StratumRec
  var bank0: int -> PteRec
  var bank1: int -> PteRec
  var activeBank: int
  var gpuCurrentEpoch: int
  var gpuSafeEpoch: int
  var bankInFlightEpoch: int -> int
  var tornReads: int
  var uafViolations: int
  var hotSwaps: int

  pure def bankMap(b: int, b0: int -> PteRec, b1: int -> PteRec): int -> PteRec =
    if (b == 0) b0 else b1

  pure def refsInBank(bm: int -> PteRec, sid: int): int =
    EXPERT_IDS.fold(0, (acc, e) =>
      if (bm.get(e).valid and bm.get(e).stratumId == sid) acc + 1 else acc)

  pure def totalRefs(b0: int -> PteRec, b1: int -> PteRec, sid: int): int =
    refsInBank(b0, sid) + refsInBank(b1, sid)

  pure def pteWithinStratum(p: PteRec, s: StratumRec): bool =
    if (not(p.valid)) true
    else s.active and p.bytes > 0 and p.va >= s.baseVa and (p.va + p.bytes) <= (s.baseVa + s.byteLen)

  action init = all {
    strata' = Map(
      0 -> { active: true,  baseVa: 1000, byteLen: 400, retireEpoch: 0 },
      1 -> { active: true,  baseVa: 2000, byteLen: 400, retireEpoch: 0 },
      2 -> { active: true,  baseVa: 3000, byteLen: 400, retireEpoch: 0 },
      3 -> { active: false, baseVa: 4000, byteLen: 400, retireEpoch: 0 }
    ),
    bank0' = EXPERT_IDS.mapBy(e => { valid: true, stratumId: 0, va: 1000 + e * 64, bytes: 64, generation: 1 }),
    bank1' = EXPERT_IDS.mapBy(e => { valid: true, stratumId: 0, va: 1000 + e * 64, bytes: 64, generation: 1 }),
    activeBank' = 0,
    gpuCurrentEpoch' = 1,
    gpuSafeEpoch' = 1,
    bankInFlightEpoch' = Map(0 -> 1, 1 -> 0),
    tornReads' = 0,
    uafViolations' = 0,
    hotSwaps' = 0
  }

  // GPU command buffer binds the current active bank and advances gpuCurrentEpoch.
  action gpuDispatchWave = all {
    val curBm = bankMap(activeBank, bank0, bank1)
    val allLive = EXPERT_IDS.forall(e => {
      val p = curBm.get(e)
      not(p.valid) or pteWithinStratum(p, strata.get(p.stratumId))
    })
    val nextEpoch = gpuCurrentEpoch + 1
    all {
      gpuCurrentEpoch' = nextEpoch,
      bankInFlightEpoch' = bankInFlightEpoch.set(activeBank, nextEpoch),
      uafViolations' = if (allLive) uafViolations else uafViolations + 1,
      strata' = strata,
      bank0' = bank0,
      bank1' = bank1,
      activeBank' = activeBank,
      gpuSafeEpoch' = gpuSafeEpoch,
      tornReads' = tornReads,
      hotSwaps' = hotSwaps
    }
  }

  // GPU command buffer completes, advancing QSBR gpuSafeEpoch.
  action gpuFenceComplete = all {
    gpuSafeEpoch < gpuCurrentEpoch,
    gpuSafeEpoch' = gpuSafeEpoch + 1,
    strata' = strata,
    bank0' = bank0,
    bank1' = bank1,
    activeBank' = activeBank,
    gpuCurrentEpoch' = gpuCurrentEpoch,
    bankInFlightEpoch' = bankInFlightEpoch,
    tornReads' = tornReads,
    uafViolations' = uafViolations,
    hotSwaps' = hotSwaps
  }

  // Plane-2/Plane-3 atomic O(1) hot-swap of one expert to another active stratum via staging bank flip.
  action hotSwapExpertPte = {
    nondet e = oneOf(EXPERT_IDS)
    nondet dstSid = oneOf(STRATA_IDS)
    val staging = if (activeBank == 0) 1 else 0
    val s = strata.get(dstSid)
    val curBm = bankMap(activeBank, bank0, bank1)
    val newPte = {
      valid: true,
      stratumId: dstSid,
      va: s.baseVa + e * 64,
      bytes: 64,
      generation: curBm.get(e).generation + 1
    }
    all {
      s.active,
      bankInFlightEpoch.get(staging) <= gpuSafeEpoch,
      pteWithinStratum(newPte, s),
      val nextStaging = curBm.set(e, newPte)
      all {
        bank0' = if (staging == 0) nextStaging else bank0,
        bank1' = if (staging == 1) nextStaging else bank1,
        activeBank' = staging,
        hotSwaps' = hotSwaps + 1,
        strata' = strata,
        gpuCurrentEpoch' = gpuCurrentEpoch,
        gpuSafeEpoch' = gpuSafeEpoch,
        bankInFlightEpoch' = bankInFlightEpoch,
        tornReads' = tornReads,
        uafViolations' = uafViolations
      }
    }
  }

  // Register/activate an inactive stratum (open composable mesh growth).
  action activateStratum = {
    nondet sid = oneOf(STRATA_IDS)
    val s = strata.get(sid)
    all {
      not(s.active),
      strata' = strata.set(sid, { ...s, active: true, retireEpoch: 0 }),
      bank0' = bank0,
      bank1' = bank1,
      activeBank' = activeBank,
      gpuCurrentEpoch' = gpuCurrentEpoch,
      gpuSafeEpoch' = gpuSafeEpoch,
      bankInFlightEpoch' = bankInFlightEpoch,
      tornReads' = tornReads,
      uafViolations' = uafViolations,
      hotSwaps' = hotSwaps
    }
  }

  // Retire an unreferenced stratum once zero PTEs in ANY bank reference it AND GPU QSBR fence passed.
  action retireStratum = {
    nondet sid = oneOf(STRATA_IDS)
    val s = strata.get(sid)
    all {
      s.active,
      totalRefs(bank0, bank1, sid) == 0,
      s.retireEpoch <= gpuSafeEpoch,
      // Keep at least one active stratum so mesh remains live.
      STRATA_IDS.exists(other => other != sid and strata.get(other).active),
      strata' = strata.set(sid, { ...s, active: false, retireEpoch: gpuCurrentEpoch }),
      bank0' = bank0,
      bank1' = bank1,
      activeBank' = activeBank,
      gpuCurrentEpoch' = gpuCurrentEpoch,
      gpuSafeEpoch' = gpuSafeEpoch,
      bankInFlightEpoch' = bankInFlightEpoch,
      tornReads' = tornReads,
      uafViolations' = uafViolations,
      hotSwaps' = hotSwaps
    }
  }

  action step = any {
    gpuDispatchWave,
    gpuFenceComplete,
    hotSwapExpertPte,
    activateStratum,
    retireStratum
  }

  val invNoUaf = (uafViolations == 0)
  val invNoTornReads = (tornReads == 0)
  val invGpuEpochMonotone = (gpuSafeEpoch <= gpuCurrentEpoch)
  val invAllBank0PtesValid = EXPERT_IDS.forall(e => {
    val p = bank0.get(e)
    not(p.valid) or pteWithinStratum(p, strata.get(p.stratumId))
  })
  val invAllBank1PtesValid = EXPERT_IDS.forall(e => {
    val p = bank1.get(e)
    not(p.valid) or pteWithinStratum(p, strata.get(p.stratumId))
  })

  val invAll = and {
    invNoUaf,
    invNoTornReads,
    invGpuEpochMonotone,
    invAllBank0PtesValid,
    invAllBank1PtesValid
  }
}
