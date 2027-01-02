// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Lossless K-Major Q4_K_GPU Cold-Arena Repack,
// Over-RAM-Safe Admission, Multi-Batch Dispatch Routing, and Split-K Safety.

module q4k_gpu_tile_repack_spec {
  pure val TILE_Q_BYTES = 1024
  pure val TILE_DS_BYTES = 128
  pure val TILE_NDM_BYTES = 128
  pure val TILE_TOTAL_BYTES = TILE_Q_BYTES + TILE_DS_BYTES + TILE_NDM_BYTES
  pure val MIN_B = 3
  pure val MAX_B = 64
  pure val MAX_PACK_MB = 2048
  pure val FLOOR_RAM_MB = 4096
  pure val SPLITK_SCRATCH_MAX = 1048576

  pure def arenaAdmissible(
    hasMoe: bool, inramStrided: bool, attached: bool, allowPack: bool,
    activeTurns: int, availRamMb: int, estPackMb: int
  ): bool = {
    val moeOk = (not(hasMoe)) or inramStrided
    val fitRam = estPackMb > 0 and estPackMb <= MAX_PACK_MB and availRamMb >= estPackMb + FLOOR_RAM_MB
    moeOk and not(attached) and allowPack and activeTurns == 0 and fitRam
  }

  pure def routeMode(B: int): str = {
    if (B < MIN_B or B > MAX_B) "bypass"
    else if (B <= 8) "tile_m8"
    else "tile_m16"
  }

  pure def splitKScratchBytes(S: int, bCls: int, N: int): int = S * bCls * N * 4

  var hasMoe: bool
  var inramStrided: bool
  var arenaAttached: bool
  var packedMb: int
  var availRamMb: int
  var activeTurns: int
  var lastBatch: int
  var lastAttachedAtDispatch: bool
  var lastRoute: str
  var lastSplitKBytes: int
  var lastParityErr: int

  action init = all {
    nondet hm = oneOf(Set(true, false))
    nondet ir = oneOf(Set(true, false))
    nondet ar = oneOf(Set(2048, 6144, 12288, 20480))
    all {
      hasMoe' = hm,
      inramStrided' = ir,
      arenaAttached' = false,
      packedMb' = 0,
      availRamMb' = ar,
      activeTurns' = 0,
      lastBatch' = 1,
      lastAttachedAtDispatch' = false,
      lastRoute' = "bypass",
      lastSplitKBytes' = 0,
      lastParityErr' = 0,
    }
  }

  action tryAttachArena = {
    nondet estMb = oneOf(Set(0, 512, 937, 1600, 2500))
    nondet allow = oneOf(Set(true, false))
    val ok = arenaAdmissible(hasMoe, inramStrided, arenaAttached, allow, activeTurns, availRamMb, estMb)
    all {
      hasMoe' = hasMoe,
      inramStrided' = inramStrided,
      arenaAttached' = if (ok) true else arenaAttached,
      packedMb' = if (ok) estMb else packedMb,
      availRamMb' = if (ok) availRamMb - estMb else availRamMb,
      activeTurns' = activeTurns,
      lastBatch' = lastBatch,
      lastAttachedAtDispatch' = lastAttachedAtDispatch,
      lastRoute' = lastRoute,
      lastSplitKBytes' = lastSplitKBytes,
      lastParityErr' = lastParityErr,
    }
  }

  action dispatchWave = {
    nondet B = oneOf(Set(1, 2, 3, 4, 8, 9, 12, 16, 32, 64, 128))
    nondet N = oneOf(Set(1024, 2048, 2816, 4096, 8192))
    nondet q = oneOf(Set(0, 7, 15))
    nondet ds = oneOf(Set(1, 3, 5))
    nondet dmM = oneOf(Set(0, 2, 4))
    val r = if (arenaAttached) routeMode(B) else "bypass"
    val bCls = if (B <= 8) 8 else 16
    val useSk = arenaAttached and r != "bypass" and B <= 16 and splitKScratchBytes(4, bCls, N) <= SPLITK_SCRATCH_MAX
    val skB = if (useSk) splitKScratchBytes(4, bCls, N) else 0
    val refVal = q * ds - dmM
    val repackedVal = ((q + 1024) - 1024) * ds + (0 - dmM)
    all {
      hasMoe' = hasMoe,
      inramStrided' = inramStrided,
      arenaAttached' = arenaAttached,
      packedMb' = packedMb,
      availRamMb' = availRamMb,
      activeTurns' = activeTurns,
      lastBatch' = B,
      lastAttachedAtDispatch' = arenaAttached,
      lastRoute' = r,
      lastSplitKBytes' = skB,
      lastParityErr' = if (repackedVal == refVal) 0 else 1,
    }
  }

  action toggleTurn = {
    nondet d = oneOf(Set(-1, 1))
    val nt = if (activeTurns + d < 0) 0 else if (activeTurns + d > 4) 4 else activeTurns + d
    all {
      hasMoe' = hasMoe,
      inramStrided' = inramStrided,
      arenaAttached' = arenaAttached,
      packedMb' = packedMb,
      availRamMb' = availRamMb,
      activeTurns' = nt,
      lastBatch' = lastBatch,
      lastAttachedAtDispatch' = lastAttachedAtDispatch,
      lastRoute' = lastRoute,
      lastSplitKBytes' = lastSplitKBytes,
      lastParityErr' = lastParityErr,
    }
  }

  action step = any {
    tryAttachArena,
    dispatchWave,
    toggleTurn,
  }

  val invTileGeometry =
    TILE_TOTAL_BYTES == 1280 and
    TILE_Q_BYTES % 128 == 0 and
    (TILE_Q_BYTES + TILE_DS_BYTES) % 128 == 0 and
    TILE_TOTAL_BYTES % 128 == 0

  val invOverRamZeroBloat =
    (hasMoe and not(inramStrided)) implies (not(arenaAttached) and packedMb == 0)

  val invRamBudgetPreserved =
    arenaAttached implies (packedMb > 0 and packedMb <= MAX_PACK_MB and availRamMb >= FLOOR_RAM_MB)

  val invBatchRouteSound =
    if (not(lastAttachedAtDispatch)) lastRoute == "bypass"
    else if (lastBatch < MIN_B or lastBatch > MAX_B) lastRoute == "bypass"
    else if (lastBatch <= 8) lastRoute == "tile_m8"
    else lastRoute == "tile_m16"

  val invSplitKScratchBound =
    lastSplitKBytes >= 0 and lastSplitKBytes <= SPLITK_SCRATCH_MAX

  val invZeroUlpParity =
    lastParityErr == 0

  val invAll =
    invTileGeometry and
    invOverRamZeroBloat and
    invRamBudgetPreserved and
    invBatchRouteSound and
    invSplitKScratchBound and
    invZeroUlpParity
}
