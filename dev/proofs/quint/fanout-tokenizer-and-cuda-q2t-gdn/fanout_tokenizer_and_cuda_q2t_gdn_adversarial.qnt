// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `fanout_tokenizer_and_cuda_q2t_gdn` (7 negative mutants).

module fanout_tokenizer_and_cuda_q2t_gdn_adversarial {
  import fanout_tokenizer_and_cuda_q2t_gdn.* from "./fanout_tokenizer_and_cuda_q2t_gdn"

  // Mutant 1: Hardcoded `<` special check drops `[INST]` / `[/INST]` from bitmap.
  action mutantOnlyLtSpecialMask = all {
    hasBracketSpecialMask' = false,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation, bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask, utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp, bit20Q2t' = bit20Q2t, bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched, gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // Mutant 2: Malformed UTF-8 swallows adjacent special-token lead byte.
  action mutantMalformedUtf8SwallowsSpecial = all {
    utf8FallbackSafe' = false,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation, bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask, hasBracketSpecialMask' = hasBracketSpecialMask,
    audit0Ulp' = audit0Ulp, bit20Q2t' = bit20Q2t, bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched, gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // Mutant 3: Overlapping flat output slices across fan-out worker lanes.
  action mutantFanoutSliceOverlap = all {
    sliceOverlapViolation' = true,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask, hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp, bit20Q2t' = bit20Q2t, bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched, gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // Mutant 4: W=4 tokenization/hashing drifts from W=1 deterministic output.
  action mutantFanoutParityDrift = all {
    bitExactParity' = false,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation,
    hasLtSpecialMask' = hasLtSpecialMask, hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp, bit20Q2t' = bit20Q2t, bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched, gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // Mutant 5: Dispatches CUDA Split-SoA Q2T even though DAG bit 20 is cleared.
  action mutantBypassQ2tDagBit = all {
    bit20Q2t' = false,
    q2tDispatched' = true,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation, bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask, hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp, bit21GdnF16' = bit21GdnF16,
    gdnF16Active' = gdnF16Active, slabAligned64' = slabAligned64,
  }

  // Mutant 6: Forges CUDA FP16 GDN state activation under Audit0ULP custody.
  action mutantGdnF16UnderAudit0Ulp = all {
    audit0Ulp' = true,
    bit21GdnF16' = true,
    gdnF16Active' = true,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation, bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask, hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    bit20Q2t' = bit20Q2t, q2tDispatched' = q2tDispatched,
    slabAligned64' = slabAligned64,
  }

  // Mutant 7: Unaligned hybrid SSM slab layout violates 64B cacheline boundary.
  action mutantUnalignedHybridSlab = all {
    slabAligned64' = false,
    phase' = phase, poolEpoch' = poolEpoch, workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices, completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation, bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask, hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp, bit20Q2t' = bit20Q2t, bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched, gdnF16Active' = gdnF16Active,
  }

  run testMutant1OnlyLtMaskCaught =
    init.then(mutantOnlyLtSpecialMask).expect(not(invTokenizerSpecialAndUtf8Safety))

  run testMutant2Utf8SwallowCaught =
    init.then(mutantMalformedUtf8SwallowsSpecial).expect(not(invTokenizerSpecialAndUtf8Safety))

  run testMutant3SliceOverlapCaught =
    init.then(dispatchFanoutTokenizeWave(4)).then(mutantFanoutSliceOverlap)
      .expect(not(invFanoutDisjointAndBitExact))

  run testMutant4ParityDriftCaught =
    init.then(dispatchFanoutTokenizeWave(4)).then(mutantFanoutParityDrift)
      .expect(not(invFanoutDisjointAndBitExact))

  run testMutant5BypassQ2tBitCaught =
    init.then(mutantBypassQ2tDagBit).expect(not(invQ2tLosslessAndAligned))

  run testMutant6GdnF16AuditCaught =
    init.then(mutantGdnF16UnderAudit0Ulp).expect(not(invCudaGdnF16Custody))

  run testMutant7UnalignedSlabCaught =
    init.then(mutantUnalignedHybridSlab).expect(not(invQ2tLosslessAndAligned))
}
