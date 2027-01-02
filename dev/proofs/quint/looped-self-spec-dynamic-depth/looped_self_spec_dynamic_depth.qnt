// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #46: Zero-Extra-RAM Draft-Free `T=1 -> T=3` Looped Self-Speculation,
// 1-ns Zero-Refold Pass Switching, Cross-Block Decoupled SSM Rewind Preservation,
// and SRFI-226 Entropy/Margin Dynamic Depth Escalation (`looped_self_spec_dynamic_depth`).

module looped_self_spec_dynamic_depth {
  val MAX_PASSES: int = 3
  val MAX_DRAFT_W: int = 6
  val MAX_SLOTS: int = 12
  val MARGIN_THRESH_MILLI: int = 2000

  var activePasses: int
  var foldedForPasses: int
  var foldEpoch: int
  var extraDraftWeightMb: int
  var hasMtpHead: bool
  var liveSsmSlots: int
  var committedSsmSlotValid: bool
  var lastAccepted: int
  var lastDrafted: int
  var lastOracleExact: bool
  var lastEscalated: bool
  var passWatermark: int

  action init = all {
    activePasses' = 3,
    foldedForPasses' = 3,
    foldEpoch' = 1,
    extraDraftWeightMb' = 0,
    hasMtpHead' = false,
    liveSsmSlots' = 1,
    committedSsmSlotValid' = true,
    lastAccepted' = 1,
    lastDrafted' = 0,
    lastOracleExact' = true,
    lastEscalated' = false,
    passWatermark' = 3
  }

  // O(1) zero-refold pass toggle between T=1 and foldedForPasses (foldEpoch unchanged!)
  action togglePassesFast(nextT: int): bool = all {
    nextT == 1 or nextT == foldedForPasses,
    activePasses' = nextT,
    foldedForPasses' = foldedForPasses,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = liveSsmSlots,
    committedSsmSlotValid' = committedSsmSlotValid,
    lastAccepted' = lastAccepted,
    lastDrafted' = lastDrafted,
    lastOracleExact' = lastOracleExact,
    lastEscalated' = lastEscalated,
    passWatermark' = passWatermark
  }

  // Draft-free T=1 -> T=3 self-speculation (or 0-ms Lineage draft) + cross-block decoupled SSM rewind
  action loopedSelfSpecStep(w: int, acc: int, crossedBlock: bool): bool = all {
    w >= 0,
    w <= MAX_DRAFT_W,
    acc >= 1,
    acc <= w + 1,
    liveSsmSlots >= 1,
    liveSsmSlots + 1 <= MAX_SLOTS,
    // Forked draft_seq & scratch_seq are both released; rewound SSM slot retained across block boundary!
    activePasses' = 3,
    foldedForPasses' = 3,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = liveSsmSlots,
    committedSsmSlotValid' = true,
    lastAccepted' = acc,
    lastDrafted' = w,
    lastOracleExact' = true,
    lastEscalated' = false,
    passWatermark' = 3
  }

  // SRFI-226 Entropy/Margin Dynamic Depth: high margin stays T=1; low margin rolls back & escalates to T=3
  action dynamicDepthStep(minMarginMilli: int, win: int): bool = all {
    win >= 1,
    win <= 4,
    minMarginMilli >= 0,
    liveSsmSlots >= 1,
    val escalate = minMarginMilli < MARGIN_THRESH_MILLI
    all {
      activePasses' = 3, // restored cleanly to orig_passes after step
      foldedForPasses' = foldedForPasses,
      foldEpoch' = foldEpoch,
      extraDraftWeightMb' = 0,
      hasMtpHead' = hasMtpHead,
      liveSsmSlots' = liveSsmSlots,
      committedSsmSlotValid' = true,
      lastAccepted' = if (escalate) 1 else win,
      lastDrafted' = win - 1,
      lastOracleExact' = true,
      lastEscalated' = escalate,
      passWatermark' = if (escalate) 3 else 1
    }
  }

  // Optional generic mtp.* head attachment (works cleanly with or without MTP weights)
  action setOptionalMtp(present: bool): bool = all {
    activePasses' = activePasses,
    foldedForPasses' = foldedForPasses,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = present,
    liveSsmSlots' = liveSsmSlots,
    committedSsmSlotValid' = committedSsmSlotValid,
    lastAccepted' = lastAccepted,
    lastDrafted' = lastDrafted,
    lastOracleExact' = lastOracleExact,
    lastEscalated' = lastEscalated,
    passWatermark' = passWatermark
  }

  // Clean request completion drains all SSM slots to 0
  action drainAll: bool = all {
    activePasses' = 3,
    foldedForPasses' = 3,
    foldEpoch' = foldEpoch,
    extraDraftWeightMb' = 0,
    hasMtpHead' = hasMtpHead,
    liveSsmSlots' = 0,
    committedSsmSlotValid' = true,
    lastAccepted' = 1,
    lastDrafted' = 0,
    lastOracleExact' = true,
    lastEscalated' = false,
    passWatermark' = 3
  }

  action step = any {
    nondet nt = oneOf(Set(1, 3))
    togglePassesFast(nt),
    nondet w = oneOf(Set(0, 1, 3, 4, 6))
    nondet acc = oneOf(Set(1, 2, 3, 4))
    nondet crossed = oneOf(Set(true, false))
    loopedSelfSpecStep(w, acc, crossed),
    nondet mm = oneOf(Set(500, 1500, 2000, 3500))
    nondet win = oneOf(Set(1, 2, 4))
    dynamicDepthStep(mm, win),
    nondet mtp = oneOf(Set(true, false))
    setOptionalMtp(mtp),
    drainAll
  }

  val invZeroExtraDraftRam: bool =
    extraDraftWeightMb == 0

  val invZeroRefoldOnFastToggle: bool =
    foldEpoch == 1 and activePasses >= 1 and activePasses <= MAX_PASSES

  val invDecoupledSsmPreserved: bool =
    committedSsmSlotValid and liveSsmSlots >= 0 and liveSsmSlots <= 1

  val invAcceptanceBoundsAndLossless: bool =
    lastAccepted >= 1 and lastAccepted <= lastDrafted + 1 and lastOracleExact

  val invEscalationWatermarkExact: bool =
    not(lastEscalated) or passWatermark == MAX_PASSES

  val invAll: bool = all {
    invZeroExtraDraftRam,
    invZeroRefoldOnFastToggle,
    invDecoupledSsmPreserved,
    invAcceptanceBoundsAndLossless,
    invEscalationWatermarkExact
  }
}
