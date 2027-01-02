import BeyondTransformerEdvm.DomainEquivalenceOracle.SpacetimeAndFederation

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


@[export kont_eq_srm_surge_mtp_turn_admissible]
def kontEqSrmSurgeMtpTurnAdmissible
    (overRam splitIndReady mtpWarm mtpKvSynced : UInt8)
    (pressureLevel swapoutPps baseHot surgeLive baseCap surgeCap nExperts topK : UInt64) : UInt8 :=
  if srmSurgeMtpTurnAdmissible
       (overRam != 0) (splitIndReady != 0) (mtpWarm != 0) (mtpKvSynced != 0)
       pressureLevel.toNat swapoutPps.toNat baseHot.toNat surgeLive.toNat
       baseCap.toNat surgeCap.toNat nExperts.toNat topK.toNat then 1 else 0

@[export kont_eq_srm_dynamic_mtp_slot_action]
def kontEqSrmDynamicMtpSlotAction
    (hasDraftFn overRam currentlyAttached roiAdmissible : UInt8)
    (pressureLevel swapoutPps : UInt64) : UInt64 :=
  UInt64.ofNat
    (srmDynamicMtpSlotAction
      (hasDraftFn != 0) (overRam != 0) (currentlyAttached != 0) (roiAdmissible != 0)
      pressureLevel.toNat swapoutPps.toNat)

@[export kont_eq_srm_surge_replace_admissible]
def kontEqSrmSurgeReplaceAdmissible
    (inTier1 inSurge victimPinned : UInt8)
    (pressureLevel swapoutPps replacedInLayer surgeCap candAffinity victimAffinity hystPct : UInt64) : UInt8 :=
  if srmSurgeReplaceAdmissible
       (inTier1 != 0) (inSurge != 0) (victimPinned != 0)
       pressureLevel.toNat swapoutPps.toNat replacedInLayer.toNat surgeCap.toNat
       candAffinity.toNat victimAffinity.toNat hystPct.toNat then 1 else 0

@[export kont_eq_srm_t2_to_surge_blit_admissible]
def kontEqSrmT2ToSurgeBlitAdmissible
    (slabClosed t2Inflight : UInt8)
    (surgeCap t2Slot stageCap t2Layer targetLayer t2Eid targetEid t2GpuEp completedEp : UInt64) : UInt8 :=
  if srmT2ToSurgeBlitAdmissible
       (slabClosed != 0) (t2Inflight != 0)
       surgeCap.toNat t2Slot.toNat stageCap.toNat t2Layer.toNat targetLayer.toNat
       t2Eid.toNat targetEid.toNat t2GpuEp.toNat completedEp.toNat then 1 else 0

@[export kont_eq_esd_dflash_load_admissible]
def kontEqEsdDflashLoadAdmissible
    (hasCkpt : UInt8)
    (totalRamMib availMib baseFloorMib dflashRamMib pressureLevel swapoutPps : UInt64) : UInt8 :=
  if esdDflashLoadAdmissible
       (hasCkpt != 0) totalRamMib.toNat availMib.toNat baseFloorMib.toNat
       dflashRamMib.toNat pressureLevel.toNat swapoutPps.toNat then 1 else 0

@[export kont_eq_esd_fused_surge_single_cb_admissible]
def kontEqEsdFusedSurgeSingleCbAdmissible
    (closed hasRecurrent t2Ready : UInt8)
    (batch maxBatch cooldown surgeLive effLive nExperts topK : UInt64) : UInt8 :=
  if esdFusedSurgeSingleCbAdmissible
       (closed != 0) (hasRecurrent != 0) (t2Ready != 0)
       batch.toNat maxBatch.toNat cooldown.toNat surgeLive.toNat effLive.toNat
       nExperts.toNat topK.toNat then 1 else 0

@[export kont_eq_esd_surge_dflash_fastpath_admissible]
def kontEqEsdSurgeDflashFastpathAdmissible
    (inramStrided t2Ready coalReady : UInt8)
    (pressureLevel swapoutPps surgeLive effLive nExperts topK : UInt64) : UInt8 :=
  if esdSurgeDflashFastpathAdmissible
       (inramStrided != 0) (t2Ready != 0) (coalReady != 0)
       pressureLevel.toNat swapoutPps.toNat surgeLive.toNat effLive.toNat
       nExperts.toNat topK.toNat then 1 else 0

@[export kont_eq_esd_surge_mtp_rollout_cap]
def kontEqEsdSurgeMtpRolloutCap
    (overRam splitIndReady : UInt8)
    (cfgRoll entRoll surgeLive effLive nExperts : UInt64) : UInt64 :=
  UInt64.ofNat
    (esdSurgeMtpRolloutCap
      (overRam != 0) (splitIndReady != 0)
      cfgRoll.toNat entRoll.toNat surgeLive.toNat effLive.toNat nExperts.toNat)

@[export kont_eq_esd_mtp_preserve_ewma]
def kontEqEsdMtpPreserveEwma
    (residencyImproved recalPending : UInt8)
    (pressureLevel swapoutPps : UInt64) : UInt8 :=
  if esdMtpPreserveEwma
       (residencyImproved != 0) (recalPending != 0)
       pressureLevel.toNat swapoutPps.toNat then 1 else 0

@[export kont_eq_esd_surge_working_set_slot_target]
def kontEqEsdSurgeWorkingSetSlotTarget
    (scap baseCap nExperts topK observedMaxC : UInt64) : UInt64 :=
  UInt64.ofNat
    (esdSurgeWorkingSetSlotTarget
      scap.toNat baseCap.toNat nExperts.toNat topK.toNat observedMaxC.toNat)

@[export kont_eq_swu_coalesced_spec_floor]
def kontEqSwuCoalescedSpecFloor
    (surge1cb : UInt8) (certRank resFloorQ16 batch : UInt64) : UInt64 :=
  UInt64.ofNat
    (swuCoalescedSpecFloorQ16 certRank.toNat resFloorQ16.toNat batch.toNat (surge1cb != 0))

@[export kont_eq_swu_spec_union_cap]
def kontEqSwuSpecUnionCap
    (surge1cb : UInt8)
    (flSpecQ16 batch topK effCap nExperts capPct : UInt64) : UInt64 :=
  UInt64.ofNat
    (swuSurgeSpecUnionCap
      (surge1cb != 0) flSpecQ16.toNat batch.toNat topK.toNat effCap.toNat nExperts.toNat capPct.toNat)

@[export kont_eq_swu_lmhead_tail_fuse]
def kontEqSwuLmheadTailFuse
    (surge1cb fullMode : UInt8) (batch cap nExperts consecClean : UInt64) : UInt8 :=
  if swuSurgeLmheadTailFuseAdmissible
       batch.toNat cap.toNat nExperts.toNat (surge1cb != 0) (fullMode != 0) consecClean.toNat
  then 1 else 0

@[export kont_eq_swu_concurrent_dag]
def kontEqSwuConcurrentDag
    (dagEnabled okTpl surge1cb : UInt8) (batch cap nExperts : UInt64) : UInt8 :=
  if swuSurgeConcurrentDagAdmissible
       (dagEnabled != 0) (okTpl != 0) batch.toNat cap.toNat nExperts.toNat (surge1cb != 0)
  then 1 else 0

@[export kont_eq_swu_midturn_t2_blit_action]
def kontEqSwuMidturnT2BlitAction
    (slabClosed isPrefill inTier1 inSurge t2Inflight : UInt8)
    (batch pressureLevel swapoutPps surgeCap surgeLive
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff vicAff hystPct : UInt64) : UInt64 :=
  UInt64.ofNat
    (swuMidturnT2BlitAction
      (slabClosed != 0) (isPrefill != 0) (inTier1 != 0) (inSurge != 0) (t2Inflight != 0)
      batch.toNat pressureLevel.toNat swapoutPps.toNat surgeCap.toNat surgeLive.toNat
      t2Slot.toNat stageCap.toNat t2GpuEp.toNat compEp.toNat
      waveBlits.toNat maxWaveBlits.toNat candAff.toNat vicAff.toNat hystPct.toNat)

@[export kont_eq_swu_working_set_surge_target]
def kontEqSwuWorkingSetSurgeTarget
    (hasSpecDrafter : UInt8) (scap baseCap nExperts topK observedMaxC : UInt64) : UInt64 :=
  UInt64.ofNat
    (swuWorkingSetSurgeTarget
      scap.toNat baseCap.toNat nExperts.toNat topK.toNat observedMaxC.toNat (hasSpecDrafter != 0))

@[export kont_eq_swu_partial_surge_cert_next]
def kontEqSwuPartialSurgeCertNext
    (asymRootExact partialSurge inProtectedSpan fresh : UInt8)
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (swuPartialSurgeCertNextPacked
      (asymRootExact != 0) (partialSurge != 0) (inProtectedSpan != 0) (fresh != 0)
      curGovRank.toNat callerFloorRank.toNat calmDwell.toNat hMbits.toNat marginMilli.toNat)

@[export kont_eq_eqd_dual_tier_partition]
def kontEqEqdDualTierPartition
    (q2Supported : UInt8)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : UInt64) : UInt64 :=
  UInt64.ofNat
    (eqdDualTierSurgePartitionPacked
      (q2Supported != 0)
      surgeExtraMib.toNat baseCap.toNat nLayers.toNat nExperts.toNat topK.toNat
      q4SliceKib.toNat q2SliceKib.toNat)

@[export kont_eq_eqd_tagged_addr_admissible]
def kontEqEqdTaggedAddrAdmissible
    (addrNonZero addrIsQ2 : UInt8) (floorQ16 : UInt64) : UInt8 :=
  if eqdTaggedAddrAdmissible (addrNonZero != 0) (addrIsQ2 != 0) floorQ16.toNat then 1 else 0

@[export kont_eq_eqd_midturn_dual_tier_blit]
def kontEqEqdMidturnDualTierBlit
    (slabClosed isPrefill inTier1 inQ4Surge inQ2Surge t2Inflight : UInt8)
    (certRank batch pressureLevel swapoutPps
     q4Cap q4Live q2Cap q2Live
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff q4VicAff q2VicAff hystPct : UInt64) : UInt64 :=
  UInt64.ofNat
    (eqdMidturnDualTierBlitAction
      (slabClosed != 0) (isPrefill != 0) (inTier1 != 0) (inQ4Surge != 0)
      (inQ2Surge != 0) (t2Inflight != 0)
      certRank.toNat batch.toNat pressureLevel.toNat swapoutPps.toNat
      q4Cap.toNat q4Live.toNat q2Cap.toNat q2Live.toNat
      t2Slot.toNat stageCap.toNat t2GpuEp.toNat compEp.toNat
      waveBlits.toNat maxWaveBlits.toNat candAff.toNat q4VicAff.toNat q2VicAff.toNat hystPct.toNat)

@[export kont_eq_eqd_retained_surge_resize]
def kontEqEqdRetainedSurgeResize
    (slabClosed activeSurge : UInt8)
    (pressureLevel swapoutPps curTotalCap wantTotalCap : UInt64) : UInt64 :=
  UInt64.ofNat
    (eqdRetainedSurgeResizeAction
      (slabClosed != 0) (activeSurge != 0)
      pressureLevel.toNat swapoutPps.toNat curTotalCap.toNat wantTotalCap.toNat)

@[export kont_eq_eqd_protected_span_cert_next]
def kontEqEqdProtectedSpanCertNext
    (asymRootExact partialSurge inProtectedSpan fresh : UInt8)
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (eqdProtectedSpanCertNextPacked
      (asymRootExact != 0) (partialSurge != 0) (inProtectedSpan != 0) (fresh != 0)
      curGovRank.toNat callerFloorRank.toNat calmDwell.toNat hMbits.toNat marginMilli.toNat)

@[export kont_eq_eqd_dual_tier_spec_union_cap]
def kontEqEqdDualTierSpecUnionCap
    (surge1cb : UInt8)
    (flSpecQ16 batch topK effCap q2Live nExperts capPct : UInt64) : UInt64 :=
  UInt64.ofNat
    (eqdDualTierSpecUnionCap
      (surge1cb != 0)
      flSpecQ16.toNat batch.toNat topK.toNat effCap.toNat q2Live.toNat nExperts.toNat capPct.toNat)

@[export kont_eq_eqd_surge_root_floor_q16]
def kontEqEqdSurgeRootFloorQ16
    (surge1cb : UInt8)
    (certRank resFloorQ16 batch effCap nExperts : UInt64) : UInt64 :=
  UInt64.ofNat
    (eqdSurgeCoalescedRootFloorQ16
      (surge1cb != 0)
      certRank.toNat resFloorQ16.toNat batch.toNat effCap.toNat nExperts.toNat)

@[export kont_eq_aqs_waterfill_partition_packed]
def kontEqAqsWaterfillPartitionPacked
    (q2Supported : UInt8)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed : UInt64) : UInt64 :=
  UInt64.ofNat
    (aqsWaterfillDualTierPartitionPacked
      (q2Supported != 0)
      surgeExtraMib.toNat baseCap.toNat nLayers.toNat nExperts.toNat
      topK.toNat q4SliceKib.toNat q2SliceKib.toNat wsNeed.toNat)

@[export kont_eq_aqs_t1_evict_q2_spill]
def kontEqAqsT1EvictQ2Spill
    (slabClosed isPrefill q2Supported oldValid inQ4Surge inQ2Surge : UInt8)
    (certRank pressureLevel swapoutPps q2Cap q2Live waveSpills maxWaveSpills oldAff q2VicAff hystPct : UInt64) : UInt64 :=
  UInt64.ofNat
    (aqsT1EvictQ2SpillAction
      (slabClosed != 0) (isPrefill != 0) (q2Supported != 0)
      certRank.toNat pressureLevel.toNat swapoutPps.toNat
      (oldValid != 0) (inQ4Surge != 0) (inQ2Surge != 0)
      q2Cap.toNat q2Live.toNat waveSpills.toNat maxWaveSpills.toNat
      oldAff.toNat q2VicAff.toNat hystPct.toNat)

@[export kont_eq_aqs_t1_promote_source]
def kontEqAqsT1PromoteSource (inT2 inQ4Surge : UInt8) : UInt64 :=
  UInt64.ofNat (aqsT1PromoteSource (inT2 != 0) (inQ4Surge != 0))

@[export kont_eq_aqs_pruner_entropy_feed]
def kontEqAqsPrunerEntropyFeed (hasLogitSensor prunerFresh : UInt8) : UInt64 :=
  if aqsPrunerEntropyFeedAdmissible (hasLogitSensor != 0) (prunerFresh != 0) then 1 else 0

@[export kont_eq_aqs_surge_dflash_transient_miss]
def kontEqAqsSurgeDflashTransientMiss
    (inramStrided surgeFastpath : UInt8)
    (pressureLevel swapoutPps sbmDelta healedDelta : UInt64) : UInt64 :=
  if aqsSurgeDflashTransientMissBurst
      (inramStrided != 0) (surgeFastpath != 0)
      pressureLevel.toNat swapoutPps.toNat sbmDelta.toNat healedDelta.toNat
  then 1 else 0

@[export kont_eq_aqs_q2_half2_magic_signed_off]
def kontEqAqsQ2Half2MagicSignedOff (c : UInt64) : UInt64 :=
  UInt64.ofNat ((aqsQ2Half2MagicDecodeSigned c.toNat + 3).toNat)

@[export kont_eq_aqs_split_gu_q2_slice_kib]
def kontEqAqsSplitGuQ2SliceKib (H ffE : UInt64) : UInt64 :=
  UInt64.ofNat (aqsSplitGuQ2SliceKib H.toNat ffE.toNat)

@[export kont_eq_aqs_split_ind_bit63_admissible]
def kontEqAqsSplitIndBit63Admissible
    (agNz auNz agQ2 auQ2 : UInt8) (floorQ16 : UInt64) : UInt64 :=
  if aqsSplitIndBit63Admissible
      (agNz != 0) (auNz != 0) (agQ2 != 0) (auQ2 != 0) floorQ16.toNat
  then 1 else 0

@[export kont_eq_rdq_tier_partition_packed]
def kontEqRdqTierPartitionPacked
    (q3Sup q2Sup : UInt8)
    (smib bcap nl ne tk q4k q3k q2k ws : UInt64) : UInt64 :=
  UInt64.ofNat
    (rdqRateDistortionTierPartitionPacked
      (q3Sup != 0) (q2Sup != 0)
      smib.toNat bcap.toNat nl.toNat ne.toNat tk.toNat
      q4k.toNat q3k.toNat q2k.toNat ws.toNat)

@[export kont_eq_rdq_q3_half2_magic_offset]
def kontEqRdqQ3Half2MagicOffset (c : UInt64) : UInt64 :=
  UInt64.ofNat (rdqQ3Half2MagicDecodeOffset c.toNat)

@[export kont_eq_rdq_q3_slice_kib]
def kontEqRdqQ3SliceKib (H ffE : UInt64) : UInt64 :=
  UInt64.ofNat (rdqQ3SliceKib H.toNat ffE.toNat)

@[export kont_eq_rdq_addr_tag_admissible]
def kontEqRdqAddrTagAdmissible
    (agNz auNz : UInt8) (tagG tagU floorQ16 : UInt64) : UInt64 :=
  if rdqAddrTagAdmissible (agNz != 0) (auNz != 0) tagG.toNat tagU.toNat floorQ16.toNat
  then 1 else 0

@[export kont_eq_rdq_single_read_mrow_loads]
def kontEqRdqSingleReadMrowLoads (cnt : UInt64) : UInt64 :=
  UInt64.ofNat (rdqSingleReadMrowWeightLoads cnt.toNat)

@[export kont_eq_rdq_calm_surge_gdn_snapshot]
def kontEqRdqCalmSurgeGdnSnapshot
    (inram surgeAct : UInt8) (bpTier osPrs osSwp : UInt64) : UInt64 :=
  if rdqCalmSurgeGdnSnapshotAdmissible
      bpTier.toNat (inram != 0) (surgeAct != 0) osPrs.toNat osSwp.toNat
  then 1 else 0

@[export kont_eq_rdq_recurrent_anchor_coherent]
def kontEqRdqRecurrentAnchorCoherent
    (liveOk hasRec ooppComp : UInt8) (liveLcp slotLen lastCleanPf curPos : UInt64) : UInt64 :=
  if rdqRecurrentAnchorKvCoherent
      (liveOk != 0) liveLcp.toNat slotLen.toNat
      (hasRec != 0) (ooppComp != 0) lastCleanPf.toNat curPos.toNat
  then 1 else 0

@[export kont_eq_rdq_retained_refresh_admissible]
def kontEqRdqRetainedRefreshAdmissible
    (obsEp lastEp osPrs osSwp : UInt64) : UInt64 :=
  if rdqRetainedRefreshAdmissible obsEp.toNat lastEp.toNat osPrs.toNat osSwp.toNat
  then 1 else 0

@[export kont_eq_rdq_layer_replace_budget]
def kontEqRdqLayerReplaceBudget (cap : UInt64) : UInt64 :=
  UInt64.ofNat (rdqLayerReplaceBudget cap.toNat)

@[export kont_eq_ttp_pyramid_budget_mib]
def kontEqTtpPyramidBudgetMib
    (q3Sup q2Sup : UInt8)
    (tram av bfl bsg bc nl ne q4k q2k prs swp : UInt64) : UInt64 :=
  UInt64.ofNat
    (ttpPyramidSurgeBudgetMib
      (q3Sup != 0) (q2Sup != 0)
      tram.toNat av.toNat bfl.toNat bsg.toNat bc.toNat nl.toNat ne.toNat
      q4k.toNat q2k.toNat prs.toNat swp.toNat)

@[export kont_eq_ttp_tri_tier_partition_packed]
def kontEqTtpTriTierPartitionPacked
    (q3Sup q2Sup : UInt8)
    (smib bcap nl ne tk q4k q3k q2k ws : UInt64) : UInt64 :=
  UInt64.ofNat
    (ttpTriTierPyramidPartitionPacked
      (q3Sup != 0) (q2Sup != 0)
      smib.toNat bcap.toNat nl.toNat ne.toNat tk.toNat
      q4k.toNat q3k.toNat q2k.toNat ws.toNat)

@[export kont_eq_ttp_row0_root_floor_q16]
def kontEqTtpRow0RootFloorQ16
    (sg : UInt8) (rk rf B ml ne : UInt64) : UInt64 :=
  UInt64.ofNat (ttpRow0RootFloorQ16 (sg != 0) rk.toNat rf.toNat B.toNat ml.toNat ne.toNat)

@[export kont_eq_ttp_mode_a_full_1cb]
def kontEqTtpModeAFull1cb
    (sg cr : UInt8) (cap ml ne B cc : UInt64) : UInt64 :=
  if ttpModeAFullSingleCbAdmissible cap.toNat ml.toNat ne.toNat (sg != 0) (cr != 0) B.toNat cc.toNat
  then 1 else 0

@[export kont_eq_ttp_spec_union_cap]
def kontEqTtpSpecUnionCap
    (sg : UInt8) (fls B tk ec ml cl ne cp : UInt64) : UInt64 :=
  UInt64.ofNat
    (ttpTriTierSpecUnionCap
      (sg != 0) fls.toNat B.toNat tk.toNat ec.toNat ml.toNat cl.toNat ne.toNat cp.toNat)

@[export kont_eq_ttp_q3q2_mma_admissible]
def kontEqTtpQ3Q2MmaAdmissible (B H ffe : UInt64) : UInt64 :=
  if ttpQ3Q2KmajorMmaAdmissible B.toNat H.toNat ffe.toNat then 1 else 0

@[export kont_eq_ttp_q3q2_mma_reads]
def kontEqTtpQ3Q2MmaReads (cnt : UInt64) : UInt64 :=
  UInt64.ofNat (ttpQ3Q2MmaWeightReadsPerExpert cnt.toNat)

@[export kont_eq_ttp_http_dflash_attach]
def kontEqTtpHttpDflashAttach
    (act pdf kd esd : UInt8) (prs swp : UInt64) : UInt64 :=
  if ttpLiveHttpDflashAttachAdmissible
      (act != 0) (pdf != 0) (kd != 0) (esd != 0) prs.toNat swp.toNat
  then 1 else 0

@[export kont_eq_ttp_lumi_shortlist_prewarm]
def kontEqTtpLumiShortlistPrewarm
    (ir sc yld slv : UInt8) (kfr vsz prs swp : UInt64) : UInt64 :=
  if ttpLumiShortlistPrewarmAdmissible
      (ir != 0) (sc != 0) (yld != 0) (slv != 0) kfr.toNat vsz.toNat prs.toNat swp.toNat
  then 1 else 0


end BeyondTransformerEdvm.DomainEquivalenceOracle
