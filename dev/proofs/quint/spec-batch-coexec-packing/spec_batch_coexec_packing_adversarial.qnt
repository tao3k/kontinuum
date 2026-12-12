// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial negative-control mutant suite for Quint Spec #55
// (`spec_batch_coexec_packing.qnt`, ADR-0046). Every mutant violates one
// safety invariant and MUST be caught.

module spec_batch_coexec_packing_adversarial {
  import spec_batch_coexec_packing.* from "./spec_batch_coexec_packing"

  action mutantStaleNullDraft = all {
    waveCount' = 1,
    stagedDraftLen' = stagedDraftLen.set(0, 2),
    stagedNullDraft' = stagedNullDraft.set(0, true),
    stagedHistOomDropped' = false,
    dfaActive' = dfaActive,
    dfaEnforced' = dfaEnforced,
    totalRows' = 0,
    liveScratches' = 0,
    liveTmpMasks' = 0,
    staleDraftUsed' = false,
  }

  action mutantSilentOomDrop = all {
    waveCount' = 1,
    stagedDraftLen' = stagedDraftLen,
    stagedNullDraft' = stagedNullDraft,
    stagedHistOomDropped' = true,
    dfaActive' = dfaActive,
    dfaEnforced' = dfaEnforced,
    totalRows' = 0,
    liveScratches' = 0,
    liveTmpMasks' = 0,
    staleDraftUsed' = false,
  }

  action mutantOverflowMaxBatch = all {
    waveCount' = 0,
    stagedDraftLen' = stagedDraftLen,
    stagedNullDraft' = stagedNullDraft,
    stagedHistOomDropped' = false,
    dfaActive' = dfaActive,
    dfaEnforced' = dfaEnforced,
    totalRows' = MAX_BATCH + 1,
    liveScratches' = 0,
    liveTmpMasks' = 0,
    staleDraftUsed' = false,
  }

  action mutantLeakTmpMasks = all {
    waveCount' = 0,
    stagedDraftLen' = stagedDraftLen,
    stagedNullDraft' = stagedNullDraft,
    stagedHistOomDropped' = false,
    dfaActive' = dfaActive,
    dfaEnforced' = dfaEnforced,
    totalRows' = 0,
    liveScratches' = 0,
    liveTmpMasks' = 2,
    staleDraftUsed' = false,
  }

  action mutantDfaBypass = all {
    waveCount' = 0,
    stagedDraftLen' = stagedDraftLen,
    stagedNullDraft' = stagedNullDraft,
    stagedHistOomDropped' = false,
    dfaActive' = dfaActive.set(0, true),
    dfaEnforced' = dfaEnforced.set(0, false),
    totalRows' = 1,
    liveScratches' = 0,
    liveTmpMasks' = 0,
    staleDraftUsed' = false,
  }

  run testMutant1StaleNullDraftCaught =
    init.then(mutantStaleNullDraft).expect(not(invNoStaleNullDraft))

  run testMutant2SilentOomDropCaught =
    init.then(mutantSilentOomDrop).expect(not(invNoSilentHistOomDrop))

  run testMutant3OverflowMaxBatchCaught =
    init.then(mutantOverflowMaxBatch).expect(not(invTotalRowsBounded))

  run testMutant4LeakTmpMasksCaught =
    init.then(mutantLeakTmpMasks).expect(not(invZeroResourceLeaks))

  run testMutant5DfaBypassCaught =
    init.then(mutantDfaBypass).expect(not(invDfaNeverBypassed))
}
