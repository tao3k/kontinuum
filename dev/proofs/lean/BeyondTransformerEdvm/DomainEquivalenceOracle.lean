import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.MconeSessionCoherentNeuralResyncSoundness
import BeyondTransformerEdvm.MconeNeuralSpineHorizonAndAsyncPrefetchSoundness
import BeyondTransformerEdvm.MconeConcurrentRecurrenceAndNeuralForkSoundness
import BeyondTransformerEdvm.MconeStreamingCalibratorAndZeroAllocTreeSoundness
import BeyondTransformerEdvm.UnifiedSpeculativeSpacetimeAndCoexistentElasticMoeLaw
import BeyondTransformerEdvm.QuaternaryGpuManifoldAndL0MorphismLaw
import BeyondTransformerEdvm.Bucket3GpuFailoverAndHeterogeneousFederationLaw
import BeyondTransformerEdvm.CrossVocabTargetedMarginAndFederatedL0Law
import BeyondTransformerEdvm.BidirectionalFederationAndFailoverCadenceLaw
import BeyondTransformerEdvm.ColdExpertTrimAndDaemonFederationLaw
import BeyondTransformerEdvm.AsyncColdTrimAndGatewayFederationLaw
import BeyondTransformerEdvm.WorkerTier1TrimAndCadenceLaw
import BeyondTransformerEdvm.LumiBoundedRssAndNocacheSlabLaw
import BeyondTransformerEdvm.OntologyIntentElasticHotloadLaw
import BeyondTransformerEdvm.SplitSurgeAndSessionOntologyLaw
import BeyondTransformerEdvm.SurgeRefreshAndMtpWaveLaw
import BeyondTransformerEdvm.ElasticSurgeDflashAndMtpWidthLaw
import BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw
import BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw
import BeyondTransformerEdvm.AdaptiveWaterfillQ2SpilloverLaw
import BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
import BeyondTransformerEdvm.TriTierZeroMissPyramidAndMmaSurgeLaw
import BeyondTransformerEdvm.ZeroPingPongCalibratedPrunerAndResidentDflashLaw
import BeyondTransformerEdvm.AcceptancePreservingUnionCapAndSunkCostSpecLaw
import BeyondTransformerEdvm.PyramidConservingSwapAndUnbiasedTau16Law
import BeyondTransformerEdvm.EntropyBackoffSanctityAndPrunerCoherenceLaw
import BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw
import BeyondTransformerEdvm.SingleStreamSuperwaveRooflineLaw
import BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw
import BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

In-Process Zero-JSON C-ABI Differential Equivalence Oracle
(`dev/proofs/lean/BeyondTransformerEdvm/DomainEquivalenceOracle.lean`).

Exports unboxed scalar `@[export kont_eq_*]` C-ABI entrypoints directly from
the mechanized `BeyondTransformerEdvm.*` theorem definitions so compiled Gerbil
Scheme (`dev/verify-lean-scheme-equivalence.ss`) can cross-check live production
Scheme classifiers/allocators against the exact Lean 4 specification at native
C call speed (`~15 ns/call`, `0` JSON serialization, `0` manual copy-paste).
-/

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

/-- Canonical 2-bit C-ABI encoding of `ResyncAction`:
    `0 = noop`, `1 = syncPrefill`, `2 = rollbackPrefix`, `3 = purgeReset`. -/
def encodeResyncAction : ResyncAction -> UInt64
  | .noop => 0
  | .syncPrefill => 1
  | .rollbackPrefix => 2
  | .purgeReset => 3

@[export kont_eq_resync_action]
def kontEqResyncAction
    (sameOwner extSynced contig : UInt8)
    (dfBase dfAbs targetPos : UInt64) : UInt64 :=
  encodeResyncAction
    (classifyResyncAction
      (sameOwner != 0) (extSynced != 0) (contig != 0)
      dfBase.toNat dfAbs.toNat targetPos.toNat)

@[export kont_eq_adaptive_root_width]
def kontEqAdaptiveRootWidth
    (desiredRoots minRoots slotCap primaryDepth marginBps compressMarginBps nForks : UInt64)
    (enabled : UInt8) : UInt64 :=
  let effMin := Nat.max 2 minRoots.toNat
  UInt64.ofNat
    (adaptiveRootWidth
      desiredRoots.toNat effMin slotCap.toNat primaryDepth.toNat
      marginBps.toNat compressMarginBps.toNat nForks.toNat (enabled != 0))

@[export kont_eq_neural_horizon_depth]
def kontEqNeuralHorizonDepth
    (isRecurrent : UInt8)
    (p1Bps marginBps ewmaBps proposedLen : UInt64) : UInt64 :=
  UInt64.ofNat
    (neuralHorizonDepth
      (isRecurrent != 0)
      p1Bps.toNat marginBps.toNat ewmaBps.toNat proposedLen.toNat)

@[export kont_eq_adaptive_scratch_width]
def kontEqAdaptiveScratchWidth
    (curWidth nAcc platCap nGdn rowBytes byteBudget : UInt64) : UInt64 :=
  UInt64.ofNat
    (adaptiveScratchWidth
      curWidth.toNat nAcc.toNat platCap.toNat
      nGdn.toNat rowBytes.toNat byteBudget.toNat)

@[export kont_eq_ewma_update_bps]
def kontEqEwmaUpdateBps (curBps obsBps alphaBps : UInt64) : UInt64 :=
  let c := Nat.min 10000 curBps.toNat
  let o := Nat.min 10000 obsBps.toNat
  let a := Nat.max 1000 (Nat.min 8000 alphaBps.toNat)
  UInt64.ofNat (ewmaUpdateBps c o a)

@[export kont_eq_calibrator_regime]
def kontEqCalibratorRegime (ewmaBps lowThreshBps highThreshBps : UInt64) : UInt64 :=
  let lo := Nat.min 9999 lowThreshBps.toNat
  let hi := Nat.max (lo + 1) (Nat.min 10000 highThreshBps.toNat)
  UInt64.ofNat (calibratorRegime ewmaBps.toNat lo hi)

@[export kont_eq_sc3_union_cap]
def kontEqSc3UnionCap
    (isOverRam : UInt8) (B K E entropyMbits : UInt64) : UInt64 :=
  UInt64.ofNat
    (sc3SpeculativeUnionCap (isOverRam != 0) B.toNat K.toNat E.toNat entropyMbits.toNat)

@[export kont_eq_quotient_prefix_accept]
def kontEqQuotientPrefixAccept
    (exactOnly : UInt8)
    (dt wt dc wc cu bh dl wl eps : UInt64) : UInt64 :=
  if quotientPrefixAccept (exactOnly != 0)
       dt.toNat wt.toNat dc.toNat wc.toNat cu.toNat bh.toNat dl.toNat wl.toNat eps.toNat
  then 1 else 0

@[export kont_eq_coexistent_budget_and_quantum]
def kontEqCoexistentBudgetAndQuantum
    (totalRamMib availMib modelQ4Mib nLayers fullWaveMs quantumMs swapoutsPerS pressureLevel : UInt64) : UInt64 :=
  UInt64.ofNat
    (coexistentBudgetAndQuantumPack
      totalRamMib.toNat availMib.toNat modelQ4Mib.toNat nLayers.toNat
      fullWaveMs.toNat quantumMs.toNat swapoutsPerS.toNat pressureLevel.toNat)

@[export kont_eq_latent_bellman_verdict]
def kontEqLatentBellmanVerdict
    (trainedAdapter : UInt8)
    (rc ra md d1 d2 d3 eps si ms lh ch tc sc ca mg bw : UInt64) : UInt64 :=
  UInt64.ofNat
    (latentBellmanVerdict
      (trainedAdapter != 0)
      rc.toNat ra.toNat md.toNat d1.toNat d2.toNat d3.toNat eps.toNat
      si.toNat ms.toNat lh.toNat ch.toNat tc.toNat sc.toNat ca.toNat mg.toNat bw.toNat)

@[export kont_eq_sgpt_fault_dispatch_mode]
def kontEqSgptFaultDispatchMode (gramRes vMax deltaTol : UInt64) : UInt64 :=
  UInt64.ofNat (sgptFaultDispatchMode gramRes.toNat vMax.toNat deltaTol.toNat)

@[export kont_eq_cot_turn_compaction_plan]
def kontEqCotTurnCompactionPlan
    (hasThinkSpan slotValid : UInt8)
    (thinkStart unifiedFloor bodyLen : UInt64) : UInt64 :=
  UInt64.ofNat
    (cotTurnCompactionPlan
      (hasThinkSpan != 0) (slotValid != 0)
      thinkStart.toNat unifiedFloor.toNat bodyLen.toNat)

@[export kont_eq_plasticity_quiescent_commit_gate]
def kontEqPlasticityQuiescentCommitGate
    (quiescent ascentOk baseUntouched : UInt8)
    (riskMnats tauCertMnats deltaNormSq trustRadiusSq closePendingMask fullOblMask : UInt64) : UInt64 :=
  if plasticityQuiescentCommitGate
       (quiescent != 0) (ascentOk != 0) (baseUntouched != 0)
       riskMnats.toNat tauCertMnats.toNat deltaNormSq.toNat trustRadiusSq.toNat
       closePendingMask.toNat fullOblMask.toNat
  then 1 else 0

@[export kont_eq_l0_morphism_admissible]
def kontEqL0MorphismAdmissible
    (detReq noStopOrBan notContam : UInt8)
    (entryDred liveDred entryPlast livePlast residual riskMnats tauCertMnats : UInt64) : UInt64 :=
  if l0MorphismAdmissible
       (detReq != 0) (noStopOrBan != 0) (notContam != 0)
       entryDred.toNat liveDred.toNat entryPlast.toNat livePlast.toNat
       residual.toNat riskMnats.toNat tauCertMnats.toNat
  then 1 else 0

@[export kont_eq_bucket3_split_merkle_slab_admitted]
def kontEqBucket3SplitMerkleSlabAdmitted
    (weightOk layoutOk fnvOk spineOk : UInt8)
    (activeSlot stagedSlot slabIdx totalSlabs payloadBytes riskMnats tauCertMnats : UInt64) : UInt64 :=
  if bucket3SplitMerkleSlabAdmitted
       (weightOk != 0) (layoutOk != 0) (fnvOk != 0) (spineOk != 0)
       activeSlot.toNat stagedSlot.toNat slabIdx.toNat totalSlabs.toNat
       payloadBytes.toNat riskMnats.toNat tauCertMnats.toNat
  then 1 else 0

@[export kont_eq_bucket3_pingpong_takeover_select]
def kontEqBucket3PingpongTakeoverSelect
    (slot0Ok slot1Ok : UInt8) (gen0 gen1 : UInt64) : UInt64 :=
  UInt64.ofNat
    (bucket3PingPongTakeoverSelect (slot0Ok != 0) (slot1Ok != 0) gen0.toNat gen1.toNat)

@[export kont_eq_bucket3_failover_replay_plan]
def kontEqBucket3FailoverReplayPlan
    (cutComplete weightOk layoutOk : UInt8)
    (cutPos targetPos snapDred tombDred tailCap : UInt64) : UInt64 :=
  UInt64.ofNat
    (bucket3FailoverReplayPlan
      (cutComplete != 0) (weightOk != 0) (layoutOk != 0)
      cutPos.toNat targetPos.toNat snapDred.toNat tombDred.toNat tailCap.toNat)

@[export kont_eq_bucket1_heterogeneous_cartridge_verdict]
def kontEqBucket1HeterogeneousCartridgeVerdict
    (isUniversal macOk sameVocab sameWeightLayout hasTier0Ascent ascentVerified : UInt8)
    (encodingKind payloadBytes claimedRisk tauCert biasedRecvMargin epsHwMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (bucket1HeterogeneousCartridgeVerdict
      (isUniversal != 0) encodingKind.toNat payloadBytes.toNat (macOk != 0)
      claimedRisk.toNat tauCert.toNat (sameVocab != 0) (sameWeightLayout != 0)
      (hasTier0Ascent != 0) (ascentVerified != 0) biasedRecvMargin.toNat epsHwMilli.toNat)

@[export kont_eq_targeted_margin_mode]
def kontEqTargetedMarginMode
    (targetTok top1Tok vocabSize blockWidth : UInt64) : UInt64 :=
  UInt64.ofNat
    (targetedMarginProbeMode
      targetTok.toNat top1Tok.toNat vocabSize.toNat blockWidth.toNat)

@[export kont_eq_cross_vocab_seq_step]
def kontEqCrossVocabSeqStep
    (hasPrev : UInt8)
    (prevBiasedMin curBiasedMargin epsHwMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (crossVocabSeqMarginStep
      (hasPrev != 0) prevBiasedMin.toNat curBiasedMargin.toNat epsHwMilli.toNat)

@[export kont_eq_cross_vocab_seq_verdict]
def kontEqCrossVocabSeqVerdict
    (tokenCount maxTokensCap biasedMinMargin epsHwMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (crossVocabSeqMarginVerdict
      tokenCount.toNat maxTokensCap.toNat biasedMinMargin.toNat epsHwMilli.toNat)

@[export kont_eq_federated_l0_promotion_admitted]
def kontEqFederatedL0PromotionAdmitted
    (promptNonEmpty lemmaNonEmpty : UInt8)
    (verdictCode claimedRisk tauCert cartDred liveDred cartPlast livePlast : UInt64) : UInt64 :=
  if federatedL0PromotionAdmitted
       verdictCode.toNat (promptNonEmpty != 0) (lemmaNonEmpty != 0)
       claimedRisk.toNat tauCert.toNat
       cartDred.toNat liveDred.toNat cartPlast.toNat livePlast.toNat
  then 1 else 0

@[export kont_eq_template_prefix_align_action]
def kontEqTemplatePrefixAlignAction
    (top1MatchesLemma0 top1IsPureWhitespace : UInt8)
    (prefixConsumed maxPrefixCap curBiasedMargin epsHwMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (templatePrefixAlignAction
      prefixConsumed.toNat maxPrefixCap.toNat
      (top1MatchesLemma0 != 0) (top1IsPureWhitespace != 0)
      curBiasedMargin.toNat epsHwMilli.toNat)

@[export kont_eq_bucket3_cutset_cadence_action]
def kontEqBucket3CutsetCadenceAction
    (tokensSinceCut cutInterval tailLimit dirtyBytes maxSlabPayload : UInt64) : UInt64 :=
  UInt64.ofNat
    (bucket3CutsetCadenceAction
      tokensSinceCut.toNat cutInterval.toNat tailLimit.toNat
      dirtyBytes.toNat maxSlabPayload.toNat)

@[export kont_eq_bucket3_lease_retry_action]
def kontEqBucket3LeaseRetryAction
    (transientContention staticImpossible : UInt8)
    (attempt maxAttempts baseBackoffMs capBackoffMs : UInt64) : UInt64 :=
  UInt64.ofNat
    (bucket3TakeoverLeaseRetryAction
      attempt.toNat maxAttempts.toNat
      (transientContention != 0) (staticImpossible != 0)
      baseBackoffMs.toNat capBackoffMs.toNat)

@[export kont_eq_live_federation_boot_admitted]
def kontEqLiveFederationBootAdmitted
    (hasShmPath : UInt8)
    (cutInterval tailLimit epsHwMilli leaseMaxRetries : UInt64) : UInt64 :=
  UInt64.ofNat
    (liveFederationBootAdmitted
      (hasShmPath != 0) cutInterval.toNat tailLimit.toNat
      epsHwMilli.toNat leaseMaxRetries.toNat)

@[export kont_eq_cold_expert_trim_action]
def kontEqColdExpertTrimAction
    (isMoeReceiver activeDecodeWave : UInt8)
    (harvestVerifiesDone trimCadence rssMib rssSoftCapMib vmPressureLevel : UInt64) : UInt64 :=
  UInt64.ofNat
    (coldExpertTrimAction
      (isMoeReceiver != 0) (activeDecodeWave != 0)
      harvestVerifiesDone.toNat trimCadence.toNat
      rssMib.toNat rssSoftCapMib.toNat vmPressureLevel.toNat)

@[export kont_eq_daemon_tier1_verify_admission]
def kontEqDaemonTier1VerifyAdmission
    (shuttingDown tier1ProbeEnabled : UInt8)
    (vmPressureLevel activeReqs maxBgActiveReqs inflightGpuSlots : UInt64) : UInt64 :=
  UInt64.ofNat
    (daemonTier1VerifyAdmission
      (shuttingDown != 0) (tier1ProbeEnabled != 0)
      vmPressureLevel.toNat activeReqs.toNat maxBgActiveReqs.toNat inflightGpuSlots.toNat)

@[export kont_eq_bucket3_cadence_telemetry_healthy]
def kontEqBucket3CadenceTelemetryHealthy
    (cutInterval tailLimit tokensSinceCut maxTailObserved : UInt64) : UInt64 :=
  if bucket3CadenceTelemetryHealthy
       cutInterval.toNat tailLimit.toNat tokensSinceCut.toNat maxTailObserved.toNat
  then 1 else 0

@[export kont_eq_contention_backoff_total_budget_ms]
def kontEqContentionBackoffTotalBudgetMs
    (maxAttempts baseMs capMs : UInt64) : UInt64 :=
  UInt64.ofNat
    (contentionBackoffTotalBudgetMs maxAttempts.toNat baseMs.toNat capMs.toNat)

@[export kont_eq_cold_expert_trim_dispatch_mode]
def kontEqColdExpertTrimDispatchMode
    (hasAsyncActor : UInt8)
    (baseAction vmPressureLevel rssMib rssSoftCapMib : UInt64) : UInt64 :=
  UInt64.ofNat
    (coldExpertTrimDispatchMode
      baseAction.toNat (hasAsyncActor != 0)
      vmPressureLevel.toNat rssMib.toNat rssSoftCapMib.toNat)

@[export kont_eq_cold_expert_stride_selected_count]
def kontEqColdExpertStrideSelectedCount
    (isUrgent : UInt8)
    (totalSpans strideK epochIdx : UInt64) : UInt64 :=
  UInt64.ofNat
    (coldExpertStrideSelectedCount
      totalSpans.toNat strideK.toNat epochIdx.toNat (isUrgent != 0))

@[export kont_eq_delimited_gateway_pre_gpu_route]
def kontEqDelimitedGatewayPreGpuRoute
    (optOut hasTools isWaterfill hasDefeaters detReq noStopBan l0MorphismHit eccL0Hit : UInt8) : UInt64 :=
  UInt64.ofNat
    (delimitedGatewayPreGpuRoute
      (optOut != 0) (hasTools != 0) (isWaterfill != 0) (hasDefeaters != 0)
      (detReq != 0) (noStopBan != 0) (l0MorphismHit != 0) (eccL0Hit != 0))

@[export kont_eq_dag_desc_digest_match_admitted]
def kontEqDagDescDigestMatchAdmitted
    (req0 : UInt8)
    (loweredDigest computedDigest flags knownMask require0ulpBit fastOnlyMask : UInt64) : UInt64 :=
  if dagDescDigestMatchAdmitted
       loweredDigest.toNat computedDigest.toNat flags.toNat
       knownMask.toNat require0ulpBit.toNat fastOnlyMask.toNat (req0 != 0)
  then 1 else 0

@[export kont_eq_worker_tier1_probe_admission]
def kontEqWorkerTier1ProbeAdmission
    (shuttingDown slotLoaded progReady : UInt8)
    (activeTurns vmPressure promptBytes lemmaBytes maxPromptBytes maxLemmaBytes : UInt64) : UInt64 :=
  UInt64.ofNat
    (workerTier1ProbeAdmission
      (shuttingDown != 0) (slotLoaded != 0) (progReady != 0)
      activeTurns.toNat vmPressure.toNat promptBytes.toNat lemmaBytes.toNat
      maxPromptBytes.toNat maxLemmaBytes.toNat)

@[export kont_eq_worker_trim_snapshot_accept]
def kontEqWorkerTrimSnapshotAccept
    (prevTrims prevBytesMib prevSpans
     candTrims candAsync candSync candUrgent candBytesMib candSpans : UInt64) : UInt64 :=
  if workerTrimSnapshotAccept
       prevTrims.toNat prevBytesMib.toNat prevSpans.toNat
       candTrims.toNat candAsync.toNat candSync.toNat candUrgent.toNat
       candBytesMib.toNat candSpans.toNat
  then 1 else 0

@[export kont_eq_gateway_bucket3_cadence_step]
def kontEqGatewayBucket3CadenceStep
    (tokensBefore cutInterval tailLimit emittedTokens : UInt64) : UInt64 :=
  UInt64.ofNat
    (gatewayBucket3CadenceStep
      tokensBefore.toNat cutInterval.toNat tailLimit.toNat emittedTokens.toNat)

@[export kont_eq_lumi_bounded_rss_plan_pack]
def kontEqLumiBoundedRssPlanPack
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : UInt64) : UInt64 :=
  UInt64.ofNat
    (lumiBoundedRssPlanPack
      totalRamMib.toNat availMib.toNat budgetCapMib.toNat denseMib.toNat kvBaseMib.toNat
      nLayers.toNat nExperts.toNat topK.toNat sliceKib.toNat
      pressureLevel.toNat swapoutPps.toNat)

@[export kont_eq_lumi_slab_replace_action]
def kontEqLumiSlabReplaceAction
    (slotPinned isPrefill victimDecodeTouched : UInt8)
    (slotGpuEpoch completedEpoch victimUtility candUtility hysteresis : UInt64) : UInt64 :=
  UInt64.ofNat
    (lumiSlabReplaceAction
      (slotPinned != 0) (isPrefill != 0) (victimDecodeTouched != 0)
      slotGpuEpoch.toNat completedEpoch.toNat victimUtility.toNat
      candUtility.toNat hysteresis.toNat)

@[export kont_eq_lumi_shannon_expert_utility]
def kontEqLumiShannonExpertUtility
    (baseCoreMember reasoningPhaseMatch : UInt8)
    (routingMassQ16 distinctWaveHits entropyMbits : UInt64) : UInt64 :=
  UInt64.ofNat
    (lumiShannonExpertUtility
      (baseCoreMember != 0) (reasoningPhaseMatch != 0)
      routingMassQ16.toNat distinctWaveHits.toNat entropyMbits.toNat)

@[export kont_eq_host_os_probe_cache_action]
def kontEqHostOsProbeCacheAction
    (hasSnapshot refreshInflight : UInt8)
    (ageMs ttlMs staleHardMs : UInt64) : UInt64 :=
  UInt64.ofNat
    (hostOsProbeCacheAction
      (hasSnapshot != 0) (refreshInflight != 0)
      ageMs.toNat ttlMs.toNat staleHardMs.toNat)

@[export kont_eq_oeh_adaptive_envelope_pack]
def kontEqOehAdaptiveEnvelopePack
    (totalRamMib availMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib
     pressureLevel swapoutPps intentDemandBps : UInt64) : UInt64 :=
  UInt64.ofNat
    (oehAdaptiveEnvelopePack
      totalRamMib.toNat availMib.toNat denseMib.toNat kvBaseMib.toNat
      nLayers.toNat nExperts.toNat topK.toNat sliceKib.toNat
      pressureLevel.toNat swapoutPps.toNat intentDemandBps.toNat)

@[export kont_eq_oeh_ontology_residency_action]
def kontEqOehOntologyResidencyAction
    (isBaseCore dredDefeated clauseClosed : UInt8)
    (rolePlane gqlHop inflightPins affinityQ16 minPreloadQ16 : UInt64) : UInt64 :=
  UInt64.ofNat
    (oehOntologyResidencyAction
      (isBaseCore != 0) rolePlane.toNat gqlHop.toNat
      (dredDefeated != 0) (clauseClosed != 0)
      inflightPins.toNat affinityQ16.toNat minPreloadQ16.toNat)

@[export kont_eq_oeh_continuous_hotreload_decision]
def kontEqOehContinuousHotReloadDecision
    (slotPinned isPrefill victimDecodeTouched isOntologyPredicted inTier2Ring : UInt8)
    (slotIdx baseCoreCap slotGpuEpoch completedEpoch candHits victimFreq hyst : UInt64) : UInt64 :=
  UInt64.ofNat
    (oehContinuousHotReloadDecision
      (slotPinned != 0) (isPrefill != 0) (victimDecodeTouched != 0)
      (isOntologyPredicted != 0) (inTier2Ring != 0)
      slotIdx.toNat baseCoreCap.toNat slotGpuEpoch.toNat completedEpoch.toNat
      candHits.toNat victimFreq.toNat hyst.toNat)

@[export kont_eq_oeh_overlap_amortization_pack]
def kontEqOehOverlapAmortizationPack
    (ringHit : UInt8)
    (tGpuUs tAsyncIoUs batchWidth uniqueColdExperts sliceKib : UInt64) : UInt64 :=
  UInt64.ofNat
    (oehOverlapAmortizationPack
      tGpuUs.toNat tAsyncIoUs.toNat batchWidth.toNat
      uniqueColdExperts.toNat sliceKib.toNat (ringHit != 0))

@[export kont_eq_sso_split_surge_admissible]
def kontEqSsoSplitSurgeAdmissible
    (closed splitIndReady t2Ready indGateReady compactPlanReady hasSaveRes : UInt8)
    (hasRecurrent gatedRecReady gatedBatchRecReady : UInt8)
    (batch maxIndB gdnRo cooldownLeft surgeLive effLive nExperts topK : UInt64) : UInt64 :=
  if splitSurgeSingleCbAdmissible
       (closed != 0) (splitIndReady != 0) (t2Ready != 0)
       (indGateReady != 0) (compactPlanReady != 0) (hasSaveRes != 0)
       (hasRecurrent != 0) (gatedRecReady != 0) (gatedBatchRecReady != 0)
       batch.toNat maxIndB.toNat gdnRo.toNat cooldownLeft.toNat
       surgeLive.toNat effLive.toNat nExperts.toNat topK.toNat
  then 1 else 0

@[export kont_eq_sso_lumi_defer_evict]
def kontEqSsoLumiDeferEvict
    (hasLumiSlab splitT2Direct isPrefill : UInt8) : UInt64 :=
  if lumiMidDecodeDeferEvict (hasLumiSlab != 0) (splitT2Direct != 0) (isPrefill != 0)
  then 1 else 0

@[export kont_eq_sso_session_lease_pack]
def kontEqSsoSessionLeasePack
    (sameConcept surgeActive hasLearnedAffinity : UInt8)
    (eventKind availRamMib totalRamMib pressureLevel swapoutPps idleSec : UInt64) : UInt64 :=
  UInt64.ofNat
    (sessionLeasePack
      eventKind.toNat (sameConcept != 0)
      availRamMib.toNat totalRamMib.toNat pressureLevel.toNat swapoutPps.toNat idleSec.toNat
      (surgeActive != 0) (hasLearnedAffinity != 0))

@[export kont_eq_sso_wave_union_kib_per_tok]
def kontEqSsoWaveUnionKibPerTok
    (allResident : UInt8)
    (batchWidth uniqueColdExperts sliceKib : UInt64) : UInt64 :=
  UInt64.ofNat
    (waveUnionAmortizedColdKibPerTok
      batchWidth.toNat uniqueColdExperts.toNat sliceKib.toNat (allResident != 0))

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


-- Uniform C-ABI Law-ID Resolver & Array-Backed Evaluator
-- Enables Kontinuum's single `c-kont-pk-eval-oracle-law` FFI primitive in
-- `csrc/ffi-proof-kernel.ss` + `std/contracts/formal-proof-kernel-capability.ss`
-- + `std/testing/lean-equivalence-oracle.ss` to invoke any verified domain law
-- with zero per-law C boilerplate and zero heap allocation.

private def oracleArgU64 (args : @& ByteArray) (idx : Nat) : UInt64 :=
  let o := idx * 8
  if o + 8 ≤ args.size then
    (args.get! o).toUInt64 |||
    ((args.get! (o + 1)).toUInt64 <<< 8) |||
    ((args.get! (o + 2)).toUInt64 <<< 16) |||
    ((args.get! (o + 3)).toUInt64 <<< 24) |||
    ((args.get! (o + 4)).toUInt64 <<< 32) |||
    ((args.get! (o + 5)).toUInt64 <<< 40) |||
    ((args.get! (o + 6)).toUInt64 <<< 48) |||
    ((args.get! (o + 7)).toUInt64 <<< 56)
  else 0

private def oracleArgU8 (args : @& ByteArray) (idx : Nat) : UInt8 :=
  if oracleArgU64 args idx != 0 then 1 else 0

@[export kont_eq_law_count]
def kontEqLawCount : UInt32 := 154

@[export kont_eq_resolve_law_id]
def kontEqResolveLawId (name : String) : UInt32 :=
  match name with
  | "kont_eq_resync_action" => 1
  | "kont_eq_adaptive_root_width" => 2
  | "kont_eq_neural_horizon_depth" => 3
  | "kont_eq_adaptive_scratch_width" => 4
  | "kont_eq_ewma_update_bps" => 5
  | "kont_eq_calibrator_regime" => 6
  | "kont_eq_sc3_union_cap" => 7
  | "kont_eq_quotient_prefix_accept" => 8
  | "kont_eq_coexistent_budget_and_quantum" => 9
  | "kont_eq_latent_bellman_verdict" => 10
  | "kont_eq_sgpt_fault_dispatch_mode" => 11
  | "kont_eq_cot_turn_compaction_plan" => 12
  | "kont_eq_plasticity_quiescent_commit_gate" => 13
  | "kont_eq_l0_morphism_admissible" => 14
  | "kont_eq_bucket3_split_merkle_slab_admitted" => 15
  | "kont_eq_bucket3_pingpong_takeover_select" => 16
  | "kont_eq_bucket3_failover_replay_plan" => 17
  | "kont_eq_bucket1_heterogeneous_cartridge_verdict" => 18
  | "kont_eq_targeted_margin_mode" => 19
  | "kont_eq_cross_vocab_seq_step" => 20
  | "kont_eq_cross_vocab_seq_verdict" => 21
  | "kont_eq_federated_l0_promotion_admitted" => 22
  | "kont_eq_template_prefix_align_action" => 23
  | "kont_eq_bucket3_cutset_cadence_action" => 24
  | "kont_eq_bucket3_lease_retry_action" => 25
  | "kont_eq_live_federation_boot_admitted" => 26
  | "kont_eq_cold_expert_trim_action" => 27
  | "kont_eq_daemon_tier1_verify_admission" => 28
  | "kont_eq_bucket3_cadence_telemetry_healthy" => 29
  | "kont_eq_contention_backoff_total_budget_ms" => 30
  | "kont_eq_cold_expert_trim_dispatch_mode" => 31
  | "kont_eq_cold_expert_stride_selected_count" => 32
  | "kont_eq_delimited_gateway_pre_gpu_route" => 33
  | "kont_eq_dag_desc_digest_match_admitted" => 34
  | "kont_eq_worker_tier1_probe_admission" => 35
  | "kont_eq_worker_trim_snapshot_accept" => 36
  | "kont_eq_gateway_bucket3_cadence_step" => 37
  | "kont_eq_lumi_bounded_rss_plan_pack" => 38
  | "kont_eq_lumi_slab_replace_action" => 39
  | "kont_eq_lumi_shannon_expert_utility" => 40
  | "kont_eq_host_os_probe_cache_action" => 41
  | "kont_eq_oeh_adaptive_envelope_pack" => 42
  | "kont_eq_oeh_ontology_residency_action" => 43
  | "kont_eq_oeh_continuous_hotreload_decision" => 44
  | "kont_eq_oeh_overlap_amortization_pack" => 45
  | "kont_eq_sso_split_surge_admissible" => 46
  | "kont_eq_sso_lumi_defer_evict" => 47
  | "kont_eq_sso_session_lease_pack" => 48
  | "kont_eq_sso_wave_union_kib_per_tok" => 49
  | "kont_eq_srm_surge_mtp_turn_admissible" => 50
  | "kont_eq_srm_dynamic_mtp_slot_action" => 51
  | "kont_eq_srm_surge_replace_admissible" => 52
  | "kont_eq_srm_t2_to_surge_blit_admissible" => 53
  | "kont_eq_esd_dflash_load_admissible" => 54
  | "kont_eq_esd_fused_surge_single_cb_admissible" => 55
  | "kont_eq_esd_surge_dflash_fastpath_admissible" => 56
  | "kont_eq_esd_surge_mtp_rollout_cap" => 57
  | "kont_eq_esd_mtp_preserve_ewma" => 58
  | "kont_eq_esd_surge_working_set_slot_target" => 59
  | "kont_eq_swu_coalesced_spec_floor" => 60
  | "kont_eq_swu_spec_union_cap" => 61
  | "kont_eq_swu_lmhead_tail_fuse" => 62
  | "kont_eq_swu_concurrent_dag" => 63
  | "kont_eq_swu_midturn_t2_blit_action" => 64
  | "kont_eq_swu_working_set_surge_target" => 65
  | "kont_eq_swu_partial_surge_cert_next" => 66
  | "kont_eq_eqd_dual_tier_partition" => 67
  | "kont_eq_eqd_tagged_addr_admissible" => 68
  | "kont_eq_eqd_midturn_dual_tier_blit" => 69
  | "kont_eq_eqd_retained_surge_resize" => 70
  | "kont_eq_eqd_protected_span_cert_next" => 71
  | "kont_eq_eqd_dual_tier_spec_union_cap" => 72
  | "kont_eq_eqd_surge_root_floor_q16" => 73
  | "kont_eq_aqs_waterfill_partition_packed" => 74
  | "kont_eq_aqs_t1_evict_q2_spill" => 75
  | "kont_eq_aqs_t1_promote_source" => 76
  | "kont_eq_aqs_pruner_entropy_feed" => 77
  | "kont_eq_aqs_surge_dflash_transient_miss" => 78
  | "kont_eq_aqs_q2_half2_magic_signed_off" => 79
  | "kont_eq_aqs_split_gu_q2_slice_kib" => 80
  | "kont_eq_aqs_split_ind_bit63_admissible" => 81
  | "kont_eq_rdq_tier_partition_packed" => 82
  | "kont_eq_rdq_q3_half2_magic_offset" => 83
  | "kont_eq_rdq_q3_slice_kib" => 84
  | "kont_eq_rdq_addr_tag_admissible" => 85
  | "kont_eq_rdq_single_read_mrow_loads" => 86
  | "kont_eq_rdq_calm_surge_gdn_snapshot" => 87
  | "kont_eq_rdq_recurrent_anchor_coherent" => 88
  | "kont_eq_rdq_retained_refresh_admissible" => 89
  | "kont_eq_rdq_layer_replace_budget" => 90
  | "kont_eq_ttp_pyramid_budget_mib" => 91
  | "kont_eq_ttp_tri_tier_partition_packed" => 92
  | "kont_eq_ttp_row0_root_floor_q16" => 93
  | "kont_eq_ttp_mode_a_full_1cb" => 94
  | "kont_eq_ttp_spec_union_cap" => 95
  | "kont_eq_ttp_q3q2_mma_admissible" => 96
  | "kont_eq_ttp_q3q2_mma_reads" => 97
  | "kont_eq_ttp_http_dflash_attach" => 98
  | "kont_eq_ttp_lumi_shortlist_prewarm" => 99
  | "kont_eq_zpr_pruner_calibrated_mbits" => 100
  | "kont_eq_zpr_resident_dflash_regime" => 101
  | "kont_eq_zpr_tau16_obs_valid" => 102
  | "kont_eq_zpr_wide_horizon_probe" => 103
  | "kont_eq_zpr_resident_coal_init_tau16" => 104
  | "kont_eq_acp_spec_union_cap_pct" => 105
  | "kont_eq_acp_resident_spec_floor_q16" => 106
  | "kont_eq_acp_resident_tau_regime_stable" => 107
  | "kont_eq_acp_sunk_cost_b2_admissible" => 108
  | "kont_eq_pcs_t1_q3_atomic_swap" => 109
  | "kont_eq_pcs_unbiased_tau16_milli" => 110
  | "kont_eq_pcs_compact_draft_frspec_k" => 111
  | "kont_eq_pcs_topic_shift_cal_reset" => 112
  | "kont_eq_ebc_calm_backoff_wakeup" => 113
  | "kont_eq_ebc_dual_sensor_poll_source" => 114
  | "kont_eq_ebc_tap_prefill_pending" => 115
  | "kont_eq_ebc_pruner_roofline_survivor" => 116
  | "kont_eq_ebc_calibrated_sunk_cost_b2" => 117
  | "kont_eq_ebc_resident_backoff_pause" => 118
  | "kont_eq_cps_smooth_pyramid_budget_mib" => 119
  | "kont_eq_cps_smooth_pyramid_full_cov" => 120
  | "kont_eq_cps_smooth_pyramid_part_packed" => 121
  | "kont_eq_cps_runner_asym_bkl_admit" => 122
  | "kont_eq_cps_cooldown_skip_inc_admit" => 123
  | "kont_eq_cps_q2_slab_mutation_guard" => 124
  | "kont_eq_cps_shortlist_tau_prior_active" => 125
  | "kont_eq_cps_slab_cert_kind_floor_rank" => 126
  | "kont_eq_ssw_kmajor_db_admissible" => 127
  | "kont_eq_ssw_kmajor_q40_narrow_admissible" => 128
  | "kont_eq_ssw_superwave_coal_admissible" => 129
  | "kont_eq_ssw_saturating_union_cap_pct" => 130
  | "kont_eq_ssw_speculative_union_cap" => 131
  | "kont_eq_ssw_conditional_survival_step" => 132
  | "kont_eq_ssw_flat_tile_fill_width" => 133
  | "kont_eq_ssw_dual_block_pass_mode" => 134
  | "kont_eq_ssw_hybrid_tree_cap" => 135
  | "kont_eq_ssw_router_amx_occupancy" => 136
  | "kont_eq_ssw_wide_verify_pk32" => 137
  | "kont_eq_ssw_compressed_cold_split_cnt" => 138
  | "kont_eq_ssw_resident_sunk_rescue_width" => 139
  | "kont_eq_hrs_q4gpu_min_batch" => 140
  | "kont_eq_hrs_wks_admissible" => 141
  | "kont_eq_hrs_fp16_amx_admissible" => 142
  | "kont_eq_hrs_shannon_entropy_mbits" => 143
  | "kont_eq_hrs_shannon_frspec_k" => 144
  | "kont_eq_hrs_shannon_union_cap_pct" => 145
  | "kont_eq_hrs_shannon_promote_blk" => 146
  | "kont_eq_rdr_dense_sram_bytes" => 147
  | "kont_eq_rdr_dense_gpr_words" => 148
  | "kont_eq_rdr_dense_admissible" => 149
  | "kont_eq_rdr_hot_moe_q40_admissible" => 150
  | "kont_eq_rdr_dflash_admissible" => 151
  | "kont_eq_rdr_ultra_low_entropy_ucap" => 152
  | "kont_eq_rdr_calibrated_superwave_blk" => 153
  | "kont_eq_rdr_effective_toks_x10" => 154
  | _ => 0

@[export kont_eq_eval_law_u64]
def kontEqEvalLawU64 (lawId : UInt32) (args : ByteArray) : UInt64 :=
  match lawId with
  | 1 => kontEqResyncAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 2 => kontEqAdaptiveRootWidth (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU8 args 7)
  | 3 => kontEqNeuralHorizonDepth (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 4 => kontEqAdaptiveScratchWidth (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 5 => kontEqEwmaUpdateBps (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 6 => kontEqCalibratorRegime (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 7 => kontEqSc3UnionCap (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 8 => kontEqQuotientPrefixAccept (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9)
  | 9 => kontEqCoexistentBudgetAndQuantum (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 10 => kontEqLatentBellmanVerdict (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12) (oracleArgU64 args 13) (oracleArgU64 args 14) (oracleArgU64 args 15) (oracleArgU64 args 16)
  | 11 => kontEqSgptFaultDispatchMode (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 12 => kontEqCotTurnCompactionPlan (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 13 => kontEqPlasticityQuiescentCommitGate (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 14 => kontEqL0MorphismAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9)
  | 15 => kontEqBucket3SplitMerkleSlabAdmitted (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)
  | 16 => kontEqBucket3PingpongTakeoverSelect (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 17 => kontEqBucket3FailoverReplayPlan (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 18 => kontEqBucket1HeterogeneousCartridgeVerdict (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU8 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11)
  | 19 => kontEqTargetedMarginMode (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 20 => kontEqCrossVocabSeqStep (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 21 => kontEqCrossVocabSeqVerdict (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 22 => kontEqFederatedL0PromotionAdmitted (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 23 => kontEqTemplatePrefixAlignAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 24 => kontEqBucket3CutsetCadenceAction (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 25 => kontEqBucket3LeaseRetryAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 26 => kontEqLiveFederationBootAdmitted (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 27 => kontEqColdExpertTrimAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 28 => kontEqDaemonTier1VerifyAdmission (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 29 => kontEqBucket3CadenceTelemetryHealthy (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 30 => kontEqContentionBackoffTotalBudgetMs (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 31 => kontEqColdExpertTrimDispatchMode (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 32 => kontEqColdExpertStrideSelectedCount (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 33 => kontEqDelimitedGatewayPreGpuRoute (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU8 args 5) (oracleArgU8 args 6) (oracleArgU8 args 7)
  | 34 => kontEqDagDescDigestMatchAdmitted (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 35 => kontEqWorkerTier1ProbeAdmission (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 36 => kontEqWorkerTrimSnapshotAccept (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 37 => kontEqGatewayBucket3CadenceStep (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 38 => kontEqLumiBoundedRssPlanPack (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)
  | 39 => kontEqLumiSlabReplaceAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 40 => kontEqLumiShannonExpertUtility (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 41 => kontEqHostOsProbeCacheAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 42 => kontEqOehAdaptiveEnvelopePack (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)
  | 43 => kontEqOehOntologyResidencyAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 44 => kontEqOehContinuousHotReloadDecision (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11)
  | 45 => kontEqOehOverlapAmortizationPack (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 46 => kontEqSsoSplitSurgeAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU8 args 5) (oracleArgU8 args 6) (oracleArgU8 args 7) (oracleArgU8 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12) (oracleArgU64 args 13) (oracleArgU64 args 14) (oracleArgU64 args 15) (oracleArgU64 args 16)
  | 47 => kontEqSsoLumiDeferEvict (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2)
  | 48 => kontEqSsoSessionLeasePack (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 49 => kontEqSsoWaveUnionKibPerTok (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 50 => (kontEqSrmSurgeMtpTurnAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11)).toUInt64
  | 51 => kontEqSrmDynamicMtpSlotAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 52 => (kontEqSrmSurgeReplaceAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9)).toUInt64
  | 53 => (kontEqSrmT2ToSurgeBlitAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)).toUInt64
  | 54 => (kontEqEsdDflashLoadAdmissible (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)).toUInt64
  | 55 => (kontEqEsdFusedSurgeSingleCbAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9)).toUInt64
  | 56 => (kontEqEsdSurgeDflashFastpathAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)).toUInt64
  | 57 => kontEqEsdSurgeMtpRolloutCap (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 58 => (kontEqEsdMtpPreserveEwma (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)).toUInt64
  | 59 => kontEqEsdSurgeWorkingSetSlotTarget (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 60 => kontEqSwuCoalescedSpecFloor (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 61 => kontEqSwuSpecUnionCap (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 62 => (kontEqSwuLmheadTailFuse (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)).toUInt64
  | 63 => (kontEqSwuConcurrentDag (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)).toUInt64
  | 64 => kontEqSwuMidturnT2BlitAction (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12) (oracleArgU64 args 13) (oracleArgU64 args 14) (oracleArgU64 args 15) (oracleArgU64 args 16) (oracleArgU64 args 17) (oracleArgU64 args 18)
  | 65 => kontEqSwuWorkingSetSurgeTarget (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 66 => kontEqSwuPartialSurgeCertNext (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 67 => kontEqEqdDualTierPartition (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 68 => (kontEqEqdTaggedAddrAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2)).toUInt64
  | 69 => kontEqEqdMidturnDualTierBlit (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU8 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12) (oracleArgU64 args 13) (oracleArgU64 args 14) (oracleArgU64 args 15) (oracleArgU64 args 16) (oracleArgU64 args 17) (oracleArgU64 args 18) (oracleArgU64 args 19) (oracleArgU64 args 20) (oracleArgU64 args 21) (oracleArgU64 args 22) (oracleArgU64 args 23)
  | 70 => kontEqEqdRetainedSurgeResize (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 71 => kontEqEqdProtectedSpanCertNext (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 72 => kontEqEqdDualTierSpecUnionCap (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 73 => kontEqEqdSurgeRootFloorQ16 (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 74 => kontEqAqsWaterfillPartitionPacked (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 75 => kontEqAqsT1EvictQ2Spill (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU8 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12) (oracleArgU64 args 13) (oracleArgU64 args 14) (oracleArgU64 args 15)
  | 76 => kontEqAqsT1PromoteSource (oracleArgU8 args 0) (oracleArgU8 args 1)
  | 77 => kontEqAqsPrunerEntropyFeed (oracleArgU8 args 0) (oracleArgU8 args 1)
  | 78 => kontEqAqsSurgeDflashTransientMiss (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 79 => kontEqAqsQ2Half2MagicSignedOff (oracleArgU64 args 0)
  | 80 => kontEqAqsSplitGuQ2SliceKib (oracleArgU64 args 0) (oracleArgU64 args 1)
  | 81 => kontEqAqsSplitIndBit63Admissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4)
  | 82 => kontEqRdqTierPartitionPacked (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)
  | 83 => kontEqRdqQ3Half2MagicOffset (oracleArgU64 args 0)
  | 84 => kontEqRdqQ3SliceKib (oracleArgU64 args 0) (oracleArgU64 args 1)
  | 85 => kontEqRdqAddrTagAdmissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 86 => kontEqRdqSingleReadMrowLoads (oracleArgU64 args 0)
  | 87 => kontEqRdqCalmSurgeGdnSnapshot (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 88 => kontEqRdqRecurrentAnchorCoherent (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 89 => kontEqRdqRetainedRefreshAdmissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 90 => kontEqRdqLayerReplaceBudget (oracleArgU64 args 0)
  | 91 => kontEqTtpPyramidBudgetMib (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12)
  | 92 => kontEqTtpTriTierPartitionPacked (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)
  | 93 => kontEqTtpRow0RootFloorQ16 (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 94 => kontEqTtpModeAFull1cb (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 95 => kontEqTtpSpecUnionCap (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 96 => kontEqTtpQ3Q2MmaAdmissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 97 => kontEqTtpQ3Q2MmaReads (oracleArgU64 args 0)
  | 98 => kontEqTtpHttpDflashAttach (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 99 => kontEqTtpLumiShortlistPrewarm (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 100 => kontEqZprPrunerCalibratedMbits (oracleArgU8 args 0) (oracleArgU64 args 1)
  | 101 => kontEqZprResidentDflashRegime (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 102 => kontEqZprTau16ObsValid (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 103 => kontEqZprWideHorizonProbe (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU8 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 104 => kontEqZprResidentCoalInitTau16 (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 105 => kontEqAcpSpecUnionCapPct (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 106 => kontEqAcpResidentSpecFloorQ16 (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 107 => kontEqAcpResidentTauRegimeStable (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 108 => kontEqAcpSunkCostB2Admissible (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 109 => kontEqPcsT1Q3AtomicSwap (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU8 args 6) (oracleArgU8 args 7) (oracleArgU8 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU8 args 11) (oracleArgU64 args 12) (oracleArgU8 args 13)
  | 110 => kontEqPcsUnbiasedTau16Milli (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 111 => kontEqPcsCompactDraftFrspecK (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 112 => kontEqPcsTopicShiftCalReset (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 113 => (kontEqEbcCalmBackoffWakeup (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)).toUInt64
  | 114 => kontEqEbcDualSensorPollSource (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)
  | 115 => (kontEqEbcTapPrefillPending (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2)).toUInt64
  | 116 => (kontEqEbcPrunerRooflineSurvivor (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)).toUInt64
  | 117 => (kontEqEbcCalibratedSunkCostB2 (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)).toUInt64
  | 118 => kontEqEbcResidentBackoffPause (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)
  | 119 => kontEqCpsSmoothPyramidBudgetMib (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11) (oracleArgU64 args 12)
  | 120 => (kontEqCpsSmoothPyramidFullCov (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)).toUInt64
  | 121 => kontEqCpsSmoothPyramidPartPacked (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10)
  | 122 => (kontEqCpsRunnerAsymBklAdmit (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU64 args 5)).toUInt64
  | 123 => (kontEqCpsCooldownSkipIncAdmit (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)).toUInt64
  | 124 => kontEqCpsQ2SlabMutationGuard (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU8 args 4) (oracleArgU8 args 5)
  | 125 => (kontEqCpsShortlistTauPriorActive (oracleArgU64 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)).toUInt64
  | 126 => kontEqCpsSlabCertKindFloorRank (oracleArgU64 args 0) (oracleArgU64 args 1)
  | 127 => (kontEqSswKmajorDbAdmissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)).toUInt64
  | 128 => (kontEqSswKmajorQ40NarrowAdmissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)).toUInt64
  | 129 => (kontEqSswSuperwaveCoalAdmissible (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)).toUInt64
  | 130 => kontEqSswSaturatingUnionCapPct (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 131 => kontEqSswSpeculativeUnionCap (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 132 => kontEqSswConditionalSurvivalStep (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU8 args 5)
  | 133 => kontEqSswFlatTileFillWidth (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7)
  | 134 => kontEqSswDualBlockPassMode (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8) (oracleArgU64 args 9) (oracleArgU64 args 10) (oracleArgU64 args 11)
  | 135 => kontEqSswHybridTreeCap (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 136 => (kontEqSswRouterAmxOccupancy (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)).toUInt64
  | 137 => (kontEqSswWideVerifyPk32 (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)).toUInt64
  | 138 => kontEqSswCompressedColdSplitCnt (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3)
  | 139 => kontEqSswResidentSunkRescueWidth (oracleArgU8 args 0) (oracleArgU8 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6) (oracleArgU64 args 7) (oracleArgU64 args 8)
  | 140 => kontEqHrsQ4gpuMinBatch (oracleArgU8 args 0) (oracleArgU8 args 1)
  | 141 => (kontEqHrsWksAdmissible (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2)).toUInt64
  | 142 => (kontEqHrsFp16AmxAdmissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2)).toUInt64
  | 143 => kontEqHrsShannonEntropyMbits (oracleArgU64 args 0) (oracleArgU64 args 1)
  | 144 => kontEqHrsShannonFrspecK (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 145 => kontEqHrsShannonUnionCapPct (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4)
  | 146 => kontEqHrsShannonPromoteBlk (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 147 => kontEqRdrDenseSramBytes (oracleArgU8 args 0) (oracleArgU64 args 1)
  | 148 => kontEqRdrDenseGprWords (oracleArgU8 args 0) (oracleArgU64 args 1)
  | 149 => (kontEqRdrDenseAdmissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU8 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)).toUInt64
  | 150 => (kontEqRdrHotMoeQ40Admissible (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3)).toUInt64
  | 151 => (kontEqRdrDflashAdmissible (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4)).toUInt64
  | 152 => kontEqRdrUltraLowEntropyUcap (oracleArgU64 args 0) (oracleArgU64 args 1) (oracleArgU8 args 2) (oracleArgU8 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5) (oracleArgU64 args 6)
  | 153 => kontEqRdrCalibratedSuperwaveBlk (oracleArgU8 args 0) (oracleArgU64 args 1) (oracleArgU64 args 2) (oracleArgU64 args 3) (oracleArgU64 args 4) (oracleArgU64 args 5)
  | 154 => kontEqRdrEffectiveToksX10 (oracleArgU64 args 0) (oracleArgU64 args 1)
  | _ => 0xFFFFFFFFFFFFFFFF

end BeyondTransformerEdvm.DomainEquivalenceOracle
