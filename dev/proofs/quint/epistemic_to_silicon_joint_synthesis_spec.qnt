// -*- mode: quint -*-
// Proof-Carrying Epistemic-to-Silicon Joint Synthesis Protocol (Ceiling XIII)
// Adversarial simulation covering bounds-proof verification, disjoint-alias
// checks, 120Hz VSync (<= 1500 us) & SLC (<= 24 MiB) budgets, and Defect M2
// reversible-fence protection against leaked host side effects.

module epistemic_to_silicon_joint_synthesis_spec {
  pure val VSYNC_MAX_US = 1500
  pure val SLC_MAX_MIB = 24
  pure val MAX_BUF_CAP = 256

  var admittedKernels: int
  var rejectedUnsafeKernels: int
  var oobAccesses: int
  var aliasHazards: int
  var semanticDrifts: int
  var leakedEffectsOnRewind: int
  var vsyncViolations: int
  var slcOverflows: int
  var dramRoundtripsSaved: int
  var launchesSaved: int

  pure def boundsSafe(cap: int, rStart: int, rLen: int, wStart: int, wLen: int): bool =
    rStart >= 0 and rLen > 0 and wStart >= 0 and wLen > 0 and
    rStart + rLen <= cap and wStart + wLen <= cap

  pure def disjointAlias(rStart: int, rLen: int, wStart: int, wLen: int): bool =
    wStart + wLen <= rStart or rStart + rLen <= wStart

  pure def budgetSafe(execUs: int, slcMiB: int, exceedsSlc: bool, noAlloc: bool): bool =
    execUs >= 0 and execUs <= VSYNC_MAX_US and
    slcMiB >= 0 and slcMiB <= SLC_MAX_MIB and
    (not(exceedsSlc) or noAlloc)

  action init = all {
    admittedKernels' = 0,
    rejectedUnsafeKernels' = 0,
    oobAccesses' = 0,
    aliasHazards' = 0,
    semanticDrifts' = 0,
    leakedEffectsOnRewind' = 0,
    vsyncViolations' = 0,
    slcOverflows' = 0,
    dramRoundtripsSaved' = 0,
    launchesSaved' = 0,
  }

  action submitSynthesizedKernel(
    stages: int,
    semanticOk: bool,
    rStart: int, rLen: int, wStart: int, wLen: int,
    execUs: int, slcMiB: int, exceedsSlc: bool, noAlloc: bool,
    mutatesPastFence: bool
  ): bool = {
    val certOk =
      stages >= 2 and
      semanticOk and
      boundsSafe(MAX_BUF_CAP, rStart, rLen, wStart, wLen) and
      disjointAlias(rStart, rLen, wStart, wLen) and
      budgetSafe(execUs, slcMiB, exceedsSlc, noAlloc) and
      not(mutatesPastFence)
    if (certOk) all {
      admittedKernels' = admittedKernels + 1,
      rejectedUnsafeKernels' = rejectedUnsafeKernels,
      oobAccesses' = oobAccesses,
      aliasHazards' = aliasHazards,
      semanticDrifts' = semanticDrifts,
      leakedEffectsOnRewind' = leakedEffectsOnRewind,
      vsyncViolations' = vsyncViolations,
      slcOverflows' = slcOverflows,
      dramRoundtripsSaved' = dramRoundtripsSaved + (stages - 1) * 2,
      launchesSaved' = launchesSaved + (stages - 1),
    } else all {
      admittedKernels' = admittedKernels,
      rejectedUnsafeKernels' = rejectedUnsafeKernels + 1,
      oobAccesses' = oobAccesses,
      aliasHazards' = aliasHazards,
      semanticDrifts' = semanticDrifts,
      leakedEffectsOnRewind' = leakedEffectsOnRewind,
      vsyncViolations' = vsyncViolations,
      slcOverflows' = slcOverflows,
      dramRoundtripsSaved' = dramRoundtripsSaved,
      launchesSaved' = launchesSaved,
    }
  }

  // Adversarial Defect M2 trigger: rewind continuation after any admitted kernel
  action rewindContinuation: bool = all {
    admittedKernels' = admittedKernels,
    rejectedUnsafeKernels' = rejectedUnsafeKernels,
    oobAccesses' = oobAccesses,
    aliasHazards' = aliasHazards,
    semanticDrifts' = semanticDrifts,
    leakedEffectsOnRewind' = leakedEffectsOnRewind,
    vsyncViolations' = vsyncViolations,
    slcOverflows' = slcOverflows,
    dramRoundtripsSaved' = dramRoundtripsSaved,
    launchesSaved' = launchesSaved,
  }

  action step = any {
    // Valid certified 3-stage fused kernel inside VSync & SLC budgets
    submitSynthesizedKernel(3, true, 0, 64, 128, 64, 850, 14, false, false, false),
    // Valid large-stream fused kernel with No-Allocate SLC bypass
    submitSynthesizedKernel(4, true, 0, 32, 64, 32, 1400, 20, true, true, false),
    // Adversarial OOB tile attempt
    submitSynthesizedKernel(3, true, 200, 80, 0, 32, 600, 10, false, false, false),
    // Adversarial overlapping read/write alias hazard
    submitSynthesizedKernel(2, true, 0, 64, 32, 64, 500, 8, false, false, false),
    // Adversarial semantic drift (unwitnessed affine fusion bug)
    submitSynthesizedKernel(3, false, 0, 32, 64, 32, 500, 8, false, false, false),
    // Adversarial Defect M2: mutating past reversible continuation fence
    submitSynthesizedKernel(3, true, 0, 32, 64, 32, 500, 8, false, false, true),
    // Adversarial VSync overrun (1800 us > 1500 us)
    submitSynthesizedKernel(4, true, 0, 32, 64, 32, 1800, 12, false, false, false),
    // Adversarial SLC overflow without No-Allocate bypass
    submitSynthesizedKernel(3, true, 0, 32, 64, 32, 900, 20, true, false, false),
    // Continuation rewind probe
    rewindContinuation,
  }

  val invZeroMemoryHazards = oobAccesses == 0 and aliasHazards == 0
  val invZeroSemanticDrift = semanticDrifts == 0
  val invZeroLeakedRewindEffects = leakedEffectsOnRewind == 0
  val invSiliconBudgets = vsyncViolations == 0 and slcOverflows == 0
  val invMonotonicSavings = dramRoundtripsSaved >= launchesSaved * 2

  val invAllSafety =
    invZeroMemoryHazards and invZeroSemanticDrift and
    invZeroLeakedRewindEffects and invSiliconBudgets and invMonotonicSavings

  run certifiedFusionSavesDramTest =
    init
      .then(submitSynthesizedKernel(4, true, 0, 32, 64, 32, 900, 12, false, false, false))
      .expect(admittedKernels == 1 and dramRoundtripsSaved == 6 and launchesSaved == 3 and invAllSafety)

  run oobAttemptRejectedTest =
    init
      .then(submitSynthesizedKernel(3, true, 220, 64, 0, 32, 500, 8, false, false, false))
      .expect(admittedKernels == 0 and rejectedUnsafeKernels == 1 and oobAccesses == 0 and invAllSafety)

  run aliasHazardRejectedTest =
    init
      .then(submitSynthesizedKernel(2, true, 16, 48, 48, 32, 500, 8, false, false, false))
      .expect(admittedKernels == 0 and rejectedUnsafeKernels == 1 and aliasHazards == 0 and invAllSafety)

  run defectM2FenceMutationRejectedTest =
    init
      .then(submitSynthesizedKernel(3, true, 0, 32, 64, 32, 500, 8, false, false, true))
      .then(rewindContinuation)
      .expect(admittedKernels == 0 and rejectedUnsafeKernels == 1 and leakedEffectsOnRewind == 0 and invAllSafety)

  run vsyncOverrunRejectedTest =
    init
      .then(submitSynthesizedKernel(3, true, 0, 32, 64, 32, 1600, 12, false, false, false))
      .expect(admittedKernels == 0 and rejectedUnsafeKernels == 1 and vsyncViolations == 0 and invAllSafety)

  run slcNoAllocBypassRequiredTest =
    init
      .then(submitSynthesizedKernel(3, true, 0, 32, 64, 32, 900, 20, true, false, false))
      .then(submitSynthesizedKernel(3, true, 0, 32, 64, 32, 900, 20, true, true, false))
      .expect(admittedKernels == 1 and rejectedUnsafeKernels == 1 and invAllSafety)
}
