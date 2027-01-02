import BeyondTransformerEdvm.DomainEquivalenceOracle.ElasticWavefrontSurge
import BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw
import BeyondTransformerEdvm.AdaptiveSwizzleAndWaveConfidenceLaw
import BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw

namespace BeyondTransformerEdvm.DomainEquivalenceOracle

open LeanPoo.Verification
open BeyondTransformerEdvm.MconeSessionCoherentNeuralResyncSoundness
open BeyondTransformerEdvm.MconeNeuralSpineHorizonAndAsyncPrefetchSoundness
open BeyondTransformerEdvm.MconeConcurrentRecurrenceAndNeuralForkSoundness
open BeyondTransformerEdvm.MconeStreamingCalibratorAndZeroAllocTreeSoundness
open BeyondTransformerEdvm.UnifiedSpeculativeSpacetimeAndCoexistentElasticMoeLaw
open BeyondTransformerEdvm.QuaternaryGpuManifoldAndL0MorphismLaw
open BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
open BeyondTransformerEdvm.CrossVocabTargetedMarginAndFederatedL0Law
open BeyondTransformerEdvm.BidirectionalFederationAndFailoverCadenceLaw
open BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw
open BeyondTransformerEdvm.AsyncColdTrimAndGatewayFederationLaw
open BeyondTransformerEdvm.WorkerTier1TrimAndCadenceLaw
open BeyondTransformerEdvm.LumiBoundedRssAndNocacheSlabLaw
open BeyondTransformerEdvm.OntologyIntentElasticHotloadLaw
open BeyondTransformerEdvm.SplitSurgeAndSessionOntologyLaw
open BeyondTransformerEdvm.SurgeRefreshAndMtpWaveLaw
open BeyondTransformerEdvm.ElasticSurgeDflashAndMtpWidthLaw
open BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw
open BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw
open BeyondTransformerEdvm.AdaptiveWaterfillQ2SpilloverLaw
open BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
open BeyondTransformerEdvm.TriTierZeroMissPyramidAndMmaSurgeLaw
open BeyondTransformerEdvm.ZeroPingPongCalibratedPrunerAndResidentDflashLaw
open BeyondTransformerEdvm.AcceptancePreservingUnionCapAndSunkCostSpecLaw
open BeyondTransformerEdvm.PyramidConservingSwapAndUnbiasedTau16Law
open BeyondTransformerEdvm.EntropyBackoffSanctityAndPrunerCoherenceLaw
open BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw
open BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw
open BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw
open BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw
open BeyondTransformerEdvm.QuadShuffleRooflineAndRenewalVelocityLaw
open BeyondTransformerEdvm.WarpAutonomousMoeAndDualPassSuperwaveLaw
open BeyondTransformerEdvm.AdaptiveSwizzleAndWaveConfidenceLaw
open BeyondTransformerEdvm.ContiguousQ6kShortlistAndDualSlotRooflineLaw


@[export kont_eq_zpr_pruner_calibrated_mbits]
def kontEqZprPrunerCalibratedMbits (valid : UInt8) (marginMilli : UInt64) : UInt64 :=
  UInt64.ofNat (zprPrunerCalibratedEntropyMbits (valid != 0) marginMilli.toNat)

@[export kont_eq_zpr_resident_dflash_regime]
def kontEqZprResidentDflashRegime
    (ir fp cr : UInt8) (rk prs swp : UInt64) : UInt64 :=
  if zprZeroMissResidentDflashRegime
      (ir != 0) (fp != 0) (cr != 0) rk.toNat prs.toNat swp.toNat
  then 1 else 0

@[export kont_eq_zpr_tau16_obs_valid]
def kontEqZprTau16ObsValid (ct tmb : UInt8) (ablk obsb : UInt64) : UInt64 :=
  if zprTau16ObsValid (ct != 0) (tmb != 0) ablk.toNat obsb.toNat
  then 1 else 0

@[export kont_eq_zpr_wide_horizon_probe]
def kontEqZprWideHorizonProbe
    (cfg cur : UInt64) (cal : UInt8) (ow : UInt64) (rzm : UInt8)
    (ep nk mvc : UInt64) : UInt64 :=
  if zprWideHorizonProbeAdmissible
      cfg.toNat cur.toNat (cal != 0) ow.toNat (rzm != 0) ep.toNat nk.toNat mvc.toNat
  then 1 else 0

@[export kont_eq_zpr_resident_coal_init_tau16]
def kontEqZprResidentCoalInitTau16
    (sl : UInt8) (lane t8 t16 : UInt64) : UInt64 :=
  UInt64.ofNat (zprResidentCoalInitTau16Milli (sl != 0) lane.toNat t8.toNat t16.toNat)

@[export kont_eq_acp_spec_union_cap_pct]
def kontEqAcpSpecUnionCapPct
    (B rk : UInt64) (lhv : UInt8) (lhm bp : UInt64) : UInt64 :=
  UInt64.ofNat (acpSpecUnionCapPct B.toNat rk.toNat (lhv != 0) lhm.toNat bp.toNat)

@[export kont_eq_acp_resident_spec_floor_q16]
def kontEqAcpResidentSpecFloorQ16
    (res : UInt8) (rk B bf : UInt64) : UInt64 :=
  UInt64.ofNat (acpResidentSpecFloorQ16 (res != 0) rk.toNat B.toNat bf.toNat)

@[export kont_eq_acp_resident_tau_regime_stable]
def kontEqAcpResidentTauRegimeStable
    (ir fp cr : UInt8) (cfrk prs swp : UInt64) : UInt64 :=
  if acpResidentTauRegimeStable (ir != 0) (fp != 0) (cr != 0) cfrk.toNat prs.toNat swp.toNat
  then 1 else 0

@[export kont_eq_acp_sunk_cost_b2_admissible]
def kontEqAcpSunkCostB2Admissible
    (rzm sc : UInt8) (added p1 t2 cobs : UInt64) : UInt64 :=
  if acpSunkCostB2Admissible (rzm != 0) (sc != 0) added.toNat p1.toNat t2.toNat cobs.toNat
  then 1 else 0

@[export kont_eq_pcs_t1_q3_atomic_swap]
def kontEqPcsT1Q3AtomicSwap
    (cl pf q2s : UInt8) (cfrk prs swp : UInt64)
    (ov iq4 iq2 : UInt8) (q2c q2l : UInt64)
    (inq : UInt8) (islt : UInt64) (hf : UInt8) : UInt64 :=
  UInt64.ofNat
    (pcsT1Q3AtomicSwapAction
      (cl != 0) (pf != 0) (q2s != 0)
      cfrk.toNat prs.toNat swp.toNat
      (ov != 0) (iq4 != 0) (iq2 != 0)
      q2c.toNat q2l.toNat (inq != 0) islt.toNat (hf != 0))

@[export kont_eq_pcs_unbiased_tau16_milli]
def kontEqPcsUnbiasedTau16Milli
    (f16 : UInt8) (t8 t16 obs : UInt64) : UInt64 :=
  UInt64.ofNat (pcsUnbiasedTau16ObserveMilli (f16 != 0) t8.toNat t16.toNat obs.toNat)

@[export kont_eq_pcs_compact_draft_frspec_k]
def kontEqPcsCompactDraftFrspecK
    (oov : UInt8) (kt vs bcap : UInt64) : UInt64 :=
  UInt64.ofNat (pcsCompactDraftFrspecK (oov != 0) kt.toNat vs.toNat bcap.toNat)

@[export kont_eq_pcs_topic_shift_cal_reset]
def kontEqPcsTopicShiftCalReset
    (st op np : UInt64) : UInt64 :=
  if pcsTopicShiftCalResetRequired st.toNat op.toNat np.toNat then 1 else 0

@[export kont_eq_ebc_calm_backoff_wakeup]
def kontEqEbcCalmBackoffWakeup
    (pr bc : UInt64) (lv : UInt8) (lh bh : UInt64) : UInt8 :=
  if ebcCalmBackoffWakeupAdmissible pr.toNat bc.toNat (lv != 0) lh.toNat bh.toNat then 1 else 0

@[export kont_eq_ebc_dual_sensor_poll_source]
def kontEqEbcDualSensorPollSource
    (hs hp : UInt8) (pn lpn : UInt64) : UInt64 :=
  UInt64.ofNat (ebcDualSensorPollSource (hs != 0) (hp != 0) pn.toNat lpn.toNat)

@[export kont_eq_ebc_tap_prefill_pending]
def kontEqEbcTapPrefillPending
    (rlm : UInt8) (bs : UInt64) (ft : UInt8) : UInt8 :=
  if ebcTapPrefillPendingAdmissible (rlm != 0) bs.toNat (ft != 0) then 1 else 0

@[export kont_eq_ebc_pruner_roofline_survivor]
def kontEqEbcPrunerRooflineSurvivor
    (ovf : UInt8) (surv vsz : UInt64) : UInt8 :=
  if ebcPrunerRooflineSurvivorAdmissible (ovf != 0) surv.toNat vsz.toNat then 1 else 0

@[export kont_eq_ebc_calibrated_sunk_cost_b2]
def kontEqEbcCalibratedSunkCostB2
    (rzm sunk : UInt8) (aw p1 cal t2 co : UInt64) : UInt8 :=
  if ebcCalibratedSunkCostB2Admissible
       (rzm != 0) (sunk != 0) aw.toNat p1.toNat cal.toNat t2.toNat co.toNat
  then 1 else 0

@[export kont_eq_ebc_resident_backoff_pause]
def kontEqEbcResidentBackoffPause
    (isEblk : UInt8) (consec curPause : UInt64) : UInt64 :=
  UInt64.ofNat (ebcResidentBackoffEmitPause (isEblk != 0) consec.toNat curPause.toNat)

@[export kont_eq_cps_smooth_pyramid_budget_mib]
def kontEqCpsSmoothPyramidBudgetMib
    (q3Sup q2Sup : UInt8)
    (tram av bfl bsg bc nl ne q4k q2k prs swp : UInt64) : UInt64 :=
  UInt64.ofNat
    (smoothPyramidTierBudgetMib
      (q3Sup != 0) (q2Sup != 0)
      tram.toNat av.toNat bfl.toNat bsg.toNat bc.toNat
      nl.toNat ne.toNat q4k.toNat q2k.toNat prs.toNat swp.toNat)

@[export kont_eq_cps_smooth_pyramid_full_cov]
def kontEqCpsSmoothPyramidFullCov
    (q3Sup q2Sup : UInt8)
    (sm bc nl ne q3k q2k : UInt64) : UInt8 :=
  if smoothPyramidTierFullCoverage
       (q3Sup != 0) (q2Sup != 0)
       sm.toNat bc.toNat nl.toNat ne.toNat q3k.toNat q2k.toNat
  then 1 else 0

@[export kont_eq_cps_smooth_pyramid_part_packed]
def kontEqCpsSmoothPyramidPartPacked
    (q3Sup q2Sup : UInt8)
    (sm bc nl ne tk q4k q3k q2k ws : UInt64) : UInt64 :=
  UInt64.ofNat
    (smoothPyramidTierPartitionPacked
      (q3Sup != 0) (q2Sup != 0)
      sm.toNat bc.toNat nl.toNat ne.toNat tk.toNat
      q4k.toNat q3k.toNat q2k.toNat ws.toNat)

@[export kont_eq_cps_runner_asym_bkl_admit]
def kontEqCpsRunnerAsymBklAdmit
    (hasCustom ex hasDrv dfOk topoOk : UInt8) (rk : UInt64) : UInt8 :=
  if runnerAsymBklAttachAdmissible
       (hasCustom != 0) (ex != 0) (hasDrv != 0) (dfOk != 0) (topoOk != 0) rk.toNat
  then 1 else 0

@[export kont_eq_cps_cooldown_skip_inc_admit]
def kontEqCpsCooldownSkipIncAdmit
    (hv hc zm op rp : UInt8) (va ca : UInt64) : UInt8 :=
  if dflashCooldownSkipIncrementAdmissible
       (hv != 0) (hc != 0) (zm != 0) (op != 0) (rp != 0) va.toNat ca.toNat
  then 1 else 0

@[export kont_eq_cps_q2_slab_mutation_guard]
def kontEqCpsQ2SlabMutationGuard
    (hasPrev : UInt8) (prev dst cap : UInt64) (reqOk inQ4 : UInt8) : UInt64 :=
  UInt64.ofNat
    (q2SlabMutationGuardPacked
      (hasPrev != 0) prev.toNat dst.toNat cap.toNat (reqOk != 0) (inQ4 != 0))

@[export kont_eq_cps_shortlist_tau_prior_active]
def kontEqCpsShortlistTauPriorActive
    (lane : UInt64) (slValid : UInt8) (kFr vocabSize : UInt64) : UInt8 :=
  if dflashShortlistTauPriorActive lane.toNat (slValid != 0) kFr.toNat vocabSize.toNat
  then 1 else 0

@[export kont_eq_cps_slab_cert_kind_floor_rank]
def kontEqCpsSlabCertKindFloorRank
    (certKindCode floorQ16 : UInt64) : UInt64 :=
  UInt64.ofNat (slabCertKindAndFloorRank certKindCode.toNat floorQ16.toNat)

@[export kont_eq_ssw_kmajor_db_admissible]
def kontEqSswKmajorDbAdmissible
    (bm stagedWeights maxSramBytes : UInt64) : UInt8 :=
  if kmajorDoubleBufferAdmissible bm.toNat stagedWeights.toNat maxSramBytes.toNat then 1 else 0

@[export kont_eq_ssw_kmajor_q40_narrow_admissible]
def kontEqSswKmajorQ40NarrowAdmissible
    (B H N : UInt64) : UInt8 :=
  if kmajorQ40NarrowBatchAdmissible B.toNat H.toNat N.toNat then 1 else 0

@[export kont_eq_ssw_superwave_coal_admissible]
def kontEqSswSuperwaveCoalAdmissible
    (coalReady : UInt8) (B H K ymTmpBytes : UInt64) : UInt8 :=
  if superwaveCoalescedMoeAdmissible (coalReady != 0) B.toNat H.toNat K.toNat ymTmpBytes.toNat then 1 else 0

@[export kont_eq_ssw_saturating_union_cap_pct]
def kontEqSswSaturatingUnionCapPct
    (B certRank : UInt64) (liveHValid : UInt8) (liveHMbits basePct : UInt64) : UInt64 :=
  UInt64.ofNat
    (superwaveSaturatingUnionCapPct B.toNat certRank.toNat (liveHValid != 0) liveHMbits.toNat basePct.toNat)

@[export kont_eq_ssw_speculative_union_cap]
def kontEqSswSpeculativeUnionCap
    (resFull : UInt8) (flSpec B K E capPct : UInt64) : UInt64 :=
  UInt64.ofNat
    (superwaveSpeculativeUnionCap (resFull != 0) flSpec.toNat B.toNat K.toNat E.toNat capPct.toNat)

@[export kont_eq_ssw_conditional_survival_step]
def kontEqSswConditionalSurvivalStep
    (piPrev p0 p1 empP depth : UInt64) (resZm : UInt8) : UInt64 :=
  UInt64.ofNat
    (conditionalDiffusionStepMilli piPrev.toNat p0.toNat p1.toNat empP.toNat depth.toNat (resZm != 0))

@[export kont_eq_ssw_flat_tile_fill_width]
def kontEqSswFlatTileFillWidth
    (resZm : UInt8) (bestK added tauBase tauCeil elBase elCeil cObs : UInt64) : UInt64 :=
  UInt64.ofNat
    (sunkCostFlatTileFillWidth (resZm != 0) bestK.toNat added.toNat tauBase.toNat tauCeil.toNat elBase.toNat elCeil.toNat cObs.toNat)

@[export kont_eq_ssw_dual_block_pass_mode]
def kontEqSswDualBlockPassMode
    (resZm : UInt8)
    (added forkD p1F p2F tipS empP tDf tVer maxCap t16 t32 : UInt64) : UInt64 :=
  UInt64.ofNat
    (dualBlockPassMode (resZm != 0)
      added.toNat forkD.toNat p1F.toNat p2F.toNat tipS.toNat empP.toNat
      tDf.toNat tVer.toNat maxCap.toNat t16.toNat t32.toNat)

@[export kont_eq_ssw_hybrid_tree_cap]
def kontEqSswHybridTreeCap
    (resZm swReady : UInt8) (dfN auxLen room : UInt64) : UInt64 :=
  UInt64.ofNat
    (superwaveHybridTreeCap (resZm != 0) (swReady != 0) dfN.toNat auxLen.toNat room.toNat)

@[export kont_eq_ssw_router_amx_occupancy]
def kontEqSswRouterAmxOccupancy (B E H : UInt64) : UInt8 :=
  if routerProjAmxOccupancyAdmissible B.toNat E.toNat H.toNat then 1 else 0

@[export kont_eq_ssw_wide_verify_pk32]
def kontEqSswWideVerifyPk32 (isGlu reqZeroUlp : UInt8) (B H N : UInt64) : UInt8 :=
  if wideVerifyPk32Admissible (isGlu != 0) (reqZeroUlp != 0) B.toNat H.toNat N.toNat then 1 else 0

@[export kont_eq_ssw_compressed_cold_split_cnt]
def kontEqSswCompressedColdSplitCnt
    (emitQ2 q3MmaReady coldPsosReady : UInt8) (B : UInt64) : UInt64 :=
  UInt64.ofNat
    (compressedColdSplitDispatchCount (emitQ2 != 0) (q3MmaReady != 0) (coldPsosReady != 0) B.toNat)

@[export kont_eq_ssw_resident_sunk_rescue_width]
def kontEqSswResidentSunkRescueWidth
    (resZm postDiffSunk : UInt8)
    (availW p1M empPM calB2 tau2M tau4M cObsM : UInt64) : UInt64 :=
  UInt64.ofNat
    (residentSunkCostRescueWidth
      (resZm != 0) (postDiffSunk != 0)
      availW.toNat p1M.toNat empPM.toNat calB2.toNat tau2M.toNat tau4M.toNat cObsM.toNat)

@[export kont_eq_hrs_q4gpu_min_batch]
def kontEqHrsQ4gpuMinBatch (hasRec hasMoe : UInt8) : UInt64 :=
  UInt64.ofNat (q4gpuArenaEffectiveMinBatch (hasRec != 0) (hasMoe != 0))

@[export kont_eq_hrs_wks_admissible]
def kontEqHrsWksAdmissible (isGlu : UInt8) (bm maxSram : UInt64) : UInt8 :=
  if wksKernelAdmissible (isGlu != 0) bm.toNat maxSram.toNat then 1 else 0

@[export kont_eq_hrs_fp16_amx_admissible]
def kontEqHrsFp16AmxAdmissible (certRank B : UInt64) (isLm : UInt8) : UInt8 :=
  if fp16AmxSpeculativeAdmissible certRank.toNat B.toNat (isLm != 0) then 1 else 0

@[export kont_eq_hrs_shannon_entropy_mbits]
def kontEqHrsShannonEntropyMbits (p1M p2M : UInt64) : UInt64 :=
  UInt64.ofNat (shannonEntropyMbitsFromProbs p1M.toNat p2M.toNat)

@[export kont_eq_hrs_shannon_frspec_k]
def kontEqHrsShannonFrspecK (certRank liveH empP recentOov baseK : UInt64) : UInt64 :=
  UInt64.ofNat (shannonAdaptiveFrSpecK certRank.toNat liveH.toNat empP.toNat recentOov.toNat baseK.toNat)

@[export kont_eq_hrs_shannon_union_cap_pct]
def kontEqHrsShannonUnionCapPct
    (B certRank : UInt64) (liveHValid : UInt8) (liveH basePct : UInt64) : UInt64 :=
  UInt64.ofNat (shannonRooflineUnionCapPct B.toNat certRank.toNat (liveHValid != 0) liveH.toNat basePct.toNat)

@[export kont_eq_hrs_shannon_promote_blk]
def kontEqHrsShannonPromoteBlk
    (resZm : UInt8) (curBlk maxBlk empP t8 t16 : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonSuperwavePromoteBlockSize
      (resZm != 0) curBlk.toNat maxBlk.toNat empP.toNat t8.toNat t16.toNat)

@[export kont_eq_rdr_dense_sram_bytes]
def kontEqRdrDenseSramBytes (isGlu : UInt8) (bm : UInt64) : UInt64 :=
  UInt64.ofNat (regDirectDenseSramBytes (isGlu != 0) bm.toNat)

@[export kont_eq_rdr_dense_gpr_words]
def kontEqRdrDenseGprWords (isFp16 : UInt8) (bm : UInt64) : UInt64 :=
  UInt64.ofNat (regDirectDenseLiveGprWords (isFp16 != 0) bm.toNat)

@[export kont_eq_rdr_dense_admissible]
def kontEqRdrDenseAdmissible
    (certRank B : UInt64) (isFp16 isGlu isLmHead : UInt8)
    (maxSram maxGpr : UInt64) : UInt8 :=
  if regDirectDenseAdmissible
       certRank.toNat B.toNat (isFp16 != 0) (isGlu != 0) (isLmHead != 0)
       maxSram.toNat maxGpr.toNat then 1 else 0

@[export kont_eq_rdr_hot_moe_q40_admissible]
def kontEqRdrHotMoeQ40Admissible (dtypeId B H ffE : UInt64) : UInt8 :=
  if hotMoeRegQ40Admissible dtypeId.toNat B.toNat H.toNat ffE.toNat then 1 else 0

@[export kont_eq_rdr_dflash_admissible]
def kontEqRdrDflashAdmissible
    (packedQ4Gpu : UInt8) (bd K : UInt64) (isFp16 : UInt8) (certRank : UInt64) : UInt8 :=
  if dflashRegDirectAdmissible
       (packedQ4Gpu != 0) bd.toNat K.toNat (isFp16 != 0) certRank.toNat then 1 else 0

@[export kont_eq_rdr_ultra_low_entropy_ucap]
def kontEqRdrUltraLowEntropyUcap
    (B certRank : UInt64) (resZm liveHValid : UInt8)
    (liveH empP basePct : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonUltraLowEntropyUnionCapPct
      B.toNat certRank.toNat (resZm != 0) (liveHValid != 0)
      liveH.toNat empP.toNat basePct.toNat)

@[export kont_eq_rdr_calibrated_superwave_blk]
def kontEqRdrCalibratedSuperwaveBlk
    (resZm : UInt8) (curBlk maxBlk empP t8 t16 : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonCalibratedSuperwaveBlock
      (resZm != 0) curBlk.toNat maxBlk.toNat empP.toNat t8.toNat t16.toNat)

@[export kont_eq_rdr_effective_toks_x10]
def kontEqRdrEffectiveToksX10 (expectedAccMilli waveMsX10 : UInt64) : UInt64 :=
  UInt64.ofNat (rooflineToShannonEffectiveToksX10 expectedAccMilli.toNat waveMsX10.toNat)

@[export kont_eq_qsr_quad_loads_per_row]
def kontEqQsrQuadLoadsPerRow (isQuad : UInt8) : UInt64 :=
  UInt64.ofNat (q40QuadShuffleLoadsPerRow (isQuad != 0))

@[export kont_eq_qsr_quad_admissible]
def kontEqQsrQuadAdmissible
    (dtypeId K addrAlignMod4 : UInt64) (isV16Hot : UInt8) : UInt8 :=
  if q40QuadShuffleAdmissible dtypeId.toNat K.toNat addrAlignMod4.toNat (isV16Hot != 0) then 1 else 0

@[export kont_eq_qsr_hot_moe_fp32_1bar_admissible]
def kontEqQsrHotMoeFp321barAdmissible (dtypeId B H ffE : UInt64) : UInt8 :=
  if hotMoeFp32SingleBarrierAdmissible dtypeId.toNat B.toNat H.toNat ffE.toNat then 1 else 0

@[export kont_eq_qsr_hyper_calm_ucap]
def kontEqQsrHyperCalmUcap
    (B certRank : UInt64) (resZm liveHValid : UInt8)
    (liveH empP basePct : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonHyperCalmUnionCapPct
      B.toNat certRank.toNat (resZm != 0) (liveHValid != 0)
      liveH.toNat empP.toNat basePct.toNat)

@[export kont_eq_qsr_hyper_calm_frspec_k]
def kontEqQsrHyperCalmFrspecK (certRank liveH empP recentOov baseK : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonHyperCalmFrspecK certRank.toNat liveH.toNat empP.toNat recentOov.toNat baseK.toNat)

@[export kont_eq_qsr_geo_expected_acc_milli]
def kontEqQsrGeoExpectedAccMilli (width empP : UInt64) : UInt64 :=
  UInt64.ofNat (shannonGeometricExpectedAcceptedMilli width.toNat empP.toNat)

@[export kont_eq_qsr_renewal_superwave_blk]
def kontEqQsrRenewalSuperwaveBlk
    (resZm : UInt8) (curBlk maxBlk empP t8 t16 cd8 cd16 : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonRenewalSuperwaveBlock
      (resZm != 0) curBlk.toNat maxBlk.toNat empP.toNat
      t8.toNat t16.toNat cd8.toNat cd16.toNat)

@[export kont_eq_qsr_renewal_velocity_toks_x10]
def kontEqQsrRenewalVelocityToksX10 (width empP waveMsX10 : UInt64) : UInt64 :=
  UInt64.ofNat (shannonRenewalVelocityToksX10 width.toNat empP.toNat waveMsX10.toNat)

@[export kont_eq_wmd_wks_hot_moe_sram]
def kontEqWmdWksHotMoeSram (isGu : UInt8) (bm : UInt64) : UInt64 :=
  UInt64.ofNat (wksHotMoeSramBytes (isGu != 0) bm.toNat)

@[export kont_eq_wmd_wks_hot_moe_admissible]
def kontEqWmdWksHotMoeAdmissible
    (isGu : UInt8) (dtypeId B H ffE maxSram : UInt64) : UInt8 :=
  if wksHotMoeAdmissible (isGu != 0) dtypeId.toNat B.toNat H.toNat ffE.toNat maxSram.toNat then 1 else 0

@[export kont_eq_wmd_wks_dense_m16_sram]
def kontEqWmdWksDenseM16Sram (isGlu : UInt8) : UInt64 :=
  UInt64.ofNat (wksDenseM16SramBytes (isGlu != 0))

@[export kont_eq_wmd_wks_dense_m16_admissible]
def kontEqWmdWksDenseM16Admissible
    (isGlu : UInt8) (certRank B H N maxSram : UInt64) : UInt8 :=
  if wksDenseM16Admissible (isGlu != 0) certRank.toNat B.toNat H.toNat N.toNat maxSram.toNat then 1 else 0

@[export kont_eq_wmd_dual_pass_fork_gain]
def kontEqWmdDualPassForkGain
    (forkDepth pPrefix p2Fork empP bd : UInt64) : UInt64 :=
  UInt64.ofNat (shannonDualPassForkGainMilli forkDepth.toNat pPrefix.toNat p2Fork.toNat empP.toNat bd.toNat)

@[export kont_eq_wmd_dual_pass_cascade_gain]
def kontEqWmdDualPassCascadeGain
    (tipSurv empPCasc extLen : UInt64) : UInt64 :=
  UInt64.ofNat (shannonDualPassCascadeGainMilli tipSurv.toNat empPCasc.toNat extLen.toNat)

@[export kont_eq_wmd_dual_pass_mode]
def kontEqWmdDualPassMode
    (resZm : UInt8)
    (bd vn maxCap fd pp p1 p2 ts ep epc t8 t16 cd1 cd2f cd2c : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonDualPassSuperwaveMode
      (resZm != 0) bd.toNat vn.toNat maxCap.toNat fd.toNat
      pp.toNat p1.toNat p2.toNat ts.toNat ep.toNat epc.toNat
      t8.toNat t16.toNat cd1.toNat cd2f.toNat cd2c.toNat)

@[export kont_eq_wmd_dual_pass_verify_cap]
def kontEqWmdDualPassVerifyCap (resZm : UInt8) (mode vn maxCap : UInt64) : UInt64 :=
  UInt64.ofNat (shannonDualPassVerifyCap (resZm != 0) mode.toNat vn.toNat maxCap.toNat)

@[export kont_eq_wmd_dual_pass_velocity_x10]
def kontEqWmdDualPassVelocityX10 (baseEn extraEn waveMsX10 : UInt64) : UInt64 :=
  UInt64.ofNat (shannonDualPassEffectiveVelocityToksX10 baseEn.toNat extraEn.toNat waveMsX10.toNat)

@[export kont_eq_aswc_swizzle_slots_per_layer]
def kontEqAswcSwizzleSlotsPerLayer
    (resZm : UInt8) (availMib floorMib sharePct perExpertBytes nl E prs swp : UInt64) : UInt64 :=
  UInt64.ofNat
    (adaptiveHotExpertSwizzleSlotsPerLayer
      (resZm != 0) availMib.toNat floorMib.toNat sharePct.toNat perExpertBytes.toNat
      nl.toNat E.toNat prs.toNat swp.toNat)

@[export kont_eq_aswc_swizzle_sram_bytes]
def kontEqAswcSwizzleSramBytes (isGu : UInt8) : UInt64 :=
  UInt64.ofNat (swizzleWksHotMoeSramBytes (isGu != 0))

@[export kont_eq_aswc_swizzle_admissible]
def kontEqAswcSwizzleAdmissible (isGu : UInt8) (dt B H ffE maxSram : UInt64) : UInt8 :=
  if swizzleWksHotMoeAdmissible (isGu != 0) dt.toNat B.toNat H.toNat ffE.toNat maxSram.toNat then 1 else 0

@[export kont_eq_aswc_wks_m8_admissible]
def kontEqAswcWksM8Admissible (rk B H N maxSram : UInt64) : UInt8 :=
  if wksDenseM8F16Admissible rk.toNat B.toNat H.toNat N.toNat maxSram.toNat then 1 else 0

@[export kont_eq_aswc_dflash_wks_admissible]
def kontEqAswcDflashWksAdmissible (pk : UInt8) (bd K N maxSram : UInt64) : UInt8 :=
  if dflashWksDispatchAdmissible (pk != 0) bd.toNat K.toNat N.toNat maxSram.toNat then 1 else 0

@[export kont_eq_aswc_wave_conf_lb]
def kontEqAswcWaveConfLb (lh ts : UInt64) : UInt64 :=
  UInt64.ofNat (shannonWaveInstantaneousConfidenceLb lh.toNat ts.toNat)

@[export kont_eq_aswc_wave_eff_conf]
def kontEqAswcWaveEffConf
    (resZm : UInt8) (rk : UInt64) (lhValid : UInt8)
    (lh ep ts vn oov : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonWaveEffectiveConfidenceMilli
      (resZm != 0) rk.toNat (lhValid != 0) lh.toNat ep.toNat ts.toNat vn.toNat oov.toNat)

@[export kont_eq_aswc_dyadic_fill_target]
def kontEqAswcDyadicFillTarget (resZm : UInt8) (curN capEff : UInt64) : UInt64 :=
  UInt64.ofNat (shannonDyadicSuperwaveFillTarget (resZm != 0) curN.toNat capEff.toNat)

@[export kont_eq_aswc_velocity_x10]
def kontEqAswcVelocityX10 (enMilli waveMsX10 : UInt64) : UInt64 :=
  UInt64.ofNat (shannonSwizzledRooflineVelocityToksX10 enMilli.toNat waveMsX10.toNat)

@[export kont_eq_q6sl_arena_bytes]
def kontEqQ6slArenaBytes (kFr H : UInt64) : UInt64 :=
  UInt64.ofNat (q6kGpuShortlistArenaBytes kFr.toNat H.toNat)

@[export kont_eq_q6sl_arena_admissible]
def kontEqQ6slArenaAdmissible
    (resZm : UInt8) (lmDt H kFr avail floorM share prs swp : UInt64) : UInt8 :=
  if q6kGpuShortlistArenaAdmissible
      (resZm != 0) lmDt.toNat H.toNat kFr.toNat avail.toNat floorM.toNat share.toNat prs.toNat swp.toNat
  then 1 else 0

@[export kont_eq_q6sl_lmhead_sram_bytes]
def kontEqQ6slLmHeadSramBytes (bm : UInt64) : UInt64 :=
  UInt64.ofNat (q6kGpuLmHeadSramBytes bm.toNat)

@[export kont_eq_q6sl_lmhead_dispatch_admissible]
def kontEqQ6slLmHeadDispatchAdmissible
    (enSl slOk q6Ok : UInt8) (slLen q6Len V lmDt H lmB : UInt64) : UInt8 :=
  if q6kGpuLmHeadDispatchAdmissible
      (enSl != 0) (slOk != 0) (q6Ok != 0)
      slLen.toNat q6Len.toNat V.toNat lmDt.toNat H.toNat lmB.toNat
  then 1 else 0

@[export kont_eq_q6sl_width_norm_conf_lb]
def kontEqQ6slWidthNormConfLb (lh ts spineLen : UInt64) : UInt64 :=
  UInt64.ofNat (shannonWidthNormalizedConfidenceLb lh.toNat ts.toNat spineLen.toNat)

@[export kont_eq_q6sl_width_norm_eff_conf]
def kontEqQ6slWidthNormEffConf
    (resZm : UInt8) (rk : UInt64) (lhVal : UInt8)
    (lh ep ts spineLen oov : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonWidthNormalizedEffectiveConfidence
      (resZm != 0) rk.toNat (lhVal != 0) lh.toNat ep.toNat ts.toNat spineLen.toNat oov.toNat)

@[export kont_eq_q6sl_quiescent_swiz_refresh]
def kontEqQ6slQuiescentSwizRefresh
    (resZm pop : UInt8) (act obs lastObs minD refC maxR prs swp : UInt64) : UInt8 :=
  if quiescentSwizzleRefreshAdmissible
      (resZm != 0) (pop != 0)
      act.toNat obs.toNat lastObs.toNat minD.toNat refC.toNat maxR.toNat prs.toNat swp.toNat
  then 1 else 0

@[export kont_eq_q6sl_contig_tau16_prior]
def kontEqQ6slContigTau16Prior
    (resZm coal contig : UInt8) (b8 b16 : UInt64) : UInt64 :=
  UInt64.ofNat
    (shannonContiguousLmHeadTau16PriorMilli
      (resZm != 0) (coal != 0) (contig != 0) b8.toNat b16.toNat)

@[export kont_eq_q6sl_velocity_x10]
def kontEqQ6slVelocityX10 (enMilli bodyMsX10 lmMsX10 : UInt64) : UInt64 :=
  UInt64.ofNat (shannonContiguousRooflineVelocityToksX10 enMilli.toNat bodyMsX10.toNat lmMsX10.toNat)

/-- `encodeResyncAction` is injective across all 4 `ResyncAction` constructors. -/
theorem encode_resync_action_injective (a b : ResyncAction)
    (h : encodeResyncAction a = encodeResyncAction b) : a = b := by
  cases a <;> cases b <;> simp [encodeResyncAction] at h ⊢

/-- Under valid policy `2 <= minRoots`, `kontEqAdaptiveRootWidth` projects
    `adaptiveRootWidth` identically onto `UInt64`. -/
theorem c_abi_adaptive_root_width_exact
    (d m sc pd mg cm nf : UInt64) (en : UInt8)
    (hMin : 2 <= m.toNat) :
    kontEqAdaptiveRootWidth d m sc pd mg cm nf en =
    UInt64.ofNat (adaptiveRootWidth d.toNat m.toNat sc.toNat pd.toNat mg.toNat cm.toNat nf.toNat (en != 0)) := by
  unfold kontEqAdaptiveRootWidth
  have hEq : Nat.max 2 m.toNat = m.toNat := Nat.max_eq_right hMin
  simp [hEq]

/-- `kontEqNeuralHorizonDepth` projects `neuralHorizonDepth` identically onto `UInt64`. -/
theorem c_abi_neural_horizon_depth_exact
    (rec : UInt8) (p1 mg ew pl : UInt64) :
    kontEqNeuralHorizonDepth rec p1 mg ew pl =
    UInt64.ofNat (neuralHorizonDepth (rec != 0) p1.toNat mg.toNat ew.toNat pl.toNat) := rfl

/-- `kontEqAdaptiveScratchWidth` projects `adaptiveScratchWidth` identically onto `UInt64`. -/
theorem c_abi_adaptive_scratch_width_exact
    (cw na pc ng rb bb : UInt64) :
    kontEqAdaptiveScratchWidth cw na pc ng rb bb =
    UInt64.ofNat (adaptiveScratchWidth cw.toNat na.toNat pc.toNat ng.toNat rb.toNat bb.toNat) := rfl

/-!
## Constructive Refutation of Disconnected Hand-Mirrored Verification
Proves via `refuteOptimization_disproves` that without differential C-ABI oracle
checking, a drifted runtime threshold (`marginBps >= 2000` instead of `>= 2500`)
violates exact spec-to-implementation equivalence on concrete live inputs.
-/

structure DifferentialAuditInput where
  marginBps : Nat
  threshBps : Nat
  deriving DecidableEq, Repr

def specLawOut (x : DifferentialAuditInput) : Nat :=
  adaptiveRootWidth 4 2 8 5 x.marginBps x.threshBps 2 true

def driftedImplOut (x : DifferentialAuditInput) : Nat :=
  adaptiveRootWidth 4 2 8 5 x.marginBps (x.threshBps - 500) 2 true

private def witnessDriftInput : DifferentialAuditInput :=
  { marginBps := 2200, threshBps := 2500 }

theorem disconnected_hand_mirror_drift_refuted :
    ¬ (∀ x : DifferentialAuditInput,
        decide (driftedImplOut x = specLawOut x) = true) :=
  refuteOptimization_disproves
    [witnessDriftInput]
    specLawOut
    driftedImplOut
    (fun _ safe cand => decide (cand = safe))
    witnessDriftInput
    (by decide)



end BeyondTransformerEdvm.DomainEquivalenceOracle
