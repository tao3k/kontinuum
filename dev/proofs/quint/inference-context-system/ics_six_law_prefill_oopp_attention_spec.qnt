// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Red-Blue Spec for Six-Law Unification of Prefill, OOPP, and
// Epistemic Attention with `Runtime.InferenceContext` & `EMUU-KV`.

module ics_six_law_prefill_oopp_attention_spec {

  // Track encoding: 0 = flat-strict-zero-ulp, 1 = star-causal-routed-top-m
  pure val TRACK_STRICT = 0
  pure val TRACK_ROUTED = 1

  pure val BASE_CAP = 8192
  pure val KV_BYTES_PER_BLOCK = 65536

  pure def admitOoppCompaction(
      trk: int, capturingSlab: bool, chunkToks: int, protToks: int,
      nLayers: int, obsCost: int, savedComp: int): bool =
    if (trk == TRACK_STRICT) false
    else (not(capturingSlab)
          and chunkToks >= 64
          and protToks < chunkToks
          and nLayers >= 4
          and obsCost < savedComp)

  pure def admitRoutedAttention(
      trk: int, swaWin: int, batch: int, isTree: int,
      kvEp: int, rtEp: int, nBlocks: int, keptCnt: int,
      maxBlockIdx: int, obsBytes: int): bool =
    if (trk == TRACK_STRICT) false
    else (swaWin == 0
          and batch == 1
          and isTree == 0
          and kvEp == rtEp
          and nBlocks > 0
          and keptCnt > 0
          and keptCnt <= nBlocks
          and maxBlockIdx < nBlocks
          and obsBytes < (nBlocks - keptCnt) * KV_BYTES_PER_BLOCK)

  pure def scaleFreeCap(availMib: int, pressure: int): int =
    if (pressure >= 2) BASE_CAP / 4
    else if (pressure == 1 or availMib < 8192) BASE_CAP / 2
    else BASE_CAP

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  var track: int
  var capturingEmmuSlab: bool
  var corpusTokens: int
  var activeGpuTokens: int
  var kvWriteEpoch: int
  var routeEpoch: int
  var lastOoppCompacted: bool
  var lastRoutedAttn: bool
  var lastLayerKvUniform: bool
  var lastOrgSpinePinned: bool
  var lastBpatBytes: int
  var lastFlatBytes: int
  var strictViolations: int
  var slabCorruptions: int
  var maxwellViolations: int
  var oobBlockReads: int

  action init = all {
    track' = TRACK_STRICT,
    capturingEmmuSlab' = false,
    corpusTokens' = 1024,
    activeGpuTokens' = 1024,
    kvWriteEpoch' = 1,
    routeEpoch' = 1,
    lastOoppCompacted' = false,
    lastRoutedAttn' = false,
    lastLayerKvUniform' = true,
    lastOrgSpinePinned' = true,
    lastBpatBytes' = 0,
    lastFlatBytes' = 0,
    strictViolations' = 0,
    slabCorruptions' = 0,
    maxwellViolations' = 0,
    oobBlockReads' = 0,
  }

  action setTrack(newTrack: int): bool = all {
    track' = newTrack,
    capturingEmmuSlab' = capturingEmmuSlab,
    corpusTokens' = corpusTokens,
    activeGpuTokens' = activeGpuTokens,
    kvWriteEpoch' = kvWriteEpoch,
    routeEpoch' = routeEpoch,
    lastOoppCompacted' = false,
    lastRoutedAttn' = false,
    lastLayerKvUniform' = lastLayerKvUniform,
    lastOrgSpinePinned' = lastOrgSpinePinned,
    lastBpatBytes' = lastBpatBytes,
    lastFlatBytes' = lastFlatBytes,
    strictViolations' = strictViolations,
    slabCorruptions' = slabCorruptions,
    maxwellViolations' = maxwellViolations,
    oobBlockReads' = oobBlockReads,
  }

  action runPrefillWave(
      isSlabCap: bool, chunkToks: int, protToks: int,
      obsCost: int, savedComp: int, corpusDelta: int,
      availMib: int, pressure: int): bool = {
    val adm = admitOoppCompaction(track, isSlabCap, chunkToks, protToks, 30, obsCost, savedComp)
    val nextCorpus = corpusTokens + corpusDelta
    val cap = scaleFreeCap(availMib, pressure)
    val nextActive = minInt(nextCorpus, cap)
    all {
      track' = track,
      capturingEmmuSlab' = isSlabCap,
      corpusTokens' = nextCorpus,
      activeGpuTokens' = nextActive,
      kvWriteEpoch' = kvWriteEpoch + 1,
      routeEpoch' = routeEpoch,
      lastOoppCompacted' = adm,
      lastRoutedAttn' = false,
      lastLayerKvUniform' = not(adm),
      lastOrgSpinePinned' = true,
      lastBpatBytes' = lastBpatBytes,
      lastFlatBytes' = lastFlatBytes,
      strictViolations' = strictViolations + (if (track == TRACK_STRICT and adm) 1 else 0),
      slabCorruptions' = slabCorruptions + (if (isSlabCap and adm) 1 else 0),
      maxwellViolations' = maxwellViolations + (if (adm and obsCost >= savedComp) 1 else 0),
      oobBlockReads' = oobBlockReads,
    }
  }

  action syncRouteEpoch = all {
    track' = track,
    capturingEmmuSlab' = capturingEmmuSlab,
    corpusTokens' = corpusTokens,
    activeGpuTokens' = activeGpuTokens,
    kvWriteEpoch' = kvWriteEpoch,
    routeEpoch' = kvWriteEpoch,
    lastOoppCompacted' = lastOoppCompacted,
    lastRoutedAttn' = lastRoutedAttn,
    lastLayerKvUniform' = lastLayerKvUniform,
    lastOrgSpinePinned' = lastOrgSpinePinned,
    lastBpatBytes' = lastBpatBytes,
    lastFlatBytes' = lastFlatBytes,
    strictViolations' = strictViolations,
    slabCorruptions' = slabCorruptions,
    maxwellViolations' = maxwellViolations,
    oobBlockReads' = oobBlockReads,
  }

  action runDecodeAttention(
      swaWin: int, batch: int, isTree: int, nBlocks: int,
      keptCnt: int, maxBlockIdx: int, obsBytes: int): bool = {
    val adm = admitRoutedAttention(
      track, swaWin, batch, isTree, kvWriteEpoch, routeEpoch,
      nBlocks, keptCnt, maxBlockIdx, obsBytes)
    val flatB = nBlocks * KV_BYTES_PER_BLOCK
    val effB = if (adm) keptCnt * KV_BYTES_PER_BLOCK + obsBytes else flatB
    all {
      track' = track,
      capturingEmmuSlab' = capturingEmmuSlab,
      corpusTokens' = corpusTokens,
      activeGpuTokens' = activeGpuTokens,
      kvWriteEpoch' = kvWriteEpoch,
      routeEpoch' = routeEpoch,
      lastOoppCompacted' = lastOoppCompacted,
      lastRoutedAttn' = adm,
      lastLayerKvUniform' = lastLayerKvUniform,
      lastOrgSpinePinned' = lastOrgSpinePinned,
      lastBpatBytes' = effB,
      lastFlatBytes' = flatB,
      strictViolations' = strictViolations + (if (track == TRACK_STRICT and adm) 1 else 0),
      slabCorruptions' = slabCorruptions,
      maxwellViolations' = maxwellViolations + (if (adm and effB >= flatB) 1 else 0),
      oobBlockReads' = oobBlockReads + (if (adm and (maxBlockIdx >= nBlocks or swaWin > 0)) 1 else 0),
    }
  }

  action step = {
    nondet trk = Set(TRACK_STRICT, TRACK_ROUTED).oneOf()
    nondet isCap = Set(true, false).oneOf()
    nondet cToks = Set(32, 128, 512, 2048).oneOf()
    nondet pToks = Set(32, 128, 512).oneOf()
    nondet oCost = Set(10, 500, 5000).oneOf()
    nondet sComp = Set(100, 1000, 10000).oneOf()
    nondet cDelta = Set(128, 4096, 500000).oneOf()
    nondet avail = Set(4096, 12000, 24000).oneOf()
    nondet pres = Set(0, 1, 2).oneOf()
    nondet swa = Set(0, 1024).oneOf()
    nondet bsz = Set(1, 4).oneOf()
    nondet isTr = Set(0, 1).oneOf()
    nondet nBlk = Set(16, 32, 64).oneOf()
    nondet kCnt = Set(4, 8, 16, 31).oneOf()
    nondet maxB = Set(15, 31, 63, 64).oneOf()
    nondet oBytes = Set(1024, 65536, 131072).oneOf()
    any {
      setTrack(trk),
      runPrefillWave(isCap, cToks, pToks, oCost, sComp, cDelta, avail, pres),
      syncRouteEpoch,
      runDecodeAttention(swa, bsz, isTr, nBlk, kCnt, maxB, oBytes),
    }
  }

  val invZeroStrictViolations = strictViolations == 0
  val invZeroSlabCorruptions = slabCorruptions == 0
  val invZeroMaxwellViolations = maxwellViolations == 0
  val invZeroOobOrSwaRouted = oobBlockReads == 0
  val invScaleFreeResidencyBounded = activeGpuTokens <= BASE_CAP
  val invBpatNeverExceedsFlat = lastBpatBytes <= lastFlatBytes
  val invOrgSpineProtected = lastOrgSpinePinned

  val allInvariants = and {
    invZeroStrictViolations,
    invZeroSlabCorruptions,
    invZeroMaxwellViolations,
    invZeroOobOrSwaRouted,
    invScaleFreeResidencyBounded,
    invBpatNeverExceedsFlat,
    invOrgSpineProtected,
  }

  // Red-Team Run 1: Strict track rejects BOTH OOPP compaction & Routed Attention
  run redNegStrictTrackRun =
    init
      .then(runPrefillWave(false, 2048, 128, 10, 10000, 2048, 24000, 0))
      .then(syncRouteEpoch)
      .then(runDecodeAttention(0, 1, 0, 32, 4, 31, 1024))
      .then(all {
        assert(not(lastOoppCompacted)),
        assert(not(lastRoutedAttn)),
        assert(allInvariants),
        setTrack(TRACK_STRICT),
      })

  // Red-Team Run 2: EMUU-KV slab capture blocks OOPP even on routed track;
  // SWA / stale epoch / Maxwell-negative-ROI all fail closed!
  run redNegSlabAndMaxwellRun =
    init
      .then(setTrack(TRACK_ROUTED))
      .then(runPrefillWave(true, 256, 32, 10, 5000, 500000, 24000, 0))
      .then(all {
        assert(not(lastOoppCompacted)),
        assert(lastLayerKvUniform),
        assert(activeGpuTokens <= BASE_CAP),
        // SWA layer rejected even with synced epoch
        syncRouteEpoch,
      })
      .then(runDecodeAttention(1024, 1, 0, 32, 4, 31, 1024))
      .then(all {
        assert(not(lastRoutedAttn)),
        // Negative-ROI observer cost rejected
        runDecodeAttention(0, 1, 0, 32, 31, 31, 131072),
      })
      .then(all {
        assert(not(lastRoutedAttn)),
        assert(allInvariants),
        setTrack(TRACK_ROUTED),
      })

  // Happy Path Run 3: Routed track with synced epoch, Global layer (`swa=0`),
  // valid in-bounds S_1 (`4/32` blocks), and low observer cost (`1024 B`) ->
  // LIVE routed execution with strict BPAT reduction!
  run happyRoutedSiliconRun =
    init
      .then(setTrack(TRACK_ROUTED))
      .then(runPrefillWave(false, 1024, 128, 50, 8000, 1000000, 16000, 0))
      .then(syncRouteEpoch)
      .then(runDecodeAttention(0, 1, 0, 32, 4, 31, 1024))
      .then(all {
        assert(lastRoutedAttn),
        assert(lastBpatBytes < lastFlatBytes),
        assert(activeGpuTokens <= BASE_CAP),
        assert(allInvariants),
        setTrack(TRACK_ROUTED),
      })
}
