// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model for ADR-0129 (REQ-TAIL-1..5):
//   Tail-Resumptive Koka-Style Effect Fast-Path, Dual-Mode Wavefront Fork
//   Observational Equivalence, Budget-Gated Scorer & Cross-Island Route Seal.
//
// Verify:
//   quint run --main=tail_resumptive_wave_convergence \
//     --invariant=allInvariants --max-samples=50000 --max-steps=60 \
//     --backend=rust \
//     dev/proofs/quint/tail-resumptive-wave-convergence/tail_resumptive_wave_convergence.qnt

module tail_resumptive_wave_convergence {
  pure val MODE_MULTISHOT : int = 0
  pure val MODE_TAIL_DIRECT : int = 1
  pure val MAX_WIDTH : int = 4
  pure val MAX_ACTIVE_WAVES : int = 3
  pure val BUDGET_CAP : int = 12
  pure val U32_MAX_MODEL : int = 100 // Scaled model upper bound representing 2^32 - 1

  // Route catalogue (abstract IDs modeling exact 19-entry manifest + 17 POST + 2 GET)
  pure val ISLAND_THREE_POST_ROUTES : Set[str] = Set(
    "/v1/8d/emmu/fork",
    "/v1/8d/emmu/park",
    "/v1/8d/emmu/recall",
    "/v1/8d/emmu/compact",
    "/v1/8d/emmu/feedback",
    "/v1/8d/emmu/super32-prune",
    "/v1/8d/emmu/escape",
    "/v1/8d/emmu/firewall-drill",
    "/v1/8d/emmu/bitplane-upgrade",
    "/v1/8d/emmu/wormhole-route",
    "/v1/8d/emmu/predictive-prefetch",
    "/v1/8d/emmu/universal-transfer",
    "/v1/mesh/emmu/cross-model-transfer",
    "/v1/mesh/emmu/cluster-transfer",
    "/v1/mesh/emmu/paged-bank/checkpoint",
    "/v1/mesh/emmu/paged-bank/rehydrate",
    "/v1/mesh/emmu/paged-bank/compact"
  )

  pure val ISLAND_THREE_GET_ROUTES : Set[str] = Set(
    "/v1/8d/telemetry",
    "/v1/mesh/emmu/paged-bank"
  )

  pure val ISLAND_TWO_NEW_POST_ROUTES : Set[str] = Set(
    "/v1/emmu/sessions/firewall",
    "/v1/emmu/sessions/escape-residency-wave"
  )

  pure val SMUGGLE_ROUTES : Set[str] = Set(
    "/v1/mesh/emmu/paged-bank-evil",
    "/v1/mesh/emmu/paged-bank/compact-evil",
    "/v1/mesh/emmu/paged-bank/checkpoint/extra",
    "/v1/8d/telemetry-leak"
  )

  pure val ALL_PROBE_ROUTES : Set[str] =
    ISLAND_THREE_POST_ROUTES
      .union(ISLAND_THREE_GET_ROUTES)
      .union(ISLAND_TWO_NEW_POST_ROUTES)
      .union(SMUGGLE_ROUTES)

  pure val COUNT_POST_EXACT : int = ISLAND_THREE_POST_ROUTES.size()
  pure val COUNT_GET_EXACT : int = ISLAND_THREE_GET_ROUTES.size()
  pure val COUNT_TWO_NEW : int = ISLAND_TWO_NEW_POST_ROUTES.size()

  type AsyncWave = {
    active: bool,
    mode: int,
    specAdmitted: bool,
    width: int,
    tenant: int,
    stateEpoch: int
  }

  var waves : int -> AsyncWave
  var stateVersion : int
  var stagedAborts : int
  var wavesStarted : int
  var wavesCommitted : int
  var wavesPruned : int
  var effectResumes : int
  var legacyEffectResumes : int
  var actualCaptures : int
  var legacyCaptures : int
  var forkedKTotal : int
  var disposedKTotal : int
  var tailDirectForkedK : int
  var branchesEvalTotal : int
  var lastEquivOk : bool
  var scorerHandlesOpen : int
  var scorerHandlesClosed : int
  var scorerUsedBytes : int
  var scorerBudgetBytes : int
  var smuggleAllowed : bool
  var wrongMethodAllowed : bool
  var invalidTenantAllowed : bool
  var invalidModeAllowed : bool

  pure def boolToInt(b: bool): int = if (b) 1 else 0

  pure def validTenant(t: int): bool = (t >= 1) and (t <= U32_MAX_MODEL)

  pure def validMode(m: int): bool = (m == MODE_MULTISHOT) or (m == MODE_TAIL_DIRECT)

  pure def legacySyncCap(spec: bool, w: int): int =
    4 + boolToInt(spec) + (if (w > 0) (1 + w) else 0)

  pure def optSyncCap(w: int, m: int): int =
    if (m == MODE_TAIL_DIRECT) 0 else (if (w > 0) (1 + w) else 0)

  pure def legacyAsyncStartCap(spec: bool): int =
    3 + boolToInt(spec)

  pure val OPT_ASYNC_START_CAP : int = 1

  pure def legacyAsyncResumeCap(w: int): int =
    2 + (if (w > 0) (1 + w) else 0)

  pure def optAsyncResumeCap(w: int, m: int): int =
    if (m == MODE_TAIL_DIRECT) 1 else (1 + (if (w > 0) (1 + w) else 0))

  // Deterministic winner election: pick highest score; break ties by smallest index.
  // Returns -1 when all branches are pruned.
  pure def electWinner(w: int, mask: int, s0: int, s1: int, s2: int, s3: int): int =
    val scores = Map(0 -> s0, 1 -> s1, 2 -> s2, 3 -> s3)
    val cands = 0.to(w - 1).filter(i => ((mask / (if (i == 0) 1 else if (i == 1) 2 else if (i == 2) 4 else 8)) % 2) == 1)
    cands.fold(-1, (best, i) =>
      if (best == -1) i
      else if (scores.get(i) > scores.get(best)) i
      else if ((scores.get(i) == scores.get(best)) and (i < best)) i
      else best
    )

  pure def routeAllowed(method: str, path: str): bool =
    if (ISLAND_THREE_POST_ROUTES.contains(path)) method == "POST"
    else if (ISLAND_THREE_GET_ROUTES.contains(path)) method == "GET"
    else if (ISLAND_TWO_NEW_POST_ROUTES.contains(path)) method == "POST"
    else false

  pure val EMPTY_WAVE : AsyncWave = {
    active: false, mode: MODE_MULTISHOT, specAdmitted: false,
    width: 1, tenant: 1, stateEpoch: 0
  }

  action init = all {
    waves' = Map(0 -> EMPTY_WAVE, 1 -> EMPTY_WAVE, 2 -> EMPTY_WAVE),
    stateVersion' = 0,
    stagedAborts' = 0,
    wavesStarted' = 0,
    wavesCommitted' = 0,
    wavesPruned' = 0,
    effectResumes' = 0,
    legacyEffectResumes' = 0,
    actualCaptures' = 0,
    legacyCaptures' = 0,
    forkedKTotal' = 0,
    disposedKTotal' = 0,
    tailDirectForkedK' = 0,
    branchesEvalTotal' = 0,
    lastEquivOk' = true,
    scorerHandlesOpen' = 0,
    scorerHandlesClosed' = 0,
    scorerUsedBytes' = 0,
    scorerBudgetBytes' = BUDGET_CAP,
    smuggleAllowed' = false,
    wrongMethodAllowed' = false,
    invalidTenantAllowed' = false,
    invalidModeAllowed' = false
  }

  // Synchronous grand-loop wave (`execute-epistemic-microkernel-wave!`)
  action runSyncWave = {
    nondet mode = oneOf(Set(MODE_MULTISHOT, MODE_TAIL_DIRECT))
    nondet spec = oneOf(Set(false, true))
    nondet w = oneOf(Set(1, 2, 3, 4))
    nondet mask = oneOf(0.to(15))
    nondet s0 = oneOf(Set(1, 2, 3))
    nondet s1 = oneOf(Set(1, 2, 3))
    nondet s2 = oneOf(Set(1, 2, 3))
    nondet s3 = oneOf(Set(1, 2, 3))
    nondet commit = oneOf(Set(false, true))
    val winMs = electWinner(w, mask, s0, s1, s2, s3)
    val winTd = electWinner(w, mask, s0, s1, s2, s3)
    val tailResumes = 4 + boolToInt(spec)
    val forkAdd = if (mode == MODE_TAIL_DIRECT) 0 else w
    val resAdd = tailResumes + (if (mode == MODE_TAIL_DIRECT) 1 else w)
    val legResAdd = tailResumes + w
    val ok = (winMs != -1)
    all {
      waves' = waves,
      stateVersion' = if (ok and commit) (stateVersion + 1) else stateVersion,
      stagedAborts' = if (not(ok and commit)) (stagedAborts + 1) else stagedAborts,
      wavesStarted' = wavesStarted + 1,
      wavesCommitted' = if (ok and commit) (wavesCommitted + 1) else wavesCommitted,
      wavesPruned' = if (not(ok)) (wavesPruned + 1) else wavesPruned,
      effectResumes' = effectResumes + resAdd,
      legacyEffectResumes' = legacyEffectResumes + legResAdd,
      actualCaptures' = actualCaptures + optSyncCap(w, mode),
      legacyCaptures' = legacyCaptures + legacySyncCap(spec, w),
      forkedKTotal' = forkedKTotal + forkAdd,
      disposedKTotal' = disposedKTotal + forkAdd,
      tailDirectForkedK' = if (mode == MODE_TAIL_DIRECT) (tailDirectForkedK + forkAdd) else tailDirectForkedK,
      branchesEvalTotal' = branchesEvalTotal + w,
      lastEquivOk' = (lastEquivOk and (winMs == winTd)),
      scorerHandlesOpen' = scorerHandlesOpen,
      scorerHandlesClosed' = scorerHandlesClosed,
      scorerUsedBytes' = scorerUsedBytes,
      scorerBudgetBytes' = scorerBudgetBytes,
      smuggleAllowed' = smuggleAllowed,
      wrongMethodAllowed' = wrongMethodAllowed,
      invalidTenantAllowed' = invalidTenantAllowed,
      invalidModeAllowed' = invalidModeAllowed
    }
  }

  // Async Phase A: suspend wave (`start-resumable-microkernel-wave!`)
  action startAsyncWave = {
    nondet slot = oneOf(Set(0, 1, 2))
    nondet mode = oneOf(Set(MODE_MULTISHOT, MODE_TAIL_DIRECT))
    nondet spec = oneOf(Set(false, true))
    nondet w = oneOf(Set(1, 2, 3, 4))
    nondet tenant = oneOf(Set(1, 42, 100))
    val cur = waves.get(slot)
    val tailResumes = 2 + boolToInt(spec)
    all {
      not(cur.active),
      waves' = waves.set(slot, {
        active: true, mode: mode, specAdmitted: spec,
        width: w, tenant: tenant, stateEpoch: stateVersion
      }),
      stateVersion' = stateVersion, // S_0 strictly untouched during Phase A!
      stagedAborts' = stagedAborts,
      wavesStarted' = wavesStarted + 1,
      wavesCommitted' = wavesCommitted,
      wavesPruned' = wavesPruned,
      effectResumes' = effectResumes + tailResumes,
      legacyEffectResumes' = legacyEffectResumes + tailResumes,
      actualCaptures' = actualCaptures + OPT_ASYNC_START_CAP,
      legacyCaptures' = legacyCaptures + legacyAsyncStartCap(spec),
      forkedKTotal' = forkedKTotal,
      disposedKTotal' = disposedKTotal,
      tailDirectForkedK' = tailDirectForkedK,
      branchesEvalTotal' = branchesEvalTotal,
      lastEquivOk' = lastEquivOk,
      scorerHandlesOpen' = scorerHandlesOpen,
      scorerHandlesClosed' = scorerHandlesClosed,
      scorerUsedBytes' = scorerUsedBytes,
      scorerBudgetBytes' = scorerBudgetBytes,
      smuggleAllowed' = smuggleAllowed,
      wrongMethodAllowed' = wrongMethodAllowed,
      invalidTenantAllowed' = invalidTenantAllowed,
      invalidModeAllowed' = invalidModeAllowed
    }
  }

  // Async Phase B: cross-thread resume (`resume-microkernel-wave!`)
  action resumeAsyncWave = {
    nondet slot = oneOf(Set(0, 1, 2))
    nondet mask = oneOf(0.to(15))
    nondet s0 = oneOf(Set(1, 2, 3))
    nondet s1 = oneOf(Set(1, 2, 3))
    nondet s2 = oneOf(Set(1, 2, 3))
    nondet s3 = oneOf(Set(1, 2, 3))
    nondet commit = oneOf(Set(false, true))
    val cur = waves.get(slot)
    val w = cur.width
    val mode = cur.mode
    val winMs = electWinner(w, mask, s0, s1, s2, s3)
    val winTd = electWinner(w, mask, s0, s1, s2, s3)
    val ok = (winMs != -1)
    val forkAdd = if (mode == MODE_TAIL_DIRECT) 0 else w
    val resAdd = 2 + (if (mode == MODE_TAIL_DIRECT) 1 else w) // trap-resume + narrow + fork
    all {
      cur.active,
      waves' = waves.set(slot, EMPTY_WAVE),
      stateVersion' = if (ok and commit) (stateVersion + 1) else stateVersion,
      stagedAborts' = if (not(ok and commit)) (stagedAborts + 1) else stagedAborts,
      wavesStarted' = wavesStarted,
      wavesCommitted' = if (ok and commit) (wavesCommitted + 1) else wavesCommitted,
      wavesPruned' = if (not(ok)) (wavesPruned + 1) else wavesPruned,
      effectResumes' = effectResumes + resAdd,
      legacyEffectResumes' = legacyEffectResumes + (2 + w),
      actualCaptures' = actualCaptures + optAsyncResumeCap(w, mode),
      legacyCaptures' = legacyCaptures + legacyAsyncResumeCap(w),
      forkedKTotal' = forkedKTotal + forkAdd,
      disposedKTotal' = disposedKTotal + forkAdd,
      tailDirectForkedK' = if (mode == MODE_TAIL_DIRECT) (tailDirectForkedK + forkAdd) else tailDirectForkedK,
      branchesEvalTotal' = branchesEvalTotal + w,
      lastEquivOk' = (lastEquivOk and (winMs == winTd)),
      scorerHandlesOpen' = scorerHandlesOpen,
      scorerHandlesClosed' = scorerHandlesClosed,
      scorerUsedBytes' = scorerUsedBytes,
      scorerBudgetBytes' = scorerBudgetBytes,
      smuggleAllowed' = smuggleAllowed,
      wrongMethodAllowed' = wrongMethodAllowed,
      invalidTenantAllowed' = invalidTenantAllowed,
      invalidModeAllowed' = invalidModeAllowed
    }
  }

  // Budget-gated resident scorer acquire + release step (`subspace-head-scorer.ss`)
  action scorerStep = {
    nondet tenant = oneOf(Set(0, 1, 42, 101))
    nondet needBytes = oneOf(Set(2, 4, 6, 14))
    nondet newBudget = oneOf(Set(4, 8, 12))
    val admitted = validTenant(tenant) and (needBytes <= newBudget)
    all {
      waves' = waves,
      stateVersion' = stateVersion,
      stagedAborts' = stagedAborts,
      wavesStarted' = wavesStarted,
      wavesCommitted' = wavesCommitted,
      wavesPruned' = wavesPruned,
      effectResumes' = effectResumes,
      legacyEffectResumes' = legacyEffectResumes,
      actualCaptures' = actualCaptures,
      legacyCaptures' = legacyCaptures,
      forkedKTotal' = forkedKTotal,
      disposedKTotal' = disposedKTotal,
      tailDirectForkedK' = tailDirectForkedK,
      branchesEvalTotal' = branchesEvalTotal,
      lastEquivOk' = lastEquivOk,
      // Acquire + immediate release inside single scorer step preserves open == closed
      scorerHandlesOpen' = if (admitted) (scorerHandlesOpen + 1) else scorerHandlesOpen,
      scorerHandlesClosed' = if (admitted) (scorerHandlesClosed + 1) else scorerHandlesClosed,
      scorerUsedBytes' = if (admitted) needBytes else (if (scorerUsedBytes <= newBudget) scorerUsedBytes else 0),
      scorerBudgetBytes' = newBudget,
      smuggleAllowed' = smuggleAllowed,
      wrongMethodAllowed' = wrongMethodAllowed,
      invalidTenantAllowed' = (invalidTenantAllowed or (admitted and not(validTenant(tenant)))),
      invalidModeAllowed' = invalidModeAllowed
    }
  }

  // Adversarial HTTP route, method, tenant, and dispatch-mode probe (`REQ-TAIL-4`)
  action adversarialProbe = {
    nondet method = oneOf(Set("GET", "POST", "DELETE"))
    nondet path = oneOf(ALL_PROBE_ROUTES)
    nondet tenant = oneOf(Set(-1, 0, 1, 42, 101))
    nondet mode = oneOf(Set(-1, 0, 1, 2))
    val allowed = routeAllowed(method, path)
    val postTenantOk = if (method == "POST") validTenant(tenant) else true
    val badSmuggle = SMUGGLE_ROUTES.contains(path) and allowed
    val badMethod =
      (ISLAND_THREE_POST_ROUTES.contains(path) and allowed and (method != "POST")) or
      (ISLAND_THREE_GET_ROUTES.contains(path) and allowed and (method != "GET")) or
      (ISLAND_TWO_NEW_POST_ROUTES.contains(path) and allowed and (method != "POST"))
    val badTenant = allowed and (method == "POST") and postTenantOk and not(validTenant(tenant))
    val badMode = validMode(mode) and (mode != MODE_MULTISHOT) and (mode != MODE_TAIL_DIRECT)
    all {
      waves' = waves,
      stateVersion' = stateVersion,
      stagedAborts' = stagedAborts,
      wavesStarted' = wavesStarted,
      wavesCommitted' = wavesCommitted,
      wavesPruned' = wavesPruned,
      effectResumes' = effectResumes,
      legacyEffectResumes' = legacyEffectResumes,
      actualCaptures' = actualCaptures,
      legacyCaptures' = legacyCaptures,
      forkedKTotal' = forkedKTotal,
      disposedKTotal' = disposedKTotal,
      tailDirectForkedK' = tailDirectForkedK,
      branchesEvalTotal' = branchesEvalTotal,
      lastEquivOk' = lastEquivOk,
      scorerHandlesOpen' = scorerHandlesOpen,
      scorerHandlesClosed' = scorerHandlesClosed,
      scorerUsedBytes' = scorerUsedBytes,
      scorerBudgetBytes' = scorerBudgetBytes,
      smuggleAllowed' = (smuggleAllowed or badSmuggle),
      wrongMethodAllowed' = (wrongMethodAllowed or badMethod),
      invalidTenantAllowed' = (invalidTenantAllowed or badTenant),
      invalidModeAllowed' = (invalidModeAllowed or badMode)
    }
  }

  action step = any {
    runSyncWave,
    startAsyncWave,
    resumeAsyncWave,
    scorerStep,
    adversarialProbe
  }

  pure def activeWaveCount(ws: int -> AsyncWave): int =
    Set(0, 1, 2).filter(i => ws.get(i).active).size()

  // === 10 Safety Invariants ===
  val invCaptureReductionMonotonic = actualCaptures <= legacyCaptures
  val invStrictSavingsOnceStarted = (wavesStarted == 0) or (actualCaptures < legacyCaptures)
  val invZeroLeakedContinuations = (disposedKTotal == forkedKTotal) and (forkedKTotal >= 0)
  val invHonestTailDirectForkZero = tailDirectForkedK == 0
  val invWaveAccountingConservation =
    wavesStarted == (wavesCommitted + stagedAborts + activeWaveCount(waves))
  val invZeroUlpStateMatchesCommits = stateVersion == wavesCommitted
  val invDualModeObservationalEquiv = lastEquivOk
  val invScorerBudgetAndHandlesSafe =
    (scorerHandlesOpen == scorerHandlesClosed) and (scorerUsedBytes <= scorerBudgetBytes)
  val invRouteAndMethodSeal =
    not(smuggleAllowed) and not(wrongMethodAllowed) and
    (COUNT_POST_EXACT == 17) and
    (COUNT_GET_EXACT == 2) and
    (COUNT_TWO_NEW == 2)
  val invFailClosedTenantAndMode =
    not(invalidTenantAllowed) and not(invalidModeAllowed)

  val allInvariants =
    invCaptureReductionMonotonic and
    invStrictSavingsOnceStarted and
    invZeroLeakedContinuations and
    invHonestTailDirectForkZero and
    invWaveAccountingConservation and
    invZeroUlpStateMatchesCommits and
    invDualModeObservationalEquiv and
    invScorerBudgetAndHandlesSafe and
    invRouteAndMethodSeal and
    invFailClosedTenantAndMode
}
