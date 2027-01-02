// Namespace: Server.HttpPlane
// Feature:   ServeBootConfigPlan
//
// Bounded multi-actor concurrent interleaving specification for Kontinuum's
// unified POO production server boot preflight (`--preset` / `--config-dir` /
// `--dry-run-boot`), wait-free tear-free `/health` & `/v1/models` HTTP readers,
// and concurrent live admin hot-reload actor.
//
// Strictly bounded multi-actor interleavings — unbounded 4-layer precedence,
// cold-slot Patch.frame, arbitrary obligation refusal, and `/v1/models` Nodup
// union theorems are proved universally on `tao3k/lean-poo` in
// `dev/proofs/lean/ServeBootConfigPlanSafety.lean`.

module serve_boot_config_plan_spec {
  type BootState =
    | BOOT_IDLE
    | BOOT_PRESET_LOADED
    | BOOT_DIR_LOADED
    | BOOT_DOCTOR_OK
    | BOOT_DRY_RUN_DONE
    | BOOT_ABORTED
    | SERVING_READY

  // Live boot & serving state
  var bootState: BootState
  var dryRunMode: bool
  var strictDoctor: bool
  var doctorPassed: bool
  var arenaAllocated: bool
  var loadedModelId: str

  // Atomic tear-free snapshots observed by concurrent HTTP readers
  var servingGen: int
  var modelsGen: int
  var activeCatalogSize: int
  var liveDigest: int

  // Concurrent HTTP reader observations (monotonicity & tear-free witnesses)
  var readerObservedServingGen: int
  var readerObservedModelsGen: int
  var readerSawLoadedModel: bool
  var readerSawAbortedAsReady: bool

  // Concurrent reload actor counters
  var reloadAccepted: int
  var reloadRejected: int

  pure def computeDigest(sGen: int, mGen: int, catSize: int): int =
    sGen * 1000 + mGen * 10 + catSize

  action init = all {
    bootState' = BOOT_IDLE,
    dryRunMode' = false,
    strictDoctor' = true,
    doctorPassed' = false,
    arenaAllocated' = false,
    loadedModelId' = "qwen4-35b-a3b-moe",
    servingGen' = 1,
    modelsGen' = 1,
    activeCatalogSize' = 1,
    liveDigest' = computeDigest(1, 1, 1),
    readerObservedServingGen' = 0,
    readerObservedModelsGen' = 0,
    readerSawLoadedModel' = true,
    readerSawAbortedAsReady' = false,
    reloadAccepted' = 0,
    reloadRejected' = 0,
  }

  // Actor 1 (bootActor): start normal or dry-run boot with a WorkloadPreset
  action bootLoadPreset(isDryRun: bool, presetValid: bool, newCatSize: int): bool = all {
    bootState == BOOT_IDLE,
    newCatSize >= 1,
    newCatSize <= 4,
    dryRunMode' = isDryRun,
    strictDoctor' = strictDoctor,
    if (presetValid) all {
      bootState' = BOOT_PRESET_LOADED,
      doctorPassed' = false,
      arenaAllocated' = false,
      // Dry-run NEVER mutates live published generations or digest
      servingGen' = if (isDryRun) servingGen else servingGen + 1,
      modelsGen' = if (isDryRun) modelsGen else modelsGen + 1,
      activeCatalogSize' = if (isDryRun) activeCatalogSize else newCatSize,
      liveDigest' = if (isDryRun) liveDigest
                    else computeDigest(servingGen + 1, modelsGen + 1, newCatSize),
    } else all {
      bootState' = BOOT_ABORTED,
      doctorPassed' = false,
      arenaAllocated' = false,
      servingGen' = servingGen,
      modelsGen' = modelsGen,
      activeCatalogSize' = activeCatalogSize,
      liveDigest' = liveDigest,
    },
    loadedModelId' = loadedModelId,
    readerObservedServingGen' = readerObservedServingGen,
    readerObservedModelsGen' = readerObservedModelsGen,
    readerSawLoadedModel' = readerSawLoadedModel,
    readerSawAbortedAsReady' = readerSawAbortedAsReady,
    reloadAccepted' = reloadAccepted,
    reloadRejected' = reloadRejected,
  }

  // Actor 1 (bootActor): overlay `<config-dir>/interface.ss`
  action bootLoadConfigDir(dirValid: bool): bool = all {
    bootState == BOOT_PRESET_LOADED,
    if (dirValid) all {
      bootState' = BOOT_DIR_LOADED,
      servingGen' = if (dryRunMode) servingGen else servingGen + 1,
      modelsGen' = modelsGen,
      activeCatalogSize' = activeCatalogSize,
      liveDigest' = if (dryRunMode) liveDigest
                    else computeDigest(servingGen + 1, modelsGen, activeCatalogSize),
    } else all {
      bootState' = BOOT_ABORTED,
      servingGen' = servingGen,
      modelsGen' = modelsGen,
      activeCatalogSize' = activeCatalogSize,
      liveDigest' = liveDigest,
    },
    dryRunMode' = dryRunMode,
    strictDoctor' = strictDoctor,
    doctorPassed' = false,
    arenaAllocated' = false,
    loadedModelId' = loadedModelId,
    readerObservedServingGen' = readerObservedServingGen,
    readerObservedModelsGen' = readerObservedModelsGen,
    readerSawLoadedModel' = readerSawLoadedModel,
    readerSawAbortedAsReady' = readerSawAbortedAsReady,
    reloadAccepted' = reloadAccepted,
    reloadRejected' = reloadRejected,
  }

  // Actor 1 (bootActor): run fail-closed cross-domain `doctor` preflight
  action bootRunDoctor(coupledOk: bool): bool = all {
    bootState == BOOT_DIR_LOADED,
    if (dryRunMode) all {
      bootState' = BOOT_DRY_RUN_DONE,
      doctorPassed' = coupledOk,
      arenaAllocated' = false,
    } else if (coupledOk or not(strictDoctor)) all {
      bootState' = BOOT_DOCTOR_OK,
      doctorPassed' = coupledOk,
      arenaAllocated' = false,
    } else all {
      bootState' = BOOT_ABORTED,
      doctorPassed' = false,
      arenaAllocated' = false,
    },
    dryRunMode' = dryRunMode,
    strictDoctor' = strictDoctor,
    loadedModelId' = loadedModelId,
    servingGen' = servingGen,
    modelsGen' = modelsGen,
    activeCatalogSize' = activeCatalogSize,
    liveDigest' = liveDigest,
    readerObservedServingGen' = readerObservedServingGen,
    readerObservedModelsGen' = readerObservedModelsGen,
    readerSawLoadedModel' = readerSawLoadedModel,
    readerSawAbortedAsReady' = readerSawAbortedAsReady,
    reloadAccepted' = reloadAccepted,
    reloadRejected' = reloadRejected,
  }

  // Actor 1 (bootActor): allocate Metal/EMMU arena & open HTTP listener ONLY after doctor passes
  action bootAdmitArenaAndServe = all {
    bootState == BOOT_DOCTOR_OK,
    not(dryRunMode),
    doctorPassed,
    bootState' = SERVING_READY,
    arenaAllocated' = true,
    dryRunMode' = dryRunMode,
    strictDoctor' = strictDoctor,
    doctorPassed' = doctorPassed,
    loadedModelId' = loadedModelId,
    servingGen' = servingGen,
    modelsGen' = modelsGen,
    activeCatalogSize' = activeCatalogSize,
    liveDigest' = liveDigest,
    readerObservedServingGen' = readerObservedServingGen,
    readerObservedModelsGen' = readerObservedModelsGen,
    readerSawLoadedModel' = readerSawLoadedModel,
    readerSawAbortedAsReady' = readerSawAbortedAsReady,
    reloadAccepted' = reloadAccepted,
    reloadRejected' = reloadRejected,
  }

  // Actor 2 (httpReaderActor): wait-free concurrent `/health` + `/v1/models` read
  action httpReaderSample = all {
    bootState == SERVING_READY,
    readerObservedServingGen' = servingGen,
    readerObservedModelsGen' = modelsGen,
    readerSawLoadedModel' = (loadedModelId != "" and activeCatalogSize >= 1),
    readerSawAbortedAsReady' = (bootState == BOOT_ABORTED),
    bootState' = bootState,
    dryRunMode' = dryRunMode,
    strictDoctor' = strictDoctor,
    doctorPassed' = doctorPassed,
    arenaAllocated' = arenaAllocated,
    loadedModelId' = loadedModelId,
    servingGen' = servingGen,
    modelsGen' = modelsGen,
    activeCatalogSize' = activeCatalogSize,
    liveDigest' = liveDigest,
    reloadAccepted' = reloadAccepted,
    reloadRejected' = reloadRejected,
  }

  // Actor 3 (reloadActor): live atomic bundle/preset hot-swap racing with HTTP readers
  action liveReloadBundle(coupledOk: bool, newCatSize: int): bool = all {
    bootState == SERVING_READY,
    newCatSize >= 1,
    newCatSize <= 4,
    if (coupledOk) all {
      servingGen' = servingGen + 1,
      modelsGen' = modelsGen + 1,
      activeCatalogSize' = newCatSize,
      liveDigest' = computeDigest(servingGen + 1, modelsGen + 1, newCatSize),
      reloadAccepted' = reloadAccepted + 1,
      reloadRejected' = reloadRejected,
    } else all {
      // Failed coupled check leaves ALL live generations and digest completely untouched
      servingGen' = servingGen,
      modelsGen' = modelsGen,
      activeCatalogSize' = activeCatalogSize,
      liveDigest' = liveDigest,
      reloadAccepted' = reloadAccepted,
      reloadRejected' = reloadRejected + 1,
    },
    bootState' = bootState,
    dryRunMode' = dryRunMode,
    strictDoctor' = strictDoctor,
    doctorPassed' = doctorPassed,
    arenaAllocated' = arenaAllocated,
    loadedModelId' = loadedModelId,
    readerObservedServingGen' = readerObservedServingGen,
    readerObservedModelsGen' = readerObservedModelsGen,
    readerSawLoadedModel' = readerSawLoadedModel,
    readerSawAbortedAsReady' = readerSawAbortedAsReady,
  }

  action step = any {
    nondet dry = oneOf(Set(false, true))
    nondet pOk = oneOf(Set(false, true))
    nondet catN = oneOf(Set(1, 2, 3, 4))
    bootLoadPreset(dry, pOk, catN),

    nondet dOk = oneOf(Set(false, true))
    bootLoadConfigDir(dOk),

    nondet cOk = oneOf(Set(false, true))
    bootRunDoctor(cOk),

    bootAdmitArenaAndServe,

    httpReaderSample,

    nondet rOk = oneOf(Set(false, true))
    nondet rCat = oneOf(Set(1, 2, 3, 4))
    liveReloadBundle(rOk, rCat),
  }

  // Safety Invariants
  val invArenaRequiresDoctorPassed =
    arenaAllocated implies (doctorPassed and not(dryRunMode) and bootState == SERVING_READY)

  val invDryRunNeverAllocatesOrMutatesLive =
    dryRunMode implies (not(arenaAllocated) and servingGen == 1 and modelsGen == 1 and liveDigest == computeDigest(1, 1, 1))

  val invReaderMonotonicAndTearFree = all {
    readerObservedServingGen <= servingGen,
    readerObservedModelsGen <= modelsGen,
    readerSawLoadedModel,
    not(readerSawAbortedAsReady),
  }

  val invDigestAlwaysConsistent =
    liveDigest == computeDigest(servingGen, modelsGen, activeCatalogSize)

  val invAll = all {
    invArenaRequiresDoctorPassed,
    invDryRunNeverAllocatesOrMutatesLive,
    invReaderMonotonicAndTearFree,
    invDigestAlwaysConsistent,
  }

  // Deterministic adversarial tests
  run dryRunZeroMutationTest =
    init
      .then(bootLoadPreset(true, true, 3))
      .then(bootLoadConfigDir(true))
      .then(bootRunDoctor(true))
      .expect(bootState == BOOT_DRY_RUN_DONE and not(arenaAllocated) and servingGen == 1 and modelsGen == 1)

  run failedDoctorBlocksArenaTest =
    init
      .then(bootLoadPreset(false, true, 2))
      .then(bootLoadConfigDir(true))
      .then(bootRunDoctor(false))
      .expect(bootState == BOOT_ABORTED and not(arenaAllocated) and not(doctorPassed))

  run liveServeConcurrentReaderAndReloadTest =
    init
      .then(bootLoadPreset(false, true, 2))
      .then(bootLoadConfigDir(true))
      .then(bootRunDoctor(true))
      .then(bootAdmitArenaAndServe)
      .then(httpReaderSample)
      .then(liveReloadBundle(false, 4))
      .expect(servingGen == 3 and modelsGen == 2 and reloadRejected == 1)
      .then(liveReloadBundle(true, 4))
      .then(httpReaderSample)
      .expect(readerObservedServingGen == 4 and readerObservedModelsGen == 3 and activeCatalogSize == 4)

  run invalidPresetAbortsCleanlyTest =
    init
      .then(bootLoadPreset(false, false, 2))
      .expect(bootState == BOOT_ABORTED and not(arenaAllocated) and servingGen == 1)
}
