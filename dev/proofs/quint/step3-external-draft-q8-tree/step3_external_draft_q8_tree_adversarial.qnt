// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite (1 clean witness + 8 mutants) for Stage XXI-3.

module step3_external_draft_q8_tree_adversarial {
  import step3_external_draft_q8_tree.* from "./step3_external_draft_q8_tree"

  run cleanWitnessTest = {
    init
      .then(attachDraft(BAD_VOCAB, TARGET_EOS))
      .expect(not(draftAttached) and invAll)
      .then(attachDraft(TARGET_VOCAB, TARGET_EOS))
      .expect(draftAttached and invAll)
      .then(openReq)
      .then(syncAfterDivergence)
      .then(proposeWave(2, 3, false))
      .then(syncAfterDivergence)
      .then(proposeWave(3, 2, true))
      .then(closeReq)
      .then(dispatchZeroCloneTree(2, 64))
      .expect(not(treeDispatched) and invAll)
      .then(dispatchZeroCloneTree(2, 128))
      .expect(treeDispatched and invAll)
      .then(dispatchZeroCloneTree(1, 128))
      .expect(treeDispatched and invAll)
      .then(dispatchZeroCloneTree(0, 64))
      .expect(treeDispatched and invAll)
  }

  // Mutant 1: Mismatched vocab draft admitted (e.g. Qwen2.5 151936 vs Qwen3.5 248320)
  run mutant1BadVocabAdmittedTest = {
    init.then(all {
      draftAttached' = true, draftVocab' = BAD_VOCAB, draftEos' = TARGET_EOS,
      activeReqs' = 0, liveDraftSeqs' = 0, liveDraftForks' = 0,
      targetLen' = 0, targetDivPos' = 0, draftLen' = 0, draftSynced' = true,
      slabMode' = 0, modelDk' = 128, hostSplMode' = 0, rootReadMode' = 0,
      childReadMode' = 0, ringWriteMode' = 0, ringWrittenBytes' = 0,
      treeDispatched' = false, faultClean' = true,
    }).expect(not(invVocabGuard))
  }

  // Mutant 2: Conflicting non-negative EOS admitted
  run mutant2BadEosAdmittedTest = {
    init.then(all {
      draftAttached' = true, draftVocab' = TARGET_VOCAB, draftEos' = 999,
      activeReqs' = 0, liveDraftSeqs' = 0, liveDraftForks' = 0,
      targetLen' = 0, targetDivPos' = 0, draftLen' = 0, draftSynced' = true,
      slabMode' = 0, modelDk' = 128, hostSplMode' = 0, rootReadMode' = 0,
      childReadMode' = 0, ringWriteMode' = 0, ringWrittenBytes' = 0,
      treeDispatched' = false, faultClean' = true,
    }).expect(not(invVocabGuard))
  }

  // Mutant 3: Draft KV desync (divergence index exceeds targetLen without rollback)
  run mutant3DraftDesyncTest = {
    init.then(attachDraft(TARGET_VOCAB, TARGET_EOS)).then(openReq).then(all {
      targetLen' = 2, draftLen' = 5, targetDivPos' = 4, draftSynced' = true,
      draftAttached' = true, draftVocab' = TARGET_VOCAB, draftEos' = TARGET_EOS,
      activeReqs' = 1, liveDraftSeqs' = 1, liveDraftForks' = 0,
      slabMode' = 2, modelDk' = 128, hostSplMode' = 2, rootReadMode' = 2,
      childReadMode' = 2, ringWriteMode' = 2, ringWrittenBytes' = 0,
      treeDispatched' = false, faultClean' = true,
    }).expect(not(invDraftSyncValid))
  }

  // Mutant 4: Leaked draft sequence after request completion
  run mutant4LeakedDraftSeqTest = {
    init.then(attachDraft(TARGET_VOCAB, TARGET_EOS)).then(openReq).then(all {
      activeReqs' = 0, liveDraftSeqs' = 1, liveDraftForks' = 0,
      draftAttached' = true, draftVocab' = TARGET_VOCAB, draftEos' = TARGET_EOS,
      targetLen' = 0, targetDivPos' = 0, draftLen' = 0, draftSynced' = true,
      slabMode' = 2, modelDk' = 128, hostSplMode' = 2, rootReadMode' = 2,
      childReadMode' = 2, ringWriteMode' = 2, ringWrittenBytes' = 0,
      treeDispatched' = false, faultClean' = true,
    }).expect(not(invNoResourceLeak))
  }

  // Mutant 5: Leaked COW fork when mid-tree expansion fails (missing dynamic-wind)
  run mutant5LeakedForkOnFaultTest = {
    init.then(attachDraft(TARGET_VOCAB, TARGET_EOS)).then(openReq).then(all {
      activeReqs' = 1, liveDraftSeqs' = 1, liveDraftForks' = 2,
      draftAttached' = true, draftVocab' = TARGET_VOCAB, draftEos' = TARGET_EOS,
      targetLen' = 2, targetDivPos' = 0, draftLen' = 0, draftSynced' = false,
      slabMode' = 2, modelDk' = 128, hostSplMode' = 2, rootReadMode' = 2,
      childReadMode' = 2, ringWriteMode' = 2, ringWrittenBytes' = 0,
      treeDispatched' = false, faultClean' = true,
    }).expect(not(invNoResourceLeak))
  }

  // Mutant 6 (BUG H-1): Host left spl.state_mode == 0 on Q8_0 (2) slab
  run mutant6BugH1HostStateModeZeroTest = {
    init.then(all {
      slabMode' = 2, modelDk' = 128, hostSplMode' = 0,
      rootReadMode' = 0, childReadMode' = 0, ringWriteMode' = 0,
      ringWrittenBytes' = CONV_BYTES + stateBytes(2),
      treeDispatched' = true,
      draftAttached' = false, draftVocab' = 0, draftEos' = -1,
      activeReqs' = 0, liveDraftSeqs' = 0, liveDraftForks' = 0,
      targetLen' = 0, targetDivPos' = 0, draftLen' = 0, draftSynced' = true,
      faultClean' = true,
    }).expect(not(invTreeModeSymmetry))
  }

  // Mutant 7 (BUG H-2 + H-3): Child read / ring write stayed FP32 on Q8_0 ring -> OOB overflow!
  run mutant7BugH2H3Q8RingOverflowTest = {
    init.then(all {
      slabMode' = 2, modelDk' = 128, hostSplMode' = 2,
      rootReadMode' = 2, childReadMode' = 0, ringWriteMode' = 0,
      ringWrittenBytes' = CONV_BYTES + stateBytes(0),
      treeDispatched' = true,
      draftAttached' = false, draftVocab' = 0, draftEos' = -1,
      activeReqs' = 0, liveDraftSeqs' = 0, liveDraftForks' = 0,
      targetLen' = 0, targetDivPos' = 0, draftLen' = 0, draftSynced' = true,
      faultClean' = true,
    }).expect(not(invTreeModeSymmetry) and not(invTreeRingNoOverflow))
  }

  // Mutant 8: Non-F32 zero-clone tree dispatched on unsupported d_k = 64
  run mutant8QuantizedUnsupportedDkTest = {
    init.then(all {
      slabMode' = 1, modelDk' = 64, hostSplMode' = 1,
      rootReadMode' = 1, childReadMode' = 1, ringWriteMode' = 1,
      ringWrittenBytes' = CONV_BYTES + stateBytes(1),
      treeDispatched' = true,
      draftAttached' = false, draftVocab' = 0, draftEos' = -1,
      activeReqs' = 0, liveDraftSeqs' = 0, liveDraftForks' = 0,
      targetLen' = 0, targetDivPos' = 0, draftLen' = 0, draftSynced' = true,
      faultClean' = true,
    }).expect(not(invTreeAdmission))
  }
}
