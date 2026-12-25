// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Team Adversarial Negative-Control Mutant Suite for ADR-0154:
//   - 6 clean end-to-end backend witnesses (metal, cuda, rocm, ascend, vulkan, cpu)
//   - 18 targeted negative-control mutants (one breaking each inv1..inv18).

module plas_cjk_multiplatform_adversarial {
  import plas_cjk_multiplatform.* from "./plas_cjk_multiplatform"

  action initMetal =
    initWithProfile("metal", "unified-amx", "unified", 0, 32768, 24, 16, 0,
                    "nocache-pread", true, 248320, 14336, 2048, 512, 512, 32)
  action initCuda =
    initWithProfile("cuda", "discrete-tensor", "discrete", 81920, 262144, 50, 64, 120,
                    "pinned-host-mmap", true, 248320, 76800, 4096, 1024, 2048, 32)
  action initRocm =
    initWithProfile("rocm", "discrete-matrix", "discrete", 196608, 524288, 256, 64, 110,
                    "pinned-host-mmap", true, 248320, 31744, 4096, 1024, 2048, 32)
  action initAscend =
    initWithProfile("ascend", "discrete-cube", "discrete", 65536, 262144, 64, 48, 150,
                    "direct-io", false, 248320, 31744, 4096, 1024, 2048, 32)
  action initVulkan =
    initWithProfile("vulkan", "vulkan-compute", "discrete", 24576, 65536, 32, 16, 180,
                    "direct-io", false, 262144, 14336, 2048, 512, 1024, 16)
  action initCpu =
    initWithProfile("cpu", "cpu-simd", "unified", 0, 65536, 32, 8, 0,
                    "nocache-pread", true, 248320, 14336, 1024, 256, 512, 16)

  // ── 6 Clean Multi-Platform End-to-End Witness Runs ──

  run clean01_metalUmaEmojiStochTest =
    initMetal
      .expect(invAll)
      .then(emitUtf8Token(false, 0, 3))
      .then(emitUtf8Token(true, 1, 0))
      .then(emitUtf8Token(true, 1, 0))
      .then(emitUtf8Token(true, 1, 0))
      .then(forkGdnBranch(9)) // 15 + 9 = 24 <= SLC 24
      .then(preparePredraftWave(1, 6, 3, 777, true, 8, 8))
      .expect(utf8Debt == 0 and regime == "spare-reshape" and activeTreeNodes == 8 and marginalPopcnt == 0 and invAll)
      .then(canonicalSortSlots)
      .then(dispatchVerify(true, 1000, 740))
      .then(commitOrAbortWave)
      .expect(waveEpoch == 2 and predraftEpoch == 1 and invAll)

  run clean02_cudaCloudSaturatedDmaTest =
    initCuda
      .then(admitEngramResize(32)) // HBM 100% full, host-pinned Engram still fits!
      .then(forkGdnBranch(32))     // 15 + 32 = 47 <= CUDA L2 Persist 50
      .then(preparePredraftWave(16, 6, 3, 909, false, 8, 6))
      .expect(regime == "saturated-truncate" and activeTreeNodes == 3 and phase == "dma_pending" and invAll)
      .then(completeAsyncDma)
      .then(canonicalSortSlots)
      .then(dispatchVerify(true, 1000, 810))
      .then(commitOrAbortWave)
      .expect(invAll)

  run clean03_rocmInfinityCacheTest =
    initRocm
      .then(forkGdnBranch(128)) // 15 + 128 = 143 <= Infinity Cache 256
      .then(preparePredraftWave(2, 4, 2, 404, true, 8, 4))
      .then(completeAsyncDma)
      .then(canonicalSortSlots)
      .then(dispatchVerify(true, 0, 1000))
      .then(commitOrAbortWave)
      .expect(invAll)

  run clean04_ascendCubeQualifyGateTest =
    initAscend
      .then(forkGdnBranch(48)) // 15 + 48 = 63 <= Ascend L2/UB 64
      .then(preparePredraftWave(1, 4, 2, 505, true, 8, 4))
      .then(completeAsyncDma)
      .then(canonicalSortSlots)
      .then(dispatchVerify(false, 0, 1000)) // fast mode OK before 0-ULP sign-off
      .then(commitOrAbortWave)
      .then(qualifyZeroUlp)
      .then(preparePredraftWave(1, 4, 2, 606, true, 8, 4))
      .then(completeAsyncDma)
      .then(canonicalSortSlots)
      .then(dispatchVerify(true, 0, 1000))  // 0-ULP OK after sign-off
      .then(commitOrAbortWave)
      .expect(invAll)

  run clean05_vulkanStagingDmaTest =
    initVulkan
      .then(preparePredraftWave(1, 5, 3, 222, true, 8, 6))
      .then(completeAsyncDma)
      .then(canonicalSortSlots)
      .then(dispatchVerify(false, 1000, 620))
      .then(commitOrAbortWave)
      .expect(invAll)

  run clean06_cpuSimdCrossVocabTest =
    initCpu
      .then(loadModelVocab(262144))
      .expect(phaseTableLen == 262144 and invAll)
      .then(preparePredraftWave(1, 5, 2, 333, true, 4, 4))
      .then(canonicalSortSlots)
      .then(dispatchVerify(true, 0, 1000))
      .then(commitOrAbortWave)
      .expect(invAll)

  // ── 18 Targeted Red-Team Negative-Control Mutants (inv1..inv18) ──

  run mutant01_hardcoded152kTableTest =
    initMetal.then(all {
      phaseTableLen' = 152000, vocabSize' = vocabSize,
      backendId' = backendId, profileName' = profileName, memoryTopology' = memoryTopology,
      devHbmMb' = devHbmMb, hostRamMb' = hostRamMb, fastCacheMb' = fastCacheMb,
      ridgeBatch' = ridgeBatch, dmaH2dUs' = dmaH2dUs, coldIoMode' = coldIoMode,
      zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv1_dynamicPhaseTableExact) and not(invAll))

  run mutant02_utf8DebtOverflowTest =
    initMetal.then(all {
      utf8Debt' = 4, illegalBigramEmitted' = illegalBigramEmitted,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv2_utf8DebtBounded) and not(invAll))

  run mutant03_improbableBigramSpliceTest =
    initMetal.then(all {
      utf8Debt' = 1, illegalBigramEmitted' = true,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv3_noIllegalUtf8Bigram) and not(invAll))

  run mutant04_targetDistributionClampedTest =
    initMetal.then(all {
      targetClamped' = true, probScale' = probScale, tempMilli' = 1000,
      draftMasked' = true, sumAccMass' = 950, sumResMass' = 50, klDriftMilli' = 0,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv4_targetNeverClamped) and not(invAll))

  run mutant05_klMassLossTest =
    initMetal.then(all {
      targetClamped' = false, probScale' = 1000, tempMilli' = 1000,
      draftMasked' = true, sumAccMass' = 600, sumResMass' = 350, klDriftMilli' = 50,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv5_zeroKlMassConserved) and not(invAll))

  run mutant06_bpeByteMismatchTest =
    initMetal.then(all {
      canonicalBytesHash' = 101, splitBytesHash' = 202,
      waveBudget' = waveBudget, activeTreeNodes' = 2,
      splitBranchNeeded' = true, splitBranchRetained' = true, freedSlots' = 1,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepRegime, keepSketch, keepWave,
    }).expect(not(inv6_bpeByteRoundtrip) and not(invAll))

  run mutant07_canonicalDropsSplitBranchTest =
    initMetal.then(all {
      canonicalBytesHash' = 101, splitBytesHash' = 101,
      waveBudget' = 8, activeTreeNodes' = 2,
      splitBranchNeeded' = true, splitBranchRetained' = false, freedSlots' = 1,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepRegime, keepSketch, keepWave,
    }).expect(not(inv7_dualHypothesisRetained) and not(invAll))

  run mutant08_treeExceedsWaveBudgetTest =
    initMetal.then(all {
      waveBudget' = 8, activeTreeNodes' = 9,
      canonicalBytesHash' = 0, splitBytesHash' = 0,
      splitBranchNeeded' = false, splitBranchRetained' = true, freedSlots' = 0,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepRegime, keepSketch, keepWave,
    }).expect(not(inv8_treeWithinBudget) and not(invAll))

  run mutant09_deepInferTruncatesSingleUserTest =
    initMetal.then(all {
      activeTenants' = 1, regime' = "saturated-truncate", truncatedInSpare' = true,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepBpe, keepSketch, keepWave,
    }).expect(not(inv9_tenantRegimeContinuous) and not(invAll))

  run mutant10_expertSketchSuperadditiveTest =
    initCuda.then(all {
      hotSketchPopcnt' = 8, candSketchPopcnt' = 8,
      unionSketchPopcnt' = 19, marginalPopcnt' = 11,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepBpe, keepRegime, keepWave,
    }).expect(not(inv10_expertSketchSubadditive) and not(invAll))

  run mutant11_discreteHbmOverflowTest =
    initCuda.then(all {
      modelMb' = 86016, devRuntimeMb' = 4096, devDraftMb' = 1024,
      hostRuntimeMb' = 2048, ngramResidentMb' = 32, ngramCapMb' = 32, majorPageFaults' = 0,
      gdnBaseMb' = gdnBaseMb, activeBranches' = activeBranches, gdnDeltaMb' = gdnDeltaMb,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv11_dualTopologyMemorySafe) and not(invAll))

  run mutant12_syncMmapPageFaultThrashTest =
    initMetal.then(all {
      coldIoMode' = "sync-mmap", majorPageFaults' = 128,
      backendId' = backendId, profileName' = profileName, memoryTopology' = memoryTopology,
      devHbmMb' = devHbmMb, hostRamMb' = hostRamMb, fastCacheMb' = fastCacheMb,
      ridgeBatch' = ridgeBatch, dmaH2dUs' = dmaH2dUs,
      vocabSize' = vocabSize, phaseTableLen' = phaseTableLen,
      zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      modelMb' = modelMb, devRuntimeMb' = devRuntimeMb, devDraftMb' = devDraftMb,
      hostRuntimeMb' = hostRuntimeMb, ngramResidentMb' = ngramResidentMb, ngramCapMb' = ngramCapMb,
      gdnBaseMb' = gdnBaseMb, activeBranches' = activeBranches, gdnDeltaMb' = gdnDeltaMb,
      keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv12_zeroPageFaultColdIo) and not(invAll))

  run mutant13_stalePredraftEpochVerifyTest =
    initMetal
      .then(preparePredraftWave(1, 4, 2, 111, false, 8, 8))
      .then(canonicalSortSlots)
      .then(commitOrAbortWave)
      .then(all {
        phase' = "verifying", stalePredraftConsumed' = true,
        waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch,
        dmaCompleted' = dmaCompleted, slotsCanonicalSorted' = true, requireZeroUlp' = false,
        dmaBarrierViolated' = dmaBarrierViolated, zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
        unsortedVerifyDispatched' = unsortedVerifyDispatched,
        keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
        utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
        keepMemory, keepSampling, keepBpe, keepRegime, keepSketch,
      }).expect(not(inv13_noStalePredraftVerify) and not(invAll))

  run mutant14_discreteVerifyBeforeDmaFenceTest =
    initCuda
      .then(preparePredraftWave(1, 4, 2, 111, false, 8, 8))
      .then(all {
        phase' = "verifying", dmaCompleted' = false, dmaBarrierViolated' = true,
        slotsCanonicalSorted' = true, waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch,
        requireZeroUlp' = true, stalePredraftConsumed' = stalePredraftConsumed,
        zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
        unsortedVerifyDispatched' = unsortedVerifyDispatched,
        keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
        utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
        keepMemory, keepSampling, keepBpe, keepRegime, keepSketch,
      }).expect(not(inv14_dmaFenceBeforeVerify) and not(invAll))

  run mutant15_unqualifiedAscendZeroUlpAndUnsortedTest =
    initAscend
      .then(preparePredraftWave(1, 4, 2, 111, false, 8, 8))
      .then(completeAsyncDma)
      .then(all {
        phase' = "verifying", requireZeroUlp' = true, slotsCanonicalSorted' = false,
        zeroUlpDispatchViolated' = true, unsortedVerifyDispatched' = true,
        waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch, dmaCompleted' = dmaCompleted,
        stalePredraftConsumed' = stalePredraftConsumed, dmaBarrierViolated' = dmaBarrierViolated,
        keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
        utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
        keepMemory, keepSampling, keepBpe, keepRegime, keepSketch,
      }).expect(not(inv15_zeroUlpAndCanonicalSort) and not(invAll))

  run mutant16_crossBackendTicketAliasingTest =
    initCuda.then(all {
      ticketBackendId' = "ascend", crossBackendTicketUsed' = true, // BUG: Ascend ticket polled on CUDA!
      actuatorPolicyBits' = actuatorPolicyBits, kernelBackendId' = kernelBackendId,
      kernelZeroUlpCertified' = kernelZeroUlpCertified,
      keepProfile, zeroUlpQualified' = zeroUlpQualified,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepMemory, keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv16_backendTicketIsolated) and not(invAll))

  run mutant17_fastCacheDeltaLogOverflowTest =
    initAscend.then(all {
      activeBranches' = 60, gdnBaseMb' = 15, gdnDeltaMb' = 1, // BUG: 75 MiB > 64 MiB Ascend L2/UB!
      modelMb' = modelMb, devRuntimeMb' = devRuntimeMb, devDraftMb' = devDraftMb,
      hostRuntimeMb' = hostRuntimeMb, ngramResidentMb' = ngramResidentMb,
      ngramCapMb' = ngramCapMb, majorPageFaults' = majorPageFaults,
      keepProfile, zeroUlpQualified' = zeroUlpQualified, keepActuator,
      utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
      keepSampling, keepBpe, keepRegime, keepSketch, keepWave,
    }).expect(not(inv17_fastCacheDeltaLogBounded) and not(invAll))

  run mutant18_actuatorPolicyLeakAndWrongKernelTest =
    initRocm
      .then(preparePredraftWave(1, 4, 2, 111, false, 8, 8))
      .then(completeAsyncDma)
      .then(canonicalSortSlots)
      .then(all {
        phase' = "verifying",
        actuatorPolicyBits' = 1,       // BUG: C actuator leaked batch policy!
        kernelBackendId' = "cuda",     // BUG: CUDA kernel dispatched on ROCm!
        kernelZeroUlpCertified' = false,
        ticketBackendId' = ticketBackendId, crossBackendTicketUsed' = crossBackendTicketUsed,
        waveEpoch' = waveEpoch, predraftEpoch' = predraftEpoch, dmaCompleted' = dmaCompleted,
        slotsCanonicalSorted' = slotsCanonicalSorted, requireZeroUlp' = true,
        stalePredraftConsumed' = stalePredraftConsumed, dmaBarrierViolated' = dmaBarrierViolated,
        zeroUlpDispatchViolated' = zeroUlpDispatchViolated,
        unsortedVerifyDispatched' = unsortedVerifyDispatched,
        keepProfile, zeroUlpQualified' = zeroUlpQualified,
        utf8Debt' = utf8Debt, illegalBigramEmitted' = illegalBigramEmitted,
        keepMemory, keepSampling, keepBpe, keepRegime, keepSketch,
      }).expect(not(inv18_actuatorZeroPolicyAndKernelKey) and not(invAll))
}
