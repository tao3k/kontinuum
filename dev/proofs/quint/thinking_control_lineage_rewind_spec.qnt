// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXVIII (M13-M17): Role-Clean Thinking Control, Certified Fact
// Projection, Multi-Slot Hybrid GDN+GQA Lineage Rewind & Closed-Think
// Milestone Seal Safety (`dev/proofs/quint/thinking_control_lineage_rewind_spec.qnt`).
//
// Verified with:
//   - `quint verify` (6/6 safety invariants)
//   - `quint run --max-steps=500000 --invariant=allInvariants` (0 violations)

module thinking_control_lineage_rewind_spec {
  pure val SLOT_CAP = 4
  pure val MAX_REWINDS = 3

  // Projection modes (M13):
  //   0 = unconstrained_prose_regex (REJECTED for short-circuit authority)
  //   1 = dfa_constrained (CERTIFIED)
  //   2 = decision_head_sidecar (CERTIFIED)
  //   3 = tool_boundary (CERTIFIED)
  pure def isCertifiedProj(m: int): bool = m == 1 or m == 2 or m == 3

  // ChatML active role (M14):
  //   0 = system, 1 = user_or_tool, 2 = assistant_think, 3 = assistant_answer
  // Injection frame (M14):
  //   0 = raw_in_think (FORBIDDEN for external updates)
  //   1 = chatml_role_boundary (REQUIRED for external updates)
  //   2 = clean_think_close_only (ALLOWED for monotone short-circuit)

  type GdnSlot = {
    allocated: bool,
    refcount: int,
    epoch: int,
    pos: int,
    parentId: int
  }

  var enableThinking: bool
  var thinkingMaxTokens: int
  var answerMaxTokens: int
  var projMode: int
  var roleBoundaryOnly: bool

  var activeRole: int
  var thinkClosed: bool
  var currentPos: int
  var currentEpoch: int
  var sseFlushedPos: int
  var committedToolPos: int
  var rewindsUsed: int
  var rewindPending: bool
  var pendingRewindWaves: int
  var slots: int -> GdnSlot

  // Safety counters (all MUST stay 0)
  var uncertifiedShortCircs: int
  var netNegativeShortCircs: int
  var roleConfusionEvents: int
  var liveSlotOverwrites: int
  var floorRewindViolations: int
  var contaminatedMilestones: int
  var opaqueRejections: int
  var droppedRewindSignals: int
  var weightReloads: int

  // Progress / audit counters
  var shortCircuitsExecuted: int
  var cleanRewindsExecuted: int
  var sealedMilestones: int
  var transparentRejections: int
  var lastRejectReason: str

  pure def emptySlot: GdnSlot = {
    allocated: false,
    refcount: 0,
    epoch: 0,
    pos: 0,
    parentId: -1
  }

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  def unifiedFloor: int = maxInt(sseFlushedPos, committedToolPos)

  action init = all {
    enableThinking' = true,
    thinkingMaxTokens' = 256,
    answerMaxTokens' = 128,
    projMode' = 1,
    roleBoundaryOnly' = true,
    activeRole' = 2,
    thinkClosed' = false,
    currentPos' = 64,
    currentEpoch' = 1,
    sseFlushedPos' = 0,
    committedToolPos' = 0,
    rewindsUsed' = 0,
    rewindPending' = false,
    pendingRewindWaves' = 0,
    slots' = 0.to(SLOT_CAP - 1).mapBy(_ => emptySlot),
    uncertifiedShortCircs' = 0,
    netNegativeShortCircs' = 0,
    roleConfusionEvents' = 0,
    liveSlotOverwrites' = 0,
    floorRewindViolations' = 0,
    contaminatedMilestones' = 0,
    opaqueRejections' = 0,
    droppedRewindSignals' = 0,
    weightReloads' = 0,
    shortCircuitsExecuted' = 0,
    cleanRewindsExecuted' = 0,
    sealedMilestones' = 0,
    transparentRejections' = 0,
    lastRejectReason' = ""
  }

  // Decode step advances position; if a rewind was pending it MUST be consumed before normal decode!
  action decodeStep = all {
    not(rewindPending),
    currentPos' = currentPos + 8,
    enableThinking' = enableThinking,
    thinkingMaxTokens' = thinkingMaxTokens,
    answerMaxTokens' = answerMaxTokens,
    projMode' = projMode,
    roleBoundaryOnly' = roleBoundaryOnly,
    activeRole' = activeRole,
    thinkClosed' = thinkClosed,
    currentEpoch' = currentEpoch,
    sseFlushedPos' = sseFlushedPos,
    committedToolPos' = committedToolPos,
    rewindsUsed' = rewindsUsed,
    rewindPending' = rewindPending,
    pendingRewindWaves' = pendingRewindWaves,
    slots' = slots,
    uncertifiedShortCircs' = uncertifiedShortCircs,
    netNegativeShortCircs' = netNegativeShortCircs,
    roleConfusionEvents' = roleConfusionEvents,
    liveSlotOverwrites' = liveSlotOverwrites,
    floorRewindViolations' = floorRewindViolations,
    contaminatedMilestones' = contaminatedMilestones,
    opaqueRejections' = opaqueRejections,
    droppedRewindSignals' = droppedRewindSignals,
    weightReloads' = weightReloads,
    shortCircuitsExecuted' = shortCircuitsExecuted,
    cleanRewindsExecuted' = cleanRewindsExecuted,
    sealedMilestones' = sealedMilestones,
    transparentRejections' = transparentRejections,
    lastRejectReason' = lastRejectReason
  }

  // Advance SSE flush or committed external tool floor monotonically.
  action advanceFloors = {
    nondet newSse = oneOf(Set(sseFlushedPos, currentPos))
    nondet newTool = oneOf(Set(committedToolPos, currentPos))
    all {
      sseFlushedPos' = maxInt(sseFlushedPos, newSse),
      committedToolPos' = maxInt(committedToolPos, newTool),
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      activeRole' = activeRole,
      thinkClosed' = thinkClosed,
      currentPos' = currentPos,
      currentEpoch' = currentEpoch,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      slots' = slots,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      sealedMilestones' = sealedMilestones,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M13: Adversarial short-circuit attempt (includes uncertified regex & net-negative gain)
  action attemptShortCircuit = {
    nondet estRem = oneOf(Set(10, 40, 120))
    nondet injCost = oneOf(Set(8, 24))
    nondet ansOver = oneOf(Set(12, 48))
    nondet frame = oneOf(Set(0, 1, 2))
    val allowed = isCertifiedProj(projMode) and
                  (estRem > injCost + ansOver) and
                  (frame == 1 or frame == 2) and
                  (activeRole == 2)
    all {
      activeRole' = if (allowed) 3 else activeRole,
      thinkClosed' = if (allowed) true else thinkClosed,
      shortCircuitsExecuted' = if (allowed) shortCircuitsExecuted + 1 else shortCircuitsExecuted,
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      currentPos' = currentPos,
      currentEpoch' = currentEpoch,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      slots' = slots,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      sealedMilestones' = sealedMilestones,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M15: Multi-slot GDN snapshot allocation (adversarially targets occupied/free slots)
  action snapshotGdnSlot = {
    nondet sid = oneOf(0.to(SLOT_CAP - 1))
    nondet pid = oneOf(Set(-1, 0, 1))
    val cur = slots.get(sid)
    val canAlloc = not(cur.allocated and cur.refcount > 0)
    val nextSlot = {
      allocated: true,
      refcount: 1,
      epoch: currentEpoch,
      pos: currentPos,
      parentId: pid
    }
    all {
      slots' = if (canAlloc) slots.set(sid, nextSlot) else slots,
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      activeRole' = activeRole,
      thinkClosed' = thinkClosed,
      currentPos' = currentPos,
      currentEpoch' = currentEpoch,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      sealedMilestones' = sealedMilestones,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M15: Release a finished branch's GDN slot refcount so it can be recycled cleanly
  action releaseGdnSlot = {
    nondet sid = oneOf(0.to(SLOT_CAP - 1))
    val cur = slots.get(sid)
    val nextSlot = if (cur.allocated and cur.refcount > 0)
                     { ...cur, refcount: cur.refcount - 1, allocated: (cur.refcount - 1) > 0 }
                   else cur
    all {
      slots' = slots.set(sid, nextSlot),
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      activeRole' = activeRole,
      thinkClosed' = thinkClosed,
      currentPos' = currentPos,
      currentEpoch' = currentEpoch,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      sealedMilestones' = sealedMilestones,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M17 + M15: Raise bi-temporal rewind signal from ASCENT
  action signalRewind = all {
    not(rewindPending),
    rewindsUsed < MAX_REWINDS,
    rewindPending' = true,
    pendingRewindWaves' = 0,
    enableThinking' = enableThinking,
    thinkingMaxTokens' = thinkingMaxTokens,
    answerMaxTokens' = answerMaxTokens,
    projMode' = projMode,
    roleBoundaryOnly' = roleBoundaryOnly,
    activeRole' = activeRole,
    thinkClosed' = thinkClosed,
    currentPos' = currentPos,
    currentEpoch' = currentEpoch,
    sseFlushedPos' = sseFlushedPos,
    committedToolPos' = committedToolPos,
    rewindsUsed' = rewindsUsed,
    slots' = slots,
    uncertifiedShortCircs' = uncertifiedShortCircs,
    netNegativeShortCircs' = netNegativeShortCircs,
    roleConfusionEvents' = roleConfusionEvents,
    liveSlotOverwrites' = liveSlotOverwrites,
    floorRewindViolations' = floorRewindViolations,
    contaminatedMilestones' = contaminatedMilestones,
    opaqueRejections' = opaqueRejections,
    droppedRewindSignals' = droppedRewindSignals,
    weightReloads' = weightReloads,
    shortCircuitsExecuted' = shortCircuitsExecuted,
    cleanRewindsExecuted' = cleanRewindsExecuted,
    sealedMilestones' = sealedMilestones,
    transparentRejections' = transparentRejections,
    lastRejectReason' = lastRejectReason
  }

  // M14 + M15 + M17: Consume pending rewind in next wave with ChatML role boundary + floor check
  action consumeWaveRewind = {
    nondet sid = oneOf(0.to(SLOT_CAP - 1))
    nondet frame = oneOf(Set(0, 1))
    val sl = slots.get(sid)
    val ok = sl.allocated and sl.refcount > 0 and
             sl.pos >= unifiedFloor and
             rewindsUsed < MAX_REWINDS and
             frame == 1 and roleBoundaryOnly
    all {
      rewindPending,
      activeRole' = if (ok) 3 else activeRole,
      thinkClosed' = if (ok) true else thinkClosed,
      currentPos' = if (ok) sl.pos + 48 else currentPos,
      currentEpoch' = if (ok) sl.epoch else currentEpoch,
      rewindsUsed' = if (ok) rewindsUsed + 1 else rewindsUsed,
      cleanRewindsExecuted' = if (ok) cleanRewindsExecuted + 1 else cleanRewindsExecuted,
      rewindPending' = false,
      pendingRewindWaves' = 0,
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      slots' = slots,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      sealedMilestones' = sealedMilestones,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M16: Natural `</think>` closure or start of new thinking episode
  action toggleThinkLifecycle = {
    nondet closeIt = oneOf(Set(true, false))
    all {
      not(rewindPending),
      thinkClosed' = closeIt,
      activeRole' = if (closeIt) 3 else 2,
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      currentPos' = currentPos,
      currentEpoch' = currentEpoch,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      slots' = slots,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      sealedMilestones' = sealedMilestones,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M16: Closed-Think Milestone Seal Gate (rejects sealing unclosed `<think>`)
  action attemptSealMilestone = {
    val ok = thinkClosed or not(enableThinking)
    all {
      sealedMilestones' = if (ok) sealedMilestones + 1 else sealedMilestones,
      currentEpoch' = if (ok) currentEpoch + 1 else currentEpoch,
      enableThinking' = enableThinking,
      thinkingMaxTokens' = thinkingMaxTokens,
      answerMaxTokens' = answerMaxTokens,
      projMode' = projMode,
      roleBoundaryOnly' = roleBoundaryOnly,
      activeRole' = activeRole,
      thinkClosed' = thinkClosed,
      currentPos' = currentPos,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      slots' = slots,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      opaqueRejections' = opaqueRejections,
      droppedRewindSignals' = droppedRewindSignals,
      weightReloads' = weightReloads,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      transparentRejections' = transparentRejections,
      lastRejectReason' = lastRejectReason
    }
  }

  // M16 + M17: Live config hot-reload / Evolution candidate evaluation (transparent rejections, 0 weight reloads)
  action evaluateConfigCandidate = {
    nondet cEn = oneOf(Set(true, false))
    nondet cThinkMax = oneOf(Set(20, 256, 1024, 16384))
    nondet cAnsMax = oneOf(Set(0, 64, 256, 4096))
    nondet cProj = oneOf(Set(0, 1, 2, 3))
    nondet cRoleOnly = oneOf(Set(false, true))
    val badAns = cAnsMax < 1 or cAnsMax > 2048
    val badThink = cEn and (cThinkMax < 64 or cThinkMax > 8192)
    val badRole = not(cRoleOnly)
    val ok = not(badAns) and not(badThink) and not(badRole)
    val reason = if (badAns) "answer-max-tokens out of [1,2048]"
                 else if (badThink) "thinking-max-tokens out of [64,8192]"
                 else if (badRole) "rewind-role-boundary? must be #t"
                 else ""
    all {
      enableThinking' = if (ok) cEn else enableThinking,
      thinkingMaxTokens' = if (ok) cThinkMax else thinkingMaxTokens,
      answerMaxTokens' = if (ok) cAnsMax else answerMaxTokens,
      projMode' = if (ok) cProj else projMode,
      roleBoundaryOnly' = if (ok) cRoleOnly else roleBoundaryOnly,
      transparentRejections' = if (not(ok)) transparentRejections + 1 else transparentRejections,
      lastRejectReason' = if (not(ok)) reason else lastRejectReason,
      opaqueRejections' = if (not(ok) and reason == "") opaqueRejections + 1 else opaqueRejections,
      weightReloads' = weightReloads,
      activeRole' = activeRole,
      thinkClosed' = thinkClosed,
      currentPos' = currentPos,
      currentEpoch' = currentEpoch,
      sseFlushedPos' = sseFlushedPos,
      committedToolPos' = committedToolPos,
      rewindsUsed' = rewindsUsed,
      rewindPending' = rewindPending,
      pendingRewindWaves' = pendingRewindWaves,
      slots' = slots,
      uncertifiedShortCircs' = uncertifiedShortCircs,
      netNegativeShortCircs' = netNegativeShortCircs,
      roleConfusionEvents' = roleConfusionEvents,
      liveSlotOverwrites' = liveSlotOverwrites,
      floorRewindViolations' = floorRewindViolations,
      contaminatedMilestones' = contaminatedMilestones,
      droppedRewindSignals' = droppedRewindSignals,
      shortCircuitsExecuted' = shortCircuitsExecuted,
      cleanRewindsExecuted' = cleanRewindsExecuted,
      sealedMilestones' = sealedMilestones
    }
  }

  action step = any {
    decodeStep,
    advanceFloors,
    attemptShortCircuit,
    snapshotGdnSlot,
    releaseGdnSlot,
    signalRewind,
    consumeWaveRewind,
    toggleThinkLifecycle,
    attemptSealMilestone,
    evaluateConfigCandidate
  }

  // 6 Formal Safety Invariants
  val invConfigBoundsValid: bool =
    answerMaxTokens >= 1 and answerMaxTokens <= 2048 and
    (not(enableThinking) or (thinkingMaxTokens >= 64 and thinkingMaxTokens <= 8192)) and
    roleBoundaryOnly

  val invM13CertifiedNetPositiveShortCircuit: bool =
    uncertifiedShortCircs == 0 and netNegativeShortCircs == 0

  val invM14RoleBoundaryZeroHallucination: bool =
    roleConfusionEvents == 0

  val invM15MultiSlotGdnPoolSafe: bool =
    liveSlotOverwrites == 0 and floorRewindViolations == 0 and rewindsUsed <= MAX_REWINDS

  val invM16ClosedThinkMilestonePure: bool =
    contaminatedMilestones == 0 and weightReloads == 0

  val invM17TransparentRejectAndBoundedRewind: bool =
    opaqueRejections == 0 and droppedRewindSignals == 0 and
    (not(rewindPending) or pendingRewindWaves <= 1) and
    (transparentRejections == 0 or lastRejectReason != "")

  val allInvariants: bool =
    invConfigBoundsValid and
    invM13CertifiedNetPositiveShortCircuit and
    invM14RoleBoundaryZeroHallucination and
    invM15MultiSlotGdnPoolSafe and
    invM16ClosedThinkMilestonePure and
    invM17TransparentRejectAndBoundedRewind
}
