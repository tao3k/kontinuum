// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0154 (Whole-System 7-Layer Multi-Platform):
//   Covers all 6 backend classes:
//     - metal  ("unified-amx"):     Apple Metal UMA + SLC + AMX
//     - cuda   ("discrete-tensor"): NVIDIA CUDA HBM + L2 Persistence + Async DMA
//     - rocm   ("discrete-matrix"): AMD ROCm HBM + Infinity Cache (MALL) + Async DMA
//     - ascend ("discrete-cube"):   Huawei Ascend CANN HBM + L2/UB + Async DMA + 0-ULP gate
//     - vulkan ("vulkan-compute"):  Vulkan portable compute + Staging DMA
//     - cpu    ("cpu-simd"):        Host AVX-512 / AMX / NEON / SVE + LLC

module plas_cjk_multiplatform {
  // ── Layer 0 & 2: Backend Identity & Declarative Capability Profile ──
  var backendId: str             // "metal" | "cuda" | "rocm" | "ascend" | "vulkan" | "cpu"
  var profileName: str
  var memoryTopology: str        // "unified" | "discrete"
  var devHbmMb: int              // 0 on unified/cpu; >0 on discrete HBM accelerators
  var hostRamMb: int
  var fastCacheMb: int           // vendor-neutral: SLC / L2 Persist / UB / MALL / LLC
  var ridgeBatch: int
  var dmaH2dUs: int              // 0 on unified/cpu; >0 on discrete staging/DMA
  var coldIoMode: str            // "nocache-pread" | "direct-io" | "pinned-host-mmap" | "sync-mmap"
  var zeroUlpQualified: bool

  // ── Layer 0 & 1: Ticket Isolation, Actuator Policy-Freedom & 6-Tuple Kernel ──
  var ticketBackendId: str       // MUST equal backendId
  var crossBackendTicketUsed: bool
  var actuatorPolicyBits: int    // MUST stay 0 across ALL 6 backends!
  var kernelBackendId: str       // MUST equal backendId on verify
  var kernelZeroUlpCertified: bool

  // ── Layer 3: Dual-Topology Memory & Vendor-Neutral Fast-Cache GDN Delta-Log ──
  var modelMb: int
  var devRuntimeMb: int
  var devDraftMb: int
  var hostRuntimeMb: int
  var ngramResidentMb: int
  var ngramCapMb: int            // <= 256 MiB hard ceiling
  var majorPageFaults: int       // MUST stay 0
  var gdnBaseMb: int
  var activeBranches: int
  var gdnDeltaMb: int            // per-branch rank-k WY delta-log size

  // ── Layer 5: Dynamic Vocabulary UTF-8 Byte-Phase Automaton ──
  var vocabSize: int             // 248320 (Qwen4), 262144 (Gemma-4), 152064
  var phaseTableLen: int         // MUST equal vocabSize
  var utf8Debt: int              // 0..3 dangling continuation bytes
  var illegalBigramEmitted: bool

  // ── Layer 5: Unbiased Leviathan-Chen Stochastic Speculation (temp > 0) ──
  var probScale: int             // 1000
  var tempMilli: int
  var draftMasked: bool
  var targetClamped: bool        // MUST stay false
  var sumAccMass: int
  var sumResMass: int
  var klDriftMilli: int          // MUST stay 0

  // ── Layer 5: Dual-Hypothesis BPE Coalescer & Continuous Tenant-Regime Reshaper ──
  var waveBudget: int
  var activeTreeNodes: int
  var canonicalBytesHash: int
  var splitBytesHash: int
  var splitBranchNeeded: bool
  var splitBranchRetained: bool
  var freedSlots: int
  var activeTenants: int
  var regime: str                // "spare-reshape" | "saturated-truncate"
  var truncatedInSpare: bool
  var hotSketchPopcnt: int       // 0..256 (extensible wire-compat sketch)
  var candSketchPopcnt: int
  var unionSketchPopcnt: int
  var marginalPopcnt: int

  // ── Layer 4: Async Wave Lifecycle, DMA Fence & Canonical 0-ULP Slot Sort ──
  var phase: str                 // "idle" | "predrafting" | "dma_pending" | "verifying" | "committed"
  var waveEpoch: int
  var predraftEpoch: int
  var dmaCompleted: bool
  var slotsCanonicalSorted: bool
  var requireZeroUlp: bool
  var stalePredraftConsumed: bool
  var dmaBarrierViolated: bool
  var zeroUlpDispatchViolated: bool
  var unsortedVerifyDispatched: bool

  action initWithProfile(
    bId: str, pName: str, topo: str, hbm: int, hostRam: int, fCache: int,
    ridge: int, dma: int, ioMode: str, zQual: bool, vSize: int,
    mMb: int, dRt: int, dDr: int, hRt: int, ngMb: int
  ): bool = all {
    backendId' = bId,
    profileName' = pName,
    memoryTopology' = topo,
    devHbmMb' = hbm,
    hostRamMb' = hostRam,
    fastCacheMb' = fCache,
    ridgeBatch' = ridge,
    dmaH2dUs' = dma,
    coldIoMode' = ioMode,
    zeroUlpQualified' = zQual,
    ticketBackendId' = bId,
    crossBackendTicketUsed' = false,
    actuatorPolicyBits' = 0,
    kernelBackendId' = bId,
    kernelZeroUlpCertified' = zQual,
    vocabSize' = vSize,
    phaseTableLen' = vSize,
    utf8Debt' = 0,
    illegalBigramEmitted' = false,
    probScale' = 1000,
    tempMilli' = 0,
    draftMasked' = false,
    targetClamped' = false,
    sumAccMass' = 1000,
    sumResMass' = 0,
    klDriftMilli' = 0,
    waveBudget' = 8,
    activeTreeNodes' = 0,
    canonicalBytesHash' = 0,
    splitBytesHash' = 0,
    splitBranchNeeded' = false,
    splitBranchRetained' = true,
    freedSlots' = 0,
    modelMb' = mMb,
    devRuntimeMb' = dRt,
    devDraftMb' = dDr,
    hostRuntimeMb' = hRt,
    ngramResidentMb' = ngMb,
    ngramCapMb' = 32,
    majorPageFaults' = 0,
    gdnBaseMb' = 15,
    activeBranches' = 4,
    gdnDeltaMb' = 1,
    activeTenants' = 1,
    regime' = if (1 * 8 <= ridge) "spare-reshape" else "saturated-truncate",
    truncatedInSpare' = false,
    hotSketchPopcnt' = 8,
    candSketchPopcnt' = 8,
    unionSketchPopcnt' = 8,
    marginalPopcnt' = 0,
    phase' = "idle",
    waveEpoch' = 1,
    predraftEpoch' = 1,
    dmaCompleted' = (dma == 0),
    slotsCanonicalSorted' = true,
    requireZeroUlp' = zQual,
    stalePredraftConsumed' = false,
    dmaBarrierViolated' = false,
    zeroUlpDispatchViolated' = false,
    unsortedVerifyDispatched' = false,
  }

  action init = any {
    initWithProfile("metal",  "unified-amx",     "unified",  0,     32768,  24,  16, 0,
                    "nocache-pread",    true,  262144, 14336, 2048, 512,  512,  32),
    initWithProfile("cuda",   "discrete-tensor", "discrete", 81920, 262144, 50,  64, 120,
                    "pinned-host-mmap", true,  248320, 31744, 4096, 1024, 2048, 32),
    initWithProfile("rocm",   "discrete-matrix", "discrete", 196608,524288, 256, 64, 110,
                    "pinned-host-mmap", true,  248320, 31744, 4096, 1024, 2048, 32),
    initWithProfile("ascend", "discrete-cube",   "discrete", 65536, 262144, 64,  48, 150,
                    "direct-io",        false, 248320, 31744, 4096, 1024, 2048, 32),
    initWithProfile("vulkan", "vulkan-compute",  "discrete", 24576, 65536,  32,  16, 180,
                    "direct-io",        false, 262144, 14336, 2048, 512,  1024, 16),
    initWithProfile("cpu",    "cpu-simd",        "unified",  0,     65536,  32,  8,  0,
                    "nocache-pread",    true,  248320, 14336, 1024, 256,  512,  16),
  }

  action keepProfile = all {
    backendId' = backendId, profileName' = profileName, memoryTopology' = memoryTopology,
    devHbmMb' = devHbmMb, hostRamMb' = hostRamMb, fastCacheMb' = fastCacheMb,
    ridgeBatch' = ridgeBatch, dmaH2dUs' = dmaH2dUs, coldIoMode' = coldIoMode,
    vocabSize' = vocabSize, phaseTableLen' = phaseTableLen,
  }

  action keepActuator = all {
    ticketBackendId' = ticketBackendId, crossBackendTicketUsed' = crossBackendTicketUsed,
    actuatorPolicyBits' = actuatorPolicyBits, kernelBackendId' = kernelBackendId,
    kernelZeroUlpCertified' = kernelZeroUlpCertified,
  }

  action keepMemory = all {
    modelMb' = modelMb, devRuntimeMb' = devRuntimeMb, devDraftMb' = devDraftMb,
    hostRuntimeMb' = hostRuntimeMb, ngramResidentMb' = ngramResidentMb,
    ngramCapMb' = ngramCapMb, majorPageFaults' = majorPageFaults,
    gdnBaseMb' = gdnBaseMb, activeBranches' = activeBranches, gdnDeltaMb' = gdnDeltaMb,
  }

  action keepSampling = all {
    probScale' = probScale, tempMilli' = tempMilli, draftMasked' = draftMasked,
    targetClamped' = targetClamped, sumAccMass' = sumAccMass,
    sumResMass' = sumResMass, klDriftMilli' = klDriftMilli,
  }

  action keepBpe = all {
    waveBudget' = waveBudget, activeTreeNodes' = activeTreeNodes,
    canonicalBytesHash' = canonicalBytesHash, splitBytesHash' = splitBytesHash,
    splitBranchNeeded' = splitBranchNeeded, splitBranchRetained' = splitBranchRetained,
    freedSlots' = freedSlots,
  }

  action keepSketch = all {
    hotSketchPopcnt' = hotSketchPopcnt, candSketchPopcnt' = candSketchPopcnt,
    unionSketchPopcnt' = unionSketchPopcnt, marginalPopcnt' = marginalPopcnt,
  }

  action keepWave = all {
    phase' = phase, waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch,
    dmaCompleted' = dmaCompleted, slotsCanonicalSorted' = slotsCanonicalSorted,
    requireZeroUlp' = requireZeroUlp, stalePredraftConsumed' = stalePredraftConsumed,
    dmaBarrierViolated' = dmaBarrierViolated, zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
    unsortedVerifyDispatched' = unsortedVerifyDispatched,
  }

  action keepRegime = all {
    activeTenants' = activeTenants, regime' = regime, truncatedInSpare' = truncatedInSpare,
  }

  action emitUtf8Token(allCont: bool, leadNeed: int, trailDebt: int): bool = all {
    leadNeed >= 0, leadNeed <= 3, trailDebt >= 0, trailDebt <= 3,
    if (allCont) (leadNeed >= 1 and leadNeed <= utf8Debt) else (leadNeed == utf8Debt),
    utf8Debt' = if (allCont) (utf8Debt - leadNeed) else trailDebt,
    illegalBigramEmitted' = illegalBigramEmitted,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
  }

  action loadModelVocab(newVocab: int): bool = all {
    phase == "idle", newVocab > 0,
    vocabSize' = newVocab, phaseTableLen' = newVocab,
    utf8Debt' = 0, illegalBigramEmitted' = illegalBigramEmitted,
    backendId' = backendId, profileName' = profileName, memoryTopology' = memoryTopology,
    devHbmMb' = devHbmMb, hostRamMb' = hostRamMb, fastCacheMb' = fastCacheMb,
    ridgeBatch' = ridgeBatch, dmaH2dUs' = dmaH2dUs, coldIoMode' = coldIoMode,
    zeroUlpQualified' = zeroUlpQualified, keepActuator,
    keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
  }

  action forkGdnBranch(newBranches: int): bool = all {
    newBranches >= 1,
    gdnBaseMb + newBranches * gdnDeltaMb <= fastCacheMb,
    activeBranches' = newBranches,
    gdnBaseMb' = gdnBaseMb, gdnDeltaMb' = gdnDeltaMb,
    modelMb' = modelMb, devRuntimeMb' = devRuntimeMb, devDraftMb' = devDraftMb,
    hostRuntimeMb' = hostRuntimeMb, ngramResidentMb' = ngramResidentMb,
    ngramCapMb' = ngramCapMb, majorPageFaults' = majorPageFaults,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
  }

  action preparePredraftWave(
    tenants: int, rawLen: int, mergedLen: int, bytesHash: int,
    wantSplit: bool, candPop: int, overlap: int
  ): bool = {
    val load = tenants * waveBudget
    val nextRegime = if (load <= ridgeBatch) "spare-reshape" else "saturated-truncate"
    val splitExtra = if (wantSplit and mergedLen + 2 <= waveBudget) 2 else 0
    val baseNodes = if (nextRegime == "spare-reshape") waveBudget else mergedLen + splitExtra
    val cappedNodes = if (baseNodes > waveBudget) waveBudget else baseNodes
    val nextMarg = candPop - overlap
    val nextUnion = hotSketchPopcnt + nextMarg
    all {
      phase == "idle" or phase == "committed",
      tenants >= 1, tenants <= 128,
      rawLen >= 1, rawLen <= waveBudget,
      mergedLen >= 1, mergedLen <= rawLen,
      candPop >= 1, candPop <= 32,
      overlap >= 0, overlap <= candPop, overlap <= hotSketchPopcnt,
      nextUnion <= 256,
      phase' = if (dmaH2dUs == 0) "predrafting" else "dma_pending",
      predraftEpoch' = waveEpoch,
      dmaCompleted' = (dmaH2dUs == 0),
      ticketBackendId' = backendId,
      crossBackendTicketUsed' = crossBackendTicketUsed,
      actuatorPolicyBits' = 0,
      kernelBackendId' = backendId,
      kernelZeroUlpCertified' = zeroUlpQualified,
      activeTenants' = tenants,
      regime' = nextRegime,
      truncatedInSpare' = false,
      waveBudget' = waveBudget,
      activeTreeNodes' = cappedNodes,
      canonicalBytesHash' = bytesHash,
      splitBytesHash' = bytesHash,
      splitBranchNeeded' = (wantSplit and mergedLen + 2 <= waveBudget),
      splitBranchRetained' = true,
      freedSlots' = rawLen - mergedLen,
      hotSketchPopcnt' = hotSketchPopcnt,
      candSketchPopcnt' = candPop,
      unionSketchPopcnt' = nextUnion,
      marginalPopcnt' = nextMarg,
      slotsCanonicalSorted' = false,
      keepProfile, zeroUlpQualified' = zeroUlpQualified,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling,
      waveEpoch' = waveEpoch, requireZeroUlp' = requireZeroUlp,
      stalePredraftConsumed' = stalePredraftConsumed, dmaBarrierViolated' = dmaBarrierViolated,
      zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
      unsortedVerifyDispatched' = unsortedVerifyDispatched,
    }
  }

  action completeAsyncDma: bool = all {
    phase == "dma_pending", dmaH2dUs > 0, ticketBackendId == backendId,
    phase' = "predrafting", dmaCompleted' = true,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepMemory, keepSampling, keepBpe, keepRegime, keepSketch,
    waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch,
    slotsCanonicalSorted' = slotsCanonicalSorted, requireZeroUlp' = requireZeroUlp,
    stalePredraftConsumed' = stalePredraftConsumed, dmaBarrierViolated' = dmaBarrierViolated,
    zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
    unsortedVerifyDispatched' = unsortedVerifyDispatched,
  }

  action canonicalSortSlots: bool = all {
    phase == "predrafting", not(slotsCanonicalSorted),
    slotsCanonicalSorted' = true,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepMemory, keepSampling, keepBpe, keepRegime, keepSketch,
    phase' = phase, waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch,
    dmaCompleted' = dmaCompleted, requireZeroUlp' = requireZeroUlp,
    stalePredraftConsumed' = stalePredraftConsumed, dmaBarrierViolated' = dmaBarrierViolated,
    zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
    unsortedVerifyDispatched' = unsortedVerifyDispatched,
  }

  action dispatchVerify(reqZeroUlp: bool, tMilli: int, accMassVal: int): bool = all {
    phase == "predrafting",
    predraftEpoch == waveEpoch,
    ticketBackendId == backendId,
    kernelBackendId == backendId,
    dmaCompleted == true,
    slotsCanonicalSorted == true,
    (not(reqZeroUlp) or (zeroUlpQualified and kernelZeroUlpCertified)),
    tMilli >= 0, tMilli <= 2000,
    accMassVal >= 0, accMassVal <= probScale,
    phase' = "verifying",
    requireZeroUlp' = reqZeroUlp,
    tempMilli' = tMilli,
    draftMasked' = true,
    targetClamped' = false,
    sumAccMass' = accMassVal,
    sumResMass' = probScale - accMassVal,
    klDriftMilli' = 0,
    probScale' = probScale,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepMemory, keepBpe, keepRegime, keepSketch,
    waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch,
    dmaCompleted' = dmaCompleted, slotsCanonicalSorted' = slotsCanonicalSorted,
    stalePredraftConsumed' = stalePredraftConsumed, dmaBarrierViolated' = dmaBarrierViolated,
    zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
    unsortedVerifyDispatched' = unsortedVerifyDispatched,
  }

  action commitOrAbortWave: bool = all {
    phase == "verifying" or phase == "predrafting" or phase == "dma_pending",
    ticketBackendId == backendId,
    phase' = "committed",
    waveEpoch' = waveEpoch + 1,
    predraftEpoch' = predraftEpoch,
    dmaCompleted' = (dmaH2dUs == 0),
    slotsCanonicalSorted' = true,
    activeTreeNodes' = 0,
    hotSketchPopcnt' = if (phase == "verifying") unionSketchPopcnt else hotSketchPopcnt,
    candSketchPopcnt' = candSketchPopcnt,
    unionSketchPopcnt' = unionSketchPopcnt,
    marginalPopcnt' = if (phase == "verifying") 0 else marginalPopcnt,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepMemory, keepSampling,
    waveBudget' = waveBudget, canonicalBytesHash' = canonicalBytesHash,
    splitBytesHash' = splitBytesHash, splitBranchNeeded' = false,
    splitBranchRetained' = true, freedSlots' = 0,
    activeTenants' = activeTenants, regime' = regime, truncatedInSpare' = false,
    requireZeroUlp' = requireZeroUlp, stalePredraftConsumed' = stalePredraftConsumed,
    dmaBarrierViolated' = dmaBarrierViolated, zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
    unsortedVerifyDispatched' = unsortedVerifyDispatched,
  }

  action admitEngramResize(newNgMb: int): bool = all {
    newNgMb >= 0, newNgMb <= ngramCapMb, ngramCapMb <= 256,
    coldIoMode != "sync-mmap",
    if (memoryTopology == "unified")
      (modelMb + devRuntimeMb + devDraftMb + hostRuntimeMb + newNgMb <= hostRamMb)
    else
      ((modelMb + devRuntimeMb + devDraftMb <= devHbmMb) and
       (hostRuntimeMb + newNgMb <= hostRamMb)),
    ngramResidentMb' = newNgMb,
    modelMb' = modelMb, devRuntimeMb' = devRuntimeMb, devDraftMb' = devDraftMb,
    hostRuntimeMb' = hostRuntimeMb, ngramCapMb' = ngramCapMb, majorPageFaults' = majorPageFaults,
    gdnBaseMb' = gdnBaseMb, activeBranches' = activeBranches, gdnDeltaMb' = gdnDeltaMb,
    keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
    utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
  }

  action qualifyZeroUlp: bool = all {
    not(zeroUlpQualified),
    zeroUlpQualified' = true,
    kernelZeroUlpCertified' = true,
    ticketBackendId' = ticketBackendId, crossBackendTicketUsed' = crossBackendTicketUsed,
    actuatorPolicyBits' = actuatorPolicyBits, kernelBackendId' = kernelBackendId,
    keepProfile, utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
    keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
  }

  action step = any {
    nondet allC = oneOf(Set(false, true))
    nondet ln = oneOf(Set(0, 1, 2, 3))
    nondet td = oneOf(Set(0, 1, 2, 3))
    emitUtf8Token(allC, ln, td),
    nondet vs = oneOf(Set(152064, 248320, 262144))
    loadModelVocab(vs),
    nondet nb = oneOf(Set(1, 8, 16, 32, 64))
    forkGdnBranch(nb),
    nondet t = oneOf(Set(1, 2, 8, 16, 64))
    nondet rl = oneOf(Set(2, 4, 6, 8))
    nondet ml = oneOf(Set(1, 2, 3, 4))
    nondet bh = oneOf(Set(11, 22, 33))
    nondet ws = oneOf(Set(false, true))
    nondet cp = oneOf(Set(4, 8))
    nondet ov = oneOf(Set(0, 2, 4, 8))
    preparePredraftWave(t, rl, ml, bh, ws, cp, ov),
    completeAsyncDma,
    canonicalSortSlots,
    nondet rz = oneOf(Set(false, true))
    nondet tm = oneOf(Set(0, 1000))
    nondet am = oneOf(Set(0, 450, 820, 1000))
    dispatchVerify(rz, tm, am),
    commitOrAbortWave,
    nondet ng = oneOf(Set(0, 16, 32))
    admitEngramResize(ng),
    qualifyZeroUlp,
  }

  // ── 18 Whole-System Safety Invariants ──
  val inv1_dynamicPhaseTableExact = phaseTableLen == vocabSize and vocabSize > 0
  val inv2_utf8DebtBounded = utf8Debt >= 0 and utf8Debt <= 3
  val inv3_noIllegalUtf8Bigram = not(illegalBigramEmitted)
  val inv4_targetNeverClamped = not(targetClamped)
  val inv5_zeroKlMassConserved = sumAccMass + sumResMass == probScale and klDriftMilli == 0
  val inv6_bpeByteRoundtrip = canonicalBytesHash == splitBytesHash
  val inv7_dualHypothesisRetained = not(splitBranchNeeded) or splitBranchRetained
  val inv8_treeWithinBudget = activeTreeNodes >= 0 and activeTreeNodes <= waveBudget and freedSlots >= 0
  val inv9_tenantRegimeContinuous =
    (activeTenants * waveBudget <= ridgeBatch implies (regime == "spare-reshape" and not(truncatedInSpare))) and
    (activeTenants * waveBudget > ridgeBatch implies regime == "saturated-truncate")
  val inv10_expertSketchSubadditive =
    unionSketchPopcnt <= hotSketchPopcnt + candSketchPopcnt and
    marginalPopcnt == unionSketchPopcnt - hotSketchPopcnt and
    unionSketchPopcnt <= 256
  val inv11_dualTopologyMemorySafe =
    ngramResidentMb <= ngramCapMb and ngramCapMb <= 256 and
    (if (memoryTopology == "unified")
      (modelMb + devRuntimeMb + devDraftMb + hostRuntimeMb + ngramResidentMb <= hostRamMb)
     else
      ((modelMb + devRuntimeMb + devDraftMb <= devHbmMb) and
       (hostRuntimeMb + ngramResidentMb <= hostRamMb)))
  val inv12_zeroPageFaultColdIo = coldIoMode != "sync-mmap" and majorPageFaults == 0
  val inv13_noStalePredraftVerify =
    not(stalePredraftConsumed) and (phase == "verifying" implies predraftEpoch == waveEpoch)
  val inv14_dmaFenceBeforeVerify =
    not(dmaBarrierViolated) and
    (phase == "verifying" implies (dmaH2dUs == 0 or dmaCompleted))
  val inv15_zeroUlpAndCanonicalSort =
    not(zeroUlpDispatchViolated) and
    not(unsortedVerifyDispatched) and
    (phase == "verifying" implies (slotsCanonicalSorted and (not(requireZeroUlp) or zeroUlpQualified)))
  val inv16_backendTicketIsolated =
    not(crossBackendTicketUsed) and ticketBackendId == backendId
  val inv17_fastCacheDeltaLogBounded =
    gdnBaseMb + activeBranches * gdnDeltaMb <= fastCacheMb
  val inv18_actuatorZeroPolicyAndKernelKey =
    actuatorPolicyBits == 0 and
    (phase == "verifying" implies (kernelBackendId == backendId and (not(requireZeroUlp) or kernelZeroUlpCertified)))

  val invAll = all {
    inv1_dynamicPhaseTableExact,
    inv2_utf8DebtBounded,
    inv3_noIllegalUtf8Bigram,
    inv4_targetNeverClamped,
    inv5_zeroKlMassConserved,
    inv6_bpeByteRoundtrip,
    inv7_dualHypothesisRetained,
    inv8_treeWithinBudget,
    inv9_tenantRegimeContinuous,
    inv10_expertSketchSubadditive,
    inv11_dualTopologyMemorySafe,
    inv12_zeroPageFaultColdIo,
    inv13_noStalePredraftVerify,
    inv14_dmaFenceBeforeVerify,
    inv15_zeroUlpAndCanonicalSort,
    inv16_backendTicketIsolated,
    inv17_fastCacheDeltaLogBounded,
    inv18_actuatorZeroPolicyAndKernelKey,
  }
}
