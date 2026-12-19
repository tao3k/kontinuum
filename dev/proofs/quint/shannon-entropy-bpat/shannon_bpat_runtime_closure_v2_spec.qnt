// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Runtime Closure v2 Quint Spec & 4 Adversarial Negative Mutants (`SB-24..SB-27`).
// Bound 1-to-1 with:
//   - `dev/proofs/lean/ShannonEntropyBpat/ShannonBpatDecodeOptimality.lean` (`SB-24..SB-27`)
//   - `runtime/epistemic-collapse/features/jacobi-lookahead/shannon-bpat-optimality-policy.ss`
//   - `dev/proofs/attacks/shannon-bpat-decode-optimality-attack.json` (`RED-NEG-SB-19..22`)

module shannon_bpat_runtime_closure_v2_spec {

  pure val MAX_OUTER_COOLDOWN = 12
  pure val CODE_MAX_H_MBITS   = 250
  pure val CODE_MIN_MARGIN    = 2500
  pure val CODE_MIN_DWELL     = 2

  var softcapPos: bool
  var softcapApplyCount: int
  var dflashInnerCooldown: int
  var dflashOuterCooldown: int
  var streakResetOnSleep: bool
  var turnCooldownReset: bool
  var prewarmVerifyCovered: bool
  var unifiedCertArmed: bool
  var tapePromoWipes: int
  var inCodeFence: bool
  var codeSensorFresh: bool
  var codeHmbits: int
  var codeMarginMilli: int
  var codeCalmDwell: int
  var codeFenceSpanRank: int
  // SB-28: Warm-Path Closure (`POST /v1/models/warm`)
  var warmModelsRootExported: bool
  var warmCloseBeforeReap: bool
  var warmOptionalStageIsolated: bool
  var warmFatalHasReason: bool
  var warmCoreLoaded: bool
  var warmOptionalFailed: bool
  var warmHttpStatus: int
  var warmTracksLiveWavefront: bool
  // SB-29: 8-Token Coalesced-Ind Layout Bounds & Grid-Stride Parity
  var coalCntCap: int
  var coalGroupStrideU32: int
  var coalBufBytes: int
  var coalGuGridRows: int
  var coalGuKernelRows: int
  var coalDnGridRows: int
  var coalDnQ8Rows: int
  var coalDnQ5Rows: int

  action init = all {
    softcapPos' = true,
    softcapApplyCount' = 1,
    dflashInnerCooldown' = 0,
    dflashOuterCooldown' = 0,
    streakResetOnSleep' = true,
    turnCooldownReset' = true,
    prewarmVerifyCovered' = true,
    unifiedCertArmed' = true,
    tapePromoWipes' = 0,
    inCodeFence' = false,
    codeSensorFresh' = true,
    codeHmbits' = 0,
    codeMarginMilli' = 12660,
    codeCalmDwell' = 0,
    codeFenceSpanRank' = 2,
    warmModelsRootExported' = true,
    warmCloseBeforeReap' = true,
    warmOptionalStageIsolated' = true,
    warmFatalHasReason' = true,
    warmCoreLoaded' = true,
    warmOptionalFailed' = false,
    warmHttpStatus' = 200,
    warmTracksLiveWavefront' = true,
    coalCntCap' = 4,
    coalGroupStrideU32' = 8,
    coalBufBytes' = 8192,
    coalGuGridRows' = 4,
    coalGuKernelRows' = 4,
    coalDnGridRows' = 8,
    coalDnQ8Rows' = 8,
    coalDnQ5Rows' = 8,
  }

  // SB-24: Softcap evaluation (single apply when softcapPos, zero when no softcap)
  action evalSoftcap = {
    nondet sc = oneOf(Set(false, true))
    all {
      softcapPos' = sc,
      softcapApplyCount' = if (sc) 1 else 0,
      dflashInnerCooldown' = dflashInnerCooldown,
      dflashOuterCooldown' = dflashOuterCooldown,
      streakResetOnSleep' = streakResetOnSleep,
      turnCooldownReset' = turnCooldownReset,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = tapePromoWipes,
      inCodeFence' = inCodeFence,
      codeSensorFresh' = codeSensorFresh,
      codeHmbits' = codeHmbits,
      codeMarginMilli' = codeMarginMilli,
      codeCalmDwell' = codeCalmDwell,
      codeFenceSpanRank' = codeFenceSpanRank,
      warmModelsRootExported' = warmModelsRootExported,
      warmCloseBeforeReap' = warmCloseBeforeReap,
      warmOptionalStageIsolated' = warmOptionalStageIsolated,
      warmFatalHasReason' = warmFatalHasReason,
      warmCoreLoaded' = warmCoreLoaded,
      warmOptionalFailed' = warmOptionalFailed,
      warmHttpStatus' = warmHttpStatus,
      warmTracksLiveWavefront' = warmTracksLiveWavefront,
      coalCntCap' = coalCntCap,
      coalGroupStrideU32' = coalGroupStrideU32,
      coalBufBytes' = coalBufBytes,
      coalGuGridRows' = coalGuGridRows,
      coalGuKernelRows' = coalGuKernelRows,
      coalDnGridRows' = coalDnGridRows,
      coalDnQ8Rows' = coalDnQ8Rows,
      coalDnQ5Rows' = coalDnQ5Rows,
    }
  }

  // SB-25: Single-owner inner DFlash cooldown (<= 8, outer = 0) with streak reset & turn reset
  action stepDflashCooldown = {
    nondet newTurn = oneOf(Set(false, true))
    nondet blocked3 = oneOf(Set(false, true))
    val nextInner =
      if (newTurn) 0
      else if (dflashInnerCooldown > 0) dflashInnerCooldown - 1
      else if (blocked3) 8
      else 0
    all {
      softcapPos' = softcapPos,
      softcapApplyCount' = softcapApplyCount,
      dflashInnerCooldown' = nextInner,
      dflashOuterCooldown' = 0,
      streakResetOnSleep' = true,
      turnCooldownReset' = true,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = tapePromoWipes,
      inCodeFence' = inCodeFence,
      codeSensorFresh' = codeSensorFresh,
      codeHmbits' = codeHmbits,
      codeMarginMilli' = codeMarginMilli,
      codeCalmDwell' = codeCalmDwell,
      codeFenceSpanRank' = codeFenceSpanRank,
      warmModelsRootExported' = warmModelsRootExported,
      warmCloseBeforeReap' = warmCloseBeforeReap,
      warmOptionalStageIsolated' = warmOptionalStageIsolated,
      warmFatalHasReason' = warmFatalHasReason,
      warmCoreLoaded' = warmCoreLoaded,
      warmOptionalFailed' = warmOptionalFailed,
      warmHttpStatus' = warmHttpStatus,
      warmTracksLiveWavefront' = warmTracksLiveWavefront,
      coalCntCap' = coalCntCap,
      coalGroupStrideU32' = coalGroupStrideU32,
      coalBufBytes' = coalBufBytes,
      coalGuGridRows' = coalGuGridRows,
      coalGuKernelRows' = coalGuKernelRows,
      coalDnGridRows' = coalDnGridRows,
      coalDnQ8Rows' = coalDnQ8Rows,
      coalDnQ5Rows' = coalDnQ5Rows,
    }
  }

  // SB-27: Delayed-sensor code-fence exactness conservation (strictly ZeroUlpExact = 2 inside code fence!)
  action stepCodeFenceCert = {
    nondet inCode = oneOf(Set(false, true))
    nondet fresh  = oneOf(Set(false, true))
    nondet h      = oneOf(Set(0, 120, 500, 1200))
    nondet mrg    = oneOf(Set(400, 1800, 2600, 12660))
    val effRk = if (inCode) 2 else (if (fresh and h <= 250 and mrg >= 2500) 0 else 1)
    all {
      softcapPos' = softcapPos,
      softcapApplyCount' = softcapApplyCount,
      dflashInnerCooldown' = dflashInnerCooldown,
      dflashOuterCooldown' = dflashOuterCooldown,
      streakResetOnSleep' = streakResetOnSleep,
      turnCooldownReset' = turnCooldownReset,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = 0,
      inCodeFence' = inCode,
      codeSensorFresh' = fresh,
      codeHmbits' = h,
      codeMarginMilli' = mrg,
      codeCalmDwell' = 0,
      codeFenceSpanRank' = effRk,
      warmModelsRootExported' = warmModelsRootExported,
      warmCloseBeforeReap' = warmCloseBeforeReap,
      warmOptionalStageIsolated' = warmOptionalStageIsolated,
      warmFatalHasReason' = warmFatalHasReason,
      warmCoreLoaded' = warmCoreLoaded,
      warmOptionalFailed' = warmOptionalFailed,
      warmHttpStatus' = warmHttpStatus,
      warmTracksLiveWavefront' = warmTracksLiveWavefront,
      coalCntCap' = coalCntCap,
      coalGroupStrideU32' = coalGroupStrideU32,
      coalBufBytes' = coalBufBytes,
      coalGuGridRows' = coalGuGridRows,
      coalGuKernelRows' = coalGuKernelRows,
      coalDnGridRows' = coalDnGridRows,
      coalDnQ8Rows' = coalDnQ8Rows,
      coalDnQ5Rows' = coalDnQ5Rows,
    }
  }

  // SB-28: Warm-Path End-to-End Closure (env export, close-before-reap, optional stage isolation, structured errors)
  action stepWarmClosure = {
    nondet coreOk = oneOf(Set(false, true))
    nondet optFail = oneOf(Set(false, true))
    val st = if (coreOk) 200 else 500
    all {
      softcapPos' = softcapPos,
      softcapApplyCount' = softcapApplyCount,
      dflashInnerCooldown' = dflashInnerCooldown,
      dflashOuterCooldown' = dflashOuterCooldown,
      streakResetOnSleep' = streakResetOnSleep,
      turnCooldownReset' = turnCooldownReset,
      prewarmVerifyCovered' = prewarmVerifyCovered,
      unifiedCertArmed' = unifiedCertArmed,
      tapePromoWipes' = tapePromoWipes,
      inCodeFence' = inCodeFence,
      codeSensorFresh' = codeSensorFresh,
      codeHmbits' = codeHmbits,
      codeMarginMilli' = codeMarginMilli,
      codeCalmDwell' = codeCalmDwell,
      codeFenceSpanRank' = codeFenceSpanRank,
      warmModelsRootExported' = true,
      warmCloseBeforeReap' = true,
      warmOptionalStageIsolated' = true,
      warmFatalHasReason' = true,
      warmCoreLoaded' = coreOk,
      warmOptionalFailed' = optFail,
      warmHttpStatus' = st,
      warmTracksLiveWavefront' = true,
      coalCntCap' = coalCntCap,
      coalGroupStrideU32' = coalGroupStrideU32,
      coalBufBytes' = coalBufBytes,
      coalGuGridRows' = coalGuGridRows,
      coalGuKernelRows' = coalGuKernelRows,
      coalDnGridRows' = coalDnGridRows,
      coalDnQ8Rows' = coalDnQ8Rows,
      coalDnQ5Rows' = coalDnQ5Rows,
    }
  }

  // SB-29: 8-Token Coalesced-Ind exact tile layout & grid parity
  action stepCoal8Tok = all {
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
    coalCntCap' = 4, coalGroupStrideU32' = 8, coalBufBytes' = 8192,
    coalGuGridRows' = 4, coalGuKernelRows' = 4,
    coalDnGridRows' = 8, coalDnQ8Rows' = 8, coalDnQ5Rows' = 8,
  }

  action step = any { evalSoftcap, stepDflashCooldown, stepCodeFenceCert, stepWarmClosure, stepCoal8Tok }

  // Safety Invariants (`SB-24..SB-27`)
  val invSoftcapSingleApply =
    not(softcapPos) or (softcapApplyCount == 1)

  val invSingleOwnerCooldown =
    ((dflashInnerCooldown == 0) or (dflashOuterCooldown == 0)) and
    (dflashInnerCooldown >= 0) and (dflashOuterCooldown >= 0) and
    ((dflashInnerCooldown + dflashOuterCooldown) <= MAX_OUTER_COOLDOWN) and
    streakResetOnSleep and turnCooldownReset

  val invPrewarmVerifyZeroWipe =
    prewarmVerifyCovered and unifiedCertArmed and (tapePromoWipes == 0)

  val invCodeFenceMarginCert =
    not(inCodeFence) or (codeFenceSpanRank >= 2)

  val invWarmPathClosure =
    warmModelsRootExported and warmCloseBeforeReap and warmOptionalStageIsolated and
    warmTracksLiveWavefront and
    (if (warmCoreLoaded) (warmHttpStatus == 200) else ((warmHttpStatus == 500) and warmFatalHasReason))

  val invCoal8TokBoundsAndGridParity =
    (coalCntCap >= 1) and (coalCntCap <= 4) and
    (coalGroupStrideU32 >= 2 + coalCntCap) and
    ((16 + 128 * coalGroupStrideU32) * 4 <= coalBufBytes) and
    (coalGuGridRows == coalGuKernelRows) and (coalGuGridRows > 0) and
    (coalDnGridRows == coalDnQ8Rows) and (coalDnGridRows == coalDnQ5Rows) and (coalDnGridRows > 0)

  val invAll =
    invSoftcapSingleApply and invSingleOwnerCooldown and
    invPrewarmVerifyZeroWipe and invCodeFenceMarginCert and
    invWarmPathClosure and invCoal8TokBoundsAndGridParity

  // ==================== 9 ADVERSARIAL NEGATIVE MUTANTS (M19..M27) ====================

  // M19 (`RED-NEG-SB-19`): Double-applying softcap in mg_dflash_block_topk_entropy_b collapses p0 = 1/Z
  action m19_doubleSoftcapCollapse = all {
    softcapPos' = true, softcapApplyCount' = 2,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM19 = any { step, m19_doubleSoftcapCollapse }

  // M20 (`RED-NEG-SB-20`): Stacked inner(8) + outer(12) cooldown creates 116-wave DFlash deadlock
  action m20_stackedCooldownDeadlock = all {
    dflashInnerCooldown' = 8, dflashOuterCooldown' = 12,
    streakResetOnSleep' = false, turnCooldownReset' = true,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM20 = any { step, m20_stackedCooldownDeadlock }

  // M21 (`RED-NEG-SB-21`): Prewarm skips verify widths or leaves unifiedCertArmed=false causing Turn-1 global wipe
  action m21_prewarmVerifyGapOrWipe = all {
    prewarmVerifyCovered' = false, unifiedCertArmed' = false, tapePromoWipes' = 1,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    inCodeFence' = inCodeFence, codeSensorFresh' = codeSensorFresh,
    codeHmbits' = codeHmbits, codeMarginMilli' = codeMarginMilli,
    codeCalmDwell' = codeCalmDwell, codeFenceSpanRank' = codeFenceSpanRank,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM21 = any { step, m21_prewarmVerifyGapOrWipe }

  // M22 (`RED-NEG-SB-22`): Relaxing code fence under 1-wave delayed sensor flips boundary tokens & breaks Trace-JIT parity
  action m22_unverifiedCodeFenceRelax = all {
    inCodeFence' = true, codeSensorFresh' = true, codeHmbits' = 0,
    codeMarginMilli' = 12660, codeCalmDwell' = 2, codeFenceSpanRank' = 1,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM22 = any { step, m22_unverifiedCodeFenceRelax }

  // M23 (`RED-NEG-SB-23`): Coordinator forgets to export KONTINUUM_MODELS_ROOT -> worker registry empty -> HTTP 500
  action m23_missingModelsRootExport = all {
    warmModelsRootExported' = false, warmCloseBeforeReap' = true,
    warmOptionalStageIsolated' = true, warmFatalHasReason' = false,
    warmCoreLoaded' = false, warmOptionalFailed' = false,
    warmHttpStatus' = 500, warmTracksLiveWavefront' = true,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM23 = any { step, m23_missingModelsRootExport }

  // M24 (`RED-NEG-SB-24`): %ensure-worker-alive! calls process-status before closing parent pipe (EOF deadlock!)
  action m24_reapBeforeCloseDeadlock = all {
    warmModelsRootExported' = true, warmCloseBeforeReap' = false,
    warmOptionalStageIsolated' = true, warmFatalHasReason' = true,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = true,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM24 = any { step, m24_reapBeforeCloseDeadlock }

  // M25 (`RED-NEG-SB-25`): Optional warm stage (dflash/prime4/hotcore) fails unisolated and aborts healthy warm with opaque HTTP 500
  action m25_unisolatedOptionalWarm500 = all {
    warmModelsRootExported' = true, warmCloseBeforeReap' = true,
    warmOptionalStageIsolated' = false, warmFatalHasReason' = false,
    warmCoreLoaded' = true, warmOptionalFailed' = true,
    warmHttpStatus' = 500, warmTracksLiveWavefront' = false,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    coalCntCap' = coalCntCap, coalGroupStrideU32' = coalGroupStrideU32, coalBufBytes' = coalBufBytes,
    coalGuGridRows' = coalGuGridRows, coalGuKernelRows' = coalGuKernelRows,
    coalDnGridRows' = coalDnGridRows, coalDnQ8Rows' = coalDnQ8Rows, coalDnQ5Rows' = coalDnQ5Rows,
  }
  action stepM25 = any { step, m25_unisolatedOptionalWarm500 }

  // M26 (`RED-NEG-SB-26`): 8-token Coalesced-Ind uses stride 16 (8256 B > 8192 B coal_meta buffer overflow!)
  action m26_coalMetaOobOverflow = all {
    coalCntCap' = 8, coalGroupStrideU32' = 16, coalBufBytes' = 8192,
    coalGuGridRows' = 8, coalGuKernelRows' = 8,
    coalDnGridRows' = 16, coalDnQ8Rows' = 16, coalDnQ5Rows' = 16,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
  }
  action stepM26 = any { step, m26_coalMetaOobOverflow }

  // M27 (`RED-NEG-SB-27`): Indirect grid uses 16 rows/TG while Q5_0 down kernel stays at 8 rows/TG (truncates H!)
  action m27_coalGridKernelRowsMismatch = all {
    coalCntCap' = 8, coalGroupStrideU32' = 12, coalBufBytes' = 8192,
    coalGuGridRows' = 8, coalGuKernelRows' = 8,
    coalDnGridRows' = 16, coalDnQ8Rows' = 16, coalDnQ5Rows' = 8,
    softcapPos' = softcapPos, softcapApplyCount' = softcapApplyCount,
    dflashInnerCooldown' = dflashInnerCooldown, dflashOuterCooldown' = dflashOuterCooldown,
    streakResetOnSleep' = streakResetOnSleep, turnCooldownReset' = turnCooldownReset,
    prewarmVerifyCovered' = prewarmVerifyCovered, unifiedCertArmed' = unifiedCertArmed,
    tapePromoWipes' = tapePromoWipes, inCodeFence' = inCodeFence,
    codeSensorFresh' = codeSensorFresh, codeHmbits' = codeHmbits,
    codeMarginMilli' = codeMarginMilli, codeCalmDwell' = codeCalmDwell,
    codeFenceSpanRank' = codeFenceSpanRank,
    warmModelsRootExported' = warmModelsRootExported, warmCloseBeforeReap' = warmCloseBeforeReap,
    warmOptionalStageIsolated' = warmOptionalStageIsolated, warmFatalHasReason' = warmFatalHasReason,
    warmCoreLoaded' = warmCoreLoaded, warmOptionalFailed' = warmOptionalFailed,
    warmHttpStatus' = warmHttpStatus, warmTracksLiveWavefront' = warmTracksLiveWavefront,
  }
  action stepM27 = any { step, m27_coalGridKernelRowsMismatch }
}
