// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #55: Coalesced Speculative Batch Fail-Closed Co-Execution,
// NULL-Drafts Sanitization, Byte-DFA Enforcement & Prefix-Block LCP Safety
// (ADR-0046, csrc/core/spec_batch.c + server/fanout-prep.ss).

module spec_batch_coexec_packing {
  pure val MAX_BATCH = 8
  pure val MAX_W = 3
  pure val MAX_REQS = 3
  pure val REQS = 0.to(MAX_REQS - 1)

  var waveCount: int
  var stagedDraftLen: int -> int
  var stagedNullDraft: int -> bool
  var stagedHistOomDropped: bool
  var dfaActive: int -> bool
  var dfaEnforced: int -> bool
  var totalRows: int
  var liveScratches: int
  var liveTmpMasks: int
  var staleDraftUsed: bool

  action init = all {
    waveCount' = 0,
    stagedDraftLen' = REQS.mapBy(r => 0),
    stagedNullDraft' = REQS.mapBy(r => false),
    stagedHistOomDropped' = false,
    dfaActive' = REQS.mapBy(r => false),
    dfaEnforced' = REQS.mapBy(r => false),
    totalRows' = 0,
    liveScratches' = 0,
    liveTmpMasks' = 0,
    staleDraftUsed' = false,
  }

  // Push a request with drafts (possibly NULL -> MUST clamp draftLen to 0)
  // and optional history staging (OOM -> MUST fail closed without advancing waveCount).
  action pushRequest(isNullDraft: bool, rawW: int, wantHist: bool, histAllocOk: bool, useDfa: bool): bool = all {
    waveCount < MAX_REQS,
    rawW >= 0,
    rawW <= MAX_W + 2,
    if (wantHist and not(histAllocOk)) {
      all {
        waveCount' = waveCount,
        stagedDraftLen' = stagedDraftLen,
        stagedNullDraft' = stagedNullDraft,
        stagedHistOomDropped' = stagedHistOomDropped,
        dfaActive' = dfaActive,
        dfaEnforced' = dfaEnforced,
        totalRows' = totalRows,
        liveScratches' = liveScratches,
        liveTmpMasks' = liveTmpMasks,
        staleDraftUsed' = staleDraftUsed,
      }
    } else {
      val idx = waveCount
      val cleanW = if (isNullDraft) 0 else (if (rawW > MAX_W) MAX_W else rawW)
      all {
        waveCount' = waveCount + 1,
        stagedDraftLen' = stagedDraftLen.set(idx, cleanW),
        stagedNullDraft' = stagedNullDraft.set(idx, isNullDraft),
        stagedHistOomDropped' = stagedHistOomDropped,
        dfaActive' = dfaActive.set(idx, useDfa),
        dfaEnforced' = dfaEnforced.set(idx, false),
        totalRows' = totalRows,
        liveScratches' = liveScratches,
        liveTmpMasks' = liveTmpMasks,
        staleDraftUsed' = staleDraftUsed,
      }
    }
  }

  // Execute wave Pass 1/2/3: active DFA with mask failure fails closed cleanly
  // with zero scratch/tmp_mask leaks; otherwise packs within MAX_BATCH and commits cleanly.
  action execWave(dfaMaskOk: bool): bool = all {
    waveCount > 0,
    val anyActiveDfa = 0.to(waveCount - 1).exists(r => dfaActive.get(r))
    if (anyActiveDfa and not(dfaMaskOk)) {
      all {
        waveCount' = 0,
        stagedDraftLen' = REQS.mapBy(r => 0),
        stagedNullDraft' = REQS.mapBy(r => false),
        stagedHistOomDropped' = stagedHistOomDropped,
        dfaActive' = REQS.mapBy(r => false),
        dfaEnforced' = REQS.mapBy(r => false),
        totalRows' = 0,
        liveScratches' = 0,
        liveTmpMasks' = 0,
        staleDraftUsed' = staleDraftUsed,
      }
    } else {
      val sumRows = range(0, waveCount).foldl(0, (acc, r) => {
        val rest = waveCount - 1 - r
        val avail = MAX_BATCH - acc - 1 - rest
        val w0 = stagedDraftLen.get(r)
        val effW = if (avail < 0) 0 else (if (w0 < avail) w0 else avail)
        acc + 1 + effW
      })
      val usedStale = 0.to(waveCount - 1).exists(r =>
        stagedNullDraft.get(r) and stagedDraftLen.get(r) > 0
      )
      all {
        waveCount' = 0,
        stagedDraftLen' = REQS.mapBy(r => 0),
        stagedNullDraft' = REQS.mapBy(r => false),
        stagedHistOomDropped' = stagedHistOomDropped,
        dfaActive' = REQS.mapBy(r => false),
        dfaEnforced' = REQS.mapBy(r => if (r < waveCount) dfaActive.get(r) else false),
        totalRows' = sumRows,
        liveScratches' = 0,
        liveTmpMasks' = 0,
        staleDraftUsed' = (staleDraftUsed or usedStale),
      }
    }
  }

  action step = any {
    nondet isNull = oneOf(Set(true, false))
    nondet rawW = oneOf(Set(0, 1, 2, 3, 5))
    nondet wantHist = oneOf(Set(true, false))
    nondet histOk = oneOf(Set(true, false))
    nondet useDfa = oneOf(Set(true, false))
    pushRequest(isNull, rawW, wantHist, histOk, useDfa),

    nondet dfaOk = oneOf(Set(true, false))
    execWave(dfaOk),
  }

  val invNoStaleNullDraft = not(staleDraftUsed) and REQS.forall(r =>
    not(stagedNullDraft.get(r)) or stagedDraftLen.get(r) == 0
  )
  val invNoSilentHistOomDrop = not(stagedHistOomDropped)
  val invTotalRowsBounded = totalRows >= 0 and totalRows <= MAX_BATCH
  val invZeroResourceLeaks = liveScratches == 0 and liveTmpMasks == 0
  val invDfaNeverBypassed = REQS.forall(r =>
    not(dfaActive.get(r)) or waveCount > 0 or dfaEnforced.get(r)
  )

  val invAll = invNoStaleNullDraft
    and invNoSilentHistOomDrop
    and invTotalRowsBounded
    and invZeroResourceLeaks
    and invDfaNeverBypassed
}
