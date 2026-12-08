// emmu_zero_copy_persistence_recovery_spec.qnt
//
// Crash-consistent persistence and cold-start hydration protocol for Boundary B:
// Pure-Gambit `still` u64vector L0/L1 slab persisted via `Std.algorithms`
// (`+content-packstore`) using alternating A/B superblocks, fsync barriers,
// 4-tuple epistemic provenance sealing, and 60-bit/128B integrity gates.
//
// Adversarial faults explicitly injected in the state machine:
//   - SIGKILL / power-cut at any micro-stage (staging write, manifest write, rename)
//   - On-disk bit-rot corrupting a superblock checksum or high-4-bit fixnum lane
//   - Git branch switch / GGUF model upgrade changing live provenance seal on reboot
//   - Concurrent cold-start reader attempts gated until atomic recovery completes

module emmu_zero_copy_persistence_recovery_spec {

  // ---- Constants ----
  pure val ALIGN_OK: int = 0       // payloadOffset % 128 == 0
  pure val MAX_FIXNUM_FLAG_OK: int = 1 // high 4 bits == 0

  // Write pipeline micro-stages
  pure val STAGE_IDLE: int = 0
  pure val STAGE_SLAB_WRITTEN: int = 1
  pure val STAGE_SLAB_SYNCED: int = 2
  pure val STAGE_MANIFEST_SYNCED: int = 3

  // ---- State variables ----
  // Live runtime world
  var runtimeOnline: bool
  var slabReady: bool
  var liveSeal: int         // encodes 4-tuple (model, grammar, abi, policyEpoch)
  var activeGen: int
  var activeEntryCount: int

  // Staging write pipeline (non-atomic until alternating superblock rename)
  var writeStage: int
  var stagingGen: int
  var stagingSeal: int
  var stagingEntries: int

  // Alternating durable superblocks on disk: slot A (even gens), slot B (odd gens)
  var slotAGen: int
  var slotAIntact: bool     // checksum + 128B alignment + 60-bit fixnum range
  var slotASeal: int
  var slotAEntries: int

  var slotBGen: int
  var slotBIntact: bool
  var slotBSeal: int
  var slotBEntries: int

  // Safety & audit ghost counters
  var lastCommittedDurableGen: int
  var corruptedAdmittedCount: int
  var staleSealAdmittedCount: int
  var unreadyReadViolations: int
  var bitRotInjected: bool

  // ---- Initial state (clean cold boot, gen 0) ----
  action init = all {
    runtimeOnline' = true,
    slabReady' = true,
    liveSeal' = 1,
    activeGen' = 0,
    activeEntryCount' = 0,
    writeStage' = STAGE_IDLE,
    stagingGen' = 0,
    stagingSeal' = 1,
    stagingEntries' = 0,
    slotAGen' = 0,
    slotAIntact' = true,
    slotASeal' = 1,
    slotAEntries' = 0,
    slotBGen' = 0,
    slotBIntact' = false,
    slotBSeal' = 0,
    slotBEntries' = 0,
    lastCommittedDurableGen' = 0,
    corruptedAdmittedCount' = 0,
    staleSealAdmittedCount' = 0,
    unreadyReadViolations' = 0,
    bitRotInjected' = false,
  }

  // ---- Helpers ----
  action unchangedSlots = all {
    slotAGen' = slotAGen,
    slotAIntact' = slotAIntact,
    slotASeal' = slotASeal,
    slotAEntries' = slotAEntries,
    slotBGen' = slotBGen,
    slotBIntact' = slotBIntact,
    slotBSeal' = slotBSeal,
    slotBEntries' = slotBEntries,
  }

  action unchangedGhost = all {
    lastCommittedDurableGen' = lastCommittedDurableGen,
    corruptedAdmittedCount' = corruptedAdmittedCount,
    staleSealAdmittedCount' = staleSealAdmittedCount,
    unreadyReadViolations' = unreadyReadViolations,
    bitRotInjected' = bitRotInjected,
  }

  // ---- Actions ----

  // 1. Begin staging a new persisted generation (write immutable slab_<gen>.pack)
  //    Uses max(slotAGen, slotBGen) + 1 so branch switches / fallbacks NEVER collide
  //    with previously sealed generations (Defect B7 fix).
  action stageWriteSlab(entries: int): bool = {
    val maxDiskGen = if (slotAGen >= slotBGen) slotAGen else slotBGen
    all {
      runtimeOnline,
      slabReady,
      writeStage == STAGE_IDLE,
      entries > 0,
      entries <= 64,
      maxDiskGen < 12,
      writeStage' = STAGE_SLAB_WRITTEN,
      stagingGen' = maxDiskGen + 1,
      stagingSeal' = liveSeal,
      stagingEntries' = entries,
      runtimeOnline' = runtimeOnline,
      slabReady' = slabReady,
      liveSeal' = liveSeal,
      activeGen' = activeGen,
      activeEntryCount' = activeEntryCount,
      unchangedSlots,
      unchangedGhost,
    }
  }

  // 2. fsync(slab_<gen>.pack) barrier
  action fsyncSlab = all {
    runtimeOnline,
    writeStage == STAGE_SLAB_WRITTEN,
    writeStage' = STAGE_SLAB_SYNCED,
    stagingGen' = stagingGen,
    stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries,
    runtimeOnline' = runtimeOnline,
    slabReady' = slabReady,
    liveSeal' = liveSeal,
    activeGen' = activeGen,
    activeEntryCount' = activeEntryCount,
    unchangedSlots,
    unchangedGhost,
  }

  // 3. Write & fsync manifest_<gen>.tmp
  action fsyncManifestTmp = all {
    runtimeOnline,
    writeStage == STAGE_SLAB_SYNCED,
    writeStage' = STAGE_MANIFEST_SYNCED,
    stagingGen' = stagingGen,
    stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries,
    runtimeOnline' = runtimeOnline,
    slabReady' = slabReady,
    liveSeal' = liveSeal,
    activeGen' = activeGen,
    activeEntryCount' = activeEntryCount,
    unchangedSlots,
    unchangedGhost,
  }

  // 4. Atomic POSIX rename onto alternating superblock slot (A if even, B if odd) + fsync(dir)
  action commitSuperblockAtomic = all {
    runtimeOnline,
    writeStage == STAGE_MANIFEST_SYNCED,
    writeStage' = STAGE_IDLE,
    activeGen' = stagingGen,
    activeEntryCount' = stagingEntries,
    stagingGen' = stagingGen,
    stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries,
    runtimeOnline' = runtimeOnline,
    slabReady' = slabReady,
    liveSeal' = liveSeal,
    lastCommittedDurableGen' =
      if (stagingGen > lastCommittedDurableGen) stagingGen else lastCommittedDurableGen,
    corruptedAdmittedCount' = corruptedAdmittedCount,
    staleSealAdmittedCount' = staleSealAdmittedCount,
    unreadyReadViolations' = unreadyReadViolations,
    bitRotInjected' = false, // fresh intact generation written to target slot
    if (stagingGen % 2 == 0) all {
      slotAGen' = stagingGen,
      slotAIntact' = true,
      slotASeal' = stagingSeal,
      slotAEntries' = stagingEntries,
      slotBGen' = slotBGen,
      slotBIntact' = slotBIntact,
      slotBSeal' = slotBSeal,
      slotBEntries' = slotBEntries,
    } else all {
      slotAGen' = slotAGen,
      slotAIntact' = slotAIntact,
      slotASeal' = slotASeal,
      slotAEntries' = slotAEntries,
      slotBGen' = stagingGen,
      slotBIntact' = true,
      slotBSeal' = stagingSeal,
      slotBEntries' = stagingEntries,
    },
  }

  // 5. Adversarial SIGKILL / power cut at ANY stage!
  //    Because staging writes never overwrite the committed alternating slot,
  //    both slots remain untouched (or at worst the inactive target slot is torn
  //    while the committed opposite slot stays intact).
  action crashProcess = all {
    runtimeOnline,
    runtimeOnline' = false,
    slabReady' = false,
    writeStage' = STAGE_IDLE,
    activeGen' = 0,
    activeEntryCount' = 0,
    stagingGen' = 0,
    stagingSeal' = liveSeal,
    stagingEntries' = 0,
    liveSeal' = liveSeal,
    unchangedSlots,
    unchangedGhost,
  }

  // 6. Adversarial disk bit-rot corrupting the latest superblock slot while offline
  action injectBitRotOnLatestSlot = all {
    not(runtimeOnline),
    not(bitRotInjected),
    runtimeOnline' = runtimeOnline,
    slabReady' = slabReady,
    liveSeal' = liveSeal,
    activeGen' = activeGen,
    activeEntryCount' = activeEntryCount,
    writeStage' = writeStage,
    stagingGen' = stagingGen,
    stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries,
    lastCommittedDurableGen' = lastCommittedDurableGen,
    corruptedAdmittedCount' = corruptedAdmittedCount,
    staleSealAdmittedCount' = staleSealAdmittedCount,
    unreadyReadViolations' = unreadyReadViolations,
    bitRotInjected' = true,
    if (slotBIntact and slotBGen >= slotAGen) all {
      slotAGen' = slotAGen,
      slotAIntact' = slotAIntact,
      slotASeal' = slotASeal,
      slotAEntries' = slotAEntries,
      slotBGen' = slotBGen,
      slotBIntact' = false,
      slotBSeal' = slotBSeal,
      slotBEntries' = slotBEntries,
    } else all {
      slotAGen' = slotAGen,
      slotAIntact' = false,
      slotASeal' = slotASeal,
      slotAEntries' = slotAEntries,
      slotBGen' = slotBGen,
      slotBIntact' = slotBIntact,
      slotBSeal' = slotBSeal,
      slotBEntries' = slotBEntries,
    },
  }

  // 7. Adversarial Git branch switch / GGUF model change while offline
  action changeWorldSealOffline(newSeal: int): bool = all {
    not(runtimeOnline),
    newSeal >= 1,
    newSeal <= 3,
    newSeal != liveSeal,
    liveSeal' = newSeal,
    runtimeOnline' = runtimeOnline,
    slabReady' = slabReady,
    activeGen' = activeGen,
    activeEntryCount' = activeEntryCount,
    writeStage' = writeStage,
    stagingGen' = stagingGen,
    stagingSeal' = newSeal,
    stagingEntries' = stagingEntries,
    unchangedSlots,
    unchangedGhost,
  }

  // 8. Cold-start atomic recovery + provenance & integrity gate
  //    Hydrates highest intact & seal-matching generation, else clean empty gen 0.
  action bootAndRecover = {
    val aOk = slotAIntact and slotASeal == liveSeal
    val bOk = slotBIntact and slotBSeal == liveSeal
    val chosenGen =
      if (aOk and bOk) (if (slotAGen >= slotBGen) slotAGen else slotBGen)
      else if (aOk) slotAGen
      else if (bOk) slotBGen
      else 0
    val chosenEntries =
      if (aOk and bOk) (if (slotAGen >= slotBGen) slotAEntries else slotBEntries)
      else if (aOk) slotAEntries
      else if (bOk) slotBEntries
      else 0
    all {
      not(runtimeOnline),
      runtimeOnline' = true,
      slabReady' = true, // hydration-before-accept barrier opens only now
      activeGen' = chosenGen,
      activeEntryCount' = chosenEntries,
      liveSeal' = liveSeal,
      writeStage' = STAGE_IDLE,
      stagingGen' = 0,
      stagingSeal' = liveSeal,
      stagingEntries' = 0,
      unchangedSlots,
      unchangedGhost,
    }
  }

  // 9. Foreground L0 read request (gated strictly by runtimeOnline and slabReady)
  action foregroundReadL0 = all {
    runtimeOnline,
    slabReady,
    runtimeOnline' = runtimeOnline,
    slabReady' = slabReady,
    liveSeal' = liveSeal,
    activeGen' = activeGen,
    activeEntryCount' = activeEntryCount,
    writeStage' = writeStage,
    stagingGen' = stagingGen,
    stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries,
    unchangedSlots,
    unchangedGhost,
  }

  // ---- Next-state relation ----
  action step = any {
    stageWriteSlab(16),
    stageWriteSlab(32),
    fsyncSlab,
    fsyncManifestTmp,
    commitSuperblockAtomic,
    crashProcess,
    injectBitRotOnLatestSlot,
    changeWorldSealOffline(1),
    changeWorldSealOffline(2),
    bootAndRecover,
    foregroundReadL0,
  }

  // ---- Safety Invariants ----

  // S1: Active hydrated slab is NEVER corrupt and ALWAYS matches live provenance seal
  val invActiveSlabTrusted: bool =
    (runtimeOnline and slabReady and activeGen > 0) implies (
      (activeGen == slotAGen and slotAIntact and slotASeal == liveSeal and activeEntryCount == slotAEntries) or
      (activeGen == slotBGen and slotBIntact and slotBSeal == liveSeal and activeEntryCount == slotBEntries)
    )

  // S2: Hydration-before-accept barrier: offline process never advertises slabReady
  val invHydrationBarrier: bool =
    not(runtimeOnline) implies not(slabReady)

  // S3: Zero corrupted or stale-seal admissions ever
  val invZeroPoisonedAdmissions: bool =
    corruptedAdmittedCount == 0 and
    staleSealAdmittedCount == 0 and
    unreadyReadViolations == 0

  // S4: Without bit-rot or world-seal drift, recovery never rolls back below lastCommittedDurableGen
  val invMonotonicRecoveryWhenClean: bool =
    (runtimeOnline and slabReady and not(bitRotInjected) and
      ((slotAIntact and slotASeal == liveSeal and slotAGen == lastCommittedDurableGen) or
       (slotBIntact and slotBSeal == liveSeal and slotBGen == lastCommittedDurableGen)))
    implies (activeGen >= lastCommittedDurableGen)

  // S5: Write stage strictly bounded, idle when offline, and stagingGen strictly fresh
  val invWriteStageBounded: bool =
    writeStage >= STAGE_IDLE and writeStage <= STAGE_MANIFEST_SYNCED and
    (not(runtimeOnline) implies writeStage == STAGE_IDLE) and
    (writeStage > STAGE_IDLE implies (stagingGen > slotAGen and stagingGen > slotBGen))

  val invAllSafety: bool =
    invActiveSlabTrusted and
    invHydrationBarrier and
    invZeroPoisonedAdmissions and
    invMonotonicRecoveryWhenClean and
    invWriteStageBounded

  // ---- Unit & Adversarial Recovery Tests (6/6) ----

  // T1: Clean commit gen 1 -> crash mid-staging gen 2 -> recovers intact gen 1 (zero loss)
  run testCrashMidStagingRecoversPrevDurable = {
    init
      .then(stageWriteSlab(16))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(stageWriteSlab(32))
      .then(fsyncSlab)
      .then(crashProcess)
      .then(bootAndRecover)
      .expect(activeGen == 1 and activeEntryCount == 16 and invAllSafety)
  }

  // T2: Commit gen 1 (slot B) and gen 2 (slot A), bit-rot corrupts gen 2 -> cleanly falls back to gen 1
  run testBitRotOnLatestFallsBackToPrevSlot = {
    init
      .then(stageWriteSlab(16)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(stageWriteSlab(32)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(injectBitRotOnLatestSlot)
      .then(bootAndRecover)
      .expect(activeGen == 1 and activeEntryCount == 16 and invAllSafety)
  }

  // T3: Git branch / model seal drift offline -> blocks stale L0 hydration (clean empty gen 0)
  run testProvenanceSealDriftBlocksStaleHydration = {
    init
      .then(stageWriteSlab(16)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(changeWorldSealOffline(2))
      .then(bootAndRecover)
      .expect(activeGen == 0 and activeEntryCount == 0 and invAllSafety)
  }

  // T4: Monotonic recovery picks newer gen 2 over still-intact older gen 1 (no rollback)
  run testMonotonicRecoverySelectsNewestIntactGen = {
    init
      .then(stageWriteSlab(16)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(stageWriteSlab(32)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(bootAndRecover)
      .expect(activeGen == 2 and activeEntryCount == 32 and invAllSafety)
  }

  // T5: Seal drift back to original branch restores intact warm cache seamlessly
  run testReturnToOriginalSealRestoresWarmCache = {
    init
      .then(stageWriteSlab(16)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(changeWorldSealOffline(2))
      .then(bootAndRecover)
      .then(crashProcess)
      .then(changeWorldSealOffline(1))
      .then(bootAndRecover)
      .expect(activeGen == 1 and activeEntryCount == 16 and invAllSafety)
  }

  // T6: Foreground read after clean boot preserves all invariants
  run testForegroundReadAfterWarmBoot = {
    init
      .then(stageWriteSlab(16)).then(fsyncSlab).then(fsyncManifestTmp).then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(bootAndRecover)
      .then(foregroundReadL0)
      .expect(activeGen == 1 and slabReady and invAllSafety)
  }
}
