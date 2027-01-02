/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Lean 4 C-ABI Equivalence Oracle Exports for the Unified Dual-Timescale
Loop-Graph EDVM & Epistemic Evolution Kernel (`laws 172..183`).

Every exported evaluator delegates directly to the formally proven functions in
`BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw.*` with zero
duplication and zero drift.
-/
import BeyondTransformerEdvm.DomainEquivalenceOracle.RooflineAndShannon
import BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw

namespace BeyondTransformerEdvm.DomainEquivalenceOracle

open BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw
open LeanPoo.Business
open DeterministicEngineering

private def loopVerdictToU64 : LoopVerdict → UInt64
  | .continueLatent        => 0
  | .crystallizeAndEmit    => 1
  | .bifurcateContextTrunk => 2
  | .exactLosslessFallback => 3

private def epistemicHaltActionToU64 : EpistemicHaltAction → UInt64
  | .haltGovernanceBlocked    => 0
  | .haltObligationDischarged => 1
  | .haltCycleOscillation     => 2
  | .haltTheoreticalCeiling   => 3
  | .haltPhysicalInfeasible   => 4
  | .haltLyapunovPlateau      => 5
  | .haltHumanBlocked         => 6
  | .dispatchDeterministicTask => 7
  | .haltVoiDominated         => 8
  | .haltFrontierQuiescent    => 9
  | .haltEpochSafetyFuse      => 10
  | .dispatchSynthesisHole    => 11

private def natToSagaPhase (code : Nat) : SagaPhase :=
  match code with
  | 0 => .compensable
  | 1 => .pivoted
  | 2 => .completed
  | _ => .aborted

private def natToDualSedimentEvent (code : Nat) : DualSedimentEvent :=
  match code with
  | 0 => .stageSymbolicOrg
  | 1 => .pivotCommitOrg
  | 2 => .sealNeuralL0Crystal
  | 3 => .abortCompensate
  | 4 => .dredBumpPreempt
  | _ => .idempotentRetrySeal

private def maskToVerifierPrincipals (mask : UInt64) : List VerifierPrincipal :=
  let bit (k : UInt64) : Bool := ((mask >>> k) &&& 1) != 0
  (if bit 0 then [.leanPooKernel] else []) ++
  (if bit 1 then [.quintBmcModelChecker] else []) ++
  (if bit 2 then [.nativeHostOracle] else []) ++
  (if bit 3 then [.humanSteward] else []) ++
  (if bit 4 then [.aiProposer] else []) ++
  (if bit 5 then [.llmJudge] else [])

@[export kont_eq_ulge_latent_loop_verdict]
def kontEqUlgeLatentLoopVerdict
    (certRank : UInt64) (trainedAdapter sphereWithinEnvelope : UInt8)
    (stepIdx maxSteps liveHMbits calmFloorMbits : UInt64)
    (cycleDetected : UInt8)
    (stepCost totalCost curAcc margGain blkWidth : UInt64) : UInt64 :=
  loopVerdictToU64
    (decideLatentLoopVerdict
      certRank.toNat (trainedAdapter != 0) (sphereWithinEnvelope != 0)
      stepIdx.toNat maxSteps.toNat liveHMbits.toNat calmFloorMbits.toNat
      (cycleDetected != 0)
      stepCost.toNat totalCost.toNat curAcc.toNat margGain.toNat blkWidth.toNat)

@[export kont_eq_ulge_bellman_continue]
def kontEqUlgeBellmanContinue
    (stepCost totalCost curAcc margGain blkWidth : UInt64) : UInt64 :=
  if bellmanContinuePredicate
      stepCost.toNat totalCost.toNat curAcc.toNat margGain.toNat blkWidth.toNat
  then 1 else 0

@[export kont_eq_ulge_spine_subdepth_moe_layers]
def kontEqUlgeSpineSubdepthMoeLayers
    (certRank totalLayers exitLayer liveHMbits maxCalmMbits marginMilli minMarginMilli : UInt64) : UInt64 :=
  UInt64.ofNat
    (spinePreservingMoeLayers
      certRank.toNat totalLayers.toNat exitLayer.toNat
      liveHMbits.toNat maxCalmMbits.toNat
      marginMilli.toNat minMarginMilli.toNat)

@[export kont_eq_ulge_unified_epistemic_halt]
def kontEqUlgeUnifiedEpistemicHalt
    (govHealthy admissible goalsDischarged cyclicScc hasTermContract
     strictCycleOrStutter ceilingVerified targetInfeasible lyapunovPlateau
     humanBlocked : UInt8)
    (readyDetTasks detConsecSteps maxDetConsec : UInt64)
    (voiDominated : UInt8)
    (readySynthHoles epochSteps epochFuseCap : UInt64) : UInt64 :=
  epistemicHaltActionToU64
    (decideUnifiedEpistemicHalt
      { govHealthy             := govHealthy != 0
        admissible             := admissible != 0
        goalsDischarged        := goalsDischarged != 0
        cyclicScc              := cyclicScc != 0
        hasTerminationContract := hasTermContract != 0
        strictCycleOrStutter   := strictCycleOrStutter != 0
        ceilingVerified        := ceilingVerified != 0
        targetInfeasible       := targetInfeasible != 0
        lyapunovPlateau        := lyapunovPlateau != 0
        humanBlocked           := humanBlocked != 0
        readyDetTasks          := readyDetTasks.toNat
        detConsecSteps         := detConsecSteps.toNat
        maxDetConsec           := maxDetConsec.toNat
        voiDominated           := voiDominated != 0
        readySynthHoles        := readySynthHoles.toNat
        epochSteps             := epochSteps.toNat
        epochFuseCap           := epochFuseCap.toNat })

@[export kont_eq_ulge_evolution_voi_continue]
def kontEqUlgeEvolutionVoiContinue
    (voiGain baseCost prefillUnit decodeUnit promptTokens cachedTokens genTokens : UInt64) : UInt64 :=
  if evolutionVoiContinue
      voiGain.toNat baseCost.toNat prefillUnit.toNat decodeUnit.toNat
      promptTokens.toNat cachedTokens.toNat genTokens.toNat
  then 1 else 0

/-- Regime hysteresis encoding:
    `2` = escalate (deep loop / ContextTrunk fork),
    `1` = deadband hold (no regime flip),
    `0` = contract (sub-depth / L0 crystal).
    When `calmFloor = 0`, fail-closed to `1` (hold). -/
@[export kont_eq_ulge_depth_hysteresis_regime]
def kontEqUlgeDepthHysteresisRegime (liveEntropy calmFloor : UInt64) : UInt64 :=
  let h := liveEntropy.toNat
  let f := calmFloor.toNat
  if f == 0 then
    1
  else if h * depthRegimeHysteresisLaw.promoteDen ≥ f * depthRegimeHysteresisLaw.promoteNum then
    2
  else if h * depthRegimeHysteresisLaw.demoteDen ≤ f * depthRegimeHysteresisLaw.demoteNum then
    0
  else
    1

@[export kont_eq_ulge_context_evidence_admitted]
def kontEqUlgeContextEvidenceAdmitted
    (marginBp minMarginBp proposerId endorserId openDefeaters : UInt64)
    (trustedInternal independentEndorsed : UInt8) : UInt64 :=
  if contextEvidenceAdmitted
      marginBp.toNat minMarginBp.toNat proposerId.toNat endorserId.toNat openDefeaters.toNat
      (trustedInternal != 0) (independentEndorsed != 0)
  then 1 else 0

@[export kont_eq_ulge_l0_crystal_hit_admissible]
def kontEqUlgeL0CrystalHitAdmissible
    (crystallized tainted : UInt8)
    (crystalDredEpoch liveDredEpoch crystalPlastEpoch livePlastEpoch certRank : UInt64) : UInt64 :=
  if l0CrystalHitAdmissible
      (crystallized != 0) (tainted != 0)
      crystalDredEpoch.toNat liveDredEpoch.toNat
      crystalPlastEpoch.toNat livePlastEpoch.toNat
      certRank.toNat
  then 1 else 0

@[export kont_eq_ulge_dual_sediment_auth]
def kontEqUlgeDualSedimentAuth
    (phaseCode histEpoch dredEpoch sedimentedDredEpoch certRank : UInt64)
    (tainted stagedOrgIndex liveOrgIndex liveL0Crystal : UInt8)
    (eventCode : UInt64) : UInt64 :=
  let st : DualSedimentState :=
    { phase               := natToSagaPhase phaseCode.toNat
      histEpoch           := histEpoch.toNat
      dredEpoch           := dredEpoch.toNat
      sedimentedDredEpoch := sedimentedDredEpoch.toNat
      certRank            := certRank.toNat
      tainted             := tainted != 0
      stagedOrgIndex      := stagedOrgIndex != 0
      liveOrgIndex        := liveOrgIndex != 0
      liveL0Crystal       := liveL0Crystal != 0 }
  if dualSedimentAuth st (natToDualSedimentEvent eventCode.toNat) then 1 else 0

@[export kont_eq_ulge_bitemporal_lease_auth]
def kontEqUlgeBitemporalLeaseAuth
    (localKnowledgeTime authValidTime dredEpoch : UInt64)
    (parentGrantActive : UInt8) (activeSubBranches : UInt64)
    (eventCode arg0 arg1 : UInt64) : UInt64 :=
  let st : BitemporalLeaseState :=
    { localKnowledgeTime := localKnowledgeTime.toNat
      authValidTime      := authValidTime.toNat
      dredEpoch          := dredEpoch.toNat
      parentGrantActive  := parentGrantActive != 0
      activeSubBranches  := activeSubBranches.toNat }
  let ev : BitemporalLeaseEvent :=
    match eventCode.toNat with
    | 0 => .advanceClocks arg0.toNat arg1.toNat
    | 1 => .executeSubBranch arg0.toNat arg1.toNat
    | _ => .revokeParentAndBumpDred
  if bitemporalLeaseAuth st ev then 1 else 0

@[export kont_eq_ulge_conformal_risk_admit]
def kontEqUlgeConformalRiskAdmit
    (tauCert admittedRisk stageCount stageRisk : UInt64) : UInt64 :=
  let st : RiskLedgerState :=
    { tauCert      := tauCert.toNat
      admittedRisk := admittedRisk.toNat
      stageCount   := stageCount.toNat }
  match hardenedCumulativeRiskStep st stageRisk.toNat with
  | some _ => 1
  | none   => 0

@[export kont_eq_ulge_verifier_quorum_admitted]
def kontEqUlgeVerifierQuorumAdmitted (principalMask : UInt64) : UInt64 :=
  let approvers := maskToVerifierPrincipals principalMask
  let eligibleWeight :=
    (approvers.filter verifierEligible).foldl (fun acc p => acc + verifierWeight p) 0
  if eligibleWeight ≥ evolutionQuorumThreshold then 1 else 0

end BeyondTransformerEdvm.DomainEquivalenceOracle
