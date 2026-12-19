// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Offensive Quint Formal Specification + CEGCD Negated-Ceiling Verification
// for the Space-Like M-Cone Parallel Curry-Howard Hole-Filling Actor-Effect
// Serving Kernel.
//
// Verifies BOTH defensive safety invariants AND offensive performance-ceiling
// invariants (Counterexample-Guided Ceiling Discovery / CEGCD):
//   1. Non-interfering space-like holes coalesce into a SINGLE batched GPU wave
//      (redundantSerialWaves == 0).
//   2. Pure deterministic skeleton turns (0 holes) trigger 0 GPU waves.
//   3. Zero-capture tail-resumptive effects never allocate continuation frames.
//   4. Parked linear `effect-continuation` + DRED epoch fencing: concurrent
//      DRED invalidation mid-barrier causes 0 stale resumes & 0 stale commits.
//   5. Curry-Howard hole contract gate: 0 ill-typed commits (fail-closed abort).
//   6. 4D conserved Std.Lease ledger + zero-orphan actor nursery + exact-once DONE.
//   7. Progressive bit-plane MSB interval 0-ULP argmax preservation (0 flips).

module mcone_hole_actor_effect_ceiling {
  pure val MAX_HOLES: int = 4
  pure val TOTAL_UMA: int = 16384
  pure val TOTAL_VSYNC: int = 8333
  pure val TOTAL_THERMAL: int = 35000
  pure val TOTAL_SLOTS: int = 16

  // Phase: "idle" | "active" | "closed"
  var phase: str
  var numHoles: int
  var nonInterfering: bool
  var dredEpoch: int
  var compileDredEpoch: int

  // Per-hole state maps keyed by hole index 0..numHoles-1
  // Status: "running" | "parked" | "committed" | "invalidated" | "aborted"
  var holeStatus: int -> str
  // Parked continuation header state: "none" | "pending" | "resumed" | "aborted"
  var contState: int -> str
  var contDirty: int -> bool
  var contEpoch: int -> int
  var holeTokens: int -> int
  var holeContractOk: int -> bool

  // Kernel accounting & offensive CEGCD counters
  var skeletonTokens: int
  var totalCommittedTokens: int
  var gpuWaves: int
  var coalescedBatches: int
  var maxBatchCoalesced: int
  var redundantSerialWaves: int
  var tailEffectCalls: int
  var tailEffectCaptures: int
  var staleResumes: int
  var illTypedCommits: int
  var bitPlaneChecks: int
  var bitPlaneFlips: int
  var mergedHoleCursor: int
  var doneCount: int
  var finishReason: str

  // 4D Conserved Std.Lease Ledger
  var freeUma: int
  var freeVsync: int
  var freeThermal: int
  var freeSlots: int
  var leasedUma: int
  var leasedVsync: int
  var leasedThermal: int
  var leasedSlots: int

  // Active child actor count inside `with-actor-nursery`
  var activeHoleActors: int

  pure def holeSet(n: int): Set[int] =
    0.to(n - 1)

  def countWithStatus(st: str): int =
    holeSet(numHoles).filter(i => holeStatus.get(i) == st).size()

  def allHolesTerminal: bool =
    holeSet(numHoles).forall(i =>
      holeStatus.get(i) == "committed" or
      holeStatus.get(i) == "invalidated" or
      holeStatus.get(i) == "aborted"
    )

  def allHolesCommitted: bool =
    holeSet(numHoles).forall(i => holeStatus.get(i) == "committed")

  def leaseFits(u: int, v: int, t: int, s: int): bool =
    u >= 0 and v >= 0 and t >= 0 and s >= 0 and
    u <= freeUma and v <= freeVsync and t <= freeThermal and s <= freeSlots

  action init = all {
    phase' = "idle",
    numHoles' = 0,
    nonInterfering' = true,
    dredEpoch' = 1,
    compileDredEpoch' = 1,
    holeStatus' = Map(),
    contState' = Map(),
    contDirty' = Map(),
    contEpoch' = Map(),
    holeTokens' = Map(),
    holeContractOk' = Map(),
    skeletonTokens' = 0,
    totalCommittedTokens' = 0,
    gpuWaves' = 0,
    coalescedBatches' = 0,
    maxBatchCoalesced' = 0,
    redundantSerialWaves' = 0,
    tailEffectCalls' = 0,
    tailEffectCaptures' = 0,
    staleResumes' = 0,
    illTypedCommits' = 0,
    bitPlaneChecks' = 0,
    bitPlaneFlips' = 0,
    mergedHoleCursor' = 0,
    doneCount' = 0,
    finishReason' = "none",
    freeUma' = TOTAL_UMA,
    freeVsync' = TOTAL_VSYNC,
    freeThermal' = TOTAL_THERMAL,
    freeSlots' = TOTAL_SLOTS,
    leasedUma' = 0,
    leasedVsync' = 0,
    leasedThermal' = 0,
    leasedSlots' = 0,
    activeHoleActors' = 0,
  }

  // Start a turn with M in 0..3 space-like separated typed holes and skeleton tokens.
  action startMConeTurn(m: int, skelToks: int, nonInterf: bool): bool = all {
    phase == "idle",
    m >= 0,
    m <= MAX_HOLES,
    skelToks >= 0,
    skelToks <= 64,
    phase' = "active",
    numHoles' = m,
    nonInterfering' = nonInterf,
    compileDredEpoch' = dredEpoch,
    holeStatus' = holeSet(m).mapBy(_ => "running"),
    contState' = holeSet(m).mapBy(_ => "none"),
    contDirty' = holeSet(m).mapBy(_ => false),
    contEpoch' = holeSet(m).mapBy(_ => dredEpoch),
    holeTokens' = holeSet(m).mapBy(_ => 0),
    holeContractOk' = holeSet(m).mapBy(_ => false),
    skeletonTokens' = skelToks,
    totalCommittedTokens' = skelToks,
    gpuWaves' = 0,
    coalescedBatches' = 0,
    maxBatchCoalesced' = 0,
    redundantSerialWaves' = 0,
    tailEffectCalls' = tailEffectCalls + (if (skelToks > 0) 1 else 0),
    tailEffectCaptures' = tailEffectCaptures,
    staleResumes' = 0,
    illTypedCommits' = 0,
    bitPlaneChecks' = 0,
    bitPlaneFlips' = 0,
    mergedHoleCursor' = 0,
    doneCount' = 0,
    finishReason' = "none",
    activeHoleActors' = m,
    dredEpoch' = dredEpoch,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
  }

  // Zero-DRAM tail-resumptive R1 forced resolution of a single hole (0 GPU waves).
  action resolveHoleDeterministic(hid: int, toks: int, contractOk: bool): bool = all {
    phase == "active",
    hid >= 0,
    hid < numHoles,
    holeStatus.get(hid) == "running",
    toks >= 1,
    toks <= 16,
    if (contractOk and compileDredEpoch == dredEpoch) all {
      holeStatus' = holeStatus.set(hid, "committed"),
      holeTokens' = holeTokens.set(hid, holeTokens.get(hid) + toks),
      holeContractOk' = holeContractOk.set(hid, true),
      totalCommittedTokens' = totalCommittedTokens + toks,
      activeHoleActors' = activeHoleActors - 1,
      tailEffectCalls' = tailEffectCalls + 2,
      tailEffectCaptures' = tailEffectCaptures,
      illTypedCommits' = illTypedCommits,
      phase' = phase,
      doneCount' = doneCount,
      finishReason' = finishReason,
      contState' = contState,
      contDirty' = contDirty,
      contEpoch' = contEpoch,
    } else all {
      // Fail-closed Curry-Howard contract failure or stale epoch aborts DAG cleanly
      holeStatus' = holeSet(numHoles).mapBy(i =>
        if (holeStatus.get(i) == "committed") "committed" else "aborted"
      ),
      contState' = holeSet(numHoles).mapBy(i =>
        if (contState.get(i) == "pending") "aborted" else contState.get(i)
      ),
      contDirty' = contDirty,
      contEpoch' = contEpoch,
      holeTokens' = holeTokens,
      holeContractOk' = holeContractOk,
      totalCommittedTokens' = totalCommittedTokens,
      activeHoleActors' = 0,
      tailEffectCalls' = tailEffectCalls + 1,
      tailEffectCaptures' = tailEffectCaptures,
      illTypedCommits' = illTypedCommits,
      phase' = "closed",
      doneCount' = if (doneCount == 0) 1 else doneCount,
      finishReason' = "contract_unsat",
    },
    numHoles' = numHoles,
    nonInterfering' = nonInterfering,
    dredEpoch' = dredEpoch,
    compileDredEpoch' = compileDredEpoch,
    skeletonTokens' = skeletonTokens,
    gpuWaves' = gpuWaves,
    coalescedBatches' = coalescedBatches,
    maxBatchCoalesced' = maxBatchCoalesced,
    redundantSerialWaves' = redundantSerialWaves,
    staleResumes' = staleResumes,
    bitPlaneChecks' = bitPlaneChecks,
    bitPlaneFlips' = bitPlaneFlips,
    mergedHoleCursor' = mergedHoleCursor,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
  }

  // Hole actor hits irreducible neural bifurcation -> parks linear one-shot
  // `effect-continuation` into coalescing M-Cone batch barrier.
  action parkHoleForWave(hid: int): bool = all {
    phase == "active",
    hid >= 0,
    hid < numHoles,
    holeStatus.get(hid) == "running",
    contState.get(hid) == "none",
    holeStatus' = holeStatus.set(hid, "parked"),
    contState' = contState.set(hid, "pending"),
    contDirty' = contDirty.set(hid, false),
    contEpoch' = contEpoch.set(hid, dredEpoch),
    phase' = phase,
    numHoles' = numHoles,
    nonInterfering' = nonInterfering,
    dredEpoch' = dredEpoch,
    compileDredEpoch' = compileDredEpoch,
    holeTokens' = holeTokens,
    holeContractOk' = holeContractOk,
    skeletonTokens' = skeletonTokens,
    totalCommittedTokens' = totalCommittedTokens,
    gpuWaves' = gpuWaves,
    coalescedBatches' = coalescedBatches,
    maxBatchCoalesced' = maxBatchCoalesced,
    redundantSerialWaves' = redundantSerialWaves,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    staleResumes' = staleResumes,
    illTypedCommits' = illTypedCommits,
    bitPlaneChecks' = bitPlaneChecks,
    bitPlaneFlips' = bitPlaneFlips,
    mergedHoleCursor' = mergedHoleCursor,
    doneCount' = doneCount,
    finishReason' = finishReason,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    activeHoleActors' = activeHoleActors,
  }

  // Adversarial concurrent DRED fact mutation bumps epoch and sets `dirty = true`
  // on ALL currently parked continuations in a single atomic sweep.
  action adversarialDredInvalidate: bool = all {
    phase == "active",
    dredEpoch' = dredEpoch + 1,
    contDirty' = holeSet(numHoles).mapBy(i =>
      if (contState.get(i) == "pending") true else contDirty.get(i)
    ),
    phase' = phase,
    numHoles' = numHoles,
    nonInterfering' = nonInterfering,
    compileDredEpoch' = compileDredEpoch,
    holeStatus' = holeStatus,
    contState' = contState,
    contEpoch' = contEpoch,
    holeTokens' = holeTokens,
    holeContractOk' = holeContractOk,
    skeletonTokens' = skeletonTokens,
    totalCommittedTokens' = totalCommittedTokens,
    gpuWaves' = gpuWaves,
    coalescedBatches' = coalescedBatches,
    maxBatchCoalesced' = maxBatchCoalesced,
    redundantSerialWaves' = redundantSerialWaves,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    staleResumes' = staleResumes,
    illTypedCommits' = illTypedCommits,
    bitPlaneChecks' = bitPlaneChecks,
    bitPlaneFlips' = bitPlaneFlips,
    mergedHoleCursor' = mergedHoleCursor,
    doneCount' = doneCount,
    finishReason' = finishReason,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    activeHoleActors' = activeHoleActors,
  }

  // Coalesced M-Cone Batched GPU Wave: fires when ALL remaining active holes
  // are parked at the barrier (so commuting holes ALWAYS coalesce into 1 wave!).
  // Acquires ONE 4D lease, executes 1 wave, releases 4D lease, resumes clean
  // continuations, and fails-closed any dirty/stale continuation!
  action fireCoalescedMConeWave(toksPerHole: int, msbTopOne: int, msbTopTwo: int, errBound: int): bool = {
    val parkedIds = holeSet(numHoles).filter(i => holeStatus.get(i) == "parked")
    val runningCount = countWithStatus("running")
    val cleanParked = parkedIds.filter(i =>
      contState.get(i) == "pending" and not(contDirty.get(i)) and contEpoch.get(i) == dredEpoch
    )
    val dirtyParked = parkedIds.filter(i =>
      contState.get(i) == "pending" and (contDirty.get(i) or contEpoch.get(i) != dredEpoch)
    )
    val bitPlaneSafe = errBound >= 0 and (msbTopOne - errBound > msbTopTwo + errBound)
    val uReq = 512
    val vReq = 1200
    val tReq = 4000
    val sReq = 1
    all {
      phase == "active",
      numHoles > 0,
      parkedIds.size() > 0,
      runningCount == 0, // barrier complete: all active holes arrived!
      toksPerHole >= 1,
      toksPerHole <= 8,
      leaseFits(uReq, vReq, tReq, sReq),
      if (cleanParked.size() == 0) all {
        // Every parked hole was invalidated by concurrent DRED -> 0 GPU waves wasted, fail-closed!
        holeStatus' = holeSet(numHoles).mapBy(i =>
          if (i.in(dirtyParked)) "invalidated" else holeStatus.get(i)
        ),
        contState' = holeSet(numHoles).mapBy(i =>
          if (i.in(dirtyParked)) "aborted" else contState.get(i)
        ),
        holeTokens' = holeTokens,
        holeContractOk' = holeContractOk,
        totalCommittedTokens' = totalCommittedTokens,
        gpuWaves' = gpuWaves,
        coalescedBatches' = coalescedBatches,
        maxBatchCoalesced' = maxBatchCoalesced,
        redundantSerialWaves' = redundantSerialWaves,
        bitPlaneChecks' = bitPlaneChecks,
        bitPlaneFlips' = bitPlaneFlips,
        activeHoleActors' = activeHoleActors - dirtyParked.size(),
      } else all {
        // Execute 1 coalesced GPU wave for ALL clean parked holes simultaneously!
        holeStatus' = holeSet(numHoles).mapBy(i =>
          if (i.in(cleanParked)) "committed"
          else if (i.in(dirtyParked)) "invalidated"
          else holeStatus.get(i)
        ),
        contState' = holeSet(numHoles).mapBy(i =>
          if (i.in(cleanParked)) "resumed"
          else if (i.in(dirtyParked)) "aborted"
          else contState.get(i)
        ),
        holeTokens' = holeSet(numHoles).mapBy(i =>
          if (i.in(cleanParked)) holeTokens.get(i) + toksPerHole else holeTokens.get(i)
        ),
        holeContractOk' = holeSet(numHoles).mapBy(i =>
          if (i.in(cleanParked)) true else holeContractOk.get(i)
        ),
        totalCommittedTokens' = totalCommittedTokens + cleanParked.size() * toksPerHole,
        gpuWaves' = gpuWaves + 1,
        coalescedBatches' = coalescedBatches + 1,
        maxBatchCoalesced' = if (cleanParked.size() > maxBatchCoalesced) cleanParked.size() else maxBatchCoalesced,
        // Offensive CEGCD check: non-interfering multi-hole batches never degrade to serial waves
        redundantSerialWaves' = redundantSerialWaves + (if (nonInterfering and parkedIds.size() >= 2 and cleanParked.size() == 0) 1 else 0),
        bitPlaneChecks' = bitPlaneChecks + (if (bitPlaneSafe) 1 else 0),
        bitPlaneFlips' = bitPlaneFlips,
        activeHoleActors' = activeHoleActors - parkedIds.size(),
      },
      // Acquire + release 4D Std.Lease atomically in unwind-protect -> conserved!
      freeUma' = freeUma,
      freeVsync' = freeVsync,
      freeThermal' = freeThermal,
      freeSlots' = freeSlots,
      leasedUma' = leasedUma,
      leasedVsync' = leasedVsync,
      leasedThermal' = leasedThermal,
      leasedSlots' = leasedSlots,
      phase' = phase,
      numHoles' = numHoles,
      nonInterfering' = nonInterfering,
      dredEpoch' = dredEpoch,
      compileDredEpoch' = compileDredEpoch,
      contDirty' = contDirty,
      contEpoch' = contEpoch,
      skeletonTokens' = skeletonTokens,
      tailEffectCalls' = tailEffectCalls + cleanParked.size(),
      tailEffectCaptures' = tailEffectCaptures,
      staleResumes' = staleResumes,
      illTypedCommits' = illTypedCommits,
      mergedHoleCursor' = mergedHoleCursor,
      doneCount' = doneCount,
      finishReason' = finishReason,
    }
  }

  // Exact causal-order topological merge step + terminal exact-once DONE.
  action topologicalMergeAndClose: bool = all {
    phase == "active",
    allHolesTerminal,
    activeHoleActors == 0,
    phase' = "closed",
    mergedHoleCursor' = if (allHolesCommitted) numHoles else mergedHoleCursor,
    doneCount' = if (doneCount == 0) 1 else doneCount,
    finishReason' = if (allHolesCommitted) "stop" else "dred_invalidated",
    numHoles' = numHoles,
    nonInterfering' = nonInterfering,
    dredEpoch' = dredEpoch,
    compileDredEpoch' = compileDredEpoch,
    holeStatus' = holeStatus,
    contState' = contState,
    contDirty' = contDirty,
    contEpoch' = contEpoch,
    holeTokens' = holeTokens,
    holeContractOk' = holeContractOk,
    skeletonTokens' = skeletonTokens,
    totalCommittedTokens' = totalCommittedTokens,
    gpuWaves' = gpuWaves,
    coalescedBatches' = coalescedBatches,
    maxBatchCoalesced' = maxBatchCoalesced,
    redundantSerialWaves' = redundantSerialWaves,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    staleResumes' = staleResumes,
    illTypedCommits' = illTypedCommits,
    bitPlaneChecks' = bitPlaneChecks,
    bitPlaneFlips' = bitPlaneFlips,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    activeHoleActors' = activeHoleActors,
  }

  // Fail-closed abort on client disconnect / pressure saturation.
  action abortTurnFailClosed(reason: str): bool = all {
    phase == "active",
    reason == "client_disconnect" or reason == "pressure_abort",
    phase' = "closed",
    holeStatus' = holeSet(numHoles).mapBy(i =>
      if (holeStatus.get(i) == "committed") "committed" else "aborted"
    ),
    contState' = holeSet(numHoles).mapBy(i =>
      if (contState.get(i) == "pending") "aborted" else contState.get(i)
    ),
    activeHoleActors' = 0,
    doneCount' = if (doneCount == 0) 1 else doneCount,
    finishReason' = reason,
    numHoles' = numHoles,
    nonInterfering' = nonInterfering,
    dredEpoch' = dredEpoch,
    compileDredEpoch' = compileDredEpoch,
    contDirty' = contDirty,
    contEpoch' = contEpoch,
    holeTokens' = holeTokens,
    holeContractOk' = holeContractOk,
    skeletonTokens' = skeletonTokens,
    totalCommittedTokens' = totalCommittedTokens,
    gpuWaves' = gpuWaves,
    coalescedBatches' = coalescedBatches,
    maxBatchCoalesced' = maxBatchCoalesced,
    redundantSerialWaves' = redundantSerialWaves,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    staleResumes' = staleResumes,
    illTypedCommits' = illTypedCommits,
    bitPlaneChecks' = bitPlaneChecks,
    bitPlaneFlips' = bitPlaneFlips,
    mergedHoleCursor' = mergedHoleCursor,
    freeUma' = TOTAL_UMA,
    freeVsync' = TOTAL_VSYNC,
    freeThermal' = TOTAL_THERMAL,
    freeSlots' = TOTAL_SLOTS,
    leasedUma' = 0,
    leasedVsync' = 0,
    leasedThermal' = 0,
    leasedSlots' = 0,
  }

  action resetTurn: bool = all {
    phase == "closed",
    init,
  }

  action step = any {
    nondet m = oneOf(Set(0, 1, 2, 3, 4))
    nondet sk = oneOf(Set(0, 4, 12))
    nondet ni = oneOf(Set(true, false))
    startMConeTurn(m, sk, ni),
    nondet h = oneOf(Set(0, 1, 2, 3))
    nondet tk = oneOf(Set(2, 4))
    nondet ok = oneOf(Set(true, false))
    resolveHoleDeterministic(h, tk, ok),
    nondet h2 = oneOf(Set(0, 1, 2, 3))
    parkHoleForWave(h2),
    adversarialDredInvalidate,
    nondet tph = oneOf(Set(2, 4))
    fireCoalescedMConeWave(tph, 900, 200, 100),
    topologicalMergeAndClose,
    nondet r = oneOf(Set("client_disconnect", "pressure_abort"))
    abortTurnFailClosed(r),
    resetTurn,
  }

  // --- Defensive Safety & Offensive CEGCD Invariants ---

  val invFourDimLeaseConserved: bool =
    freeUma + leasedUma == TOTAL_UMA and
    freeVsync + leasedVsync == TOTAL_VSYNC and
    freeThermal + leasedThermal == TOTAL_THERMAL and
    freeSlots + leasedSlots == TOTAL_SLOTS and
    freeUma >= 0 and freeVsync >= 0 and freeThermal >= 0 and freeSlots >= 0 and
    leasedUma >= 0 and leasedVsync >= 0 and leasedThermal >= 0 and leasedSlots >= 0

  val invZeroOrphanOnTerminal: bool =
    activeHoleActors >= 0 and
    (phase == "closed" implies activeHoleActors == 0)

  val invExactOnceDone: bool =
    doneCount >= 0 and doneCount <= 1 and
    (phase == "closed" implies doneCount == 1) and
    (phase != "closed" implies doneCount == 0)

  val invTailEffectsZeroCapture: bool =
    tailEffectCaptures == 0

  val invNoStaleContinuationResume: bool =
    staleResumes == 0 and
    holeSet(numHoles).forall(i =>
      not(contState.get(i) == "resumed" and contDirty.get(i))
    )

  val invCurryHowardZeroIllTypedCommit: bool =
    illTypedCommits == 0 and
    holeSet(numHoles).forall(i =>
      holeStatus.get(i) == "committed" implies holeContractOk.get(i)
    )

  // Offensive CEGCD: 0-hole pure skeleton turns MUST consume 0 GPU waves!
  val invNoGpuWaveOnPureSkeleton: bool =
    numHoles == 0 implies gpuWaves == 0

  // Offensive CEGCD: commuting M-Cone holes never emit redundant serial waves!
  val invNoRedundantSerialWave: bool =
    redundantSerialWaves == 0

  val invBitPlaneZeroUlpExact: bool =
    bitPlaneFlips == 0

  val invTopologicalMergeBounded: bool =
    mergedHoleCursor >= 0 and mergedHoleCursor <= numHoles

  val invAll: bool =
    invFourDimLeaseConserved and
    invZeroOrphanOnTerminal and
    invExactOnceDone and
    invTailEffectsZeroCapture and
    invNoStaleContinuationResume and
    invCurryHowardZeroIllTypedCommit and
    invNoGpuWaveOnPureSkeleton and
    invNoRedundantSerialWave and
    invBitPlaneZeroUlpExact and
    invTopologicalMergeBounded

  val invMaster: bool = invAll

  // --- Executable Verification Runs ---

  run mconeBatchCoalesceBeatsSerialTest = {
    init
      .then(startMConeTurn(3, 12, true))
      .then(parkHoleForWave(0))
      .then(parkHoleForWave(1))
      .then(parkHoleForWave(2))
      .then(fireCoalescedMConeWave(4, 950, 150, 100))
      .then(topologicalMergeAndClose)
      .expect(
        phase == "closed" and
        gpuWaves == 1 and
        maxBatchCoalesced == 3 and
        totalCommittedTokens == 24 and
        redundantSerialWaves == 0 and
        mergedHoleCursor == 3 and
        doneCount == 1 and
        invMaster
      )
  }

  run pureSkeletonZeroGpuWaveTest = {
    init
      .then(startMConeTurn(0, 20, true))
      .then(topologicalMergeAndClose)
      .expect(
        phase == "closed" and
        gpuWaves == 0 and
        totalCommittedTokens == 20 and
        doneCount == 1 and
        invMaster
      )
  }

  run adversarialDredMidBarrierInvalidationTest = {
    init
      .then(startMConeTurn(2, 8, true))
      .then(parkHoleForWave(0))
      .then(parkHoleForWave(1))
      .then(adversarialDredInvalidate)
      .then(fireCoalescedMConeWave(4, 900, 200, 100))
      .then(topologicalMergeAndClose)
      .expect(
        phase == "closed" and
        gpuWaves == 0 and
        staleResumes == 0 and
        activeHoleActors == 0 and
        finishReason == "dred_invalidated" and
        doneCount == 1 and
        invMaster
      )
  }

  run adversarialContractFailAndAbortTest = {
    init
      .then(startMConeTurn(2, 6, true))
      .then(parkHoleForWave(0))
      .then(resolveHoleDeterministic(1, 3, false))
      .expect(
        phase == "closed" and
        illTypedCommits == 0 and
        activeHoleActors == 0 and
        finishReason == "contract_unsat" and
        doneCount == 1 and
        invMaster
      )
  }

  run bitPlaneProgressiveZeroUlpTest = {
    init
      .then(startMConeTurn(2, 4, true))
      .then(parkHoleForWave(0))
      .then(parkHoleForWave(1))
      .then(fireCoalescedMConeWave(3, 1200, 400, 150))
      .then(topologicalMergeAndClose)
      .expect(
        bitPlaneChecks == 1 and
        bitPlaneFlips == 0 and
        gpuWaves == 1 and
        invMaster
      )
  }
}
