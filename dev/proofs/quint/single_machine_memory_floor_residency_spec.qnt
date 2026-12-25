// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Closed-loop formal specification for Single-Machine Low-Memory Floor
// Residency & Red-Team Closures (RT-10 .. RT-14, REQ-DELC-11).
// Verified under `quint test`, 1M Rust sim steps, and Apalache BMC.

module single_machine_memory_floor_residency_spec {
  pure val TOTAL_RAM_MIB = 32768
  pure val OS_RESERVE_MIB = 10159
  pure val EFF_FLOOR_MIB = 5120
  pure val MIN_SCRATCH_MIB = 256
  pure val MAX_PINNED_MIB = 3840 // 75% of 5120, leaves >= 1280 >= 256 scratch
  pure val AUX_CAP_MIB = 2800

  // 7D Conserved Std.Lease UMA accounting
  var primaries: int
  var auxCount: int
  var weightSpineMib: int
  var layerSliceMib: int
  var delcKvMib: int
  var scratchMib: int
  var pinnedMib: int
  var auxHibernated: bool
  var auxSpineMib: int

  // Live OS pressure & available RAM
  var liveAvailMib: int
  var pressure: str // "nominal" | "warn" | "critical"

  // RT-10c: serialized epoch
  var ledgerEpoch: int
  var lastReqEpoch: int
  var lastHandleEpoch: int

  // RT-12a/c: lazy-model-extents + hot-pool sync
  var configuredCapMib: int
  var attachedUsableMib: int
  var lane0Bytes: int
  var hotPoolBytes: int

  // RT-13a/b: memory-governor non-sticky cold credit & clamped watermarks
  var rollingColdLayers: int
  var recordedColdMb: int
  var trueColdMb: int
  var softPct: int
  var hardPct: int
  var critPct: int

  pure def residentTotal(sp: int, sl: int, kv: int, sc: int): int = sp + sl + kv + sc

  action init = all {
    primaries' = 0,
    auxCount' = 0,
    weightSpineMib' = 0,
    layerSliceMib' = 0,
    delcKvMib' = 0,
    scratchMib' = 0,
    pinnedMib' = 0,
    auxHibernated' = false,
    auxSpineMib' = 0,
    liveAvailMib' = 20480,
    pressure' = "nominal",
    ledgerEpoch' = 1,
    lastReqEpoch' = 1,
    lastHandleEpoch' = 1,
    configuredCapMib' = EFF_FLOOR_MIB,
    attachedUsableMib' = EFF_FLOOR_MIB,
    lane0Bytes' = 1024,
    hotPoolBytes' = 1024,
    rollingColdLayers' = 24,
    recordedColdMb' = 1800,
    trueColdMb' = 1800,
    softPct' = 80,
    hardPct' = 92,
    critPct' = 98,
  }

  // Keep non-updated vars unchanged helper via explicit assignments per action

  // Action 1: Register cold liquid DELC-GraphKV slab (non-pinned)
  action registerDelcKvSlab = {
    val kvAdd = 512
    val curTot = residentTotal(weightSpineMib, layerSliceMib, delcKvMib, scratchMib)
    all {
      pressure != "critical",
      curTot + kvAdd <= EFF_FLOOR_MIB,
      liveAvailMib - kvAdd >= OS_RESERVE_MIB,
      delcKvMib' = delcKvMib + kvAdd,
      liveAvailMib' = liveAvailMib - kvAdd,
      primaries' = primaries,
      auxCount' = auxCount,
      weightSpineMib' = weightSpineMib,
      layerSliceMib' = layerSliceMib,
      scratchMib' = scratchMib,
      pinnedMib' = pinnedMib,
      auxHibernated' = auxHibernated,
      auxSpineMib' = auxSpineMib,
      pressure' = pressure,
      ledgerEpoch' = ledgerEpoch,
      lastReqEpoch' = lastReqEpoch,
      lastHandleEpoch' = lastHandleEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      lane0Bytes' = lane0Bytes,
      hotPoolBytes' = hotPoolBytes,
      rollingColdLayers' = rollingColdLayers,
      recordedColdMb' = recordedColdMb,
      trueColdMb' = trueColdMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
    }
  }

  // Action 2: Stage 1 reclamation — condense DELC-GraphKV liquid -> crystalline/symbolic
  action reclaimStage1DelcKv = {
    val drop = if (delcKvMib >= 256) 256 else delcKvMib
    all {
      delcKvMib > 0,
      delcKvMib' = delcKvMib - drop,
      liveAvailMib' = if (liveAvailMib + drop > TOTAL_RAM_MIB) TOTAL_RAM_MIB else liveAvailMib + drop,
      primaries' = primaries,
      auxCount' = auxCount,
      weightSpineMib' = weightSpineMib,
      layerSliceMib' = layerSliceMib,
      scratchMib' = scratchMib,
      pinnedMib' = pinnedMib,
      auxHibernated' = auxHibernated,
      auxSpineMib' = auxSpineMib,
      pressure' = pressure,
      ledgerEpoch' = ledgerEpoch,
      lastReqEpoch' = lastReqEpoch,
      lastHandleEpoch' = lastHandleEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      lane0Bytes' = lane0Bytes,
      hotPoolBytes' = hotPoolBytes,
      rollingColdLayers' = rollingColdLayers,
      recordedColdMb' = recordedColdMb,
      trueColdMb' = trueColdMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
    }
  }

  // Action 3: Admit aux-decision model (e.g. OpenJEV-4B streaming 1800 spine + 400 slice + 128 scratch = 2328 MiB)
  action admitAuxDecision = {
    val sp = 1800
    val sl = 400
    val sc = 128
    val req = sp + sl + sc
    val curTot = residentTotal(weightSpineMib, layerSliceMib, delcKvMib, scratchMib)
    all {
      auxCount == 0,
      pressure == "nominal",
      req <= AUX_CAP_MIB,
      pinnedMib + sp <= MAX_PINNED_MIB,
      curTot + req <= EFF_FLOOR_MIB,
      liveAvailMib - req >= OS_RESERVE_MIB,
      auxCount' = 1,
      auxHibernated' = false,
      auxSpineMib' = sp,
      weightSpineMib' = weightSpineMib + sp,
      layerSliceMib' = layerSliceMib + sl,
      scratchMib' = scratchMib + sc,
      pinnedMib' = pinnedMib + sp,
      liveAvailMib' = liveAvailMib - req,
      primaries' = primaries,
      delcKvMib' = delcKvMib,
      pressure' = pressure,
      ledgerEpoch' = ledgerEpoch,
      lastReqEpoch' = ledgerEpoch,
      lastHandleEpoch' = ledgerEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      lane0Bytes' = lane0Bytes,
      hotPoolBytes' = hotPoolBytes,
      rollingColdLayers' = rollingColdLayers,
      recordedColdMb' = recordedColdMb,
      trueColdMb' = trueColdMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
    }
  }

  // Action 4: Stage 4 hibernate aux-decision (preserves auxCount == 1 mutex, reclaims memory!)
  action hibernateAuxDecision = {
    val reclaimSp = auxSpineMib
    val reclaimSl = if (primaries == 0) layerSliceMib else 0
    val reclaimSc = if (primaries == 0) scratchMib else 0
    val freed = reclaimSp + reclaimSl + reclaimSc
    all {
      auxCount == 1,
      not(auxHibernated),
      freed > 0,
      auxHibernated' = true,
      weightSpineMib' = weightSpineMib - reclaimSp,
      layerSliceMib' = layerSliceMib - reclaimSl,
      scratchMib' = scratchMib - reclaimSc,
      pinnedMib' = pinnedMib - reclaimSp,
      liveAvailMib' = if (liveAvailMib + freed > TOTAL_RAM_MIB) TOTAL_RAM_MIB else liveAvailMib + freed,
      // auxCount stays 1 (RT-11a: role mutex preserved!)
      auxCount' = auxCount,
      auxSpineMib' = auxSpineMib,
      primaries' = primaries,
      delcKvMib' = delcKvMib,
      pressure' = pressure,
      ledgerEpoch' = ledgerEpoch,
      lastReqEpoch' = lastReqEpoch,
      lastHandleEpoch' = lastHandleEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      lane0Bytes' = lane0Bytes,
      hotPoolBytes' = hotPoolBytes,
      rollingColdLayers' = rollingColdLayers,
      recordedColdMb' = recordedColdMb,
      trueColdMb' = trueColdMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
    }
  }

  // Action 5: Admit streaming primary model (2000 spine + 600 slice + 256 scratch = 2856 MiB)
  action admitStreamingPrimary = {
    val sp = 2000
    val sl = 600
    val sc = 256
    val req = sp + sl + sc
    val curTot = residentTotal(weightSpineMib, layerSliceMib, delcKvMib, scratchMib)
    all {
      primaries == 0,
      pressure != "critical",
      pinnedMib + sp <= MAX_PINNED_MIB,
      curTot + req <= EFF_FLOOR_MIB,
      liveAvailMib - req >= OS_RESERVE_MIB,
      primaries' = 1,
      weightSpineMib' = weightSpineMib + sp,
      layerSliceMib' = layerSliceMib + sl,
      scratchMib' = scratchMib + sc,
      pinnedMib' = pinnedMib + sp,
      liveAvailMib' = liveAvailMib - req,
      auxCount' = auxCount,
      auxHibernated' = auxHibernated,
      auxSpineMib' = auxSpineMib,
      delcKvMib' = delcKvMib,
      pressure' = pressure,
      ledgerEpoch' = ledgerEpoch,
      lastReqEpoch' = ledgerEpoch,
      lastHandleEpoch' = ledgerEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      lane0Bytes' = lane0Bytes,
      hotPoolBytes' = hotPoolBytes,
      rollingColdLayers' = rollingColdLayers,
      recordedColdMb' = recordedColdMb,
      trueColdMb' = trueColdMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
    }
  }

  // Action 6: RT-10c serialized epoch bump + RT-12c overclock shed with lockstep hot-pool evict
  action bumpEpochAndShedOverclock = {
    val newLane0 = if (lane0Bytes >= 512) lane0Bytes - 512 else 0
    val newHotPool = if (hotPoolBytes > newLane0) newLane0 else hotPoolBytes
    all {
      ledgerEpoch < 100,
      ledgerEpoch' = ledgerEpoch + 1,
      lane0Bytes' = newLane0,
      hotPoolBytes' = newHotPool,
      primaries' = primaries,
      auxCount' = auxCount,
      weightSpineMib' = weightSpineMib,
      layerSliceMib' = layerSliceMib,
      delcKvMib' = delcKvMib,
      scratchMib' = scratchMib,
      pinnedMib' = pinnedMib,
      auxHibernated' = auxHibernated,
      auxSpineMib' = auxSpineMib,
      liveAvailMib' = liveAvailMib,
      pressure' = pressure,
      lastReqEpoch' = lastReqEpoch,
      lastHandleEpoch' = lastHandleEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      rollingColdLayers' = rollingColdLayers,
      recordedColdMb' = recordedColdMb,
      trueColdMb' = trueColdMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
    }
  }

  // Action 7: RT-13a/b shrink rolling cold layers -> clears stale cold credit + clamps watermarks
  action shrinkRollingColdAndApplyEnvelope = {
    val rawS = 40
    val rawH = 70
    val rawC = 150
    val es = if (rawS < 50) 50 else if (rawS > 95) 95 else rawS
    val eh0 = if (rawH > 98) 98 else rawH
    val eh = if (eh0 <= es) es + 1 else eh0
    val ec0 = if (rawC > 100) 100 else rawC
    val ec = if (ec0 <= eh) eh + 1 else ec0
    all {
      rollingColdLayers' = 8,
      trueColdMb' = 600,
      recordedColdMb' = 0, // Cleared fail-closed on shrink!
      softPct' = es,
      hardPct' = eh,
      critPct' = ec,
      primaries' = primaries,
      auxCount' = auxCount,
      weightSpineMib' = weightSpineMib,
      layerSliceMib' = layerSliceMib,
      delcKvMib' = delcKvMib,
      scratchMib' = scratchMib,
      pinnedMib' = pinnedMib,
      auxHibernated' = auxHibernated,
      auxSpineMib' = auxSpineMib,
      liveAvailMib' = liveAvailMib,
      pressure' = pressure,
      ledgerEpoch' = ledgerEpoch,
      lastReqEpoch' = lastReqEpoch,
      lastHandleEpoch' = lastHandleEpoch,
      configuredCapMib' = configuredCapMib,
      attachedUsableMib' = attachedUsableMib,
      lane0Bytes' = lane0Bytes,
      hotPoolBytes' = hotPoolBytes,
    }
  }

  // Action 8: OS pressure fluctuation (external host workload)
  action toggleOsPressure = all {
    pressure' = if (pressure == "nominal") "warn" else if (pressure == "warn") "critical" else "nominal",
    primaries' = primaries,
    auxCount' = auxCount,
    weightSpineMib' = weightSpineMib,
    layerSliceMib' = layerSliceMib,
    delcKvMib' = delcKvMib,
    scratchMib' = scratchMib,
    pinnedMib' = pinnedMib,
    auxHibernated' = auxHibernated,
    auxSpineMib' = auxSpineMib,
    liveAvailMib' = liveAvailMib,
    ledgerEpoch' = ledgerEpoch,
    lastReqEpoch' = lastReqEpoch,
    lastHandleEpoch' = lastHandleEpoch,
    configuredCapMib' = configuredCapMib,
    attachedUsableMib' = attachedUsableMib,
    lane0Bytes' = lane0Bytes,
    hotPoolBytes' = hotPoolBytes,
    rollingColdLayers' = rollingColdLayers,
    recordedColdMb' = recordedColdMb,
    trueColdMb' = trueColdMb,
    softPct' = softPct,
    hardPct' = hardPct,
    critPct' = critPct,
  }

  action step = any {
    registerDelcKvSlab,
    reclaimStage1DelcKv,
    admitAuxDecision,
    hibernateAuxDecision,
    admitStreamingPrimary,
    bumpEpochAndShedOverclock,
    shrinkRollingColdAndApplyEnvelope,
    toggleOsPressure,
  }

  // Master safety invariant covering RT-10..RT-14
  val invMaster = all {
    residentTotal(weightSpineMib, layerSliceMib, delcKvMib, scratchMib) <= EFF_FLOOR_MIB,
    residentTotal(weightSpineMib, layerSliceMib, delcKvMib, scratchMib) + OS_RESERVE_MIB <= TOTAL_RAM_MIB,
    pinnedMib <= MAX_PINNED_MIB,
    pinnedMib + MIN_SCRATCH_MIB <= EFF_FLOOR_MIB,
    primaries >= 0 and primaries <= 1,
    auxCount >= 0 and auxCount <= 1,
    liveAvailMib >= OS_RESERVE_MIB,
    lastHandleEpoch == lastReqEpoch,
    attachedUsableMib <= configuredCapMib,
    hotPoolBytes <= lane0Bytes,
    recordedColdMb <= trueColdMb,
    50 <= softPct and softPct < hardPct and hardPct < critPct and critPct <= 100,
  }

  // Deterministic witness test: Aux + KV -> Stage 1 condense + Stage 4 hibernate Aux -> Primary admitted safely!
  run fiveGigFloorCoResidencyReclaimTest = {
    init
      .then(registerDelcKvSlab)
      .then(admitAuxDecision)
      .then(reclaimStage1DelcKv)
      .then(hibernateAuxDecision)
      .then(admitStreamingPrimary)
      .then(bumpEpochAndShedOverclock)
      .then(shrinkRollingColdAndApplyEnvelope)
      .then(all {
        assert(invMaster),
        assert(primaries == 1),
        assert(auxCount == 1),
        assert(auxHibernated),
        assert(hotPoolBytes <= lane0Bytes),
        assert(recordedColdMb == 0),
        primaries' = primaries,
        auxCount' = auxCount,
        weightSpineMib' = weightSpineMib,
        layerSliceMib' = layerSliceMib,
        delcKvMib' = delcKvMib,
        scratchMib' = scratchMib,
        pinnedMib' = pinnedMib,
        auxHibernated' = auxHibernated,
        auxSpineMib' = auxSpineMib,
        liveAvailMib' = liveAvailMib,
        pressure' = pressure,
        ledgerEpoch' = ledgerEpoch,
        lastReqEpoch' = lastReqEpoch,
        lastHandleEpoch' = lastHandleEpoch,
        configuredCapMib' = configuredCapMib,
        attachedUsableMib' = attachedUsableMib,
        lane0Bytes' = lane0Bytes,
        hotPoolBytes' = hotPoolBytes,
        rollingColdLayers' = rollingColdLayers,
        recordedColdMb' = recordedColdMb,
        trueColdMb' = trueColdMb,
        softPct' = softPct,
        hardPct' = hardPct,
        critPct' = critPct,
      })
  }
}
