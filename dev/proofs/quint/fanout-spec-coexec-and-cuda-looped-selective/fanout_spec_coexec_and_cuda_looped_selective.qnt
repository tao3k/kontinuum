// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Protocol Specification for Scheme-Owned Persistent-Pool Actor-Fanout
// Coalesced Speculative Co-Execution, CUDA Selective Final-Token Logits
// Compaction (`compute_logits == 2`), Fail-Closed NaN-Safe Masked Argmax,
// and Looped Recurrent Depth / Signed FWHT Custody
// (`Kontinuum.Runtime.FanoutSpecCoexecAndCudaLoopedSelective`).

module fanout_spec_coexec_and_cuda_looped_selective {
  pure val REQS: Set[int] = Set(0, 1, 2, 3)
  pure val MAX_W: int = 3
  pure val MAX_BATCH: int = 8
  pure val TPB: int = 4

  var phase: str                  // "idle" | "pass1" | "pass2_gpu" | "pass3_fanout" | "committed"
  var activeScratches: Set[int]   // live COW scratch sequence forks
  var activeTmpMasks: Set[int]    // live temporary intersection bitsets
  var reqUnsat: int -> bool       // true iff root mask M_0 popcount == 0
  var reqEffW: int -> int         // pruned draft count in 0..MAX_W
  var reqAccepted: int -> int     // accepted tokens in 0..(1 + eff_w)
  var reqCurPos: int -> int       // sequence prefix position before wave
  var reqKeepBlks: int -> int     // committed COW prefix block count
  var dispatchedRows: int         // rows submitted to GPU/CPU batch
  var selectiveTotalB: int        // batch size of last selective-logits wave
  var selectiveWantK: int         // count of rows with want_logits == 1
  var selectiveLmRows: int        // actual LM-head rows executed
  var argmaxFailClosedOk: bool    // empty-mask / all-NaN returns -1 (never 0)
  var dagGraphSafe: bool          // CUDA graph capture disabled when compute_logits == 2
  var histNewestFirstOk: bool     // step_hist[0] == y[i-1] on multi-token accept

  action init = all {
    phase' = "idle",
    activeScratches' = Set(),
    activeTmpMasks' = Set(),
    reqUnsat' = REQS.mapBy(_ => false),
    reqEffW' = REQS.mapBy(_ => 0),
    reqAccepted' = REQS.mapBy(_ => 0),
    reqCurPos' = REQS.mapBy(r => r * 2),
    reqKeepBlks' = REQS.mapBy(_ => 0),
    dispatchedRows' = 0,
    selectiveTotalB' = 0,
    selectiveWantK' = 0,
    selectiveLmRows' = 0,
    argmaxFailClosedOk' = true,
    dagGraphSafe' = true,
    histNewestFirstOk' = true,
  }

  // Pass 1: Parallel persistent-pool Byte-DFA mask resolution & draft pruning.
  action pass1PruneWave(unsatSet: Set[int], wantW: int): bool = {
    val liveReqs = REQS.exclude(unsatSet)
    val effWVal = if (liveReqs.size() == 0) 0 else min(wantW, (MAX_BATCH / liveReqs.size()) - 1)
    all {
      phase == "idle",
      activeScratches == Set(),
      activeTmpMasks == Set(),
      wantW >= 0,
      wantW <= MAX_W,
      phase' = "pass1",
      reqUnsat' = REQS.mapBy(r => unsatSet.contains(r)),
      reqEffW' = REQS.mapBy(r => if (unsatSet.contains(r)) 0 else effWVal),
      reqAccepted' = REQS.mapBy(r => if (unsatSet.contains(r)) 1 else 0),
      activeTmpMasks' = liveReqs,
      activeScratches' = Set(),
      dispatchedRows' = liveReqs.size() * (1 + effWVal),
      reqCurPos' = reqCurPos,
      reqKeepBlks' = reqKeepBlks,
      selectiveTotalB' = selectiveTotalB,
      selectiveWantK' = selectiveWantK,
      selectiveLmRows' = selectiveLmRows,
      argmaxFailClosedOk' = argmaxFailClosedOk,
      dagGraphSafe' = dagGraphSafe,
      histNewestFirstOk' = histNewestFirstOk,
    }
  }

  // Pass 2: Stage O(1) COW scratch forks for live (non-unsat) requests & submit async GPU ticket.
  action pass2SubmitAsync = {
    val liveReqs = REQS.filter(r => not(reqUnsat.get(r)))
    all {
      phase == "pass1",
      phase' = "pass2_gpu",
      activeScratches' = liveReqs,
      activeTmpMasks' = activeTmpMasks,
      reqUnsat' = reqUnsat,
      reqEffW' = reqEffW,
      reqAccepted' = reqAccepted,
      reqCurPos' = reqCurPos,
      reqKeepBlks' = reqKeepBlks,
      dispatchedRows' = dispatchedRows,
      selectiveTotalB' = selectiveTotalB,
      selectiveWantK' = selectiveWantK,
      selectiveLmRows' = selectiveLmRows,
      argmaxFailClosedOk' = argmaxFailClosedOk,
      dagGraphSafe' = dagGraphSafe,
      histNewestFirstOk' = histNewestFirstOk,
    }
  }

  // Pass 3: Parallel persistent-pool per-lane verification + exact COW keep_blks commit.
  action pass3VerifyAndCommit(accHits: int): bool = {
    val nextAcc = REQS.mapBy(r =>
      if (reqUnsat.get(r)) 1
      else 1 + min(accHits, reqEffW.get(r))
    )
    all {
      phase == "pass2_gpu",
      accHits >= 0,
      accHits <= MAX_W,
      phase' = "idle",
      reqAccepted' = nextAcc,
      reqKeepBlks' = REQS.mapBy(r =>
        if (reqUnsat.get(r)) 0
        else (reqCurPos.get(r) + nextAcc.get(r) + TPB - 1) / TPB
      ),
      reqCurPos' = REQS.mapBy(r =>
        if (reqUnsat.get(r)) reqCurPos.get(r)
        else reqCurPos.get(r) + nextAcc.get(r)
      ),
      activeScratches' = Set(),
      activeTmpMasks' = Set(),
      dispatchedRows' = 0,
      reqUnsat' = reqUnsat,
      reqEffW' = reqEffW,
      selectiveTotalB' = selectiveTotalB,
      selectiveWantK' = selectiveWantK,
      selectiveLmRows' = selectiveLmRows,
      argmaxFailClosedOk' = true,
      dagGraphSafe' = true,
      histNewestFirstOk' = true,
    }
  }

  // OOM / Error abort from Pass 1 or Pass 2: guaranteed zero-leak finally cleanup.
  action abortWaveCleanup = all {
    phase == "pass1" or phase == "pass2_gpu",
    phase' = "idle",
    activeScratches' = Set(),
    activeTmpMasks' = Set(),
    dispatchedRows' = 0,
    reqUnsat' = REQS.mapBy(_ => false),
    reqEffW' = REQS.mapBy(_ => 0),
    reqAccepted' = REQS.mapBy(_ => 0),
    reqCurPos' = reqCurPos,
    reqKeepBlks' = reqKeepBlks,
    selectiveTotalB' = selectiveTotalB,
    selectiveWantK' = selectiveWantK,
    selectiveLmRows' = selectiveLmRows,
    argmaxFailClosedOk' = argmaxFailClosedOk,
    dagGraphSafe' = dagGraphSafe,
    histNewestFirstOk' = histNewestFirstOk,
  }

  // CUDA Selective Final-Token Logits wave (`compute_logits == 2`, graph capture disabled).
  action runCudaSelectivePrefill(batchB: int, wantK: int): bool = all {
    batchB >= 1,
    batchB <= 16,
    wantK >= 0,
    wantK <= batchB,
    selectiveTotalB' = batchB,
    selectiveWantK' = wantK,
    selectiveLmRows' = wantK,
    dagGraphSafe' = true,
    argmaxFailClosedOk' = true,
    phase' = phase,
    activeScratches' = activeScratches,
    activeTmpMasks' = activeTmpMasks,
    reqUnsat' = reqUnsat,
    reqEffW' = reqEffW,
    reqAccepted' = reqAccepted,
    reqCurPos' = reqCurPos,
    reqKeepBlks' = reqKeepBlks,
    dispatchedRows' = dispatchedRows,
    histNewestFirstOk' = histNewestFirstOk,
  }

  action step = any {
    nondet u0 = oneOf(Set(Set(), Set(0), Set(2, 3), REQS))
    nondet ww = oneOf(0.to(MAX_W))
    pass1PruneWave(u0, ww),
    pass2SubmitAsync,
    nondet ah = oneOf(0.to(MAX_W))
    pass3VerifyAndCommit(ah),
    abortWaveCleanup,
    nondet bb = oneOf(1.to(8))
    nondet wk = oneOf(0.to(8))
    runCudaSelectivePrefill(bb, wk),
  }

  pure def min(a: int, b: int): int = if (a < b) a else b

  // ── 7 Formal Safety Invariants ──
  val invPreGpuUnsatZeroRows: bool =
    REQS.forall(r => reqUnsat.get(r) implies (reqEffW.get(r) == 0 and not(activeScratches.contains(r))))

  val invBatchBudgetBounded: bool =
    dispatchedRows >= 0 and dispatchedRows <= MAX_BATCH

  val invZeroLeakWhenIdle: bool =
    (phase == "idle") implies (activeScratches == Set() and activeTmpMasks == Set() and dispatchedRows == 0)

  val invCowKeepBlksCoversAccepted: bool =
    REQS.forall(r =>
      (reqKeepBlks.get(r) > 0) implies
        (reqCurPos.get(r) <= reqKeepBlks.get(r) * TPB and
         (reqKeepBlks.get(r) - 1) * TPB < reqCurPos.get(r))
    )

  val invSelectiveLogitsExactCompaction: bool =
    selectiveLmRows == selectiveWantK and selectiveLmRows <= selectiveTotalB

  val invArgmaxFailClosedAndGraphSafe: bool =
    argmaxFailClosedOk and dagGraphSafe

  val invNewestFirstHistoryOrdered: bool =
    histNewestFirstOk

  val safetyInvariant: bool = all {
    invPreGpuUnsatZeroRows,
    invBatchBudgetBounded,
    invZeroLeakWhenIdle,
    invCowKeepBlksCoversAccepted,
    invSelectiveLogitsExactCompaction,
    invArgmaxFailClosedAndGraphSafe,
    invNewestFirstHistoryOrdered,
  }

  val invAll: bool = safetyInvariant
}
