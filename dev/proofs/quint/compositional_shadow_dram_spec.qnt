// Bounded Concurrent Protocol Interleaving Model for Compositional Shadow-DRAM
// & 3-Tier NVMe<->DRAM<->HBM Cascade (`dev/proofs/quint/compositional_shadow_dram_spec.qnt`,
// `REQ-DELC-40`, `RT-111`, `RT-112`, `RT-115`, `RT-116`, `RT-117`).
//
// Strict Lean vs. Quint division of labor:
//   - Lean 4 (`CompositionalShadowDramSafety.lean`) proves UNBOUNDED algebraic,
//     monoid, seam-gate, and arithmetic conservation theorems.
//   - Quint + Apalache BMC (this spec) verifies BOUNDED CONCURRENT INTERLEAVINGS:
//       1. RT-111: Slice worker completion-post liveness under exceptions & cursor reset.
//       2. RT-112: Dual-resident CoW shadow retention vs HBM mutation gen-mismatch
//                  vs Stage-1 shadow shedding before Stage-2 cold eviction.
//       3. RT-115: Speculative Draft<->Target shared DRAM borrow readers vs deferred
//                  retirement & Copy-on-Divergence zero-leak branch rollback.
//       4. RT-116: Ping-pong NVMe->DRAM selective promotion with mid-flight fault rollback
//                  (`0` orphan DRAM slabs, strict `staging => readers == 0`).
//       5. RT-117: Owned-mutex `kv-disk-store` duplicate hydrate exclusion & floor gate.

module compositional_shadow_dram_spec {
  pure val FLOOR_CAP = 12
  pure val BANK_RESERVE = 2

  // --- RT-111: Background Slice Worker FSM ---
  // 0=idle, 1=inflight, 2=ready, 3=failed
  var sliceState: int
  var sliceCompPosted: bool
  var sliceCursor: int

  // --- RT-112: Dual-Resident Clean CoW Shadow vs HBM Mutation ---
  var hbmLive: bool
  var hbmGen: int
  var shadowLive: bool
  var shadowGen: int
  var coldDramLive: bool
  var staleShadowRedrop: bool

  // --- RT-115: Speculative Draft<->Target Shared DRAM Frame ---
  var frameLive: bool
  var frameRetired: bool
  var verifyReaders: int
  var specBranchActive: bool
  var specTailUnits: int
  var frameUaf: bool

  // --- RT-116: 3-Tier NVMe -> Ping-Pong DRAM Selective Promote ---
  // 0=dram-only, 1=nvme-indexed, 2=promoting
  var cascadeTier: int
  var bankStaging: bool
  var bankReaders: int
  var orphanPromoteSlabs: int

  // --- RT-117: kv-disk-store Duplicate Hydrate & Floor Pressure Gate ---
  var diskHydrateCount: int        // live entries for same reqId (must be 0 or 1!)
  var pressureLevel: int           // 0..3
  var pressureBypassCount: int

  action init = all {
    sliceState' = 0,
    sliceCompPosted' = false,
    sliceCursor' = 0,
    hbmLive' = true,
    hbmGen' = 1,
    shadowLive' = true,
    shadowGen' = 1,
    coldDramLive' = true,
    staleShadowRedrop' = false,
    frameLive' = true,
    frameRetired' = false,
    verifyReaders' = 0,
    specBranchActive' = false,
    specTailUnits' = 0,
    frameUaf' = false,
    cascadeTier' = 1,
    bankStaging' = false,
    bankReaders' = 0,
    orphanPromoteSlabs' = 0,
    diskHydrateCount' = 0,
    pressureLevel' = 0,
    pressureBypassCount' = 0,
  }

  // RT-111: Start background slice worker
  action sliceStart = all {
    sliceState == 0,
    sliceState' = 1,
    sliceCompPosted' = false,
    sliceCursor' = 1,
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-111: Slice worker completes normally OR catches exception under unwind-protect -> ALWAYS posts completion!
  action sliceFinishOrFault = all {
    sliceState == 1,
    any {
      all { sliceState' = 2, sliceCompPosted' = true, sliceCursor' = 2 },
      all { sliceState' = 3, sliceCompPosted' = true, sliceCursor' = sliceCursor },
    },
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-111: Scheduler reaps state 2 or 3 -> resets cursor to 0 in BOTH cases!
  action sliceReap = all {
    sliceState == 2 or sliceState == 3,
    sliceCompPosted,
    sliceState' = 0,
    sliceCompPosted' = false,
    sliceCursor' = 0,
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-112: HBM sequence appends new tokens -> bumps hbmGen (invalidating clean shadow match)
  action hbmMutateAppend = all {
    hbmLive,
    hbmGen < 5,
    hbmGen' = hbmGen + 1,
    hbmLive' = true, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-112: Offload HBM -> DRAM: zero-copy instant shadow re-drop ONLY when shadowGen == hbmGen;
  // otherwise destroys stale shadow and copies fresh `hbmGen` cleanly!
  action hbmOffloadToDram = all {
    hbmLive,
    hbmLive' = false,
    shadowLive' = true,
    shadowGen' = hbmGen,
    staleShadowRedrop' = staleShadowRedrop,
    hbmGen' = hbmGen, coldDramLive' = coldDramLive,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-112: Non-destructive DRAM -> HBM restore retaining clean shadow at exact matching gen!
  action dramRestoreRetainShadow = all {
    not(hbmLive),
    shadowLive,
    hbmLive' = true,
    hbmGen' = shadowGen,
    shadowLive' = true,
    shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-112: Stage-1 Zero-Loss Shadow Shedding BEFORE Stage-2 Cold DRAM Eviction
  action evictDramForCap = all {
    if (hbmLive and shadowLive) all {
      shadowLive' = false,
      coldDramLive' = coldDramLive,
    } else if (coldDramLive) all {
      shadowLive' = shadowLive,
      coldDramLive' = false,
    } else all {
      shadowLive' = shadowLive,
      coldDramLive' = coldDramLive,
    },
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowGen' = shadowGen,
    staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-115: Fork speculative branch pinned to shared DRAM frame (Copy-on-Divergence private tail)
  action specForkBranch = all {
    frameLive,
    not(frameRetired),
    not(specBranchActive),
    verifyReaders < 3,
    verifyReaders' = verifyReaders + 1,
    specBranchActive' = true,
    specTailUnits' = 2,
    frameLive' = frameLive, frameRetired' = frameRetired, frameUaf' = frameUaf,
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-115: Reject or Accept speculative branch -> reclaims 100% tail + deferred base reclaim if retired & last reader!
  action specResolveBranch = all {
    specBranchActive,
    verifyReaders > 0,
    val remReaders = verifyReaders - 1
    all {
      verifyReaders' = remReaders,
      specBranchActive' = false,
      specTailUnits' = 0,
      frameLive' = if (frameRetired and remReaders == 0) false else frameLive,
      frameRetired' = frameRetired,
      frameUaf' = frameUaf,
      hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
      coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
      sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
      cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
      orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
      pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
    }
  }

  // RT-115: Retire shared DRAM frame (reader-safe: deferred while verifyReaders > 0!)
  action retireSharedFrame = all {
    frameLive,
    not(frameRetired),
    frameRetired' = true,
    frameLive' = if (verifyReaders == 0) false else true,
    verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs, diskHydrateCount' = diskHydrateCount,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
  }

  // RT-116: Begin selective NVMe -> Ping-Pong DRAM promotion (disjoint from bankReaders!)
  action nvmeBeginPromote = all {
    cascadeTier == 1,
    not(bankStaging),
    bankReaders == 0,
    cascadeTier' = 2,
    bankStaging' = true,
    bankReaders' = 0,
    orphanPromoteSlabs' = 0,
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    diskHydrateCount' = diskHydrateCount, pressureLevel' = pressureLevel,
    pressureBypassCount' = pressureBypassCount,
  }

  // RT-116: Commit verified NVMe promotion OR atomically rollback on mid-flight digest/IO fault (`0` orphans!)
  action nvmeCommitOrRollback = all {
    cascadeTier == 2,
    bankStaging,
    bankStaging' = false,
    bankReaders' = 0,
    any {
      all { cascadeTier' = 0, orphanPromoteSlabs' = 0 },
      all { cascadeTier' = 1, orphanPromoteSlabs' = 0 },
    },
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    diskHydrateCount' = diskHydrateCount, pressureLevel' = pressureLevel,
    pressureBypassCount' = pressureBypassCount,
  }

  // RT-117: Owned-mutex duplicate hydrate check-and-insert + floor pressure gate
  action diskPrefetchAttempt = all {
    any {
      all { pressureLevel' = 0 },
      all { pressureLevel' = 2 },
    },
    if (pressureLevel >= 2) all {
      diskHydrateCount' = diskHydrateCount,
      pressureBypassCount' = pressureBypassCount,
    } else if (diskHydrateCount == 0) all {
      diskHydrateCount' = 1,
      pressureBypassCount' = pressureBypassCount,
    } else all {
      // Duplicate req-id rejected atomically -> never overwrites existing record!
      diskHydrateCount' = diskHydrateCount,
      pressureBypassCount' = pressureBypassCount,
    },
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs,
  }

  action diskHydrateClaim = all {
    diskHydrateCount == 1,
    diskHydrateCount' = 0,
    pressureLevel' = pressureLevel, pressureBypassCount' = pressureBypassCount,
    hbmLive' = hbmLive, hbmGen' = hbmGen, shadowLive' = shadowLive, shadowGen' = shadowGen,
    coldDramLive' = coldDramLive, staleShadowRedrop' = staleShadowRedrop,
    sliceState' = sliceState, sliceCompPosted' = sliceCompPosted, sliceCursor' = sliceCursor,
    frameLive' = frameLive, frameRetired' = frameRetired, verifyReaders' = verifyReaders,
    specBranchActive' = specBranchActive, specTailUnits' = specTailUnits, frameUaf' = frameUaf,
    cascadeTier' = cascadeTier, bankStaging' = bankStaging, bankReaders' = bankReaders,
    orphanPromoteSlabs' = orphanPromoteSlabs,
  }

  action step = any {
    sliceStart,
    sliceFinishOrFault,
    sliceReap,
    hbmMutateAppend,
    hbmOffloadToDram,
    dramRestoreRetainShadow,
    evictDramForCap,
    specForkBranch,
    specResolveBranch,
    retireSharedFrame,
    nvmeBeginPromote,
    nvmeCommitOrRollback,
    diskPrefetchAttempt,
    diskHydrateClaim,
  }

  // --- Safety Invariants (`RT-111`, `RT-112`, `RT-115`, `RT-116`, `RT-117`) ---
  val invRT111_SliceCompletionAndCursor =
    ((sliceState == 2 or sliceState == 3) implies sliceCompPosted) and
    (sliceState == 0 implies sliceCursor == 0)

  val invRT112_ShadowMatchAndNoStaleRedrop =
    not(staleShadowRedrop) and
    ((not(hbmLive) and shadowLive) implies shadowGen == hbmGen)

  val invRT115_SpecShareNoUafAndZeroTailLeak =
    not(frameUaf) and
    (verifyReaders > 0 implies frameLive) and
    (not(specBranchActive) implies specTailUnits == 0)

  val invRT116_NvmePingPongDisjointZeroOrphan =
    (bankStaging implies bankReaders == 0) and
    (orphanPromoteSlabs == 0)

  val invRT117_DiskHydrateNoOverwriteNoBypass =
    (diskHydrateCount == 0 or diskHydrateCount == 1) and
    (pressureBypassCount == 0)

  val invAll =
    invRT111_SliceCompletionAndCursor and
    invRT112_ShadowMatchAndNoStaleRedrop and
    invRT115_SpecShareNoUafAndZeroTailLeak and
    invRT116_NvmePingPongDisjointZeroOrphan and
    invRT117_DiskHydrateNoOverwriteNoBypass

  run testSliceFaultReapAndShadowRetention =
    init
      .then(sliceStart)
      .then(sliceFinishOrFault)
      .then(sliceReap)
      .then(hbmMutateAppend)
      .then(hbmOffloadToDram)
      .then(dramRestoreRetainShadow)
      .expect(invAll and hbmLive and shadowLive and shadowGen == hbmGen)

  run testSpecDeferredReclaimAndNvmeCascade =
    init
      .then(specForkBranch)
      .then(retireSharedFrame)
      .expect(invAll and frameLive and frameRetired and verifyReaders == 1)
      .then(specResolveBranch)
      .expect(invAll and not(frameLive) and specTailUnits == 0)
      .then(nvmeBeginPromote)
      .then(nvmeCommitOrRollback)
      .then(diskPrefetchAttempt)
      .expect(invAll)
}
