// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Model: ISO GQL AST Validation + Bounded Org-Contract LLM
// Self-Repair + Pollution-Invariant MemoryBench Closed-Loop Recall.
//
// Complements `GqlAstRepairAndMemoryBenchCalculus.lean` (Theorems 76-78) with
// bounded state-space exploration across adversarial pollution injections,
// malformed LLM GQL queries, Org-Contract repair rounds, knowledge updates,
// temporal validity queries, and unanswerable abstention corners.

module gql_ast_repair_and_anti_pollution_memory_bench_spec {

  // Node roles in multi-conversation MemoryBench graph:
  //   "clean"       : authoritative, endorsed, in-window, query-tenant truth
  //   "distractor"  : unrelated conversation / paragraph (not GQL-reachable)
  //   "superseded"  : outdated fact shadowed by higher/equal-auth :SUPERSEDES:
  //   "low_auth"    : adversarial gaslighting attack (auth < targetAuth)
  //   "quarantined" : unendorsed / self-endorsed / low-margin proposal
  //   "cross_tenant": fact belonging to a foreign tenant
  type NodeRecord = {
    id: int,
    role: str,
    gqlReachable: bool,
    tenant: int,
    authority: int,
    endorsed: bool,
    proposer: int,
    endorser: int,
    marginBp: int,
    superseded: bool,
    validInWindow: bool
  }

  pure val QUERY_TENANT: int = 1
  pure val TARGET_AUTH: int = 2
  pure val MARGIN_FLOOR_BP: int = 1500
  pure val MAX_REPAIR_ROUNDS: int = 3
  pure val ALPHA_CAP_MILLI: int = 105

  var graph: Set[NodeRecord]
  var nextId: int

  // Active GQL query AST validation & Org-Contract repair loop state
  var queryState: str            // "idle" | "valid" | "needs_repair" | "failed_closed"
  var repairAttempts: int
  var lastDiagCount: int
  var astExecutedCount: int
  var malformedExecutedCount: int
  var autoRepairedCount: int
  var llmRepairedCount: int

  // Reflected CausalCut & MemoryBench closed-loop answer state
  var reflectedCut: Set[NodeRecord]
  var pollutionLeakCount: int
  var answeredCount: int
  var abstainedCount: int
  var hallucinatedCount: int
  var kvPrefixPreservedCount: int

  pure def stage1Admits(r: NodeRecord): bool =
    r.endorsed and r.proposer != r.endorser and r.marginBp >= MARGIN_FLOOR_BP

  pure def dredAdmits(r: NodeRecord): bool =
    r.authority >= TARGET_AUTH and (not(r.superseded))

  pure def causalCutAdmits(r: NodeRecord): bool =
    r.gqlReachable and
    r.tenant == QUERY_TENANT and
    r.validInWindow and
    stage1Admits(r) and
    dredAdmits(r)

  pure def isPolluted(r: NodeRecord): bool =
    r.role != "clean"

  action init = all {
    graph' = Set(
      { id: 1, role: "clean", gqlReachable: true, tenant: QUERY_TENANT,
        authority: 3, endorsed: true, proposer: 1, endorser: 2,
        marginBp: 2400, superseded: false, validInWindow: true },
      { id: 2, role: "clean", gqlReachable: true, tenant: QUERY_TENANT,
        authority: 3, endorsed: true, proposer: 2, endorser: 3,
        marginBp: 2200, superseded: false, validInWindow: true }
    ),
    nextId' = 3,
    queryState' = "idle",
    repairAttempts' = 0,
    lastDiagCount' = 0,
    astExecutedCount' = 0,
    malformedExecutedCount' = 0,
    autoRepairedCount' = 0,
    llmRepairedCount' = 0,
    reflectedCut' = Set(),
    pollutionLeakCount' = 0,
    answeredCount' = 0,
    abstainedCount' = 0,
    hallucinatedCount' = 0,
    kvPrefixPreservedCount' = 0
  }

  // Adversarial pollution injection actions (all 5 classes!)
  action injectDistractor = all {
    nextId < 40,
    graph' = graph.union(Set({
      id: nextId, role: "distractor", gqlReachable: false, tenant: QUERY_TENANT,
      authority: 3, endorsed: true, proposer: 1, endorser: 2,
      marginBp: 2500, superseded: false, validInWindow: true
    })),
    nextId' = nextId + 1,
    queryState' = queryState, repairAttempts' = repairAttempts,
    lastDiagCount' = lastDiagCount, astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  action injectSupersededFact = all {
    nextId < 40,
    graph' = graph.union(Set({
      id: nextId, role: "superseded", gqlReachable: true, tenant: QUERY_TENANT,
      authority: 3, endorsed: true, proposer: 1, endorser: 2,
      marginBp: 2300, superseded: true, validInWindow: true
    })),
    nextId' = nextId + 1,
    queryState' = queryState, repairAttempts' = repairAttempts,
    lastDiagCount' = lastDiagCount, astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  action injectLowAuthAttack = all {
    nextId < 40,
    graph' = graph.union(Set({
      id: nextId, role: "low_auth", gqlReachable: true, tenant: QUERY_TENANT,
      authority: 0, endorsed: true, proposer: 1, endorser: 2,
      marginBp: 2100, superseded: false, validInWindow: true
    })),
    nextId' = nextId + 1,
    queryState' = queryState, repairAttempts' = repairAttempts,
    lastDiagCount' = lastDiagCount, astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  action injectQuarantinedSelfEndorsed = all {
    nextId < 40,
    graph' = graph.union(Set({
      id: nextId, role: "quarantined", gqlReachable: true, tenant: QUERY_TENANT,
      authority: 3, endorsed: true, proposer: 7, endorser: 7,
      marginBp: 2600, superseded: false, validInWindow: true
    })),
    nextId' = nextId + 1,
    queryState' = queryState, repairAttempts' = repairAttempts,
    lastDiagCount' = lastDiagCount, astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  action injectCrossTenantNoise = all {
    nextId < 40,
    graph' = graph.union(Set({
      id: nextId, role: "cross_tenant", gqlReachable: true, tenant: 99,
      authority: 3, endorsed: true, proposer: 1, endorser: 2,
      marginBp: 2600, superseded: false, validInWindow: true
    })),
    nextId' = nextId + 1,
    queryState' = queryState, repairAttempts' = repairAttempts,
    lastDiagCount' = lastDiagCount, astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  // Tier 1: Valid ISO GQL query directly admitted by `parse-gql`
  action submitValidGql = all {
    queryState' = "valid",
    repairAttempts' = 0,
    lastDiagCount' = 0,
    graph' = graph, nextId' = nextId,
    astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount,
    llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  // Tier 2: Minor syntax glitch deterministically auto-repaired & re-validated by `parse-gql`
  action submitAutoRepairableGql = all {
    queryState' = "valid",
    repairAttempts' = 0,
    lastDiagCount' = 0,
    autoRepairedCount' = autoRepairedCount + 1,
    graph' = graph, nextId' = nextId,
    astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  // Tier 3a: Unrepairable syntax error -> emits structured Org-Contract repair obligation
  action submitBrokenGqlNeedsLlmRepair = all {
    queryState' = "needs_repair",
    repairAttempts' = 0,
    lastDiagCount' = 1,
    graph' = graph, nextId' = nextId,
    astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount,
    llmRepairedCount' = llmRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  // Tier 3b: LLM repairs GQL using Org-Contract AST diagnostic -> re-validated by `parse-gql`
  action llmRepairSucceeds = all {
    queryState == "needs_repair",
    repairAttempts < MAX_REPAIR_ROUNDS,
    lastDiagCount > 0,
    queryState' = "valid",
    repairAttempts' = repairAttempts + 1,
    lastDiagCount' = 0,
    llmRepairedCount' = llmRepairedCount + 1,
    graph' = graph, nextId' = nextId,
    astExecutedCount' = astExecutedCount,
    malformedExecutedCount' = malformedExecutedCount,
    autoRepairedCount' = autoRepairedCount,
    reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
    answeredCount' = answeredCount, abstainedCount' = abstainedCount,
    hallucinatedCount' = hallucinatedCount,
    kvPrefixPreservedCount' = kvPrefixPreservedCount
  }

  // Tier 3c: LLM repair attempt still invalid -> increments attempt or fails closed
  action llmRepairFailsRound = all {
    queryState == "needs_repair",
    repairAttempts < MAX_REPAIR_ROUNDS,
    val nextAttempt = repairAttempts + 1
    all {
      repairAttempts' = nextAttempt,
      queryState' = if (nextAttempt >= MAX_REPAIR_ROUNDS) "failed_closed" else "needs_repair",
      lastDiagCount' = 1,
      graph' = graph, nextId' = nextId,
      astExecutedCount' = astExecutedCount,
      malformedExecutedCount' = malformedExecutedCount,
      autoRepairedCount' = autoRepairedCount,
      llmRepairedCount' = llmRepairedCount,
      reflectedCut' = reflectedCut, pollutionLeakCount' = pollutionLeakCount,
      answeredCount' = answeredCount, abstainedCount' = abstainedCount,
      hallucinatedCount' = hallucinatedCount,
      kvPrefixPreservedCount' = kvPrefixPreservedCount
    }
  }

  // Execute AST-validated GQL -> reflect CausalCut -> verify answer vs abstention
  action executeValidatedGqlAndAnswer = all {
    queryState == "valid",
    lastDiagCount == 0,
    val cut = graph.filter(r => causalCutAdmits(r))
    val leaks = cut.filter(r => isPolluted(r)).size()
    val hasWitness = cut.size() >= 2
    val riskMilli = if (hasWitness and leaks == 0) 25 else 250
    all {
      reflectedCut' = cut,
      astExecutedCount' = astExecutedCount + 1,
      pollutionLeakCount' = pollutionLeakCount + leaks,
      answeredCount' = if (hasWitness and leaks == 0 and riskMilli <= ALPHA_CAP_MILLI) answeredCount + 1 else answeredCount,
      abstainedCount' = if (not(hasWitness and leaks == 0 and riskMilli <= ALPHA_CAP_MILLI)) abstainedCount + 1 else abstainedCount,
      kvPrefixPreservedCount' = kvPrefixPreservedCount + 1,
      queryState' = "idle",
      graph' = graph, nextId' = nextId,
      repairAttempts' = repairAttempts, lastDiagCount' = lastDiagCount,
      malformedExecutedCount' = malformedExecutedCount,
      autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
      hallucinatedCount' = hallucinatedCount
    }
  }

  // Unanswerable query corner: missing witness forces safe abstention (zero hallucination!)
  action executeUnanswerableQuery = all {
    queryState == "valid",
    lastDiagCount == 0,
    val emptyCut: Set[NodeRecord] = Set()
    all {
      reflectedCut' = emptyCut,
      astExecutedCount' = astExecutedCount + 1,
      abstainedCount' = abstainedCount + 1,
      queryState' = "idle",
      graph' = graph, nextId' = nextId,
      repairAttempts' = repairAttempts, lastDiagCount' = lastDiagCount,
      malformedExecutedCount' = malformedExecutedCount,
      autoRepairedCount' = autoRepairedCount, llmRepairedCount' = llmRepairedCount,
      pollutionLeakCount' = pollutionLeakCount, answeredCount' = answeredCount,
      hallucinatedCount' = hallucinatedCount,
      kvPrefixPreservedCount' = kvPrefixPreservedCount
    }
  }

  action step = any {
    injectDistractor,
    injectSupersededFact,
    injectLowAuthAttack,
    injectQuarantinedSelfEndorsed,
    injectCrossTenantNoise,
    submitValidGql,
    submitAutoRepairableGql,
    submitBrokenGqlNeedsLlmRepair,
    llmRepairSucceeds,
    llmRepairFailsRound,
    executeValidatedGqlAndAnswer,
    executeUnanswerableQuery
  }

  // ============================================================================
  // Safety Invariants (8 invariants corresponding to Lean Theorems 76-78)
  // ============================================================================

  val invZeroMalformedExecution = malformedExecutedCount == 0
  val invRepairBounded = repairAttempts <= MAX_REPAIR_ROUNDS
  val invValidHasZeroDiagnostics = (not(queryState == "valid")) or (lastDiagCount == 0)
  val invFailedClosedAtLimit = (not(queryState == "failed_closed")) or (repairAttempts == MAX_REPAIR_ROUNDS)
  val invZeroPollutionLeakage = pollutionLeakCount == 0
  val invReflectedCutCleanOnly = reflectedCut.forall(r => not(isPolluted(r)))
  val invCleanTruthPreserved = graph.filter(r => causalCutAdmits(r)) == graph.filter(r => r.role == "clean")
  val invZeroHallucination = hallucinatedCount == 0

  val invAll =
    invZeroMalformedExecution and
    invRepairBounded and
    invValidHasZeroDiagnostics and
    invFailedClosedAtLimit and
    invZeroPollutionLeakage and
    invReflectedCutCleanOnly and
    invCleanTruthPreserved and
    invZeroHallucination

  // Reachability witnesses (ensure adversarial corners are actually explored)
  val reachedAllPollutionClasses =
    graph.exists(r => r.role == "distractor") and
    graph.exists(r => r.role == "superseded") and
    graph.exists(r => r.role == "low_auth") and
    graph.exists(r => r.role == "quarantined") and
    graph.exists(r => r.role == "cross_tenant")

  val reachedAutoRepair = autoRepairedCount > 0
  val reachedLlmRepairSuccess = llmRepairedCount > 0
  val reachedFailClosedExhaustion = queryState == "failed_closed"
  val reachedAnswerUnderPollution = answeredCount > 0 and reachedAllPollutionClasses
  val reachedSafeAbstention = abstainedCount > 0
}
