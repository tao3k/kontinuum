// -*- Quint -*-
// Universal Exception Accounting & Direct Capability Binding Safety
// Positive model + 5 adversarial negative mutants.

module universal_exception_accounting_and_direct_capability_safety_negative_mutants {
  var faultCount: int
  var resetCleared: int
  var caughtTotal: int
  var caughtWithCatch: int
  var caughtExcCatcher: int
  var caughtTryCatch: int
  var caughtAbortHandler: int
  var silentDropCount: int
  var preservedOutcomeCnt: int
  var directBoundCount: int
  var capabilityProbeCount: int
  var deadPortableBranches: int

  val invFaultConservation: bool =
    faultCount >= 0 and
    resetCleared >= 0 and
    caughtTotal >= 0 and
    faultCount + resetCleared == caughtTotal

  val invPrimitivePartition: bool =
    caughtWithCatch >= 0 and
    caughtExcCatcher >= 0 and
    caughtTryCatch >= 0 and
    caughtAbortHandler >= 0 and
    caughtTotal == caughtWithCatch + caughtExcCatcher + caughtTryCatch + caughtAbortHandler

  val invZeroSilentDrops: bool =
    silentDropCount == 0 and
    preservedOutcomeCnt == caughtTotal

  val invDirectCapabilityTotality: bool =
    directBoundCount == 4 and
    capabilityProbeCount == 0 and
    deadPortableBranches == 0

  val invAll: bool =
    invFaultConservation and
    invPrimitivePartition and
    invZeroSilentDrops and
    invDirectCapabilityTotality

  action init = all {
    faultCount' = 0,
    resetCleared' = 0,
    caughtTotal' = 0,
    caughtWithCatch' = 0,
    caughtExcCatcher' = 0,
    caughtTryCatch' = 0,
    caughtAbortHandler' = 0,
    silentDropCount' = 0,
    preservedOutcomeCnt' = 0,
    directBoundCount' = 4,
    capabilityProbeCount' = 0,
    deadPortableBranches' = 0,
  }

  action actCatchWithCatch = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch + 1,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  action actCatchExcCatcher = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher + 1,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  action actCatchTryCatch = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch + 1,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  action actCatchAbortHandler = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler + 1,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  action actResetCounter = all {
    faultCount' = 0,
    resetCleared' = resetCleared + faultCount,
    caughtTotal' = caughtTotal,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  action step = any {
    actCatchWithCatch,
    actCatchExcCatcher,
    actCatchTryCatch,
    actCatchAbortHandler,
    actResetCounter,
  }

  // NEG_MUTANT_1: with-catch cleanup/fallback swallows exception without atomic fault increment
  action actMut1SilentWithCatch = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch + 1,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount + 1,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  // NEG_MUTANT_2: try/catch multi-value fallback skips fault accounting
  action actMut2SilentTryCatch = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch + 1,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount + 1,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  // NEG_MUTANT_3: aborting with-exception-handler aborts to prompt without fault increment
  action actMut3SilentAbortHandler = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler + 1,
    silentDropCount' = silentDropCount + 1,
    preservedOutcomeCnt' = preservedOutcomeCnt + 1,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches,
  }

  // NEG_MUTANT_4: re-introduces compile-time cond-expand import-module capability probe
  action actMut4ReintroduceCapabilityProbe = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount + 1,
    deadPortableBranches' = deadPortableBranches,
  }

  // NEG_MUTANT_5: re-introduces dead portable-runtime union fallback branch
  action actMut5ReintroduceDeadPortableBranch = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal,
    caughtWithCatch' = caughtWithCatch,
    caughtExcCatcher' = caughtExcCatcher,
    caughtTryCatch' = caughtTryCatch,
    caughtAbortHandler' = caughtAbortHandler,
    silentDropCount' = silentDropCount,
    preservedOutcomeCnt' = preservedOutcomeCnt,
    directBoundCount' = directBoundCount,
    capabilityProbeCount' = capabilityProbeCount,
    deadPortableBranches' = deadPortableBranches + 1,
  }

  action stepMut1 = any { step, actMut1SilentWithCatch }
  action stepMut2 = any { step, actMut2SilentTryCatch }
  action stepMut3 = any { step, actMut3SilentAbortHandler }
  action stepMut4 = any { step, actMut4ReintroduceCapabilityProbe }
  action stepMut5 = any { step, actMut5ReintroduceDeadPortableBranch }
}
