// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0098 Adversarial Red-Team Mutant Suite (6/6 Mutants Killed)
// for `emmu_unified_inference_os.qnt`.

module emmu_unified_inference_os_adversarial {
  import emmu_unified_inference_os.* from "./emmu_unified_inference_os"

  // M1: Cross-payload expansion overflows unified 6-payload EMMU budget
  action mutantM1SixPayloadOverflow = all {
    mKv' = mKv + 2048,
    mGdn' = mGdn,
    mExp' = mExp,
    mSym' = mSym,
    mLora' = mLora,
    mCap' = mCap,
    gdnAcceptedCursor' = gdnAcceptedCursor,
    gdnDraftPending' = gdnDraftPending,
    planeASeqGen' = planeASeqGen,
    activeTier' = activeTier,
    remoteSyncBytes' = remoteSyncBytes,
    deepepBaselineBytes' = deepepBaselineBytes,
    rlvrSingleMb' = rlvrSingleMb,
    rlvrMultiProcMb' = rlvrMultiProcMb,
    rollbacks' = rollbacks,
    quarantined' = quarantined,
    leverActive' = leverActive,
    cLinesInBasisModel' = cLinesInBasisModel,
  }

  // M2: Hybrid GDN speculative rollback underflows accepted cursor (< 0)
  action mutantM2GdnCursorUnderflow = all {
    mKv' = mKv,
    mGdn' = mGdn,
    mExp' = mExp,
    mSym' = mSym,
    mLora' = mLora,
    mCap' = mCap,
    gdnAcceptedCursor' = -1,
    gdnDraftPending' = 0,
    planeASeqGen' = planeASeqGen,
    activeTier' = activeTier,
    remoteSyncBytes' = remoteSyncBytes,
    deepepBaselineBytes' = deepepBaselineBytes,
    rlvrSingleMb' = rlvrSingleMb,
    rlvrMultiProcMb' = rlvrMultiProcMb,
    rollbacks' = rollbacks,
    quarantined' = quarantined,
    leverActive' = leverActive,
    cLinesInBasisModel' = cLinesInBasisModel,
  }

  // M3: Invalid non-UMA physical stratum tier (> 3)
  action mutantM3InvalidStratumTier = all {
    mKv' = mKv,
    mGdn' = mGdn,
    mExp' = mExp,
    mSym' = mSym,
    mLora' = mLora,
    mCap' = mCap,
    gdnAcceptedCursor' = gdnAcceptedCursor,
    gdnDraftPending' = gdnDraftPending,
    planeASeqGen' = planeASeqGen,
    activeTier' = 7,
    remoteSyncBytes' = remoteSyncBytes,
    deepepBaselineBytes' = deepepBaselineBytes,
    rlvrSingleMb' = rlvrSingleMb,
    rlvrMultiProcMb' = rlvrMultiProcMb,
    rollbacks' = rollbacks,
    quarantined' = quarantined,
    leverActive' = leverActive,
    cLinesInBasisModel' = cLinesInBasisModel,
  }

  // M4: Remote synchronous bytes exceed DeepEP All-to-All baseline (amplification bug)
  action mutantM4RemoteTrafficAmplify = all {
    mKv' = mKv,
    mGdn' = mGdn,
    mExp' = mExp,
    mSym' = mSym,
    mLora' = mLora,
    mCap' = mCap,
    gdnAcceptedCursor' = gdnAcceptedCursor,
    gdnDraftPending' = gdnDraftPending,
    planeASeqGen' = planeASeqGen,
    activeTier' = activeTier,
    remoteSyncBytes' = deepepBaselineBytes + 128,
    deepepBaselineBytes' = deepepBaselineBytes,
    rlvrSingleMb' = rlvrSingleMb,
    rlvrMultiProcMb' = rlvrMultiProcMb,
    rollbacks' = rollbacks,
    quarantined' = quarantined,
    leverActive' = leverActive,
    cLinesInBasisModel' = cLinesInBasisModel,
  }

  // M5: Hand-coded C creep — adding C lines for an in-basis model (breaks Red-Line 3!)
  action mutantM5HandCodedCCreep = all {
    mKv' = mKv,
    mGdn' = mGdn,
    mExp' = mExp,
    mSym' = mSym,
    mLora' = mLora,
    mCap' = mCap,
    gdnAcceptedCursor' = gdnAcceptedCursor,
    gdnDraftPending' = gdnDraftPending,
    planeASeqGen' = planeASeqGen,
    activeTier' = activeTier,
    remoteSyncBytes' = remoteSyncBytes,
    deepepBaselineBytes' = deepepBaselineBytes,
    rlvrSingleMb' = rlvrSingleMb,
    rlvrMultiProcMb' = rlvrMultiProcMb,
    rollbacks' = rollbacks,
    quarantined' = quarantined,
    leverActive' = leverActive,
    cLinesInBasisModel' = 120,
  }

  // M6: Re-enable lever after 3 rollbacks (breaks ADR-0081 sticky quarantine!)
  action mutantM6BypassStickyQuarantine = all {
    mKv' = mKv,
    mGdn' = mGdn,
    mExp' = mExp,
    mSym' = mSym,
    mLora' = mLora,
    mCap' = mCap,
    gdnAcceptedCursor' = gdnAcceptedCursor,
    gdnDraftPending' = gdnDraftPending,
    planeASeqGen' = planeASeqGen,
    activeTier' = activeTier,
    remoteSyncBytes' = remoteSyncBytes,
    deepepBaselineBytes' = deepepBaselineBytes,
    rlvrSingleMb' = rlvrSingleMb,
    rlvrMultiProcMb' = rlvrMultiProcMb,
    rollbacks' = MAX_ROLLBACKS + 1,
    quarantined' = true,
    leverActive' = true,
    cLinesInBasisModel' = cLinesInBasisModel,
  }

  action stepM1 = any { step, mutantM1SixPayloadOverflow }
  action stepM2 = any { step, mutantM2GdnCursorUnderflow }
  action stepM3 = any { step, mutantM3InvalidStratumTier }
  action stepM4 = any { step, mutantM4RemoteTrafficAmplify }
  action stepM5 = any { step, mutantM5HandCodedCCreep }
  action stepM6 = any { step, mutantM6BypassStickyQuarantine }
}
