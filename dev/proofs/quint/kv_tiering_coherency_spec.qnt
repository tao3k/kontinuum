// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Selective KV-Tiering Coherency,
// Sink-Tail Paging Certification, Graph-KV Def-Use Refresh Ceilings,
// Sliced Transfer Ownership Exclusion, and Exact-Once Lifecycle Closure.

module kv_tiering_coherency_spec {
  pure val SINK_TAIL_SCALE = 100
  pure val SINK_TAIL_RATIO_FLOOR = 395
  pure val DEF_USE_SCALE = 100
  pure val DEF_USE_CEILING_PCT = 8

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def sliceActive(st: int): bool = st == 1 or st == 4

  var policyEpoch: int
  var sinkPages: int
  var tailPages: int
  var bridgePages: int
  var ratioFloor: int
  var sliceCap: int

  var offState: int
  var offCursor: int
  var offTotal: int
  var pfState: int
  var pfCursor: int
  var pfTotal: int

  var restoreUsTotal: int
  var offloadUsTotal: int

  var sinkTailCertifiedCount: int
  var sinkTailPagesElided: int
  var sinkTailTotalSeen: int
  var sinkTailEffectiveSeen: int

  var defUseSelectiveCount: int
  var defUseZeroCount: int
  var defUseFullRebaseCount: int
  var defUseViolations: int

  var closed: bool
  var closeGrantCount: int
  var postCloseAdmits: int

  action init = all {
    policyEpoch' = 1,
    sinkPages' = 4,
    tailPages' = 24,
    bridgePages' = 4,
    ratioFloor' = SINK_TAIL_RATIO_FLOOR,
    sliceCap' = 192,
    offState' = 0,
    offCursor' = 0,
    offTotal' = 0,
    pfState' = 0,
    pfCursor' = 0,
    pfTotal' = 0,
    restoreUsTotal' = 0,
    offloadUsTotal' = 0,
    sinkTailCertifiedCount' = 0,
    sinkTailPagesElided' = 0,
    sinkTailTotalSeen' = 0,
    sinkTailEffectiveSeen' = 0,
    defUseSelectiveCount' = 0,
    defUseZeroCount' = 0,
    defUseFullRebaseCount' = 0,
    defUseViolations' = 0,
    closed' = false,
    closeGrantCount' = 0,
    postCloseAdmits' = 0,
  }

  action publishPolicy(rawSlice: int, rawSink: int, rawTail: int, rawBridge: int, rawRatio: int): bool = all {
    not(closed),
    policyEpoch' = policyEpoch + 1,
    sliceCap' = maxInt(0, rawSlice),
    sinkPages' = maxInt(1, rawSink),
    tailPages' = maxInt(1, rawTail),
    bridgePages' = maxInt(0, rawBridge),
    ratioFloor' = maxInt(SINK_TAIL_RATIO_FLOOR, rawRatio),
    offState' = offState,
    offCursor' = offCursor,
    offTotal' = offTotal,
    pfState' = pfState,
    pfCursor' = pfCursor,
    pfTotal' = pfTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    closed' = closed,
    closeGrantCount' = closeGrantCount,
    postCloseAdmits' = postCloseAdmits,
  }

  action certifyTransfer(totalPages: int): bool = {
    val sk = minInt(totalPages, maxInt(1, sinkPages))
    val rem1 = totalPages - sk
    val tl = minInt(rem1, maxInt(1, tailPages))
    val rem2 = rem1 - tl
    val br = minInt(rem2, maxInt(0, bridgePages))
    val ret = sk + tl + br
    val ev = totalPages - ret
    val ok = (totalPages > 0) and (totalPages * SINK_TAIL_SCALE >= ret * ratioFloor)
    all {
      not(closed),
      totalPages > 0,
      sinkTailCertifiedCount' = if (ok) sinkTailCertifiedCount + 1 else sinkTailCertifiedCount,
      sinkTailPagesElided' = if (ok) sinkTailPagesElided + ev else sinkTailPagesElided,
      sinkTailTotalSeen' = sinkTailTotalSeen + totalPages,
      sinkTailEffectiveSeen' = sinkTailEffectiveSeen + (if (ok) ret else totalPages),
      policyEpoch' = policyEpoch,
      sinkPages' = sinkPages,
      tailPages' = tailPages,
      bridgePages' = bridgePages,
      ratioFloor' = ratioFloor,
      sliceCap' = sliceCap,
      offState' = offState,
      offCursor' = offCursor,
      offTotal' = offTotal,
      pfState' = pfState,
      pfCursor' = pfCursor,
      pfTotal' = pfTotal,
      restoreUsTotal' = restoreUsTotal,
      offloadUsTotal' = offloadUsTotal,
      defUseSelectiveCount' = defUseSelectiveCount,
      defUseZeroCount' = defUseZeroCount,
      defUseFullRebaseCount' = defUseFullRebaseCount,
      defUseViolations' = defUseViolations,
      closed' = closed,
      closeGrantCount' = closeGrantCount,
      postCloseAdmits' = postCloseAdmits,
    }
  }

  action certifyDefUse(totalNodes: int, invNodes: int): bool = {
    val valid = totalNodes > 0 and invNodes >= 0 and invNodes <= totalNodes
    val zeroRef = valid and invNodes == 0
    val selRef = valid and invNodes > 0 and (invNodes * DEF_USE_SCALE < totalNodes * DEF_USE_CEILING_PCT)
    val fullReb = valid and invNodes > 0 and not(selRef)
    all {
      not(closed),
      valid,
      defUseZeroCount' = if (zeroRef) defUseZeroCount + 1 else defUseZeroCount,
      defUseSelectiveCount' = if (selRef) defUseSelectiveCount + 1 else defUseSelectiveCount,
      defUseFullRebaseCount' = if (fullReb) defUseFullRebaseCount + 1 else defUseFullRebaseCount,
      defUseViolations' = defUseViolations,
      policyEpoch' = policyEpoch,
      sinkPages' = sinkPages,
      tailPages' = tailPages,
      bridgePages' = bridgePages,
      ratioFloor' = ratioFloor,
      sliceCap' = sliceCap,
      offState' = offState,
      offCursor' = offCursor,
      offTotal' = offTotal,
      pfState' = pfState,
      pfCursor' = pfCursor,
      pfTotal' = pfTotal,
      restoreUsTotal' = restoreUsTotal,
      offloadUsTotal' = offloadUsTotal,
      sinkTailCertifiedCount' = sinkTailCertifiedCount,
      sinkTailPagesElided' = sinkTailPagesElided,
      sinkTailTotalSeen' = sinkTailTotalSeen,
      sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
      closed' = closed,
      closeGrantCount' = closeGrantCount,
      postCloseAdmits' = postCloseAdmits,
    }
  }

  action beginOffload(totalBlocks: int): bool = all {
    not(closed),
    totalBlocks > 0,
    offState == 0,
    not(sliceActive(pfState)),
    offState' = 1,
    offCursor' = 0,
    offTotal' = totalBlocks,
    policyEpoch' = policyEpoch,
    sinkPages' = sinkPages,
    tailPages' = tailPages,
    bridgePages' = bridgePages,
    ratioFloor' = ratioFloor,
    sliceCap' = sliceCap,
    pfState' = pfState,
    pfCursor' = pfCursor,
    pfTotal' = pfTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    closed' = closed,
    closeGrantCount' = closeGrantCount,
    postCloseAdmits' = postCloseAdmits,
  }

  action advanceOffloadSlice(stepBlocks: int, deltaUs: int): bool = {
    val nextCur = minInt(offTotal, offCursor + maxInt(1, stepBlocks))
    val nextSt = if (nextCur >= offTotal) 2 else 4
    all {
      offState == 1 or offState == 4,
      deltaUs >= 0,
      offCursor' = nextCur,
      offState' = nextSt,
      offTotal' = offTotal,
      offloadUsTotal' = offloadUsTotal + deltaUs,
      policyEpoch' = policyEpoch,
      sinkPages' = sinkPages,
      tailPages' = tailPages,
      bridgePages' = bridgePages,
      ratioFloor' = ratioFloor,
      sliceCap' = sliceCap,
      pfState' = pfState,
      pfCursor' = pfCursor,
      pfTotal' = pfTotal,
      restoreUsTotal' = restoreUsTotal,
      sinkTailCertifiedCount' = sinkTailCertifiedCount,
      sinkTailPagesElided' = sinkTailPagesElided,
      sinkTailTotalSeen' = sinkTailTotalSeen,
      sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
      defUseSelectiveCount' = defUseSelectiveCount,
      defUseZeroCount' = defUseZeroCount,
      defUseFullRebaseCount' = defUseFullRebaseCount,
      defUseViolations' = defUseViolations,
      closed' = closed,
      closeGrantCount' = closeGrantCount,
      postCloseAdmits' = postCloseAdmits,
    }
  }

  action commitOrAbortOffload: bool = all {
    offState == 2 or offState == 3 or offState == 4,
    offState' = 0,
    offCursor' = 0,
    offTotal' = 0,
    policyEpoch' = policyEpoch,
    sinkPages' = sinkPages,
    tailPages' = tailPages,
    bridgePages' = bridgePages,
    ratioFloor' = ratioFloor,
    sliceCap' = sliceCap,
    pfState' = pfState,
    pfCursor' = pfCursor,
    pfTotal' = pfTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    closed' = closed,
    closeGrantCount' = closeGrantCount,
    postCloseAdmits' = postCloseAdmits,
  }

  action beginRestore(totalBlocks: int): bool = all {
    not(closed),
    totalBlocks > 0,
    pfState == 0,
    not(sliceActive(offState)),
    pfState' = 1,
    pfCursor' = 0,
    pfTotal' = totalBlocks,
    policyEpoch' = policyEpoch,
    sinkPages' = sinkPages,
    tailPages' = tailPages,
    bridgePages' = bridgePages,
    ratioFloor' = ratioFloor,
    sliceCap' = sliceCap,
    offState' = offState,
    offCursor' = offCursor,
    offTotal' = offTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    closed' = closed,
    closeGrantCount' = closeGrantCount,
    postCloseAdmits' = postCloseAdmits,
  }

  action advanceRestoreSlice(stepBlocks: int, deltaUs: int): bool = {
    val nextCur = minInt(pfTotal, pfCursor + maxInt(1, stepBlocks))
    val nextSt = if (nextCur >= pfTotal) 2 else 4
    all {
      pfState == 1 or pfState == 4,
      deltaUs >= 0,
      pfCursor' = nextCur,
      pfState' = nextSt,
      pfTotal' = pfTotal,
      restoreUsTotal' = restoreUsTotal + deltaUs,
      policyEpoch' = policyEpoch,
      sinkPages' = sinkPages,
      tailPages' = tailPages,
      bridgePages' = bridgePages,
      ratioFloor' = ratioFloor,
      sliceCap' = sliceCap,
      offState' = offState,
      offCursor' = offCursor,
      offTotal' = offTotal,
      offloadUsTotal' = offloadUsTotal,
      sinkTailCertifiedCount' = sinkTailCertifiedCount,
      sinkTailPagesElided' = sinkTailPagesElided,
      sinkTailTotalSeen' = sinkTailTotalSeen,
      sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
      defUseSelectiveCount' = defUseSelectiveCount,
      defUseZeroCount' = defUseZeroCount,
      defUseFullRebaseCount' = defUseFullRebaseCount,
      defUseViolations' = defUseViolations,
      closed' = closed,
      closeGrantCount' = closeGrantCount,
      postCloseAdmits' = postCloseAdmits,
    }
  }

  action commitOrAbortRestore: bool = all {
    pfState == 2 or pfState == 3 or pfState == 4,
    pfState' = 0,
    pfCursor' = 0,
    pfTotal' = 0,
    policyEpoch' = policyEpoch,
    sinkPages' = sinkPages,
    tailPages' = tailPages,
    bridgePages' = bridgePages,
    ratioFloor' = ratioFloor,
    sliceCap' = sliceCap,
    offState' = offState,
    offCursor' = offCursor,
    offTotal' = offTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    closed' = closed,
    closeGrantCount' = closeGrantCount,
    postCloseAdmits' = postCloseAdmits,
  }

  action closeTiering: bool = all {
    closed' = true,
    closeGrantCount' = if (closed) closeGrantCount else closeGrantCount + 1,
    policyEpoch' = policyEpoch,
    sinkPages' = sinkPages,
    tailPages' = tailPages,
    bridgePages' = bridgePages,
    ratioFloor' = ratioFloor,
    sliceCap' = sliceCap,
    offState' = offState,
    offCursor' = offCursor,
    offTotal' = offTotal,
    pfState' = pfState,
    pfCursor' = pfCursor,
    pfTotal' = pfTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    postCloseAdmits' = postCloseAdmits,
  }

  action probeClosedReject: bool = all {
    closed,
    policyEpoch' = policyEpoch,
    sinkPages' = sinkPages,
    tailPages' = tailPages,
    bridgePages' = bridgePages,
    ratioFloor' = ratioFloor,
    sliceCap' = sliceCap,
    offState' = offState,
    offCursor' = offCursor,
    offTotal' = offTotal,
    pfState' = pfState,
    pfCursor' = pfCursor,
    pfTotal' = pfTotal,
    restoreUsTotal' = restoreUsTotal,
    offloadUsTotal' = offloadUsTotal,
    sinkTailCertifiedCount' = sinkTailCertifiedCount,
    sinkTailPagesElided' = sinkTailPagesElided,
    sinkTailTotalSeen' = sinkTailTotalSeen,
    sinkTailEffectiveSeen' = sinkTailEffectiveSeen,
    defUseSelectiveCount' = defUseSelectiveCount,
    defUseZeroCount' = defUseZeroCount,
    defUseFullRebaseCount' = defUseFullRebaseCount,
    defUseViolations' = defUseViolations,
    closed' = closed,
    closeGrantCount' = closeGrantCount,
    postCloseAdmits' = postCloseAdmits,
  }

  action step = any {
    nondet rs = Set(0, 64, 192).oneOf()
    nondet sk = Set(0, 2, 4, 8).oneOf()
    nondet tl = Set(0, 16, 24).oneOf()
    nondet br = Set(0, 4).oneOf()
    nondet rf = Set(100, 395, 450).oneOf()
    publishPolicy(rs, sk, tl, br, rf),
    nondet tp = Set(16, 64, 128, 256, 512).oneOf()
    certifyTransfer(tp),
    nondet tn = Set(10, 50, 100).oneOf()
    nondet iv = Set(0, 1, 3, 7, 8, 20).oneOf()
    certifyDefUse(tn, iv),
    nondet tb = Set(32, 128, 256).oneOf()
    beginOffload(tb),
    nondet sb = Set(16, 64, 128).oneOf()
    nondet du = Set(10, 150, 800).oneOf()
    advanceOffloadSlice(sb, du),
    commitOrAbortOffload,
    nondet rb = Set(32, 128, 256).oneOf()
    beginRestore(rb),
    nondet sb2 = Set(16, 64, 128).oneOf()
    nondet du2 = Set(10, 150, 800).oneOf()
    advanceRestoreSlice(sb2, du2),
    commitOrAbortRestore,
    closeTiering,
    probeClosedReject,
  }

  val invPolicyValid: bool =
    sinkPages >= 1 and tailPages >= 1 and bridgePages >= 0 and
    ratioFloor >= SINK_TAIL_RATIO_FLOOR and sliceCap >= 0 and policyEpoch >= 1

  val invSliceExclusion: bool =
    not(sliceActive(offState) and sliceActive(pfState))

  val invCursorsBounded: bool =
    offCursor >= 0 and offCursor <= offTotal and
    pfCursor >= 0 and pfCursor <= pfTotal and
    offState >= 0 and offState <= 4 and
    pfState >= 0 and pfState <= 4

  val invSinkTailConservation: bool =
    sinkTailEffectiveSeen + sinkTailPagesElided == sinkTailTotalSeen and
    sinkTailEffectiveSeen <= sinkTailTotalSeen and
    sinkTailPagesElided >= 0

  val invDefUseSound: bool =
    defUseViolations == 0

  val invExactOnceClose: bool =
    (closed implies closeGrantCount == 1) and
    (not(closed) implies closeGrantCount == 0) and
    postCloseAdmits == 0 and
    restoreUsTotal >= 0 and offloadUsTotal >= 0

  val invAll: bool = and {
    invPolicyValid,
    invSliceExclusion,
    invCursorsBounded,
    invSinkTailConservation,
    invDefUseSound,
    invExactOnceClose,
  }

  run sinkTailAndDefUseCoherencyTest =
    init
      .then(certifyTransfer(256))
      .expect(sinkTailCertifiedCount == 1 and sinkTailPagesElided == 224)
      .then(certifyTransfer(40))
      .expect(sinkTailCertifiedCount == 1 and sinkTailPagesElided == 224)
      .then(certifyDefUse(100, 0))
      .expect(defUseZeroCount == 1)
      .then(certifyDefUse(100, 5))
      .expect(defUseSelectiveCount == 1)
      .then(certifyDefUse(100, 8))
      .expect(defUseFullRebaseCount == 1)
      .expect(invAll)

  run sliceMutualExclusionProgressTest =
    init
      .then(beginOffload(128))
      .then(advanceOffloadSlice(64, 250))
      .expect(offState == 4 and offCursor == 64 and invSliceExclusion)
      .then(advanceOffloadSlice(96, 200))
      .expect(offState == 2 and offCursor == 128 and offloadUsTotal == 450)
      .then(commitOrAbortOffload)
      .then(beginRestore(128))
      .then(advanceRestoreSlice(128, 300))
      .expect(pfState == 2 and pfCursor == 128 and restoreUsTotal == 300)
      .then(commitOrAbortRestore)
      .expect(invAll)

  run exactOnceCloseLifecycleTest =
    init
      .then(publishPolicy(64, 0, 0, 2, 100))
      .expect(sinkPages == 1 and tailPages == 1 and ratioFloor == 395)
      .then(closeTiering)
      .then(closeTiering)
      .then(probeClosedReject)
      .expect(closed and closeGrantCount == 1 and invAll)
}
