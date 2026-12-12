// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for:
//   - REQ-EMMU-32: Per-Tensor Independent Open Strata & Native 256-Weight Super-Block Formats (IQ4_XS, Q4_K)
//   - REQ-EMMU-33: Zero-Sync Single-Command-Buffer Multi-Layer Pipelined VPT Execution

module epistemic_mmu_vpt_superblock_pipeline {

  pure val STRATA_IDS = Set(0, 1, 2, 3)
  pure val LAYERS     = Set(0, 1, 2)
  pure val DTYPE_Q4_0 = 0
  pure val DTYPE_Q2   = 1
  pure val DTYPE_IQ4  = 2
  pure val DTYPE_Q4_K = 3

  pure def expectedBytes(dt: int): int =
    if (dt == DTYPE_Q4_0) 144
    else if (dt == DTYPE_Q2) 80
    else if (dt == DTYPE_IQ4) 136
    else if (dt == DTYPE_Q4_K) 144
    else 0

  type StratumRec = { active: bool, baseVa: int, byteLen: int }

  // Per-tensor independent physical strata (e.g., Qwen4 gate/up in Window 0, down in Window 1!)
  type PteRec = {
    gateSid: int, gateVa: int, gateBytes: int, gateDt: int,
    upSid: int,   upVa: int,   upBytes: int,   upDt: int,
    downSid: int, downVa: int, downBytes: int, downDt: int
  }

  var strata: int -> StratumRec
  var ptes: int -> PteRec
  var gpuEpoch: int
  var gpuSafeEpoch: int
  var singleCbWaves: int
  var interLayerSyncs: int
  var violations: int

  pure def sliceOk(va: int, bytes: int, dt: int, s: StratumRec): bool =
    s.active and expectedBytes(dt) > 0 and bytes >= expectedBytes(dt) and
    va >= s.baseVa and (va + bytes) <= (s.baseVa + s.byteLen)

  pure def pteOk(p: PteRec, st: int -> StratumRec): bool =
    sliceOk(p.gateVa, p.gateBytes, p.gateDt, st.get(p.gateSid)) and
    sliceOk(p.upVa,   p.upBytes,   p.upDt,   st.get(p.upSid)) and
    sliceOk(p.downVa, p.downBytes, p.downDt, st.get(p.downSid))

  pure def refsForStratum(ps: int -> PteRec, sid: int): int =
    LAYERS.fold(0, (acc, l) => {
      val p = ps.get(l)
      val c = (if (p.gateSid == sid) 1 else 0) +
              (if (p.upSid == sid) 1 else 0) +
              (if (p.downSid == sid) 1 else 0)
      acc + c
    })

  action init = all {
    strata' = Map(
      0 -> { active: true,  baseVa: 1000, byteLen: 1000 }, // Window 0 (Qwen4 gate/up IQ4_XS)
      1 -> { active: true,  baseVa: 3000, byteLen: 1000 }, // Window 1 (Qwen4 down Q4_K)
      2 -> { active: true,  baseVa: 5000, byteLen: 1000 }, // Hot KEXB1 Slab
      3 -> { active: false, baseVa: 7000, byteLen: 1000 }
    ),
    ptes' = LAYERS.mapBy(l => {
      gateSid: 0, gateVa: 1000 + l * 200, gateBytes: 136, gateDt: DTYPE_IQ4,
      upSid:   0, upVa:   1000 + l * 200, upBytes:   136, upDt:   DTYPE_IQ4,
      downSid: 1, downVa: 3000 + l * 200, downBytes: 144, downDt: DTYPE_Q4_K
    }),
    gpuEpoch' = 1,
    gpuSafeEpoch' = 1,
    singleCbWaves' = 0,
    interLayerSyncs' = 0,
    violations' = 0
  }

  // Dispatch ALL layers in ONE single Metal 3 command buffer (zero inter-layer CPU syncs).
  action dispatchMultiLayerSingleCb = all {
    val okAll = LAYERS.forall(l => pteOk(ptes.get(l), strata))
    all {
      gpuEpoch' = gpuEpoch + 1,
      singleCbWaves' = singleCbWaves + 1,
      interLayerSyncs' = interLayerSyncs, // strictly 0!
      violations' = if (okAll) violations else violations + 1,
      strata' = strata,
      ptes' = ptes,
      gpuSafeEpoch' = gpuSafeEpoch
    }
  }

  action gpuFenceComplete = all {
    gpuSafeEpoch < gpuEpoch,
    gpuSafeEpoch' = gpuSafeEpoch + 1,
    strata' = strata,
    ptes' = ptes,
    gpuEpoch' = gpuEpoch,
    singleCbWaves' = singleCbWaves,
    interLayerSyncs' = interLayerSyncs,
    violations' = violations
  }

  // Migrate one layer's down tensor independently to another active stratum & dtype.
  action migrateDownTensor = {
    nondet l = oneOf(LAYERS)
    nondet dstSid = oneOf(STRATA_IDS)
    nondet dstDt = oneOf(Set(DTYPE_Q4_0, DTYPE_Q2, DTYPE_IQ4, DTYPE_Q4_K))
    val s = strata.get(dstSid)
    val old = ptes.get(l)
    val nb = expectedBytes(dstDt)
    val updated = { ...old, downSid: dstSid, downVa: s.baseVa + l * 200, downBytes: nb, downDt: dstDt }
    all {
      s.active,
      gpuSafeEpoch == gpuEpoch,
      pteOk(updated, strata),
      ptes' = ptes.set(l, updated),
      strata' = strata,
      gpuEpoch' = gpuEpoch,
      gpuSafeEpoch' = gpuSafeEpoch,
      singleCbWaves' = singleCbWaves,
      interLayerSyncs' = interLayerSyncs,
      violations' = violations
    }
  }

  // Retire an unreferenced stratum once zero tensors in ANY layer reference it & GPU quiescent.
  action retireStratum = {
    nondet sid = oneOf(STRATA_IDS)
    val s = strata.get(sid)
    all {
      s.active,
      refsForStratum(ptes, sid) == 0,
      gpuSafeEpoch == gpuEpoch,
      STRATA_IDS.exists(other => other != sid and strata.get(other).active),
      strata' = strata.set(sid, { ...s, active: false }),
      ptes' = ptes,
      gpuEpoch' = gpuEpoch,
      gpuSafeEpoch' = gpuSafeEpoch,
      singleCbWaves' = singleCbWaves,
      interLayerSyncs' = interLayerSyncs,
      violations' = violations
    }
  }

  action activateStratum = {
    nondet sid = oneOf(STRATA_IDS)
    val s = strata.get(sid)
    all {
      not(s.active),
      strata' = strata.set(sid, { ...s, active: true }),
      ptes' = ptes,
      gpuEpoch' = gpuEpoch,
      gpuSafeEpoch' = gpuSafeEpoch,
      singleCbWaves' = singleCbWaves,
      interLayerSyncs' = interLayerSyncs,
      violations' = violations
    }
  }

  action step = any {
    dispatchMultiLayerSingleCb,
    gpuFenceComplete,
    migrateDownTensor,
    retireStratum,
    activateStratum
  }

  val invZeroViolations = (violations == 0)
  val invZeroInterLayerSyncs = (interLayerSyncs == 0)
  val invAllPtesValid = LAYERS.forall(l => pteOk(ptes.get(l), strata))
  val invEpochMonotone = (gpuSafeEpoch <= gpuEpoch)

  val invAll = and {
    invZeroViolations,
    invZeroInterLayerSyncs,
    invAllPtesValid,
    invEpochMonotone
  }
}
