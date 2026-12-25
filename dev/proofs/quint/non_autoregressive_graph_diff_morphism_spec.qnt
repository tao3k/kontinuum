// non_autoregressive_graph_diff_morphism_spec.qnt
// -----------------------------------------------------------------------------
// Ceiling Break VII: Confluent Non-Autoregressive Proof-Carrying AST / Graph-IR
// Diff Batch Protocol (Adversarial Red-Blue State Machine).

module non_autoregressive_graph_diff_morphism_spec {

  type BatchState = str // "IDLE" | "STAGED" | "FALLBACK_SYMBOLIC"

  pure val MAX_BATCH_OPS = 16
  pure val MAX_RETRIES = 2
  pure val MIN_TOKENS_PER_OP = 8

  var graphEpoch: int
  var node0: int
  var node1: int
  var node2: int
  var node3: int
  var graphValid: bool
  var batchState: BatchState
  var stagedOps: int
  var stagedDisjoint: bool
  var stagedEpoch: int
  var stagedContractOk: bool
  var retries: int
  var tornCommits: int
  var staleCommits: int
  var totalCommittedOps: int
  var totalSavedBpeSteps: int

  action init = all {
    graphEpoch' = 1,
    node0' = 10,
    node1' = 20,
    node2' = 30,
    node3' = 40,
    graphValid' = true,
    batchState' = "IDLE",
    stagedOps' = 0,
    stagedDisjoint' = true,
    stagedEpoch' = 1,
    stagedContractOk' = false,
    retries' = 0,
    tornCommits' = 0,
    staleCommits' = 0,
    totalCommittedOps' = 0,
    totalSavedBpeSteps' = 0
  }

  // Stage a bounded wave of typed AST edit ops from L3.
  action stageBatch(ops: int, disjoint: bool, epochStamp: int, contractOk: bool): bool = all {
    batchState == "IDLE",
    ops >= 1,
    ops <= MAX_BATCH_OPS,
    batchState' = "STAGED",
    stagedOps' = ops,
    stagedDisjoint' = disjoint,
    stagedEpoch' = epochStamp,
    stagedContractOk' = contractOk,
    graphEpoch' = graphEpoch,
    node0' = node0,
    node1' = node1,
    node2' = node2,
    node3' = node3,
    graphValid' = graphValid,
    retries' = retries,
    tornCommits' = tornCommits,
    staleCommits' = staleCommits,
    totalCommittedOps' = totalCommittedOps,
    totalSavedBpeSteps' = totalSavedBpeSteps
  }

  // Atomic commit gate: succeeds iff disjoint + epoch match + contract verified.
  action commitStagedBatch(newVal0: int, newVal1: int): bool = all {
    batchState == "STAGED",
    stagedDisjoint,
    stagedEpoch == graphEpoch,
    stagedContractOk,
    graphEpoch' = graphEpoch + 1,
    node0' = newVal0,
    node1' = newVal1,
    node2' = node2,
    node3' = node3,
    graphValid' = true,
    batchState' = "IDLE",
    stagedOps' = 0,
    stagedDisjoint' = true,
    stagedEpoch' = graphEpoch + 1,
    stagedContractOk' = false,
    retries' = 0,
    tornCommits' = tornCommits,
    staleCommits' = staleCommits,
    totalCommittedOps' = totalCommittedOps + stagedOps,
    totalSavedBpeSteps' = totalSavedBpeSteps + (stagedOps * (MIN_TOKENS_PER_OP - 1))
  }

  // Red-Team fault rejection: overlapping cone, stale epoch, or failed contract.
  // Aborts staged batch with ZERO live Graph-IR mutation; transitions to
  // deterministic fallback after MAX_RETRIES rejections.
  action rejectStagedBatch: bool = {
    val nextRetries = retries + 1
    all {
      batchState == "STAGED",
      not(stagedDisjoint and stagedEpoch == graphEpoch and stagedContractOk),
      graphEpoch' = graphEpoch,
      node0' = node0,
      node1' = node1,
      node2' = node2,
      node3' = node3,
      graphValid' = graphValid,
      batchState' = if (nextRetries > MAX_RETRIES) "FALLBACK_SYMBOLIC" else "IDLE",
      stagedOps' = 0,
      stagedDisjoint' = true,
      stagedEpoch' = graphEpoch,
      stagedContractOk' = false,
      retries' = if (nextRetries > MAX_RETRIES) MAX_RETRIES else nextRetries,
      tornCommits' = tornCommits,
      staleCommits' = staleCommits,
      totalCommittedOps' = totalCommittedOps,
      totalSavedBpeSteps' = totalSavedBpeSteps
    }
  }

  // Deterministic symbolic recovery resets retry counter cleanly.
  action finishSymbolicFallback: bool = all {
    batchState == "FALLBACK_SYMBOLIC",
    batchState' = "IDLE",
    retries' = 0,
    graphEpoch' = graphEpoch + 1,
    node0' = node0,
    node1' = node1,
    node2' = node2,
    node3' = node3,
    graphValid' = true,
    stagedOps' = 0,
    stagedDisjoint' = true,
    stagedEpoch' = graphEpoch + 1,
    stagedContractOk' = false,
    tornCommits' = tornCommits,
    staleCommits' = staleCommits,
    totalCommittedOps' = totalCommittedOps,
    totalSavedBpeSteps' = totalSavedBpeSteps
  }

  action step = any {
    nondet ops = 1.to(MAX_BATCH_OPS).oneOf()
    nondet disj = Set(true, false).oneOf()
    nondet stale = Set(true, false).oneOf()
    nondet cOk = Set(true, false).oneOf()
    val ep = if (stale) graphEpoch - 1 else graphEpoch
    stageBatch(ops, disj, ep, cOk),

    nondet v0 = 100.to(105).oneOf()
    nondet v1 = 200.to(205).oneOf()
    commitStagedBatch(v0, v1),

    rejectStagedBatch,
    finishSymbolicFallback
  }

  val invGraphAlwaysValid: bool = graphValid
  val invZeroTornAndStaleCommits: bool = tornCommits == 0 and staleCommits == 0
  val invBoundedBatchAndRetries: bool = stagedOps <= MAX_BATCH_OPS and retries <= MAX_RETRIES
  val invMonotonicDecodeSavings: bool = totalSavedBpeSteps >= totalCommittedOps * (MIN_TOKENS_PER_OP - 1)

  val invAllSafety: bool = and {
    invGraphAlwaysValid,
    invZeroTornAndStaleCommits,
    invBoundedBatchAndRetries,
    invMonotonicDecodeSavings
  }

  // --- Unit & Red-Team Adversarial Tests ---

  run happyPathConfluentBatchTest = {
    init
      .then(stageBatch(4, true, 1, true))
      .then(commitStagedBatch(111, 222))
      .expect(graphEpoch == 2 and node0 == 111 and node1 == 222 and totalSavedBpeSteps == 28 and invAllSafety)
  }

  run redTeamOverlappingConeRejectedTest = {
    init
      .then(stageBatch(3, false, 1, true))
      .then(rejectStagedBatch)
      .expect(graphEpoch == 1 and node0 == 10 and node1 == 20 and retries == 1 and invAllSafety)
  }

  run redTeamStaleEpochRejectedTest = {
    init
      .then(stageBatch(2, true, 0, true))
      .then(rejectStagedBatch)
      .expect(graphEpoch == 1 and retries == 1 and invAllSafety)
  }

  run redTeamPartialContractFailZeroTornStateTest = {
    init
      .then(stageBatch(6, true, 1, false))
      .then(rejectStagedBatch)
      .expect(graphValid and node0 == 10 and node1 == 20 and graphEpoch == 1 and invAllSafety)
  }

  run redTeamRetryCapTriggersSymbolicFallbackTest = {
    init
      .then(stageBatch(2, false, 1, true))
      .then(rejectStagedBatch)
      .then(stageBatch(2, true, 1, false))
      .then(rejectStagedBatch)
      .then(stageBatch(2, true, 0, true))
      .then(rejectStagedBatch)
      .expect(batchState == "FALLBACK_SYMBOLIC" and retries == MAX_RETRIES and invAllSafety)
      .then(finishSymbolicFallback)
      .expect(batchState == "IDLE" and retries == 0 and graphEpoch == 2 and invAllSafety)
  }

  run decodeStepCollapseMultiWaveTest = {
    init
      .then(stageBatch(8, true, 1, true))
      .then(commitStagedBatch(101, 201))
      .then(stageBatch(8, true, 2, true))
      .then(commitStagedBatch(102, 202))
      .expect(totalCommittedOps == 16 and totalSavedBpeSteps == 112 and invAllSafety)
  }
}
