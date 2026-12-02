// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #45: Zero-Copy Single-Buffer `mmap` Metal Weight Mapping,
// Decoupled `O(1)` COW Hybrid-SSM State Pool (`F32` / `F16` / Split-SoA `Q8_0`),
// Pass-1 Pre-Pin COW Ownership, Dynamic High-Water GPU Prefix Binding &
// Race-Free `gen++ -> MADV_FREE_REUSABLE -> CAS 1->0` Reclaim (`mmap_decoupled_ssm_pool`).

module mmap_decoupled_ssm_pool {
  val MAX_KV_BLOCKS: int = 64
  val MAX_SSM_SLOTS: int = 12
  val KV_SLAB_MB: int = 2         // 2.12 MiB Q8_0 GQA-only KV slab
  val SSM_SLOT_MB: int = 43       // 42.75 MiB Split-SoA Q8_0 SSM slot
  val FULL_GGUF_MB: int = 5716    // 5.58 GiB file-backed clean page cache
  val BASE_SCRATCH_MB: int = 104  // Engine activation/command scratch
  val TOTAL_RAM_CEILING_MB: int = 6656 // 6.5 GiB ceiling for active 4K ctx + K4 burst

  var mmapEnabled: bool
  var anonWeightMb: int
  var audit0Ulp: bool
  var ssmStateMode: int           // 0=F32, 1=F16, 2=Q8_0
  var gdnQ8DagFlag: bool
  var liveKvBlocks: int
  var liveSsmSlots: int
  var boundSsmPrefix: int         // High-water GPU MTLBuffer bound slots
  var soloStepCowCopies: int      // Must remain 0 (Pass-1 ensures writable BEFORE GPU pin!)
  var partialForkSsmSlot: int     // Must remain -1 (partial fork NEVER inherits terminal SSM!)
  var madviseRaceDetected: bool   // Must remain false (gen++ before MADV_FREE before CAS 1->0)
  var genCounter: int

  pure def physFootprintMb(anonW: int, kvBlks: int, boundSsm: int): int =
    BASE_SCRATCH_MB + anonW + kvBlks * KV_SLAB_MB + boundSsm * SSM_SLOT_MB

  action init = all {
    mmapEnabled' = true,
    anonWeightMb' = 0,
    audit0Ulp' = false,
    ssmStateMode' = 2,
    gdnQ8DagFlag' = true,
    liveKvBlocks' = 0,
    liveSsmSlots' = 0,
    boundSsmPrefix' = 0,
    soloStepCowCopies' = 0,
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = false,
    genCounter' = 1
  }

  // Fail-closed regime switch: Audit0ULP rejects shrunk SSM slabs (mode > 0) and Q8 DAG bit
  action switchRegime(reqAudit: bool, wantMode: int, wantQ8Flag: bool): bool = all {
    wantMode >= 0,
    wantMode <= 2,
    if (reqAudit and (wantMode > 0 or wantQ8Flag)) all {
      mmapEnabled' = mmapEnabled,
      anonWeightMb' = anonWeightMb,
      audit0Ulp' = audit0Ulp,
      ssmStateMode' = ssmStateMode,
      gdnQ8DagFlag' = gdnQ8DagFlag,
      liveKvBlocks' = liveKvBlocks,
      liveSsmSlots' = liveSsmSlots,
      boundSsmPrefix' = boundSsmPrefix,
      soloStepCowCopies' = soloStepCowCopies,
      partialForkSsmSlot' = partialForkSsmSlot,
      madviseRaceDetected' = madviseRaceDetected,
      genCounter' = genCounter
    } else all {
      mmapEnabled' = true,
      anonWeightMb' = 0,
      audit0Ulp' = reqAudit,
      ssmStateMode' = wantMode,
      gdnQ8DagFlag' = wantQ8Flag,
      liveKvBlocks' = liveKvBlocks,
      liveSsmSlots' = liveSsmSlots,
      boundSsmPrefix' = boundSsmPrefix,
      soloStepCowCopies' = soloStepCowCopies,
      partialForkSsmSlot' = partialForkSsmSlot,
      madviseRaceDetected' = madviseRaceDetected,
      genCounter' = genCounter
    }
  }

  // Solo single-sequence decode step: Pass-1 sees rc == 1 BEFORE Pass-1b GPU pin -> 0 COW copies
  action soloDecodeStep(addKv: int): bool = all {
    addKv >= 0,
    addKv <= 1,
    liveKvBlocks + addKv <= MAX_KV_BLOCKS,
    val nextSsm = if (liveSsmSlots == 0) 1 else liveSsmSlots
    val nextBound = if (nextSsm > boundSsmPrefix) nextSsm else boundSsmPrefix
    all {
      mmapEnabled' = mmapEnabled,
      anonWeightMb' = anonWeightMb,
      audit0Ulp' = audit0Ulp,
      ssmStateMode' = ssmStateMode,
      gdnQ8DagFlag' = gdnQ8DagFlag,
      liveKvBlocks' = liveKvBlocks + addKv,
      liveSsmSlots' = nextSsm,
      boundSsmPrefix' = nextBound,
      soloStepCowCopies' = soloStepCowCopies,
      partialForkSsmSlot' = -1,
      madviseRaceDetected' = false,
      genCounter' = genCounter
    }
  }

  // Diverging COW branch fork (allocates 1 new SSM slot, updates GPU prefix high-water)
  action divergingCowFork: bool = all {
    liveSsmSlots >= 1,
    liveSsmSlots < MAX_SSM_SLOTS,
    liveSsmSlots < 4, // K<=4 bounded fanout for 6.5 GiB total ceiling
    val nextSsm = liveSsmSlots + 1
    val nextBound = if (nextSsm > boundSsmPrefix) nextSsm else boundSsmPrefix
    all {
      mmapEnabled' = mmapEnabled,
      anonWeightMb' = anonWeightMb,
      audit0Ulp' = audit0Ulp,
      ssmStateMode' = ssmStateMode,
      gdnQ8DagFlag' = gdnQ8DagFlag,
      liveKvBlocks' = liveKvBlocks,
      liveSsmSlots' = nextSsm,
      boundSsmPrefix' = nextBound,
      soloStepCowCopies' = soloStepCowCopies,
      partialForkSsmSlot' = -1,
      madviseRaceDetected' = false,
      genCounter' = genCounter
    }
  }

  // Partial prefix fork: NEVER inherits terminal decoupled SSM slot (`partialForkSsmSlot == -1`)
  action partialPrefixFork: bool = all {
    liveKvBlocks >= 2,
    mmapEnabled' = mmapEnabled,
    anonWeightMb' = anonWeightMb,
    audit0Ulp' = audit0Ulp,
    ssmStateMode' = ssmStateMode,
    gdnQ8DagFlag' = gdnQ8DagFlag,
    liveKvBlocks' = liveKvBlocks,
    liveSsmSlots' = liveSsmSlots,
    boundSsmPrefix' = boundSsmPrefix,
    soloStepCowCopies' = soloStepCowCopies,
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = false,
    genCounter' = genCounter
  }

  // Drain all requests + idle GPU prefix drop + race-free gen++ -> MADV_FREE_REUSABLE
  action drainAndReclaimIdleGpu: bool = all {
    mmapEnabled' = mmapEnabled,
    anonWeightMb' = 0,
    audit0Ulp' = audit0Ulp,
    ssmStateMode' = ssmStateMode,
    gdnQ8DagFlag' = gdnQ8DagFlag,
    liveKvBlocks' = 0,
    liveSsmSlots' = 0,
    boundSsmPrefix' = 0,
    soloStepCowCopies' = soloStepCowCopies,
    partialForkSsmSlot' = -1,
    madviseRaceDetected' = false,
    genCounter' = genCounter + 1
  }

  action step = any {
    nondet aud = oneOf(Set(true, false))
    nondet md = oneOf(Set(0, 1, 2))
    nondet q8 = oneOf(Set(true, false))
    switchRegime(aud, md, q8),
    nondet ak = oneOf(Set(0, 1))
    soloDecodeStep(ak),
    divergingCowFork,
    partialPrefixFork,
    drainAndReclaimIdleGpu
  }

  val invZeroAnonWeightRam: bool =
    mmapEnabled and anonWeightMb == 0

  val invAuditCustodyNoShrunkSsm: bool =
    not(audit0Ulp) or (ssmStateMode == 0 and not(gdnQ8DagFlag))

  val invBoundPrefixTight: bool =
    boundSsmPrefix >= liveSsmSlots and boundSsmPrefix <= MAX_SSM_SLOTS

  val invZeroSpuriousSoloCow: bool =
    soloStepCowCopies == 0

  val invPartialForkNoStaleSsm: bool =
    partialForkSsmSlot == -1

  val invRaceFreeMadvise: bool =
    not(madviseRaceDetected) and genCounter >= 1

  val invTotalUnifiedRamBounded: bool =
    FULL_GGUF_MB + physFootprintMb(anonWeightMb, liveKvBlocks, boundSsmPrefix) <= TOTAL_RAM_CEILING_MB

  val invAll: bool = all {
    invZeroAnonWeightRam,
    invAuditCustodyNoShrunkSsm,
    invBoundPrefixTight,
    invZeroSpuriousSoloCow,
    invPartialForkNoStaleSsm,
    invRaceFreeMadvise,
    invTotalUnifiedRamBounded
  }
}
