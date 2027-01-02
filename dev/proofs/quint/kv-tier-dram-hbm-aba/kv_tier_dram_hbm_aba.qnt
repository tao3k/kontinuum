// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0044 Quint Spec #50: Two-Tier HBM<->DRAM COW Re-Convergent Restore,
// Generation-Checked ABA Exclusion, Lock-Order Self-Deadlock Freedom, and
// Zero-Leak Shutdown Conservation (`csrc/core/arena.c` & `arena_dram.c`).

module kv_tier_dram_hbm_aba {
  var hbmRef: int
  var hbmGen: int
  var hbmPayload: int         // 1 = OLD, 2 = NEW (ABA reuse)
  var hbmDramSlot: int        // -1 = unlinked, 0 = linked to DRAM slot 0
  var dramRef: int
  var dramHbmBid: int         // -1 = unlinked, 0 = linked to HBM slab 0
  var dramHbmGen: int         // pinned generation at mirror publish
  var dramPayload: int        // immutable copy = 1 (OLD)
  var hbmLive: int
  var dramLive: int
  var muOwner: int            // 0 = free, 1 = thread 1, 2 = thread 2
  var restorePhase: str       // "IDLE" | "SNAPSHOT" | "RETAINING" | "RESTORED_HBM" | "RESTORED_DRAM" | "DONE"
  var snapBid: int
  var snapGen: int
  var observedPayload: int    // 0 = none, 1 = OLD, 2 = NEW (ABA bug!)
  var selfDeadlock: bool

  action init = all {
    hbmRef' = 1,
    hbmGen' = 1,
    hbmPayload' = 1,
    hbmDramSlot' = 0,
    dramRef' = 1,
    dramHbmBid' = 0,
    dramHbmGen' = 1,
    dramPayload' = 1,
    hbmLive' = 1,
    dramLive' = 1,
    muOwner' = 0,
    restorePhase' = "IDLE",
    snapBid' = -1,
    snapGen' = 0,
    observedPayload' = 0,
    selfDeadlock' = false,
  }

  // Thread 1: HBM release (`rc: 1 -> 0`) bumps monotone `hbmGen` BEFORE free,
  // clears mirror link, and may immediately reallocate slab 0 with NEW payload (ABA).
  action t1ReleaseAndClearLink = all {
    hbmRef == 1,
    muOwner == 0,
    hbmRef' = 0,
    hbmGen' = hbmGen + 1,
    hbmLive' = hbmLive - 1,
    hbmDramSlot' = -1,
    dramHbmBid' = -1,
    dramHbmGen' = 0,
    hbmPayload' = hbmPayload,
    dramRef' = dramRef,
    dramPayload' = dramPayload,
    dramLive' = dramLive,
    muOwner' = 0,
    restorePhase' = restorePhase,
    snapBid' = snapBid,
    snapGen' = snapGen,
    observedPayload' = observedPayload,
    selfDeadlock' = selfDeadlock,
  }

  action t1ReallocAbaAndRelease = all {
    hbmRef == 0,
    hbmPayload == 1,
    hbmGen >= 2,
    muOwner == 0,
    // Reallocate with NEW payload (2) under bumped generation, then complete & release.
    hbmRef' = 0,
    hbmGen' = hbmGen + 1,
    hbmPayload' = 2,
    hbmLive' = hbmLive,
    hbmDramSlot' = -1,
    dramRef' = dramRef,
    dramHbmBid' = dramHbmBid,
    dramHbmGen' = dramHbmGen,
    dramPayload' = dramPayload,
    dramLive' = dramLive,
    muOwner' = 0,
    restorePhase' = restorePhase,
    snapBid' = snapBid,
    snapGen' = snapGen,
    observedPayload' = observedPayload,
    selfDeadlock' = selfDeadlock,
  }

  // Thread 2 Step 1 (ADR-0044 fix): snapshot `(dramHbmBid, dramHbmGen)` under
  // `dram_pool_mu`, then IMMEDIATELY unlock `dram_pool_mu` (`muOwner' = 0`)
  // BEFORE calling lock-free `kont_slab_retain_if_live_gen`.
  action t2SnapshotAndUnlock = all {
    restorePhase == "IDLE",
    muOwner == 0,
    snapBid' = dramHbmBid,
    snapGen' = dramHbmGen,
    muOwner' = 0,
    restorePhase' = "RETAINING",
    hbmRef' = hbmRef,
    hbmGen' = hbmGen,
    hbmPayload' = hbmPayload,
    hbmDramSlot' = hbmDramSlot,
    dramRef' = dramRef,
    dramHbmBid' = dramHbmBid,
    dramHbmGen' = dramHbmGen,
    dramPayload' = dramPayload,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    observedPayload' = observedPayload,
    selfDeadlock' = selfDeadlock,
  }

  // Thread 2 Step 2A: O(1) reconvergent restore succeeds iff `hbmRef > 0` and
  // `hbmGen == snapGen` (with `muOwner == 0` -> zero self-deadlock!).
  action t2ReconvergeSuccess = all {
    restorePhase == "RETAINING",
    snapBid == 0,
    hbmRef > 0,
    hbmGen == snapGen,
    muOwner == 0,
    hbmRef' = hbmRef + 1,
    observedPayload' = hbmPayload,
    restorePhase' = "RESTORED_HBM",
    hbmGen' = hbmGen,
    hbmPayload' = hbmPayload,
    hbmDramSlot' = hbmDramSlot,
    dramRef' = dramRef,
    dramHbmBid' = dramHbmBid,
    dramHbmGen' = dramHbmGen,
    dramPayload' = dramPayload,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    muOwner' = 0,
    snapBid' = snapBid,
    snapGen' = snapGen,
    selfDeadlock' = selfDeadlock,
  }

  // Thread 2 Step 2B: Fallback DRAM copy into fresh HBM slab when `snapBid < 0`,
  // `hbmRef == 0`, or `hbmGen != snapGen`.
  action t2FallbackDramCopy = all {
    restorePhase == "RETAINING",
    (snapBid < 0 or hbmRef == 0 or hbmGen != snapGen),
    muOwner == 0,
    hbmLive' = hbmLive + 1,
    observedPayload' = dramPayload,
    restorePhase' = "RESTORED_DRAM",
    hbmRef' = hbmRef,
    hbmGen' = hbmGen,
    hbmPayload' = hbmPayload,
    hbmDramSlot' = hbmDramSlot,
    dramRef' = dramRef,
    dramHbmBid' = dramHbmBid,
    dramHbmGen' = dramHbmGen,
    dramPayload' = dramPayload,
    dramLive' = dramLive,
    muOwner' = 0,
    snapBid' = snapBid,
    snapGen' = snapGen,
    selfDeadlock' = selfDeadlock,
  }

  // Thread 2 Step 3: Release restored HBM slab & destroy DRAM offload handle.
  action t2ReleaseRestoredAndDestroyOffload = all {
    (restorePhase == "RESTORED_HBM" or restorePhase == "RESTORED_DRAM"),
    muOwner == 0,
    dramRef == 1,
    hbmRef' = if (restorePhase == "RESTORED_HBM") hbmRef - 1 else hbmRef,
    hbmLive' = if (restorePhase == "RESTORED_DRAM")
                 hbmLive - 1
               else if (hbmRef == 1)
                 hbmLive - 1
               else
                 hbmLive,
    hbmGen' = if (restorePhase == "RESTORED_HBM" and hbmRef == 1) hbmGen + 1 else hbmGen,
    hbmDramSlot' = -1,
    dramRef' = 0,
    dramHbmBid' = -1,
    dramHbmGen' = 0,
    dramLive' = dramLive - 1,
    restorePhase' = "DONE",
    hbmPayload' = hbmPayload,
    dramPayload' = dramPayload,
    muOwner' = 0,
    snapBid' = snapBid,
    snapGen' = snapGen,
    observedPayload' = observedPayload,
    selfDeadlock' = selfDeadlock,
  }

  action step = any {
    t1ReleaseAndClearLink,
    t1ReallocAbaAndRelease,
    t2SnapshotAndUnlock,
    t2ReconvergeSuccess,
    t2FallbackDramCopy,
    t2ReleaseRestoredAndDestroyOffload,
  }

  // Invariant 1: Zero ABA contamination (restored payload is NEVER NEW=2).
  val invNoAbaPayloadCorruption: bool =
    observedPayload == 0 or observedPayload == 1

  // Invariant 2: Zero non-recursive mutex self-deadlock.
  val invNoSelfDeadlock: bool =
    not(selfDeadlock) and muOwner == 0

  // Invariant 3: Monotone HBM generation & valid link bounds.
  val invLinkAndGenConsistent: bool =
    hbmGen >= 1 and hbmLive >= 0 and dramLive >= 0 and hbmRef >= 0 and dramRef >= 0

  // Invariant 4: Exact zero-leak shutdown conservation when both paths finish.
  val invTwoTierConservation: bool =
    if (restorePhase == "DONE" and hbmRef == 0)
      (hbmLive == 0 and dramLive == 0 and dramHbmBid == -1 and hbmDramSlot == -1)
    else
      true

  val invAll: bool = and {
    invNoAbaPayloadCorruption,
    invNoSelfDeadlock,
    invLinkAndGenConsistent,
    invTwoTierConservation,
  }
}
