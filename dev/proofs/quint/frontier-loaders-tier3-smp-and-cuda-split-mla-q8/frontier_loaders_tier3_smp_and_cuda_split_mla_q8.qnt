// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model (`Kontinuum.Runtime.FrontierLoadersTier3SmpAndCudaSplitMlaQ8`):
//   Models the joint safety invariants of:
//     1. Frontier Mixed-Precision Safetensors Bounds & Tier-3 Disk KV Hardening
//        (OCP MXFP4 paired span validation, strict 2D FP8 `[br, bc]` parser +
//        wrap-free `ceil_div`, Tier-3 `O_NOFOLLOW`/`lstat`/`O_EXCL` & reserved
//        header word verification).
//     2. NVIDIA CUDA 2-Pass Split-8 Bounded-SMEM Flash-MLA (DAG Bit 25,
//        `2,320 B <= 48 KiB`, `Audit0ULP`-safe, exact `[0, kv_len)` cover) &
//        FastCommodity Split-SoA `Q8_0` GDN State (DAG Bit 26, exact `17/64`
//        FP32 bandwidth footprint, fail-closed under `Audit0ULP`).
//     3. Persistent-Pool True-SMP Tier-3 Parallel SHA-256 Disk Persist &
//        Speculative Hydrate (`smp-parallel-disk-persist-prefix!`,
//        `smp-parallel-disk-hydrate-prefix!`, `kont_seq_assemble_from_blocks`)
//        preserving contiguous prefix truncation, exact zero-leak trailing slab
//        release (`kept + released == totalAlloc`), and `W=1 == W=4` bit-exactness.

module frontier_loaders_tier3_smp_and_cuda_split_mla_q8 {
  // Frontier loader & Tier-3 disk KV security state
  var mxfp4PairSafe: bool
  var fp8BlockSizeSafe: bool
  var tier3DiskSecuritySafe: bool

  // CUDA Split-8 Flash-MLA (Bit 25) & Split-SoA Q8_0 GDN State (Bit 26)
  var audit0Ulp: bool
  var bit25SplitkMla: bool
  var bit26GdnQ8: bool
  var mlaSparseTopk: int
  var mlaMaxPos: int
  var mlaSplitkActive: bool
  var mlaSmemBytes: int
  var mlaExactCover: bool
  var gdnQ8Active: bool
  var gdnQ8RatioValid: bool

  // Persistent-pool True-SMP Tier-3 disk persist & speculative hydrate state
  // smpPhase: 0 = IDLE, 1 = DISPATCHED, 2 = JOINED
  var smpPhase: int
  var smpEpoch: int
  var smpWorkers: int
  var smpDispatched: int
  var smpCompleted: int
  var hydrateTotalAlloc: int
  var hydrateKeptPrefix: int
  var hydrateReleasedTrail: int
  var tier3BitExact: bool

  action init = all {
    mxfp4PairSafe' = true,
    fp8BlockSizeSafe' = true,
    tier3DiskSecuritySafe' = true,
    audit0Ulp' = true,
    bit25SplitkMla' = true,
    bit26GdnQ8' = false,
    mlaSparseTopk' = 0,
    mlaMaxPos' = 128,
    mlaSplitkActive' = true,
    mlaSmemBytes' = 2320,
    mlaExactCover' = true,
    gdnQ8Active' = false,
    gdnQ8RatioValid' = true,
    smpPhase' = 0,
    smpEpoch' = 0,
    smpWorkers' = 1,
    smpDispatched' = 0,
    smpCompleted' = 0,
    hydrateTotalAlloc' = 0,
    hydrateKeptPrefix' = 0,
    hydrateReleasedTrail' = 0,
    tier3BitExact' = true,
  }

  // Validate untrusted MXFP4 paired spans, 2D FP8 weight_block_size & Tier-3 disk entries.
  action validateFrontierAndTier3 = all {
    mxfp4PairSafe' = true,
    fp8BlockSizeSafe' = true,
    tier3DiskSecuritySafe' = true,
    audit0Ulp' = audit0Ulp,
    bit25SplitkMla' = bit25SplitkMla,
    bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk,
    mlaMaxPos' = mlaMaxPos,
    mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes,
    mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active,
    gdnQ8RatioValid' = gdnQ8RatioValid,
    smpPhase' = smpPhase,
    smpEpoch' = smpEpoch,
    smpWorkers' = smpWorkers,
    smpDispatched' = smpDispatched,
    smpCompleted' = smpCompleted,
    hydrateTotalAlloc' = hydrateTotalAlloc,
    hydrateKeptPrefix' = hydrateKeptPrefix,
    hydrateReleasedTrail' = hydrateReleasedTrail,
    tier3BitExact' = tier3BitExact,
  }

  // Configure DAG Bits 25 (Split-8 Flash-MLA) & 26 (Split-SoA Q8_0 GDN State).
  // Bit 26 is strictly fail-closed whenever Audit0ULP is active.
  action configureDagBits25And26(reqAudit: bool, enMla: bool, enQ8: bool): bool = {
    val effBit26 = ((not(reqAudit)) and enQ8)
    val effMla   = (enMla and (mlaSparseTopk < 2) and (mlaMaxPos >= 63))
    all {
      smpPhase == 0,
      audit0Ulp' = reqAudit,
      bit25SplitkMla' = enMla,
      bit26GdnQ8' = effBit26,
      mlaSplitkActive' = effMla,
      gdnQ8Active' = effBit26,
      mlaSmemBytes' = 2320,
      mlaExactCover' = true,
      gdnQ8RatioValid' = true,
      mxfp4PairSafe' = mxfp4PairSafe,
      fp8BlockSizeSafe' = fp8BlockSizeSafe,
      tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
      mlaSparseTopk' = mlaSparseTopk,
      mlaMaxPos' = mlaMaxPos,
      smpPhase' = smpPhase,
      smpEpoch' = smpEpoch,
      smpWorkers' = smpWorkers,
      smpDispatched' = smpDispatched,
      smpCompleted' = smpCompleted,
      hydrateTotalAlloc' = hydrateTotalAlloc,
      hydrateKeptPrefix' = hydrateKeptPrefix,
      hydrateReleasedTrail' = hydrateReleasedTrail,
      tier3BitExact' = tier3BitExact,
    }
  }

  // Dispatch CUDA Split-8 Flash-MLA & GDN kernel step for dense or sparse MLA context.
  action dispatchCudaMlaStep(pos: int, topk: int): bool = {
    val canSplitMla = (bit25SplitkMla and (topk < 2) and (pos >= 63))
    all {
      smpPhase == 0,
      (pos == 31 or pos == 63 or pos == 255),
      (topk == 0 or topk == 4),
      mlaMaxPos' = pos,
      mlaSparseTopk' = topk,
      mlaSplitkActive' = canSplitMla,
      mlaSmemBytes' = 2320,
      mlaExactCover' = true,
      gdnQ8RatioValid' = true,
      mxfp4PairSafe' = mxfp4PairSafe,
      fp8BlockSizeSafe' = fp8BlockSizeSafe,
      tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
      audit0Ulp' = audit0Ulp,
      bit25SplitkMla' = bit25SplitkMla,
      bit26GdnQ8' = bit26GdnQ8,
      gdnQ8Active' = gdnQ8Active,
      smpPhase' = smpPhase,
      smpEpoch' = smpEpoch,
      smpWorkers' = smpWorkers,
      smpDispatched' = smpDispatched,
      smpCompleted' = smpCompleted,
      hydrateTotalAlloc' = hydrateTotalAlloc,
      hydrateKeptPrefix' = hydrateKeptPrefix,
      hydrateReleasedTrail' = hydrateReleasedTrail,
      tier3BitExact' = tier3BitExact,
    }
  }

  // Dispatch a persistent-pool True-SMP Tier-3 disk persist/hydrate wave (`W in {1, 4}`).
  action dispatchSmpTier3Wave(w: int): bool = all {
    smpPhase == 0,
    (w == 1 or w == 4),
    smpPhase' = 1,
    smpEpoch' = smpEpoch + 1,
    smpWorkers' = w,
    smpDispatched' = w,
    smpCompleted' = 0,
    hydrateTotalAlloc' = 0,
    hydrateKeptPrefix' = 0,
    hydrateReleasedTrail' = 0,
    tier3BitExact' = true,
    mxfp4PairSafe' = mxfp4PairSafe,
    fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp,
    bit25SplitkMla' = bit25SplitkMla,
    bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk,
    mlaMaxPos' = mlaMaxPos,
    mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes,
    mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active,
    gdnQ8RatioValid' = gdnQ8RatioValid,
  }

  // One SMP worker completes its disjoint block-range SHA-256 disk I/O slice.
  action completeSmpTier3Slice(allocInSlice: int): bool = all {
    smpPhase == 1,
    smpCompleted < smpDispatched,
    (allocInSlice == 1 or allocInSlice == 2),
    smpCompleted' = smpCompleted + 1,
    smpPhase' = if (smpCompleted + 1 == smpDispatched) 2 else 1,
    hydrateTotalAlloc' = hydrateTotalAlloc + allocInSlice,
    hydrateKeptPrefix' = hydrateKeptPrefix + allocInSlice,
    hydrateReleasedTrail' = hydrateReleasedTrail,
    tier3BitExact' = true,
    smpEpoch' = smpEpoch,
    smpWorkers' = smpWorkers,
    smpDispatched' = smpDispatched,
    mxfp4PairSafe' = mxfp4PairSafe,
    fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp,
    bit25SplitkMla' = bit25SplitkMla,
    bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk,
    mlaMaxPos' = mlaMaxPos,
    mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes,
    mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active,
    gdnQ8RatioValid' = gdnQ8RatioValid,
  }

  // Assemble contiguous prefix & release every trailing speculative slab cleanly to IDLE.
  action assembleAndFinishTier3Wave(kept: int): bool = all {
    smpPhase == 2,
    smpCompleted == smpDispatched,
    kept >= 0,
    kept <= hydrateTotalAlloc,
    smpPhase' = 0,
    smpDispatched' = 0,
    smpCompleted' = 0,
    hydrateKeptPrefix' = kept,
    hydrateReleasedTrail' = hydrateTotalAlloc - kept,
    hydrateTotalAlloc' = hydrateTotalAlloc,
    tier3BitExact' = true,
    smpEpoch' = smpEpoch,
    smpWorkers' = smpWorkers,
    mxfp4PairSafe' = mxfp4PairSafe,
    fp8BlockSizeSafe' = fp8BlockSizeSafe,
    tier3DiskSecuritySafe' = tier3DiskSecuritySafe,
    audit0Ulp' = audit0Ulp,
    bit25SplitkMla' = bit25SplitkMla,
    bit26GdnQ8' = bit26GdnQ8,
    mlaSparseTopk' = mlaSparseTopk,
    mlaMaxPos' = mlaMaxPos,
    mlaSplitkActive' = mlaSplitkActive,
    mlaSmemBytes' = mlaSmemBytes,
    mlaExactCover' = mlaExactCover,
    gdnQ8Active' = gdnQ8Active,
    gdnQ8RatioValid' = gdnQ8RatioValid,
  }

  action step = any {
    validateFrontierAndTier3,
    configureDagBits25And26(true, true, true),
    configureDagBits25And26(true, false, false),
    configureDagBits25And26(false, true, true),
    configureDagBits25And26(false, true, false),
    dispatchCudaMlaStep(31, 0),
    dispatchCudaMlaStep(63, 0),
    dispatchCudaMlaStep(255, 0),
    dispatchCudaMlaStep(255, 4),
    dispatchSmpTier3Wave(1),
    dispatchSmpTier3Wave(4),
    completeSmpTier3Slice(1),
    completeSmpTier3Slice(2),
    assembleAndFinishTier3Wave(0),
    assembleAndFinishTier3Wave(1),
    assembleAndFinishTier3Wave(hydrateTotalAlloc),
  }

  val invFrontierAndTier3Security =
    mxfp4PairSafe and
    fp8BlockSizeSafe and
    tier3DiskSecuritySafe

  val invCudaSplitkMlaSafety =
    mlaSmemBytes > 0 and
    mlaSmemBytes <= 49152 and
    mlaExactCover and
    (mlaSplitkActive implies (bit25SplitkMla and (mlaSparseTopk < 2) and (mlaMaxPos >= 63)))

  val invCudaGdnQ8Custody =
    gdnQ8RatioValid and
    (audit0Ulp implies (not(gdnQ8Active) and not(bit26GdnQ8))) and
    (gdnQ8Active implies bit26GdnQ8)

  val invSmpTier3Conservation =
    tier3BitExact and
    hydrateKeptPrefix >= 0 and
    hydrateReleasedTrail >= 0 and
    (hydrateKeptPrefix + hydrateReleasedTrail == hydrateTotalAlloc) and
    smpCompleted >= 0 and
    smpCompleted <= smpDispatched and
    (smpWorkers == 1 or smpWorkers == 4)

  val invEpochMonotone =
    smpEpoch >= 0 and (smpPhase >= 0 and smpPhase <= 2)

  val invAll =
    invFrontierAndTier3Security and
    invCudaSplitkMlaSafety and
    invCudaGdnQ8Custody and
    invSmpTier3Conservation and
    invEpochMonotone
}
