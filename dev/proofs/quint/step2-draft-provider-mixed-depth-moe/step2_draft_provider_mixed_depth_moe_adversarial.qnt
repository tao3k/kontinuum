// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Suite for ADR-0071 Step 2 (Stage XXI-2):
//   M1: BUG E — root-only cold tree falsely reports phantom max_w=7 drafts
//   M2: Mixed-depth skips Coda restore for hard row before RESUME_CORE1 -> corrupt epoch 99
//   M3: Mixed-depth wrongly restores Coda for easy row -> loses T=1 Coda state
//   M4: Mixed-depth exits all-easy without advising coda backup buffer idle
//   M5: BUG F — post-mutation fault returns retryable -1 instead of fatal -2
//   M6: BUG F2 — post-mutation fault strands dirty coda backup buffer
//   M7: MoE Strata evicts a pinned expert (use-after-evict)
//   M8: BUG G — MoE Lookahead actor dies on unhandled bad call

module step2_draft_provider_mixed_depth_moe_adversarial {
  import step2_draft_provider_mixed_depth_moe.* from "./step2_draft_provider_mixed_depth_moe"

  // Clean witness: mixed batch (easy, hard, easy) + cold topk_tree + MoE pin/unpin/reclaim
  run cleanMixedDepthAndMoeTest =
    init
      .then(actProposeDraft(1, 1, 7))
      .then(all { assert(lastProvider == "topk_tree"), assert(lastReportedDrafts == 6), assert(invAll), actMoePin(2) })
      .then(actRunT1Capture(false, true, false))
      .then(actRestoreHardCoda)
      .then(actResumeCore1Hard)
      .then(all { assert(invAll), assert(reqUsedPass.get(0) == 1), assert(reqUsedPass.get(1) == 3), actMoeUnpinAll })
      .then(actMoeReclaimUnpinned)
      .then(actMoeActorBadCall)
      .then(actResetWave)
      .then(all { assert(invAll), assert(moeHotCount == 0), actProposeDraft(1, 1, 1) })
      .then(all { assert(lastReportedDrafts == 0), assert(invAll), actFailPreMutation })
      .then(all { assert(lastRc == -1), assert(invAll), actResetWave })

  // M1: BUG E — cold root-only tree claims 7 phantom drafts
  run mutantBugEPhantomDraftsTest =
    init
      .then(all {
        lastProvider' = "root_only",
        lastTreeNodes' = 1,
        lastReportedDrafts' = 7,
        phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
        codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
        reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount,
        moeActorAlive' = moeActorAlive, moeEvictedPinned' = moeEvictedPinned,
      })
      .then(all { assert(not(invExactDraftAccounting)), init })

  // M2: Hard row runs RESUME_CORE1 without restoring pre-step Coda -> double-Coda corruption
  run mutantHardMissingCodaRestoreTest =
    init
      .then(actRunT1Capture(false, true, false))
      .then(all {
        phase' = "done",
        anyCommitted' = true,
        codaBufDirty' = false,
        lastRc' = 0,
        reqCodaEpoch' = Map(0 -> 1, 1 -> 99, 2 -> 1),
        reqUsedPass' = Map(0 -> 1, 1 -> 3, 2 -> 1),
        mutatedSsm' = mutatedSsm, reqHard' = reqHard,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount,
        moeActorAlive' = moeActorAlive, moeEvictedPinned' = moeEvictedPinned,
      })
      .then(all { assert(not(invNoCodaCorruption)), init })

  // M3: Easy row wrongly gets Coda rolled back to epoch 0
  run mutantEasyWrongCodaRollbackTest =
    init
      .then(actRunT1Capture(false, true, false))
      .then(all {
        phase' = "done",
        anyCommitted' = true,
        codaBufDirty' = false,
        lastRc' = 0,
        reqCodaEpoch' = Map(0 -> 0, 1 -> 2, 2 -> 1),
        reqUsedPass' = Map(0 -> 1, 1 -> 3, 2 -> 1),
        mutatedSsm' = mutatedSsm, reqHard' = reqHard,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount,
        moeActorAlive' = moeActorAlive, moeEvictedPinned' = moeEvictedPinned,
      })
      .then(all { assert(not(invMixedDepthCodaExact)), init })

  // M4: All-easy fast exit forgets to advise coda backup buffer idle
  run mutantAllEasyLeaksCodaBufTest =
    init
      .then(actRunT1Capture(false, false, false))
      .then(all {
        phase' = "done",
        anyCommitted' = true,
        codaBufDirty' = true,
        lastRc' = 0,
        mutatedSsm' = mutatedSsm, reqHard' = reqHard,
        reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount,
        moeActorAlive' = moeActorAlive, moeEvictedPinned' = moeEvictedPinned,
      })
      .then(all { assert(not(invCodaBufCleanedAtExit)), init })

  // M5: BUG F — fault after in-place T=1 SSM mutation returns retryable -1
  run mutantBugFRetryableAfterMutationTest =
    init
      .then(actRunT1Capture(true, false, false))
      .then(all {
        phase' = "fault",
        codaBufDirty' = false,
        lastRc' = -1,
        mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted, reqHard' = reqHard,
        reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount,
        moeActorAlive' = moeActorAlive, moeEvictedPinned' = moeEvictedPinned,
      })
      .then(all { assert(not(invFailClosedCustody)), init })

  // M6: BUG F2 — fault strands dirty coda backup buffer
  run mutantBugFDirtyCodaOnFaultTest =
    init
      .then(actRunT1Capture(true, false, false))
      .then(all {
        phase' = "fault",
        codaBufDirty' = true,
        lastRc' = -2,
        mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted, reqHard' = reqHard,
        reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount,
        moeActorAlive' = moeActorAlive, moeEvictedPinned' = moeEvictedPinned,
      })
      .then(all { assert(not(invCodaBufCleanedAtExit)), init })

  // M7: MoE Strata evicts while pins > 0 (use-after-evict)
  run mutantMoeEvictPinnedTest =
    init
      .then(actMoePin(2))
      .then(all {
        moeHotCount' = 1,
        moePinnedCount' = 2,
        moeEvictedPinned' = true,
        moeActorAlive' = true,
        phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
        codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
        reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
      })
      .then(all { assert(not(invMoeStrataBoundedAndSafe)), init })

  // M8: BUG G — MoE lookahead actor crashes without error reply
  run mutantBugGMoeActorCrashTest =
    init
      .then(all {
        moeActorAlive' = false,
        moeHotCount' = moeHotCount, moePinnedCount' = moePinnedCount, moeEvictedPinned' = moeEvictedPinned,
        phase' = phase, mutatedSsm' = mutatedSsm, anyCommitted' = anyCommitted,
        codaBufDirty' = codaBufDirty, lastRc' = lastRc, reqHard' = reqHard,
        reqCodaEpoch' = reqCodaEpoch, reqUsedPass' = reqUsedPass,
        lastProvider' = lastProvider, lastTreeNodes' = lastTreeNodes, lastReportedDrafts' = lastReportedDrafts,
      })
      .then(all { assert(not(invMoeStrataBoundedAndSafe)), init })
}
