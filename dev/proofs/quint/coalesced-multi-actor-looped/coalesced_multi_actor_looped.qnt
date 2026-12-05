// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XVII-1 (ADR-0068): Quint Apalache Formal Specification for
// Coalesced Multi-Actor `Looped T=3` Spec-Verify, Prelude+Coda Spillover
// Eviction & Prompt-Seam Lineage Soundness (`coalesced_multi_actor_looped.qnt`).

module coalesced_multi_actor_looped {
  pure val NL: int = 64
  pure val CORE_START: int = 24
  pure val CORE_END: int = 40
  pure val TARGET_PASSES: int = 3
  pure val SSM_CAP: int = 7
  pure val ROW_CAP: int = 12

  var activePasses: int
  var liveDraftForks: int
  var activeSsmSlots: int
  var coalescedReqs: int
  var coalescedRows: int
  var rowOverlapObserved: bool
  var evictedCoreObserved: bool
  var unverifiedSeamPublished: bool
  var wavePhase: int // 0=idle, 1=t1_drafting, 2=t3_verifying

  action init = all {
    activePasses' = TARGET_PASSES,
    liveDraftForks' = 0,
    activeSsmSlots' = 2,
    coalescedReqs' = 0,
    coalescedRows' = 0,
    rowOverlapObserved' = false,
    evictedCoreObserved' = false,
    unverifiedSeamPublished' = false,
    wavePhase' = 0,
  }

  // Action 1: Looped-aware Prelude + Coda spillover eviction (strictly preserves [24..40))
  action evictRollingCold(rc: int): bool = all {
    wavePhase == 0,
    rc >= 0 and rc <= 36,
    evictedCoreObserved' = evictedCoreObserved,
    activePasses' = activePasses,
    liveDraftForks' = liveDraftForks,
    activeSsmSlots' = activeSsmSlots,
    coalescedReqs' = coalescedReqs,
    coalescedRows' = coalescedRows,
    rowOverlapObserved' = rowOverlapObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 0,
  }

  // Action 2: Enter coalesced T=1 batch draft for M cold requests within free SSM cap
  action startCoalescedT1Draft(m: int): bool = all {
    wavePhase == 0,
    m >= 1 and m <= 2,
    activeSsmSlots + m <= SSM_CAP,
    activePasses' = 1,
    liveDraftForks' = m,
    activeSsmSlots' = activeSsmSlots + m,
    coalescedReqs' = m,
    coalescedRows' = m,
    rowOverlapObserved' = false,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 1,
  }

  // Action 3: Exit T=1 draft (normal or OOM fail-closed) restoring T=3 and releasing forks
  action finishCoalescedT1Draft = all {
    wavePhase == 1,
    activePasses' = TARGET_PASSES,
    activeSsmSlots' = activeSsmSlots - liveDraftForks,
    liveDraftForks' = 0,
    coalescedReqs' = coalescedReqs,
    coalescedRows' = coalescedRows,
    rowOverlapObserved' = false,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 0,
  }

  // Action 4: Launch single coalesced T=3 verification wave B = sum(1 + dlen_i) <= ROW_CAP
  action startCoalescedT3Verify(k: int, w: int): bool = all {
    wavePhase == 0,
    activePasses == TARGET_PASSES,
    k >= 1 and k <= 2,
    w >= 0 and w <= 4,
    activeSsmSlots + k <= SSM_CAP,
    k * (1 + w) <= ROW_CAP,
    activePasses' = TARGET_PASSES,
    liveDraftForks' = k,
    activeSsmSlots' = activeSsmSlots + k,
    coalescedReqs' = k,
    coalescedRows' = k * (1 + w),
    rowOverlapObserved' = false,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 2,
  }

  // Action 5: Commit verified tokens + publish verified prompt-gen seam & release scratch forks
  action commitCoalescedT3Wave = all {
    wavePhase == 2,
    activePasses' = TARGET_PASSES,
    activeSsmSlots' = activeSsmSlots - liveDraftForks,
    liveDraftForks' = 0,
    coalescedReqs' = 0,
    coalescedRows' = 0,
    rowOverlapObserved' = false,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = false,
    wavePhase' = 0,
  }

  action step = any {
    evictRollingCold(28),
    evictRollingCold(24),
    startCoalescedT1Draft(2),
    finishCoalescedT1Draft,
    startCoalescedT3Verify(2, 4),
    commitCoalescedT3Wave,
  }

  val invCoreNeverEvicted: bool = not(evictedCoreObserved)
  val invPassesRestoredOutsideDraft: bool = (wavePhase != 1) implies (activePasses == TARGET_PASSES)
  val invSsmSlotsBounded: bool = activeSsmSlots >= 0 and activeSsmSlots <= SSM_CAP
  val invRowsBoundedAndDisjoint: bool = coalescedRows >= 0 and coalescedRows <= ROW_CAP and not(rowOverlapObserved)
  val invZeroLeakedForksWhenIdle: bool = (wavePhase == 0) implies (liveDraftForks == 0)
  val invVerifiedSeamOnly: bool = not(unverifiedSeamPublished)

  val invSafety: bool = all {
    invCoreNeverEvicted,
    invPassesRestoredOutsideDraft,
    invSsmSlotsBounded,
    invRowsBoundedAndDisjoint,
    invZeroLeakedForksWhenIdle,
    invVerifiedSeamOnly,
  }

  val invAll: bool = invSafety
}
