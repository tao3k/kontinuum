// -*- Quint -*-
// Formal TLA+/Quint specification for:
//   1. Dyadic b-cls=8 invariance of AMX router projection admission (B >= 5)
//   2. Batched Certified Super32 short-context pre-submit env-sync gating & epoch conservation
//
// Invariants checked via >= 2500 random traces x 40 steps + 6 red-team mutants.

module dyadic_router_and_batched_super32_env_sync_spec {
  pure def dyadicBatchClass(B: int): int =
    if (B <= 1) 1
    else if (B <= 2) 2
    else if (B <= 4) 4
    else if (B <= 8) 8
    else if (B <= 16) 16
    else if (B <= 32) 32
    else B

  pure def routerProjAmxAdmissible(B: int, H: int): bool =
    B >= 5 and H > 0 and H % 32 == 0

  pure def batchedSuper32SeqAdmissible(B: int, pos0: int, sinkB: int, locB: int): bool =
    val histB = pos0 / 32
    val minB = sinkB + locB + 2
    if (B <= 1) histB > minB
    else (pos0 + B >= 1024) and (histB > minB)

  pure def batchedEnvSyncAdmissible(usesEnv: bool, nl: int, histEnd: int, B: int, pos0: int, sinkB: int, locB: int, envOk: bool): bool =
    usesEnv and nl > 0 and histEnd > 0 and envOk and batchedSuper32SeqAdmissible(B, pos0, sinkB, locB)

  var curPos: int
  var curEp: int
  var curCep: int
  var curPep: int
  var bankIndexed: int
  var bankEp: int
  var bankCep: int
  var bankPep: int
  var shortBatchedDrains: int
  var narrowRouterAdmitted: bool
  var dyadicRouterMismatch: bool
  var lastB: int
  var lastH: int

  action init = all {
    curPos' = 0,
    curEp' = 1,
    curCep' = 0,
    curPep' = 0,
    bankIndexed' = 0,
    bankEp' = 0,
    bankCep' = 0,
    bankPep' = 0,
    shortBatchedDrains' = 0,
    narrowRouterAdmitted' = false,
    dyadicRouterMismatch' = false,
    lastB' = 1,
    lastH' = 2816,
  }

  action stepWave = {
    nondet B = oneOf(Set(1, 2, 4, 5, 6, 7, 8, 12, 16))
    nondet H = oneOf(Set(2048, 2816, 4096))
    nondet deltaPos = oneOf(Set(1, 4, 32, 128, 256))
    nondet usesEnv = oneOf(Set(true, false))
    val nextPos = if (curPos + deltaPos > 2048) 2048 else curPos + deltaPos
    val histEnd = (nextPos / 32) * 32
    val allowSync = batchedEnvSyncAdmissible(usesEnv, 5, histEnd, B, nextPos, 2, 2, true)
    val bSib = if (B >= 5 and B <= 8) 8 else if (B >= 9 and B <= 16) 16 else B
    val mismatch = (dyadicBatchClass(B) == dyadicBatchClass(bSib)) and
                   (routerProjAmxAdmissible(B, H) != routerProjAmxAdmissible(bSib, H))
    val badNarrow = (B <= 4) and routerProjAmxAdmissible(B, H)
    all {
      curPos' = nextPos,
      curEp' = curEp,
      curCep' = curCep,
      curPep' = curPep,
      bankIndexed' = if (allowSync) histEnd else bankIndexed,
      bankEp' = if (allowSync) curEp else bankEp,
      bankCep' = if (allowSync) curCep else bankCep,
      bankPep' = if (allowSync) curPep else bankPep,
      shortBatchedDrains' = shortBatchedDrains + (if (allowSync and B >= 2 and nextPos + B < 1024) 1 else 0),
      narrowRouterAdmitted' = (narrowRouterAdmitted or badNarrow),
      dyadicRouterMismatch' = (dyadicRouterMismatch or mismatch),
      lastB' = B,
      lastH' = H,
    }
  }

  action stepResetOrCompaction = {
    nondet kind = oneOf(Set(0, 1, 2))
    all {
      curPos' = if (kind == 0) 0 else curPos / 2,
      curEp' = curEp + (if (kind == 0) 1 else 0),
      curCep' = curCep + (if (kind == 1) 1 else 0),
      curPep' = curPep + (if (kind == 2) 1 else 0),
      bankIndexed' = bankIndexed,
      bankEp' = bankEp,
      bankCep' = bankCep,
      bankPep' = bankPep,
      shortBatchedDrains' = shortBatchedDrains,
      narrowRouterAdmitted' = narrowRouterAdmitted,
      dyadicRouterMismatch' = dyadicRouterMismatch,
      lastB' = lastB,
      lastH' = lastH,
    }
  }

  action step = any {
    stepWave,
    stepResetOrCompaction,
  }

  val invNoShortBatchedDrains = shortBatchedDrains == 0
  val invNoNarrowRouter = not(narrowRouterAdmitted)
  val invDyadicRouterCoherent = not(dyadicRouterMismatch)
  val invEpochSound =
    (bankIndexed > 0 and bankEp == curEp and bankCep == curCep and bankPep == curPep) implies
    (bankIndexed <= (curPos / 32) * 32)

  val invAll =
    invNoShortBatchedDrains and
    invNoNarrowRouter and
    invDyadicRouterCoherent and
    invEpochSound
}
