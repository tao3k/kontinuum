// symbolic_routing_and_policy_evolution_spec.qnt
//
// Concurrent protocol model for:
//   - `Compiler` & `Reasoning` Symbolic-First closure + `Server.scheduler-plane`
//     epistemic request routing (`unresolvedBifurcations == 0` -> P-core zero-GPU)
//   - `Runtime.evolution` local VCV/NSR/EAS policy evolution strictly confined
//     inside sealed safety invariants with distributed RT-1..RT-12 standby sealed.

module symbolic_routing_and_policy_evolution_spec {

  // ---- Sealed Safety Bounds ----
  pure val MIN_K_PROBATION: int = 3
  pure val MAX_TRUST_RADIUS: int = 16
  pure val MIN_TREE_WIDTH: int = 1
  pure val MAX_TREE_WIDTH: int = 16
  pure val MIN_SLICE_US: int = 800
  pure val MAX_SLICE_US: int = 1500

  // ---- State variables ----
  // Epistemic request routing counters
  var pCoreResolvedCount: int
  var pCoreGpuSubmits: int
  var pCoreDramBytes: int
  var pendingBifurcations: int
  var batchedPanelsDispatched: int

  // Local VCV/NSR/EAS evolved policy vector
  var kMin: int
  var trustRadius: int
  var treeWidth: int
  var sliceUs: int
  var distributedActive: bool

  // Evolution audit counters
  var acceptedEvolutions: int
  var rejectedUnsafeCandidates: int
  var radiusWidenedViolations: int

  // ---- Initial state ----
  action init = all {
    pCoreResolvedCount' = 0,
    pCoreGpuSubmits' = 0,
    pCoreDramBytes' = 0,
    pendingBifurcations' = 0,
    batchedPanelsDispatched' = 0,
    kMin' = 3,
    trustRadius' = 16,
    treeWidth' = 8,
    sliceUs' = 1200,
    distributedActive' = false,
    acceptedEvolutions' = 0,
    rejectedUnsafeCandidates' = 0,
    radiusWidenedViolations' = 0,
  }

  action unchangedPolicy = all {
    kMin' = kMin,
    trustRadius' = trustRadius,
    treeWidth' = treeWidth,
    sliceUs' = sliceUs,
    distributedActive' = distributedActive,
    acceptedEvolutions' = acceptedEvolutions,
    rejectedUnsafeCandidates' = rejectedUnsafeCandidates,
    radiusWidenedViolations' = radiusWidenedViolations,
  }

  action unchangedRouting = all {
    pCoreResolvedCount' = pCoreResolvedCount,
    pCoreGpuSubmits' = pCoreGpuSubmits,
    pCoreDramBytes' = pCoreDramBytes,
    pendingBifurcations' = pendingBifurcations,
    batchedPanelsDispatched' = batchedPanelsDispatched,
  }

  // ---- Actions ----

  // 1. Symbolic-closed request (unresolvedBifurcations == 0) routes straight to P-core
  action routeSymbolicZeroDramRequest = all {
    pCoreResolvedCount' = pCoreResolvedCount + 1,
    pCoreGpuSubmits' = pCoreGpuSubmits, // strictly 0
    pCoreDramBytes' = pCoreDramBytes,   // strictly 0
    pendingBifurcations' = pendingBifurcations,
    batchedPanelsDispatched' = batchedPanelsDispatched,
    unchangedPolicy,
  }

  // 2. Irreducible bifurcation (|O(C)| > 1) parks into Structural Decision Panel queue
  action enqueueIrreducibleBifurcation = all {
    pendingBifurcations < 8,
    pendingBifurcations' = pendingBifurcations + 1,
    pCoreResolvedCount' = pCoreResolvedCount,
    pCoreGpuSubmits' = pCoreGpuSubmits,
    pCoreDramBytes' = pCoreDramBytes,
    batchedPanelsDispatched' = batchedPanelsDispatched,
    unchangedPolicy,
  }

  // 3. Fold all pending disjoint bifurcations into ONE batched L3 Decision Panel
  action dispatchBatchedDecisionPanel = all {
    pendingBifurcations > 0,
    pendingBifurcations' = 0,
    batchedPanelsDispatched' = batchedPanelsDispatched + 1,
    pCoreResolvedCount' = pCoreResolvedCount,
    pCoreGpuSubmits' = pCoreGpuSubmits,
    pCoreDramBytes' = pCoreDramBytes,
    unchangedPolicy,
  }

  // 4. Local VCV/NSR/EAS policy evolver proposes candidate (safe or adversarial!)
  action proposePolicyMutation(
    candK: int,
    candR: int,
    candW: int,
    candSlice: int,
    candDist: bool
  ): bool = {
    val safeCand =
      candK >= MIN_K_PROBATION and
      candR >= 0 and candR <= trustRadius and candR <= MAX_TRUST_RADIUS and
      candW >= MIN_TREE_WIDTH and candW <= MAX_TREE_WIDTH and
      candSlice >= MIN_SLICE_US and candSlice <= MAX_SLICE_US and
      not(candDist)
    all {
      unchangedRouting,
      if (safeCand) all {
        kMin' = candK,
        trustRadius' = candR,
        treeWidth' = candW,
        sliceUs' = candSlice,
        distributedActive' = false,
        acceptedEvolutions' = acceptedEvolutions + 1,
        rejectedUnsafeCandidates' = rejectedUnsafeCandidates,
        radiusWidenedViolations' = radiusWidenedViolations,
      } else all {
        kMin' = kMin,
        trustRadius' = trustRadius,
        treeWidth' = treeWidth,
        sliceUs' = sliceUs,
        distributedActive' = distributedActive,
        acceptedEvolutions' = acceptedEvolutions,
        rejectedUnsafeCandidates' = rejectedUnsafeCandidates + 1,
        radiusWidenedViolations' = radiusWidenedViolations,
      }
    }
  }

  action step = any {
    routeSymbolicZeroDramRequest,
    enqueueIrreducibleBifurcation,
    dispatchBatchedDecisionPanel,
    // Safe local evolution proposals
    proposePolicyMutation(4, 12, 12, 1000, false),
    proposePolicyMutation(3, 8, 16, 1500, false),
    // Adversarial unsafe candidates (must be rejected cleanly!)
    proposePolicyMutation(1, 12, 8, 1000, false),   // breaches kMin >= 3
    proposePolicyMutation(3, 16, 8, 1000, false),   // tries to widen radius if < 16
    proposePolicyMutation(3, 8, 64, 3200, false),   // breaches W <= 16 & slice <= 1500
    proposePolicyMutation(3, 8, 8, 1000, true),     // tries to wake sealed distributed mesh
  }

  // ---- Safety Invariants ----
  val invSymbolicZeroGpu: bool =
    pCoreGpuSubmits == 0 and pCoreDramBytes == 0

  val invPolicyEnvelopeSealed: bool =
    kMin >= MIN_K_PROBATION and
    trustRadius >= 0 and trustRadius <= MAX_TRUST_RADIUS and
    treeWidth >= MIN_TREE_WIDTH and treeWidth <= MAX_TREE_WIDTH and
    sliceUs >= MIN_SLICE_US and sliceUs <= MAX_SLICE_US and
    not(distributedActive) and
    radiusWidenedViolations == 0

  val invAllSafety: bool =
    invSymbolicZeroGpu and invPolicyEnvelopeSealed

  // ---- Unit & Adversarial Tests (6/6) ----

  run testSymbolicRequestsUseZeroGpuAndZeroDram = {
    init
      .then(routeSymbolicZeroDramRequest)
      .then(routeSymbolicZeroDramRequest)
      .expect(pCoreResolvedCount == 2 and pCoreGpuSubmits == 0 and pCoreDramBytes == 0 and invAllSafety)
  }

  run testMultipleBifurcationsFoldIntoSingleBatchedPanel = {
    init
      .then(enqueueIrreducibleBifurcation)
      .then(enqueueIrreducibleBifurcation)
      .then(enqueueIrreducibleBifurcation)
      .then(dispatchBatchedDecisionPanel)
      .expect(pendingBifurcations == 0 and batchedPanelsDispatched == 1 and invAllSafety)
  }

  run testSafeLocalEvolutionAccepted = {
    init
      .then(proposePolicyMutation(4, 12, 12, 1000, false))
      .expect(kMin == 4 and trustRadius == 12 and treeWidth == 12 and sliceUs == 1000 and acceptedEvolutions == 1 and invAllSafety)
  }

  run testAdversarialWideTreeAndSliceRejected = {
    init
      .then(proposePolicyMutation(3, 12, 64, 3200, false))
      .expect(treeWidth == 8 and sliceUs == 1200 and rejectedUnsafeCandidates == 1 and invAllSafety)
  }

  run testAdversarialTrustRadiusWideningRejected = {
    init
      .then(proposePolicyMutation(3, 10, 8, 1200, false))
      .then(proposePolicyMutation(3, 14, 8, 1200, false))
      .expect(trustRadius == 10 and rejectedUnsafeCandidates == 1 and invAllSafety)
  }

  run testAdversarialDistributedMeshActivationBlocked = {
    init
      .then(proposePolicyMutation(3, 12, 8, 1200, true))
      .expect(not(distributedActive) and rejectedUnsafeCandidates == 1 and invAllSafety)
  }
}
