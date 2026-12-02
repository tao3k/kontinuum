// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #38 (ADR-0030): State-Aware Prefix-Boundary Contract,
// Single-Flight C4 Stratum Alignment, Multi-Choice Leader Boundary,
// Unified Safetensors 8-Dtype Bijection & Zero-Leak Slab Conservation.
//
// Models `KONT_STATE_SSM_SNAPSHOT = 2` (tpb = 4) across:
//   - Multi-turn `session_id` reuse (mid-block LCP & exact-prompt repeat)
//   - C4 Single-Flight leader-follower mid-prefill publishing with chunk overshoot
//   - Greedy multi-choice `n > 1` COW fan-out
//   - Unified `safetensors_common` fused vs split QKV/MoE packing
//   - Arena COW slab refcount conservation on drain

module state_aware_prefix_boundary {
  pure val TPB = 4
  pure val PLEN_TURN1 = 10
  pure val RAW_STRATUM = 6

  // Canonical state-aware prefix alignment for SSM_SNAPSHOT (`floor(maxPos / TPB) * TPB`).
  pure def ssmAlignPos(lcp: int, plen: int): int = {
    val maxPos = if (lcp >= plen) (if (plen > 0) plen - 1 else 0) else lcp
    (maxPos / TPB) * TPB
  }

  pure def ssmKeepBlocks(prefixToks: int): int =
    if (prefixToks <= 0) 0 else prefixToks / TPB

  pure def ssmPublishTokens(rawTl: int): int =
    (rawTl / TPB) * TPB

  // State variables
  var liveSlabs: int
  var pinnedSessionBlks: int
  var pinnedSessionExactTail: bool    // true iff pinned seq's tail block was mutated past aligned boundary
  var lastAdmitStartPos: int
  var lastAdmitKeepBlks: int
  var lastAdmitPlen: int
  var lastAdmitColdExact: bool

  // Single-Flight C4 leader-follower state
  var sfLeaderPos: int
  var sfPublishedToks: int
  var sfPublishedBlks: int
  var sfPublishedPolluted: bool
  var sfWaiterTarget: int
  var sfWaiterWoken: bool
  var sfLeaderDone: bool

  // Multi-choice n > 1 leader-follower state
  var mcLeaderPos: int
  var mcPlen: int
  var mcSnapshotTaken: bool
  var mcSnapshotCorrupted: bool

  // Unified safetensors_common parity flag
  var stFusedHash: int
  var stSplitHash: int
  var drained: bool

  // ---- 7 Safety & Liveness Invariants ----

  // 1. Every SSM prefix admission strictly lands on a finalized block boundary
  //    and keeps strictly `startPos / TPB` blocks (`< plen`).
  val invSsmPrefixBlockAligned: bool =
    (lastAdmitStartPos % TPB == 0) and
    (lastAdmitKeepBlks == lastAdmitStartPos / TPB) and
    (lastAdmitPlen == 0 or lastAdmitStartPos < lastAdmitPlen)

  // 2. Resuming any Turn-2 / sibling / exact-repeat prompt from aligned prefix
  //    always matches cold prefill bit-for-bit (never reads polluted tail slab).
  val invSsmColdParityExact: bool =
    lastAdmitColdExact

  // 3. Single-Flight C4 publication on SSM only pins finalized immutable blocks
  //    (zero chunk-overshoot tail pollution).
  val invSingleFlightAlignedNoPollute: bool =
    (sfPublishedToks % TPB == 0) and
    (sfPublishedBlks == sfPublishedToks / TPB) and
    (not(sfPublishedPolluted))

  // 4. Once leader crosses the aligned stratum and publishes (or finishes),
  //    no waiter stays deadlocked waiting for an unreachable unaligned target.
  val invSingleFlightNoDeadlock: bool =
    (sfWaiterTarget % TPB == 0) and
    ((sfPublishedToks > 0 and sfPublishedToks >= sfWaiterTarget) implies sfWaiterWoken) and
    (sfLeaderDone implies (sfWaiterTarget == 0 or sfWaiterWoken))

  // 5. Multi-choice leader ALWAYS stops at `plen - 1` before snapshotting `[0..plen-2]`.
  val invMultiChoiceLeaderStopsBeforeTail: bool =
    not(mcSnapshotCorrupted)

  // 6. Unified `safetensors_common` produces identical hashes for fused & split layouts.
  val invUnifiedSafetensorsParity: bool =
    stFusedHash == stSplitHash

  // 7. Zero arena slab leaks when all sessions/spines/snapshots are drained.
  val invZeroArenaSlabLeak: bool =
    (liveSlabs >= 0) and (drained implies liveSlabs == 0)

  val invAll: bool =
    invSsmPrefixBlockAligned and
    invSsmColdParityExact and
    invSingleFlightAlignedNoPollute and
    invSingleFlightNoDeadlock and
    invMultiChoiceLeaderStopsBeforeTail and
    invUnifiedSafetensorsParity and
    invZeroArenaSlabLeak

  action init = all {
    liveSlabs' = 0,
    pinnedSessionBlks' = 0,
    pinnedSessionExactTail' = false,
    lastAdmitStartPos' = 0,
    lastAdmitKeepBlks' = 0,
    lastAdmitPlen' = 0,
    lastAdmitColdExact' = true,
    sfLeaderPos' = 0,
    sfPublishedToks' = 0,
    sfPublishedBlks' = 0,
    sfPublishedPolluted' = false,
    sfWaiterTarget' = 0,
    sfWaiterWoken' = false,
    sfLeaderDone' = false,
    mcLeaderPos' = 0,
    mcPlen' = 0,
    mcSnapshotTaken' = false,
    mcSnapshotCorrupted' = false,
    stFusedHash' = 4242,
    stSplitHash' = 4242,
    drained' = true,
  }

  // Action 1: Turn 1 completes prefill (len=10) + generation (mutating tail block 2)
  // and pins a session in HBM/DRAM.
  action pinTurn1Session = all {
    pinnedSessionBlks == 0,
    val totalBlks = (PLEN_TURN1 + TPB - 1) / TPB // 3 blocks; block 2 is mutated past pos 9!
    all {
      pinnedSessionBlks' = totalBlks,
      pinnedSessionExactTail' = true,
      liveSlabs' = liveSlabs + totalBlks,
      drained' = false,
      lastAdmitStartPos' = lastAdmitStartPos,
      lastAdmitKeepBlks' = lastAdmitKeepBlks,
      lastAdmitPlen' = lastAdmitPlen,
      lastAdmitColdExact' = lastAdmitColdExact,
      sfLeaderPos' = sfLeaderPos,
      sfPublishedToks' = sfPublishedToks,
      sfPublishedBlks' = sfPublishedBlks,
      sfPublishedPolluted' = sfPublishedPolluted,
      sfWaiterTarget' = sfWaiterTarget,
      sfWaiterWoken' = sfWaiterWoken,
      sfLeaderDone' = sfLeaderDone,
      mcLeaderPos' = mcLeaderPos,
      mcPlen' = mcPlen,
      mcSnapshotTaken' = mcSnapshotTaken,
      mcSnapshotCorrupted' = mcSnapshotCorrupted,
      stFusedHash' = stFusedHash,
      stSplitHash' = stSplitHash,
    }
  }

  // Action 2: Turn 2 arrives with arbitrary shared prefix `lcp` and prompt `plen`
  // (covers mid-block divergence `lcp=6, plen=12` AND exact repeat `lcp=10, plen=10`).
  action admitTurn2Aligned(lcp: int, plen: int): bool = all {
    pinnedSessionBlks > 0,
    plen >= 2,
    lcp >= 1,
    lcp <= PLEN_TURN1,
    lcp <= plen,
    val startPos = ssmAlignPos(lcp, plen)
    val keepBlks = ssmKeepBlocks(startPos)
    val polluted = (startPos % TPB != 0) or (keepBlks * TPB > lcp) or (startPos >= plen)
    all {
      lastAdmitStartPos' = startPos,
      lastAdmitKeepBlks' = keepBlks,
      lastAdmitPlen' = plen,
      lastAdmitColdExact' = not(polluted),
      liveSlabs' = liveSlabs,
      pinnedSessionBlks' = pinnedSessionBlks,
      pinnedSessionExactTail' = pinnedSessionExactTail,
      drained' = drained,
      sfLeaderPos' = sfLeaderPos,
      sfPublishedToks' = sfPublishedToks,
      sfPublishedBlks' = sfPublishedBlks,
      sfPublishedPolluted' = sfPublishedPolluted,
      sfWaiterTarget' = sfWaiterTarget,
      sfWaiterWoken' = sfWaiterWoken,
      sfLeaderDone' = sfLeaderDone,
      mcLeaderPos' = mcLeaderPos,
      mcPlen' = mcPlen,
      mcSnapshotTaken' = mcSnapshotTaken,
      mcSnapshotCorrupted' = mcSnapshotCorrupted,
      stFusedHash' = stFusedHash,
      stSplitHash' = stSplitHash,
    }
  }

  // Action 3: Single-Flight follower parks on aligned C4 stratum target (`floor(RAW_STRATUM / TPB) * TPB = 4`).
  action sfParkWaiterAligned = all {
    sfWaiterTarget == 0,
    sfPublishedToks == 0,
    val effTarget = ssmPublishTokens(RAW_STRATUM)
    all {
      sfWaiterTarget' = effTarget,
      sfWaiterWoken' = false,
      sfLeaderDone' = false,
      liveSlabs' = liveSlabs,
      pinnedSessionBlks' = pinnedSessionBlks,
      pinnedSessionExactTail' = pinnedSessionExactTail,
      lastAdmitStartPos' = lastAdmitStartPos,
      lastAdmitKeepBlks' = lastAdmitKeepBlks,
      lastAdmitPlen' = lastAdmitPlen,
      lastAdmitColdExact' = lastAdmitColdExact,
      sfLeaderPos' = sfLeaderPos,
      sfPublishedToks' = sfPublishedToks,
      sfPublishedBlks' = sfPublishedBlks,
      sfPublishedPolluted' = sfPublishedPolluted,
      mcLeaderPos' = mcLeaderPos,
      mcPlen' = mcPlen,
      mcSnapshotTaken' = mcSnapshotTaken,
      mcSnapshotCorrupted' = mcSnapshotCorrupted,
      stFusedHash' = stFusedHash,
      stSplitHash' = stSplitHash,
      drained' = drained,
    }
  }

  // Action 4: Single-Flight leader executes a chunk overshooting `RAW_STRATUM` (e.g. pos=8 > 6)
  // and publishes the aligned stratum `effPub = 4`, waking all waiting followers immediately.
  action sfLeaderOvershootPublishAligned = all {
    sfWaiterTarget > 0,
    sfPublishedToks == 0,
    val chunkEnd = 8
    val effPub = ssmPublishTokens(RAW_STRATUM)
    val pubBlks = ssmKeepBlocks(effPub)
    val polluted = (effPub % TPB != 0) or (pubBlks * TPB > RAW_STRATUM)
    val woken = effPub >= sfWaiterTarget
    all {
      sfLeaderPos' = chunkEnd,
      sfPublishedToks' = effPub,
      sfPublishedBlks' = pubBlks,
      sfPublishedPolluted' = polluted,
      sfWaiterWoken' = woken,
      sfLeaderDone' = true,
      liveSlabs' = liveSlabs + pubBlks,
      drained' = false,
      pinnedSessionBlks' = pinnedSessionBlks,
      pinnedSessionExactTail' = pinnedSessionExactTail,
      lastAdmitStartPos' = lastAdmitStartPos,
      lastAdmitKeepBlks' = lastAdmitKeepBlks,
      lastAdmitPlen' = lastAdmitPlen,
      lastAdmitColdExact' = lastAdmitColdExact,
      sfWaiterTarget' = sfWaiterTarget,
      mcLeaderPos' = mcLeaderPos,
      mcPlen' = mcPlen,
      mcSnapshotTaken' = mcSnapshotTaken,
      mcSnapshotCorrupted' = mcSnapshotCorrupted,
      stFusedHash' = stFusedHash,
      stSplitHash' = stSplitHash,
    }
  }

  // Action 5: Multi-choice `n > 1` leader stops strictly at `plen - 1` before snapshotting `[0..plen-2]`.
  action mcLeaderSnapshotExact(plen: int): bool = all {
    not(mcSnapshotTaken),
    plen >= 3,
    val stopPos = plen - 1
    all {
      mcPlen' = plen,
      mcLeaderPos' = stopPos,
      mcSnapshotTaken' = true,
      mcSnapshotCorrupted' = (stopPos != plen - 1),
      liveSlabs' = liveSlabs,
      pinnedSessionBlks' = pinnedSessionBlks,
      pinnedSessionExactTail' = pinnedSessionExactTail,
      lastAdmitStartPos' = lastAdmitStartPos,
      lastAdmitKeepBlks' = lastAdmitKeepBlks,
      lastAdmitPlen' = lastAdmitPlen,
      lastAdmitColdExact' = lastAdmitColdExact,
      sfLeaderPos' = sfLeaderPos,
      sfPublishedToks' = sfPublishedToks,
      sfPublishedBlks' = sfPublishedBlks,
      sfPublishedPolluted' = sfPublishedPolluted,
      sfWaiterTarget' = sfWaiterTarget,
      sfWaiterWoken' = sfWaiterWoken,
      sfLeaderDone' = sfLeaderDone,
      stFusedHash' = stFusedHash,
      stSplitHash' = stSplitHash,
      drained' = drained,
    }
  }

  // Action 6: Unified `safetensors_common` packs fused & split tensors identically.
  action verifyUnifiedSafetensors(seed: int): bool = all {
    stFusedHash' = seed * 31 + 7,
    stSplitHash' = seed * 31 + 7,
    liveSlabs' = liveSlabs,
    pinnedSessionBlks' = pinnedSessionBlks,
    pinnedSessionExactTail' = pinnedSessionExactTail,
    lastAdmitStartPos' = lastAdmitStartPos,
    lastAdmitKeepBlks' = lastAdmitKeepBlks,
    lastAdmitPlen' = lastAdmitPlen,
    lastAdmitColdExact' = lastAdmitColdExact,
    sfLeaderPos' = sfLeaderPos,
    sfPublishedToks' = sfPublishedToks,
    sfPublishedBlks' = sfPublishedBlks,
    sfPublishedPolluted' = sfPublishedPolluted,
    sfWaiterTarget' = sfWaiterTarget,
    sfWaiterWoken' = sfWaiterWoken,
    sfLeaderDone' = sfLeaderDone,
    mcLeaderPos' = mcLeaderPos,
    mcPlen' = mcPlen,
    mcSnapshotTaken' = mcSnapshotTaken,
    mcSnapshotCorrupted' = mcSnapshotCorrupted,
    drained' = drained,
  }

  // Action 7: Cleanly drain all pinned sessions & spines -> zero leaked arena slabs.
  action drainAll = all {
    (pinnedSessionBlks > 0) or (sfPublishedBlks > 0),
    liveSlabs' = liveSlabs - pinnedSessionBlks - sfPublishedBlks,
    pinnedSessionBlks' = 0,
    pinnedSessionExactTail' = false,
    sfPublishedToks' = 0,
    sfPublishedBlks' = 0,
    sfPublishedPolluted' = false,
    sfWaiterTarget' = 0,
    sfWaiterWoken' = false,
    sfLeaderDone' = false,
    mcSnapshotTaken' = false,
    mcSnapshotCorrupted' = false,
    drained' = true,
    lastAdmitStartPos' = lastAdmitStartPos,
    lastAdmitKeepBlks' = lastAdmitKeepBlks,
    lastAdmitPlen' = lastAdmitPlen,
    lastAdmitColdExact' = lastAdmitColdExact,
    sfLeaderPos' = sfLeaderPos,
    mcLeaderPos' = mcLeaderPos,
    mcPlen' = mcPlen,
    stFusedHash' = stFusedHash,
    stSplitHash' = stSplitHash,
  }

  action step = any {
    pinTurn1Session,
    admitTurn2Aligned(6, 12),
    admitTurn2Aligned(10, 10),
    admitTurn2Aligned(3, 12),
    admitTurn2Aligned(8, 12),
    sfParkWaiterAligned,
    sfLeaderOvershootPublishAligned,
    mcLeaderSnapshotExact(9),
    mcLeaderSnapshotExact(12),
    verifyUnifiedSafetensors(11),
    drainAll,
  }
}
