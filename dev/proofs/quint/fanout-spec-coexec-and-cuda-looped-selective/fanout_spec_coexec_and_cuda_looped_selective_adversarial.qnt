// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Verification Suite (6 Negative Mutants + 1 Positive Check)
// for `fanout_spec_coexec_and_cuda_looped_selective.qnt`.

module fanout_spec_coexec_and_cuda_looped_selective_adversarial {
  import fanout_spec_coexec_and_cuda_looped_selective.* from "./fanout_spec_coexec_and_cuda_looped_selective"

  // Positive sanity: valid multi-pass speculative wave + selective prefill preserves invAll.
  run validLifecycleTest =
    init
      .then(pass1PruneWave(Set(3), 2))
      .expect(invAll)
      .then(pass2SubmitAsync)
      .expect(invAll)
      .then(pass3VerifyAndCommit(2))
      .expect(invAll)
      .then(runCudaSelectivePrefill(8, 2))
      .expect(invAll)

  // Mutant 1: Dispatching a scratch fork for an UNSAT request violates invPreGpuUnsatZeroRows.
  run mutantUnsatDispatchedTest =
    init
      .then(pass1PruneWave(Set(3), 2))
      .then(all {
        phase' = "pass2_gpu",
        activeScratches' = REQS, // BUG: includes unsat request 3
        activeTmpMasks' = activeTmpMasks,
        reqUnsat' = reqUnsat, reqEffW' = reqEffW, reqAccepted' = reqAccepted,
        reqCurPos' = reqCurPos, reqKeepBlks' = reqKeepBlks,
        dispatchedRows' = dispatchedRows,
        selectiveTotalB' = selectiveTotalB, selectiveWantK' = selectiveWantK,
        selectiveLmRows' = selectiveLmRows,
        argmaxFailClosedOk' = argmaxFailClosedOk, dagGraphSafe' = dagGraphSafe,
        histNewestFirstOk' = histNewestFirstOk,
      })
      .expect(not(invPreGpuUnsatZeroRows))

  // Mutant 2: Leaking a COW scratch fork on OOM abort violates invZeroLeakWhenIdle.
  run mutantLeakScratchOnAbortTest =
    init
      .then(pass1PruneWave(Set(), 1))
      .then(pass2SubmitAsync)
      .then(all {
        phase' = "idle",
        activeScratches' = Set(0), // BUG: leaked scratch 0 on OOM
        activeTmpMasks' = Set(),
        dispatchedRows' = 0,
        reqUnsat' = reqUnsat, reqEffW' = reqEffW, reqAccepted' = reqAccepted,
        reqCurPos' = reqCurPos, reqKeepBlks' = reqKeepBlks,
        selectiveTotalB' = selectiveTotalB, selectiveWantK' = selectiveWantK,
        selectiveLmRows' = selectiveLmRows,
        argmaxFailClosedOk' = argmaxFailClosedOk, dagGraphSafe' = dagGraphSafe,
        histNewestFirstOk' = histNewestFirstOk,
      })
      .expect(not(invZeroLeakWhenIdle))

  // Mutant 3: Truncating COW keep_blks via floor division violates invCowKeepBlksCoversAccepted.
  run mutantTruncKeepBlksTest =
    init
      .then(all {
        phase' = "idle",
        reqCurPos' = REQS.mapBy(_ => 5),
        reqKeepBlks' = REQS.mapBy(_ => 1), // BUG: 5 > 1 * TPB(4)
        activeScratches' = Set(), activeTmpMasks' = Set(), dispatchedRows' = 0,
        reqUnsat' = reqUnsat, reqEffW' = reqEffW, reqAccepted' = reqAccepted,
        selectiveTotalB' = selectiveTotalB, selectiveWantK' = selectiveWantK,
        selectiveLmRows' = selectiveLmRows,
        argmaxFailClosedOk' = argmaxFailClosedOk, dagGraphSafe' = dagGraphSafe,
        histNewestFirstOk' = histNewestFirstOk,
      })
      .expect(not(invCowKeepBlksCoversAccepted))

  // Mutant 4: Running LM-head on all B rows during compute_logits==2 violates invSelectiveLogitsExactCompaction.
  run mutantDenseSelectiveLmHeadTest =
    init
      .then(all {
        selectiveTotalB' = 8,
        selectiveWantK' = 2,
        selectiveLmRows' = 8, // BUG: ran all B=8 rows instead of K=2
        phase' = phase, activeScratches' = activeScratches, activeTmpMasks' = activeTmpMasks,
        reqUnsat' = reqUnsat, reqEffW' = reqEffW, reqAccepted' = reqAccepted,
        reqCurPos' = reqCurPos, reqKeepBlks' = reqKeepBlks, dispatchedRows' = dispatchedRows,
        argmaxFailClosedOk' = argmaxFailClosedOk, dagGraphSafe' = dagGraphSafe,
        histNewestFirstOk' = histNewestFirstOk,
      })
      .expect(not(invSelectiveLogitsExactCompaction))

  // Mutant 5: Empty-mask argmax returning banned token 0 violates invArgmaxFailClosedAndGraphSafe.
  run mutantEmptyMaskReturnsZeroTest =
    init
      .then(all {
        argmaxFailClosedOk' = false,
        phase' = phase, activeScratches' = activeScratches, activeTmpMasks' = activeTmpMasks,
        reqUnsat' = reqUnsat, reqEffW' = reqEffW, reqAccepted' = reqAccepted,
        reqCurPos' = reqCurPos, reqKeepBlks' = reqKeepBlks, dispatchedRows' = dispatchedRows,
        selectiveTotalB' = selectiveTotalB, selectiveWantK' = selectiveWantK,
        selectiveLmRows' = selectiveLmRows, dagGraphSafe' = dagGraphSafe,
        histNewestFirstOk' = histNewestFirstOk,
      })
      .expect(not(invArgmaxFailClosedAndGraphSafe))

  // Mutant 6: Stale oldest-first penalty history order violates invNewestFirstHistoryOrdered.
  run mutantStaleHistOrderTest =
    init
      .then(all {
        histNewestFirstOk' = false,
        phase' = phase, activeScratches' = activeScratches, activeTmpMasks' = activeTmpMasks,
        reqUnsat' = reqUnsat, reqEffW' = reqEffW, reqAccepted' = reqAccepted,
        reqCurPos' = reqCurPos, reqKeepBlks' = reqKeepBlks, dispatchedRows' = dispatchedRows,
        selectiveTotalB' = selectiveTotalB, selectiveWantK' = selectiveWantK,
        selectiveLmRows' = selectiveLmRows,
        argmaxFailClosedOk' = argmaxFailClosedOk, dagGraphSafe' = dagGraphSafe,
      })
      .expect(not(invNewestFirstHistoryOrdered))
}
