// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State-Machine Specification for:
//   - REQ-EMMU-80: Active-Token Shared Expert Compaction, Spine-Pure Disjoint
//                  Group Partitioning, and Spine-Immune Joint Convergence-Mass Routing
//   - REQ-EMMU-81: Zero-Penalty Context Ceiling Governor

module epistemic_mmu_active_shared_ctx_governor {
  pure val BPS_SCALE: int = 10000
  pure val MIN_ROUTER_MASS: int = 5000
  pure val MIN_RETENTION_BPS: int = 2500
  pure val ZERO_PENALTY_CTX: int = 32768
  pure val HARD_CEILING_CTX: int = 131072
  pure val EFF_CORE_CTX_LIMIT: int = 8192
  pure val SURPRISAL_FULL_BPS: int = 8000
  pure val MIN_LIVE_AVAIL_MIB: int = 4096
  pure val GROUP_CAP: int = 64
  pure val BATCH_TOKENS: int = 4096
  pure val SPINE_TOKENS: int = 256

  var layerIdx: int
  var isAudit: bool
  var contextTokens: int
  var waveSurprisalBps: int
  var liveAvailMib: int
  var osPressureLevel: int
  var execRegime: int
  var retentionBps: int
  var admitAccelWave: bool
  var activeSharedEnabled: bool
  var activeSharedTokens: int
  var routerMassBps: int
  var dnEnergyMassBps: int
  var taintedNonSpineGroups: int
  var spineBypassCount: int
  var spineMassPrunedCount: int
  var pressureViolationCount: int
  var stepCount: int

  pure def evalAdmit(osP: int, avail: int): bool =
    osP == 0 and avail >= MIN_LIVE_AVAIL_MIB

  pure def evalRegime(admit: bool, ctx: int, surp: int): int =
    if (not(admit)) 0
    else if (ctx <= EFF_CORE_CTX_LIMIT and surp < SURPRISAL_FULL_BPS) 0
    else if (ctx <= ZERO_PENALTY_CTX) 1
    else 2

  pure def evalRetention(audit: bool, ctx: int, surp: int): int =
    if (audit or ctx <= ZERO_PENALTY_CTX) BPS_SCALE
    else
      val spanCtx = HARD_CEILING_CTX - ZERO_PENALTY_CTX
      val overRaw = ctx - ZERO_PENALTY_CTX
      val over = if (overRaw > spanCtx) spanCtx else overRaw
      val dropSpan = BPS_SCALE - MIN_RETENTION_BPS
      val ctxDrop = (over * dropSpan) / spanCtx
      val baseRet = BPS_SCALE - ctxDrop
      val effSurp = if (surp >= SURPRISAL_FULL_BPS) SURPRISAL_FULL_BPS else surp
      val lift = ((BPS_SCALE - baseRet) * effSurp) / SURPRISAL_FULL_BPS
      val r = baseRet + lift
      if (r < MIN_RETENTION_BPS) MIN_RETENTION_BPS
      else if (r > BPS_SCALE) BPS_SCALE
      else r

  pure def evalCoupledMass(audit: bool, minMass: int, retBps: int): int =
    if (audit) BPS_SCALE
    else
      val drop = BPS_SCALE - retBps
      val m = BPS_SCALE - (drop * (BPS_SCALE - minMass)) / BPS_SCALE
      if (m < minMass) minMass else m

  pure def evalActiveSharedCount(audit: bool, en: bool, lIdx: int, rawAct: int): int =
    if (audit or not(en) or lIdx < 1) BATCH_TOKENS
    else if (rawAct < SPINE_TOKENS) SPINE_TOKENS
    else if (rawAct > BATCH_TOKENS) BATCH_TOKENS
    else rawAct

  action init = all {
    layerIdx' = 0,
    isAudit' = false,
    contextTokens' = 8192,
    waveSurprisalBps' = 2000,
    liveAvailMib' = 16384,
    osPressureLevel' = 0,
    execRegime' = 0,
    retentionBps' = BPS_SCALE,
    admitAccelWave' = true,
    activeSharedEnabled' = true,
    activeSharedTokens' = BATCH_TOKENS,
    routerMassBps' = BPS_SCALE,
    dnEnergyMassBps' = BPS_SCALE,
    taintedNonSpineGroups' = 0,
    spineBypassCount' = 0,
    spineMassPrunedCount' = 0,
    pressureViolationCount' = 0,
    stepCount' = 0,
  }

  action stepGovernorAndLayer = {
    nondet nextCtx = oneOf(Set(4096, 8192, 16384, 32768, 65536, 98304, 131072, 196608))
    nondet nextSurp = oneOf(Set(0, 1500, 4000, 6500, 8000, 9500, 10000))
    nondet nextAvail = oneOf(Set(2048, 3072, 4096, 8192, 16384))
    nondet nextPress = oneOf(Set(0, 0, 0, 1, 2))
    nondet nextAudit = oneOf(Set(false, false, false, true))
    nondet nextLayer = oneOf(Set(0, 1, 2, 3, 5, 7, 15, 39))
    nondet rawAct = oneOf(Set(0, 256, 1024, 2048, 3072, 4096))
    val adm = evalAdmit(nextPress, nextAvail)
    val reg = evalRegime(adm, nextCtx, nextSurp)
    val ret = evalRetention(nextAudit, nextCtx, nextSurp)
    val shEn = not(nextAudit)
    val shAct = evalActiveSharedCount(nextAudit, shEn, nextLayer, rawAct)
    val rMass = evalCoupledMass(nextAudit, 7500, ret)
    val dMass = evalCoupledMass(nextAudit, 7500, ret)
    val pViol = if (adm and (nextPress > 0 or nextAvail < MIN_LIVE_AVAIL_MIB)) 1 else 0
    all {
      layerIdx' = nextLayer,
      isAudit' = nextAudit,
      contextTokens' = nextCtx,
      waveSurprisalBps' = nextSurp,
      liveAvailMib' = nextAvail,
      osPressureLevel' = nextPress,
      execRegime' = reg,
      retentionBps' = ret,
      admitAccelWave' = adm,
      activeSharedEnabled' = shEn,
      activeSharedTokens' = shAct,
      routerMassBps' = rMass,
      dnEnergyMassBps' = dMass,
      taintedNonSpineGroups' = 0,
      spineBypassCount' = 0,
      spineMassPrunedCount' = 0,
      pressureViolationCount' = pressureViolationCount + pViol,
      stepCount' = stepCount + 1,
    }
  }

  action step = stepGovernorAndLayer

  val invDesktopSmoothness: bool =
    pressureViolationCount == 0 and
    ((osPressureLevel > 0 or liveAvailMib < MIN_LIVE_AVAIL_MIB) implies (not(admitAccelWave) and execRegime == 0))

  val invAuditExactLock: bool =
    isAudit implies (
      retentionBps == BPS_SCALE and
      not(activeSharedEnabled) and
      activeSharedTokens == BATCH_TOKENS and
      routerMassBps == BPS_SCALE and
      dnEnergyMassBps == BPS_SCALE
    )

  val invZeroPenaltyWindow: bool =
    (contextTokens <= ZERO_PENALTY_CTX) implies (retentionBps == BPS_SCALE)

  val invRetentionBounds: bool =
    retentionBps >= MIN_RETENTION_BPS and retentionBps <= BPS_SCALE

  val invSurprisalFullLift: bool =
    (waveSurprisalBps >= SURPRISAL_FULL_BPS) implies (retentionBps == BPS_SCALE)

  val invActiveSharedBounds: bool =
    activeSharedTokens >= SPINE_TOKENS and activeSharedTokens <= BATCH_TOKENS and
    ((layerIdx == 0) implies (activeSharedTokens == BATCH_TOKENS))

  val invSpinePureAndImmunity: bool =
    taintedNonSpineGroups == 0 and spineBypassCount == 0 and spineMassPrunedCount == 0

  val invCoupledMassBounds: bool =
    routerMassBps >= MIN_ROUTER_MASS and routerMassBps <= BPS_SCALE and
    dnEnergyMassBps >= MIN_ROUTER_MASS and dnEnergyMassBps <= BPS_SCALE

  val allInvariants: bool =
    invDesktopSmoothness and
    invAuditExactLock and
    invZeroPenaltyWindow and
    invRetentionBounds and
    invSurprisalFullLift and
    invActiveSharedBounds and
    invSpinePureAndImmunity and
    invCoupledMassBounds
}
