// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `dfa_lockfree_cas_lineage_mla_and_format_bounds` (7 negative mutants).

module dfa_lockfree_cas_lineage_mla_and_format_bounds_adversarial {
  import dfa_lockfree_cas_lineage_mla_and_format_bounds.* from "./dfa_lockfree_cas_lineage_mla_and_format_bounds"

  // Mutant 1: Losing CAS worker leaks its thread-local bitset (`dfaLiveBitsets > dfaCasWinners`).
  action mutantDfaCasLeakLoser = all {
    dfaCasTotalCandidates' = dfaCasTotalCandidates + 4,
    dfaCasWinners' = dfaCasWinners + 1,
    dfaCasLosersFreed' = dfaCasLosersFreed + 2,
    dfaLiveBitsets' = dfaLiveBitsets + 2,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe, dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla, mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize, mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta, mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture, mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe, fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Mutant 2: Fast-path cache hit returns cached bitset to mismatched `vocab_size` caller.
  action mutantDfaVocabMismatchBypass = all {
    dfaVocabMatchSafe' = false,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe, dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates, dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed, dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla, mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize, mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta, mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture, mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe, fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Mutant 3: Specials OOM continues with NULL bitmap, silently permitting non-EOS specials.
  action mutantDfaOomSpecialBypass = all {
    dfaSpecialsOomSafe' = false,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaVocabMatchSafe' = dfaVocabMatchSafe, dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates, dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed, dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla, mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize, mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta, mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture, mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe, fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Mutant 4: CUDA Lineage-MLA SMEM exceeds 48 KiB CTA limit.
  action mutantMlaLineageSmemOverflow = all {
    mlaSmemBytes' = 65536,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe, dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates, dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed, dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla, mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize, mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta,
    mlaCudaGraphCapture' = mlaCudaGraphCapture, mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe, fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Mutant 5: Dense CUDA Lineage-MLA launched while DSA sparse top-k (`>= 2`) is active.
  action mutantMlaLineageUnderSparseDsa = all {
    mlaSparseTopk' = 3,
    mlaLineageActive' = true,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe, dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates, dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed, dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla,
    mlaBatchSize' = mlaBatchSize, mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes, mlaCudaGraphCapture' = mlaCudaGraphCapture,
    mlaCtaCnt' = mlaCtaCnt, mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe, fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Mutant 6: CUDA Graph capture remains enabled during dynamic Lineage-MLA wave.
  action mutantMlaLineageWithCudaGraph = all {
    mlaLineageActive' = true,
    mlaCudaGraphCapture' = true,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe, dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates, dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed, dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla, mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize, mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes, mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe, fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Mutant 7: Frontier Safetensors MLA/SSM unchecked mmap span overflow bypasses guard.
  action mutantFrontierStSpanOverflow = all {
    stMlaSsmSpanSafe' = false,
    dfaStatesBounded' = dfaStatesBounded, dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe, dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates, dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed, dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp, bit27LineageMla' = bit27LineageMla, mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize, mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta, mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture, mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks, mlaSavedSlabs' = mlaSavedSlabs,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers, fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  run testMutant1DfaCasLeakLoserCaught =
    init.then(mutantDfaCasLeakLoser).expect(not(invDfaLockFreeCasSecurity))

  run testMutant2DfaVocabMismatchCaught =
    init.then(mutantDfaVocabMismatchBypass).expect(not(invDfaLockFreeCasSecurity))

  run testMutant3DfaOomSpecialBypassCaught =
    init.then(mutantDfaOomSpecialBypass).expect(not(invDfaLockFreeCasSecurity))

  run testMutant4MlaLineageSmemOverflowCaught =
    init.then(dispatchCudaLineageMla(8, 0, true, 6)).then(mutantMlaLineageSmemOverflow)
      .expect(not(invCudaLineageMlaSafety))

  run testMutant5MlaLineageUnderSparseDsaCaught =
    init.then(mutantMlaLineageUnderSparseDsa).expect(not(invCudaLineageMlaSafety))

  run testMutant6MlaLineageWithCudaGraphCaught =
    init.then(mutantMlaLineageWithCudaGraph).expect(not(invCudaLineageMlaSafety))

  run testMutant7FrontierStSpanOverflowCaught =
    init.then(mutantFrontierStSpanOverflow).expect(not(invFrontierFormatBounds))
}
