// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `frontier_loaders_tier3_fanout_and_cuda_split_mla_q8` (7 negative mutants).

module frontier_loaders_tier3_fanout_and_cuda_split_mla_q8_adversarial {
  import frontier_loaders_tier3_fanout_and_cuda_split_mla_q8.* from "./frontier_loaders_tier3_fanout_and_cuda_split_mla_q8"

  // Mutant 1: Unchecked MXFP4 paired span bypasses mmap length check.
  action mutantMxfp4OobPair = all {
    mxfp4PairSafe' = false,
    fp8BlockSizeSafe' = fp8BlockSizeSafe, tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp, bit25SplitkMla' = bit25SplitkMla, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos, mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes, mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active, gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc, hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail, tier3BitExact' = tier3BitExact,
  }

  // Mutant 2: Negative or zero 2D FP8 `weight_block_size` bypasses strict parser.
  action mutantFp8NegBlockSize = all {
    fp8BlockSizeSafe' = false,
    mxfp4PairSafe' = mxfp4PairSafe, tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp, bit25SplitkMla' = bit25SplitkMla, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos, mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes, mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active, gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc, hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail, tier3BitExact' = tier3BitExact,
  }

  // Mutant 3: Tier-3 disk KV follows symlink or accepts non-zero reserved header word.
  action mutantTier3SymlinkOrReservedWord = all {
    tier3DiskSecuritySafe' = false,
    mxfp4PairSafe' = mxfp4PairSafe, fp8BlockSizeSafe' = fp8BlockSizeSafe,
    audit0Ulp' = audit0Ulp, bit25SplitkMla' = bit25SplitkMla, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos, mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes, mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active, gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc, hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail, tier3BitExact' = tier3BitExact,
  }

  // Mutant 4: CUDA Split-8 Flash-MLA SMEM exceeds 48 KiB CTA budget.
  action mutantMlaSplitkSmemOverflow = all {
    mlaSmemBytes' = 65536,
    mxfp4PairSafe' = mxfp4PairSafe, fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp, bit25SplitkMla' = bit25SplitkMla, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos, mlaSplitkActive' = mlaSplitkActive,
    mlaExactCover' = mlaExactCover, gdnQ8Active' = gdnQ8Active, gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc, hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail, tier3BitExact' = tier3BitExact,
  }

  // Mutant 5: CUDA Split-8 Flash-MLA activated despite cleared DAG bit 25.
  action mutantMlaSplitkBypassBit25 = all {
    bit25SplitkMla' = false,
    mlaSplitkActive' = true,
    mxfp4PairSafe' = mxfp4PairSafe, fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos,
    mlaSmemBytes' = mlaSmemBytes, mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active, gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc, hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail, tier3BitExact' = tier3BitExact,
  }

  // Mutant 6: Lossy Split-SoA Q8_0 GDN state activated under Audit0ULP custody.
  action mutantGdnQ8UnderAudit0Ulp = all {
    audit0Ulp' = true,
    gdnQ8Active' = true,
    mxfp4PairSafe' = mxfp4PairSafe, fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    bit25SplitkMla' = bit25SplitkMla, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos, mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes, mlaExactCover' = mlaExactCover,
    gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc, hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail, tier3BitExact' = tier3BitExact,
  }

  // Mutant 7: Speculative parallel Tier-3 hydrate leaks trailing slabs past first miss.
  action mutantTier3HydrateLeakTrailing = all {
    hydrateTotalAlloc' = 6,
    hydrateKeptPrefix' = 2,
    hydrateReleasedTrail' = 1,
    mxfp4PairSafe' = mxfp4PairSafe, fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp, bit25SplitkMla' = bit25SplitkMla, bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk, mlaMaxPos' = mlaMaxPos, mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes, mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active, gdnQ8RatioValid' = gdnQ8RatioValid,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    tier3BitExact' = tier3BitExact,
  }

  run testMutant1Mxfp4OobPairCaught =
    init.then(mutantMxfp4OobPair).expect(not(invFrontierAndTier3Security))

  run testMutant2Fp8NegBlockSizeCaught =
    init.then(mutantFp8NegBlockSize).expect(not(invFrontierAndTier3Security))

  run testMutant3Tier3SymlinkCaught =
    init.then(mutantTier3SymlinkOrReservedWord).expect(not(invFrontierAndTier3Security))

  run testMutant4MlaSplitkSmemOverflowCaught =
    init.then(dispatchCudaMlaStep(255, 0)).then(mutantMlaSplitkSmemOverflow)
      .expect(not(invCudaSplitkMlaSafety))

  run testMutant5MlaSplitkBypassBit25Caught =
    init.then(mutantMlaSplitkBypassBit25).expect(not(invCudaSplitkMlaSafety))

  run testMutant6GdnQ8UnderAudit0UlpCaught =
    init.then(mutantGdnQ8UnderAudit0Ulp).expect(not(invCudaGdnQ8Custody))

  run testMutant7Tier3HydrateLeakCaught =
    init.then(dispatchFanoutTier3Wave(4)).then(mutantTier3HydrateLeakTrailing)
      .expect(not(invFanoutTier3Conservation))
}
