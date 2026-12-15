// Global runtime fallback `with-catch` atomic fault accounting safety model
// with 5 adversarial negative mutants (red-team falsification suite).

module global_runtime_fallback_catch_accounting_safety_negative_mutants {
  var faultCount: int
  var resetCleared: int
  var caughtTotal: int
  var happyPathCalls: int
  var happyPathClosures: int
  var multiValueCaught: int
  var multiValueAccounted: int
  var syntaxProbesRun: int
  var silentRuntimeCatches: int
  var shapePreserved: bool

  action init = all {
    faultCount' = 0,
    resetCleared' = 0,
    caughtTotal' = 0,
    happyPathCalls' = 0,
    happyPathClosures' = 0,
    multiValueCaught' = 0,
    multiValueAccounted' = 0,
    syntaxProbesRun' = 0,
    silentRuntimeCatches' = 0,
    shapePreserved' = true,
  }

  action execHappyPath = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal,
    happyPathCalls' = happyPathCalls + 1,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  action execSimpleFallback = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  action execMultiValFallback = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught + 1,
    multiValueAccounted' = multiValueAccounted + 1,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  action resetFaultCount = all {
    faultCount' = 0,
    resetCleared' = resetCleared + faultCount,
    caughtTotal' = caughtTotal,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  action runSyntaxImportProbe = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun + 1,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  action step = any {
    execHappyPath,
    execSimpleFallback,
    execMultiValFallback,
    resetFaultCount,
    runSyntaxImportProbe,
  }

  // Mutant 1: silent constant fallback swallows exception without incrementing faultCount
  action mut1SilentSwallow = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  // Mutant 2: fallback corrupts return shape (e.g. returns void instead of #f/0/""/'())
  action mut2ShapeCorruption = all {
    faultCount' = faultCount + 1,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = false,
  }

  // Mutant 3: local-capturing multi-value fallback forgets to invoke %record-fault!
  action mut3MultiValUnaccounted = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal + 1,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught + 1,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  // Mutant 4: happy path allocates closure / spuriously mutates fault counter
  action mut4HappyPathSpuriousClosure = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal,
    happyPathCalls' = happyPathCalls + 1,
    happyPathClosures' = happyPathClosures + 1,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches,
    shapePreserved' = shapePreserved,
  }

  // Mutant 5: runtime module introduces a raw silent with-catch boundary
  action mut5SilentRuntimeRegression = all {
    faultCount' = faultCount,
    resetCleared' = resetCleared,
    caughtTotal' = caughtTotal,
    happyPathCalls' = happyPathCalls,
    happyPathClosures' = happyPathClosures,
    multiValueCaught' = multiValueCaught,
    multiValueAccounted' = multiValueAccounted,
    syntaxProbesRun' = syntaxProbesRun,
    silentRuntimeCatches' = silentRuntimeCatches + 1,
    shapePreserved' = shapePreserved,
  }

  action stepMut1 = any { step, mut1SilentSwallow }
  action stepMut2 = any { step, mut2ShapeCorruption }
  action stepMut3 = any { step, mut3MultiValUnaccounted }
  action stepMut4 = any { step, mut4HappyPathSpuriousClosure }
  action stepMut5 = any { step, mut5SilentRuntimeRegression }

  val inv = and {
    faultCount + resetCleared == caughtTotal,
    happyPathClosures == 0,
    multiValueAccounted == multiValueCaught,
    multiValueCaught <= caughtTotal,
    silentRuntimeCatches == 0,
    shapePreserved,
  }
}
