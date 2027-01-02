// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team Adversarial Negative-Control Mutant Suite for ADR-0158:
//   - 6 clean end-to-end backend witnesses (metal, cuda, rocm, ascend, vulkan, cpu)
//   - 10 adversarial mutant violations proving EVERY key invariant bites!

module emmu_shortlist_c4_diamond_adversarial {
  import emmu_shortlist_c4_diamond.* from "./emmu_shortlist_c4_diamond"

  // --- Clean End-to-End Backend Witnesses ---
  run cleanMetalWitnessTest =
    init
      .then(selectBackend("metal", true))
      .then(prefillLineage(8, 20))
      .then(stageC4DiamondWave(2, 3, 7, 29))
      .then(verifyGreedyCert(100, 40, 1, 0))
      .expect(invAll and lmSkippedFull and salvageLen == 3)
      .then(stageC4DiamondWave(1, 2, 15, 30))
      .then(verifyGreedyCert(40, 90, 0, 1))
      .expect(invAll and fallbackTriggered and not(lmSkippedFull))

  run cleanCudaStochasticTest =
    init
      .then(selectBackend("cuda", true))
      .then(prefillLineage(12, 31))
      .then(stageC4DiamondWave(1, 3, 7, 18))
      .then(verifyStochasticInterval(1, 2, 90, 20, 10, 5))
      .expect(invAll and lmSkippedFull and exactOutputPreserved)

  run cleanRocmFallbackTest =
    init
      .then(selectBackend("rocm", true))
      .then(prefillLineage(4, 11))
      .then(stageC4DiamondWave(0, 2, 7, 9))
      .then(verifyStochasticInterval(4, 5, 50, 20, 30, 10))
      .expect(invAll and fallbackTriggered and exactOutputPreserved)

  run cleanAscendApproxOptInTest =
    init
      .then(selectBackend("ascend", false))
      .then(prefillLineage(8, 5))
      .then(stageC4DiamondWave(1, 3, 15, 29))
      .then(verifyGreedyCert(80, 30, 0, 0))
      .then(optInApproxKvGraft(980))
      .expect(invAll and approxKvReused)

  run cleanVulkanRollbackTest =
    init
      .then(selectBackend("vulkan", true))
      .then(prefillLineage(6, 11))
      .then(stageC4DiamondWave(2, 2, 7, 18))
      .then(rollbackWave)
      .expect(invAll and spineLen == 6 and mtpKvPos == 6)

  run cleanCpuSimdTest =
    init
      .then(selectBackend("cpu", true))
      .then(prefillLineage(4, 5))
      .then(stageC4DiamondWave(2, 2, 0, 2))
      .then(verifyGreedyCert(90, 90, 2, -1))
      .expect(invAll and lmSkippedFull and mtpKvPos == 7)

  // --- Red-Team Adversarial Negative-Control Mutants (MUST violate invariants!) ---

  // Mutant 1: Thick-C policy leak (policyBits != 0)
  run mutant1_policyLeakCaughtTest =
    init.then(all {
      policyBits' = 1,
      backend' = backend, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveProposals' = waveProposals, waveSize' = waveSize,
      mv8WeightPasses' = mv8WeightPasses, lmSkippedFull' = lmSkippedFull,
      certValid' = certValid, fallbackTriggered' = fallbackTriggered,
      exactOutputPreserved' = exactOutputPreserved, c4RootVisits' = c4RootVisits,
      salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv2_zeroPolicyC))

  // Mutant 2: Stale MTP KV pos out of sync with EMMU-KV spine
  run mutant2_staleMtpKvCaughtTest =
    init.then(prefillLineage(8, 5)).then(all {
      mtpKvPos' = 0,
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, savedSpine' = savedSpine, shortlist' = shortlist,
      waveProposals' = waveProposals, waveSize' = waveSize, mv8WeightPasses' = mv8WeightPasses,
      lmSkippedFull' = lmSkippedFull, certValid' = certValid,
      fallbackTriggered' = fallbackTriggered, exactOutputPreserved' = exactOutputPreserved,
      c4RootVisits' = c4RootVisits, salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv3_mtpKvSync))

  // Mutant 3: Shortlist exceeds bounded capacity
  run mutant3_shortlistOverflowCaughtTest =
    init.then(all {
      shortlist' = Set(0, 1, 2, 3, 4, 5, 6, 7, 8),
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      waveProposals' = waveProposals, waveSize' = waveSize, mv8WeightPasses' = mv8WeightPasses,
      lmSkippedFull' = lmSkippedFull, certValid' = certValid,
      fallbackTriggered' = fallbackTriggered, exactOutputPreserved' = exactOutputPreserved,
      c4RootVisits' = c4RootVisits, salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv5_shortlistCap))

  // Mutant 4: Proposed draft token dropped from shortlist
  run mutant4_uncoveredProposalCaughtTest =
    init.then(all {
      waveProposals' = Set(25),
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveSize' = 1, mv8WeightPasses' = 1,
      lmSkippedFull' = lmSkippedFull, certValid' = certValid,
      fallbackTriggered' = fallbackTriggered, exactOutputPreserved' = exactOutputPreserved,
      c4RootVisits' = c4RootVisits, salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv7_propCoverage))

  // Mutant 5: Skipping full LM-Head when certificate is INVALID
  run mutant5_uncertifiedSkipCaughtTest =
    init.then(all {
      lmSkippedFull' = true, certValid' = false,
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveProposals' = waveProposals, waveSize' = waveSize,
      mv8WeightPasses' = mv8WeightPasses, fallbackTriggered' = false,
      exactOutputPreserved' = exactOutputPreserved, c4RootVisits' = c4RootVisits,
      salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv8_certSkipGate))

  // Mutant 6: Broken diamond resolver visiting shared root TWICE
  run mutant6_c4DoubleRootCaughtTest =
    init.then(all {
      c4RootVisits' = 2,
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveProposals' = waveProposals, waveSize' = waveSize,
      mv8WeightPasses' = mv8WeightPasses, lmSkippedFull' = lmSkippedFull,
      certValid' = certValid, fallbackTriggered' = fallbackTriggered,
      exactOutputPreserved' = exactOutputPreserved, salvageLen' = salvageLen,
      salvageDeltaPos' = salvageDeltaPos, approxKvReused' = approxKvReused,
      lastCosine' = lastCosine, astSkeletonLen' = astSkeletonLen,
      neuralDraftLen' = neuralDraftLen, totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv10_c4SingleRt))

  // Mutant 7: Reusing unverified shifted KV while strictZeroUlp == true
  run mutant7_strictKvReuseCaughtTest =
    init.then(all {
      strictZeroUlp' = true, approxKvReused' = true,
      backend' = backend, policyBits' = 0, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveProposals' = waveProposals, waveSize' = waveSize,
      mv8WeightPasses' = mv8WeightPasses, lmSkippedFull' = lmSkippedFull,
      certValid' = certValid, fallbackTriggered' = fallbackTriggered,
      exactOutputPreserved' = exactOutputPreserved, c4RootVisits' = c4RootVisits,
      salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      lastCosine' = 990, astSkeletonLen' = astSkeletonLen,
      neuralDraftLen' = neuralDraftLen, totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv11_strictNoKv))

  // Mutant 8: Opt-in approximate KV graft below cosine threshold
  run mutant8_lowCosineGraftCaughtTest =
    init.then(selectBackend("cuda", false)).then(all {
      approxKvReused' = true, lastCosine' = 820,
      backend' = backend, policyBits' = 0, strictZeroUlp' = false, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveProposals' = waveProposals, waveSize' = waveSize,
      mv8WeightPasses' = mv8WeightPasses, lmSkippedFull' = lmSkippedFull,
      certValid' = certValid, fallbackTriggered' = fallbackTriggered,
      exactOutputPreserved' = exactOutputPreserved, c4RootVisits' = c4RootVisits,
      salvageLen' = 2, salvageDeltaPos' = 0,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv12_cosGate))

  // Mutant 9: Regressing mv8 single-pass into serial multi-pass reads
  run mutant9_mv8MultiPassCaughtTest =
    init.then(prefillLineage(4, 5)).then(stageC4DiamondWave(1, 3, 7, 9)).then(all {
      mv8WeightPasses' = 4,
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      shortlist' = shortlist, waveProposals' = waveProposals, waveSize' = waveSize,
      lmSkippedFull' = lmSkippedFull, certValid' = certValid,
      fallbackTriggered' = fallbackTriggered, exactOutputPreserved' = exactOutputPreserved,
      c4RootVisits' = c4RootVisits, salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv13_mv8OnePass))

  // Mutant 10: Out-of-vocab token injected into shortlist
  run mutant10_oobVocabCaughtTest =
    init.then(all {
      shortlist' = Set(0, 99),
      backend' = backend, policyBits' = 0, strictZeroUlp' = strictZeroUlp, epoch' = epoch,
      spineLen' = spineLen, mtpKvPos' = mtpKvPos, savedSpine' = savedSpine,
      waveProposals' = waveProposals, waveSize' = waveSize, mv8WeightPasses' = mv8WeightPasses,
      lmSkippedFull' = lmSkippedFull, certValid' = certValid,
      fallbackTriggered' = fallbackTriggered, exactOutputPreserved' = exactOutputPreserved,
      c4RootVisits' = c4RootVisits, salvageLen' = salvageLen, salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused, lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen, neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }).expect(not(inv6_shortlistVoc))
}
