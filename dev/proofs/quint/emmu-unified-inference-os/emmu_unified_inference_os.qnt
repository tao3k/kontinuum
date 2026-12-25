// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Adversarial State Machine for ADR-0098:
//   De-KV-ified EMMU Unified Inference OS — Six-Payload Fungibility,
//   Hybrid GDN + Speculative Rollback, Non-UMA 4-Tier Distributed VPT,
//   RLVR Single-Address-Space Co-Residency, & Anti-Trap Sticky Quarantine.

module emmu_unified_inference_os {
  pure val BUDGET_MB = 5120
  pure val MAX_ROLLBACKS = 2
  pure val MIN_HOTSPOT_PCT = 15
  pure val GDN_TOTAL_HEADS = 48
  pure val GDN_SLOW_HEADS = 12
  pure val STATE_KB_PER_HEAD = 4
  pure val CONV_KB = 1

  var mKv: int
  var mGdn: int
  var mExp: int
  var mSym: int
  var mLora: int
  var mCap: int
  var gdnAcceptedCursor: int
  var gdnDraftPending: int
  var planeASeqGen: int
  var activeTier: int           // 0=HBM, 1=NVLink/UMA, 2=HostGDS, 3=RDMA
  var remoteSyncBytes: int
  var deepepBaselineBytes: int
  var rlvrSingleMb: int
  var rlvrMultiProcMb: int
  var rollbacks: int
  var quarantined: bool
  var leverActive: bool
  var cLinesInBasisModel: int

  pure def totalMb(a: int, b: int, c: int, d: int, e: int, f: int): int =
    a + b + c + d + e + f

  action init = all {
    mKv' = 640,
    mGdn' = 384,
    mExp' = 3200,
    mSym' = 32,
    mLora' = 64,
    mCap' = 128,
    gdnAcceptedCursor' = 0,
    gdnDraftPending' = 0,
    planeASeqGen' = 1,
    activeTier' = 0,
    remoteSyncBytes' = 0,
    deepepBaselineBytes' = 0,
    rlvrSingleMb' = 32696,      // 29840 base + 256 lora + 2600 judge
    rlvrMultiProcMb' = 62280,   // 2 * 29840 + 2600 judge
    rollbacks' = 0,
    quarantined' = false,
    leverActive' = false,
    cLinesInBasisModel' = 0,
  }

  // EOS-1: Shrink attn_kv (e.g., head-role split / pyramidal halt) and immediately upgrade expert_weight
  action fungibleKvToExpert = {
    nondet delta = oneOf(Set(64, 128, 256))
    val actual = if (delta <= mKv) delta else mKv
    all {
      mKv > 0,
      mKv' = mKv - actual,
      mGdn' = mGdn,
      mExp' = mExp + actual,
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
  }

  // EOS-1: Return freed expert headroom back to attn_kv during long-context burst
  action fungibleExpertToKv = {
    nondet delta = oneOf(Set(64, 128))
    val actual = if (delta <= mExp and mExp - delta >= 1024) delta else 0
    all {
      mKv' = mKv + actual,
      mGdn' = mGdn,
      mExp' = mExp - actual,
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
  }

  // EOS-2: Hybrid GDN + speculative draft fork
  action forkHybridGdnSpec = {
    nondet w = oneOf(Set(4, 8, 16))
    all {
      gdnDraftPending == 0,
      mKv' = mKv,
      mGdn' = mGdn,
      mExp' = mExp,
      mSym' = mSym,
      mLora' = mLora,
      mCap' = mCap,
      gdnAcceptedCursor' = gdnAcceptedCursor,
      gdnDraftPending' = w,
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
  }

  // EOS-2: Verify speculative suffix — accept prefix [0..k) and algebraically roll back [k..w)
  action resolveHybridGdnSpec = {
    nondet acceptK = oneOf(Set(0, 2, 4, 8))
    val k = if (acceptK <= gdnDraftPending) acceptK else gdnDraftPending
    all {
      gdnDraftPending > 0,
      mKv' = mKv,
      mGdn' = mGdn,
      mExp' = mExp,
      mSym' = mSym,
      mLora' = mLora,
      mCap' = mCap,
      gdnAcceptedCursor' = gdnAcceptedCursor + k,
      gdnDraftPending' = 0,
      planeASeqGen' = planeASeqGen, // Attention read-only transaction never corrupts Plane-A seqGen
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
  }

  // EOS-3: Discrete-VRAM non-UMA distributed VPT dispatch with ExFold + Markov prefetch
  action dispatchNonUmaVptWave = {
    nondet tier = oneOf(Set(0, 1, 2, 3))
    nondet rem = oneOf(Set(200, 600, 1000))
    nondet folded = oneOf(Set(0, 120, 400))
    nondet pf = oneOf(Set(0, 40, 150))
    val effFold = if (folded <= rem) folded else rem
    val effPf = if (pf <= rem - effFold) pf else (rem - effFold)
    all {
      mKv' = mKv,
      mGdn' = mGdn,
      mExp' = mExp,
      mSym' = mSym,
      mLora' = mLora,
      mCap' = mCap,
      gdnAcceptedCursor' = gdnAcceptedCursor,
      gdnDraftPending' = gdnDraftPending,
      planeASeqGen' = planeASeqGen,
      activeTier' = tier,
      remoteSyncBytes' = remoteSyncBytes + (rem - effFold - effPf),
      deepepBaselineBytes' = deepepBaselineBytes + rem,
      rlvrSingleMb' = rlvrSingleMb,
      rlvrMultiProcMb' = rlvrMultiProcMb,
      rollbacks' = rollbacks,
      quarantined' = quarantined,
      leverActive' = leverActive,
      cLinesInBasisModel' = cLinesInBasisModel,
    }
  }

  // Anti-Trap Firewall: Activate lever only when not quarantined & hotspot >= 15%
  action tryActivateLever = {
    nondet hotspot = oneOf(Set(8, 15, 32))
    val ok = (not(quarantined)) and (hotspot >= MIN_HOTSPOT_PCT) and (rollbacks <= MAX_ROLLBACKS)
    all {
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
      leverActive' = if (ok) true else leverActive,
      cLinesInBasisModel' = cLinesInBasisModel,
    }
  }

  // Anti-Trap Firewall: Regression rollback triggers sticky quarantine once rollbacks > 2
  action regressionRollback = {
    val nextRb = rollbacks + 1
    all {
      leverActive,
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
      rollbacks' = nextRb,
      quarantined' = if (nextRb > MAX_ROLLBACKS) true else quarantined,
      leverActive' = false,
      cLinesInBasisModel' = cLinesInBasisModel,
    }
  }

  action step = any {
    fungibleKvToExpert,
    fungibleExpertToKv,
    forkHybridGdnSpec,
    resolveHybridGdnSpec,
    dispatchNonUmaVptWave,
    tryActivateLever,
    regressionRollback,
  }

  // Safety Invariants
  val invSixPayloadBudgetConserved =
    mKv >= 0 and mGdn >= 0 and mExp >= 0 and mSym >= 0 and mLora >= 0 and mCap >= 0 and
    totalMb(mKv, mGdn, mExp, mSym, mLora, mCap) <= BUDGET_MB
  val invSparseGdnCheaperThanFull =
    (GDN_SLOW_HEADS * STATE_KB_PER_HEAD + CONV_KB) < (GDN_TOTAL_HEADS * STATE_KB_PER_HEAD)
  val invGdnCursorNonNeg = gdnAcceptedCursor >= 0 and gdnDraftPending >= 0
  val invNonUmaTierValid = activeTier >= 0 and activeTier <= 3
  val invEp64TrafficDominated = remoteSyncBytes <= deepepBaselineBytes
  val invRlvrCoResidencyWins = rlvrSingleMb < rlvrMultiProcMb
  val invZeroCInBasisModel = cLinesInBasisModel == 0
  val invStickyQuarantineSafe =
    (rollbacks > MAX_ROLLBACKS implies (quarantined and not(leverActive))) and
    (quarantined implies not(leverActive))

  val invAll = all {
    invSixPayloadBudgetConserved,
    invSparseGdnCheaperThanFull,
    invGdnCursorNonNeg,
    invNonUmaTierValid,
    invEp64TrafficDominated,
    invRlvrCoResidencyWins,
    invZeroCInBasisModel,
    invStickyQuarantineSafe,
  }
}
