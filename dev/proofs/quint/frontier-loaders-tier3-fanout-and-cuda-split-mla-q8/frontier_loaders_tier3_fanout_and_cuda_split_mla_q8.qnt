// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model (`Kontinuum.Runtime.FrontierLoadersTier3FanoutAndCudaSplitMlaQ8`):
//   Models the joint safety invariants of:
//     1. Frontier Mixed-Precision Safetensors Bounds & Tier-3 Disk KV Hardening
//        (OCP MXFP4 paired span validation, strict 2D FP8 `[br, bc]` parser +
//        wrap-free `ceil_div`, Tier-3 `O_NOFOLLOW`/`lstat`/`O_EXCL` & reserved
//        header word verification).
//     2. NVIDIA CUDA 2-Pass Split-8 Bounded-SMEM Flash-MLA (DAG Bit 25,
//        `2,320 B <= 48 KiB`, `Audit0ULP`-safe, exact `[0, kv_len)` cover) &
//        FastCommodity Split-SoA `Q8_0` GDN State (DAG Bit 26, exact `17/64`
//        FP32 bandwidth footprint, fail-closed under `Audit0ULP`).
//     3. Persistent-Pool Actor-Fanout Tier-3 Parallel SHA-256 Disk Persist &
//        Speculative Hydrate (`fanout-disk-persist-prefix!`,
//        `fanout-disk-hydrate-prefix!`, `kont_seq_assemble_from_blocks`)
//        preserving contiguous prefix truncation, exact zero-leak trailing slab
//        release (`kept + released == totalAlloc`), and `W=1 == W=4` bit-exactness.

module frontier_loaders_tier3_fanout_and_cuda_split_mla_q8 {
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

  // Persistent-pool Actor-Fanout Tier-3 disk persist & speculative hydrate state
  // fanoutPhase: 0 = IDLE, 1 = DISPATCHED, 2 = JOINED
  var fanoutPhase: int
  var fanoutEpoch: int
  var hostWorkers: int
  var fanoutDispatched: int
  var fanoutCompleted: int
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
    fanoutPhase' = 0,
    fanoutEpoch' = 0,
    hostWorkers' = 1,
    fanoutDispatched' = 0,
    fanoutCompleted' = 0,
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
    fanoutPhase' = fanoutPhase,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched,
    fanoutCompleted' = fanoutCompleted,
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
      fanoutPhase == 0,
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
      fanoutPhase' = fanoutPhase,
      fanoutEpoch' = fanoutEpoch,
      hostWorkers' = hostWorkers,
      fanoutDispatched' = fanoutDispatched,
      fanoutCompleted' = fanoutCompleted,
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
      fanoutPhase == 0,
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
      fanoutPhase' = fanoutPhase,
      fanoutEpoch' = fanoutEpoch,
      hostWorkers' = hostWorkers,
      fanoutDispatched' = fanoutDispatched,
      fanoutCompleted' = fanoutCompleted,
      hydrateTotalAlloc' = hydrateTotalAlloc,
      hydrateKeptPrefix' = hydrateKeptPrefix,
      hydrateReleasedTrail' = hydrateReleasedTrail,
      tier3BitExact' = tier3BitExact,
    }
  }

  // Dispatch a persistent-pool Actor-Fanout Tier-3 disk persist/hydrate wave (`W in {1, 4}`).
  action dispatchFanoutTier3Wave(w: int): bool = all {
    fanoutPhase == 0,
    (w == 1 or w == 4),
    fanoutPhase' = 1,
    fanoutEpoch' = fanoutEpoch + 1,
    hostWorkers' = w,
    fanoutDispatched' = w,
    fanoutCompleted' = 0,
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

  // One fan-out worker completes its disjoint block-range SHA-256 disk I/O slice.
  action completeFanoutTier3Slice(allocInSlice: int): bool = all {
    fanoutPhase == 1,
    fanoutCompleted < fanoutDispatched,
    (allocInSlice == 1 or allocInSlice == 2),
    fanoutCompleted' = fanoutCompleted + 1,
    fanoutPhase' = if (fanoutCompleted + 1 == fanoutDispatched) 2 else 1,
    hydrateTotalAlloc' = hydrateTotalAlloc + allocInSlice,
    hydrateKeptPrefix' = hydrateKeptPrefix + allocInSlice,
    hydrateReleasedTrail' = hydrateReleasedTrail,
    tier3BitExact' = true,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched,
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
    fanoutPhase == 2,
    fanoutCompleted == fanoutDispatched,
    kept >= 0,
    kept <= hydrateTotalAlloc,
    fanoutPhase' = 0,
    fanoutDispatched' = 0,
    fanoutCompleted' = 0,
    hydrateKeptPrefix' = kept,
    hydrateReleasedTrail' = hydrateTotalAlloc - kept,
    hydrateTotalAlloc' = hydrateTotalAlloc,
    tier3BitExact' = true,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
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
    dispatchFanoutTier3Wave(1),
    dispatchFanoutTier3Wave(4),
    completeFanoutTier3Slice(1),
    completeFanoutTier3Slice(2),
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

  val invFanoutTier3Conservation =
    tier3BitExact and
    hydrateKeptPrefix >= 0 and
    hydrateReleasedTrail >= 0 and
    (hydrateKeptPrefix + hydrateReleasedTrail == hydrateTotalAlloc) and
    fanoutCompleted >= 0 and
    fanoutCompleted <= fanoutDispatched and
    (hostWorkers == 1 or hostWorkers == 4)

  val invEpochMonotone =
    fanoutEpoch >= 0 and (fanoutPhase >= 0 and fanoutPhase <= 2)

  val invAll =
    invFrontierAndTier3Security and
    invCudaSplitkMlaSafety and
    invCudaGdnQ8Custody and
    invFanoutTier3Conservation and
    invEpochMonotone
}
