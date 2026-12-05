// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite (8/8 mutants killed) for Stage XXI-4.

module step4_adaptive_draft_mtp_adversarial {
  import step4_adaptive_draft_mtp.* from "./step4_adaptive_draft_mtp"

  // M1: Adaptive window exceeds MAX_W (missing clamp)
  run mutant1_windowOverflowTest = {
    init
      .then(st' = { ...st, lastWEff: MAX_W + 1 })
      .expect(not(invAdaptiveBounds))
  }

  // M2: Negative cooldown underflow (forgetting cd > 0 guard)
  run mutant2_cooldownUnderflowTest = {
    init
      .then(st' = { ...st, cooldown: -1 })
      .expect(not(invAdaptiveBounds))
  }

  // M3: Routing a non-linear K=3 branching tree into linear Stride-S verifier!
  run mutant3_branchTreeMisroutedLinearTest = {
    init
      .then(st' = { ...st, treeIsLinear: false, routedLinear: true, ringSlotsAlloc: 1 })
      .expect(not(invLinearRoutingSound))
  }

  // M4: Linear fast path allocates 0 ring slots when nNodes >= 2
  run mutant4_zeroRingSlotsLinearTest = {
    init
      .then(st' = { ...st, treeIsLinear: true, routedLinear: true, ringSlotsAlloc: 0 })
      .expect(not(invLinearRoutingSound))
  }

  // M5: Adaptive K_eff drops to 0 (no root child) or leaks branch fork on fault
  run mutant5_branchKZeroOrForkLeakTest = {
    init
      .then(st' = { ...st, lastKEff: 0, branchForksLive: 2 })
      .expect(not(invAdaptiveKBounds))
  }

  // M6: MTP head returns out-of-vocab token >= VOCAB
  run mutant6_mtpOobTokenTest = {
    init
      .then(st' = { ...st, mtpValid: true, mtpLastTok: VOCAB })
      .expect(not(invMtpVocabBound))
  }

  // M7: Abort-effect sentinel leaks across mismatched prompt token
  run mutant7_abortSentinelLeakTest = {
    init
      .then(st' = { ...st, abortLeaked: true })
      .expect(not(invAbortSafe))
  }

  // M8: FastCommodity Q4_0 B=1 GEMV dispatched under Audit0ULP (det == 1)!
  run mutant8_fastQ4UnderAuditCustodyTest = {
    init
      .then(st' = { ...st, fastQ4Dispatched: true, detGemm: 1 })
      .expect(not(invFastQ4AuditCustody))
  }
}
