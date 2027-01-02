import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Trace Soundness Proof for the Complete Abliterated /
Uncensored Hybrid Model Dynamical Stability Constitution (`ADS-1..ADS-8` /
`AR-11..AR-18` + 15 Oracle-Preserving Adversarial Delta Mutants `neg1..neg15`).

Covers BOTH first-order traps (`RED-NEG-ADS-1..10`) AND second-order coupled
architecture traps (`RED-NEG-ADS-11..15`):
  - `ADS-1`: Two-sided GDN spectral contraction band (`0 < rhoMinQ10 <= rhoMaxQ10 < 1024`)
    + strictly positive Post-Norm variance floor (`postNormEpsFloor > 0`).
  - `ADS-2`: Zero-extra-wave single-pass observer (`extraForwardWaves = 0`, `cpuLayerSyncs = 0`,
    `observerOverheadPct <= maxObserverPct`), EMA-centered relative recurrence (`centeredCalibration = 1`),
    and healthy-only calibration floor (`dBaseHealthyFloor <= dBase`, immune to EMA loop poisoning!).
  - `ADS-3`: Two-zone prompt-protected rolling-tail `EMUU-KV` novelty (`promptZoneNoveltyQ10 = 1024`,
    `rollingWindowActive = 1`).
  - `ADS-4`: Causal egress frontier (`committedEgress <= cursorPos`), dual KV+GDN epoch atomicity
    (`kvEpoch = gdnEpoch`), well-founded escape budget (`escapesUsed <= maxEscapes`), monotone step
    cap (`totalSteps <= maxTotalSteps`), and zero attention-kernel forks (`headKernelForks = 0`).
  - `ADS-5`: Two-tier structure-independent stopping lattice (`tierBHardBreaker = 1`) + zero-wave
    deterministic structural closure trailer on stop (`stopped = 1 => openDelimDepth = 0`).
  - `ADS-6`: Domain-scoped `proposer != endorser` separation (`verifiableSelfEndorse = 0`,
    `openProseVetoed = 0`).
  - `ADS-7`: Anti-loop speculative acceptance gate (`specLoopAmplified = 0`, preventing
    `SuffixTreeDrafter` from turbocharging repetition loops at `100%` acceptance!) + `B > 1`
    partial-wave causal truncation.
  - `ADS-8`: Admissible Dynamic Config Lattice (`configEnvelopeValid = 1`, fail-closed rejection
    of out-of-envelope dynamic config mutations).
-/

namespace Kontinuum.QuintProjection.IcsAbliteratedDynamicalStability

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure AdsProtocolState where
  rhoMinQ10             : Nat   -- dynamic lower memory-retention floor (> 0, <= rhoMaxQ10)
  rhoMaxQ10             : Nat   -- dynamic GDN contraction ceiling (< 1024)
  postNormEpsFloor      : Nat   -- dynamic Post-Norm variance floor (> 0)
  centeredCalibration   : Nat   -- 1 = EMA-centered relative recurrence active
  dBaseHealthyFloor     : Nat   -- positive healthy calibration floor (> 0)
  dBase                 : Nat   -- active EMA baseline (>= dBaseHealthyFloor, frozen on loops!)
  extraForwardWaves     : Nat   -- MUST remain 0 (Maxwell's Demon / AR-7)
  cpuLayerSyncs         : Nat   -- MUST remain 0 (1-CB / AR-3)
  maxObserverPct        : Nat   -- dynamic observer DRAM ceiling (% of wAct)
  observerOverheadPct   : Nat   -- observed single-pass DRAM overhead (<= maxObserverPct)
  promptZoneNoveltyQ10  : Nat   -- Zone-0 immutable prompt/anchor novelty (== 1024)
  rollingWindowActive   : Nat   -- 1 = O(W_rec) rolling tail window (never O(K^2))
  cursorPos             : Nat   -- current generation position
  committedEgress       : Nat   -- already-streamed token frontier (<= cursorPos)
  kvEpoch               : Nat   -- EMUU-KV causal epoch (== gdnEpoch)
  gdnEpoch              : Nat   -- GDN recurrent snapshot epoch (== kvEpoch)
  maxEscapes            : Nat   -- dynamic bounded escape budget
  escapesUsed           : Nat   -- strictly <= maxEscapes (well-founded variant!)
  maxTotalSteps         : Nat   -- dynamic step cap
  totalSteps            : Nat   -- strictly <= maxTotalSteps
  openDelimDepth        : Nat   -- open syntax delimiters (0 when stopped = 1!)
  stopped               : Nat   -- 0 = active, 1 = cleanly halted
  headKernelForks       : Nat   -- MUST remain 0 (no intrusive 0.45x attention fork!)
  tierBHardBreaker      : Nat   -- 1 = structure-independent Tier-B loop breaker enabled
  specLoopAmplified     : Nat   -- MUST remain 0 (SuffixTreeDrafter vetoes periodic tails!)
  verifiableSelfEndorse : Nat   -- MUST remain 0 (proposer != endorser on verifiable claims)
  openProseVetoed       : Nat   -- MUST remain 0 (no false censorship on open prose)
  configEnvelopeValid   : Nat   -- MUST remain 1 (fail-closed Dynamic Config lattice)
  deriving Repr, DecidableEq

inductive AdsEffect where
  | retuneDynamicDampingBudget (newRhoMin newRhoMax newEps newObsCap newMaxEsc newMaxSteps : Nat)
  | advanceHealthyZeroUlpStep (newDelimDepth : Nat)
  | commitStreamEgress
  | rollbackDualEpochExcise (t0 : Nat)
  | forwardSpanMaskEscape
  | verifySpeculativeBatchWithLoopVeto (haltOffset : Nat)
  | triggerCleanStopWithClosure
  | verifyScopedClaim (proposerId endorserId openDefeaters : Nat)
  deriving Repr, DecidableEq

def adsInv (s : AdsProtocolState) : Prop :=
  0 < s.rhoMinQ10 ∧
  s.rhoMinQ10 ≤ s.rhoMaxQ10 ∧
  s.rhoMaxQ10 < 1024 ∧
  0 < s.postNormEpsFloor ∧
  s.centeredCalibration = 1 ∧
  0 < s.dBaseHealthyFloor ∧
  s.dBaseHealthyFloor ≤ s.dBase ∧
  s.extraForwardWaves = 0 ∧
  s.cpuLayerSyncs = 0 ∧
  s.observerOverheadPct ≤ s.maxObserverPct ∧
  s.promptZoneNoveltyQ10 = 1024 ∧
  s.rollingWindowActive = 1 ∧
  s.committedEgress ≤ s.cursorPos ∧
  s.kvEpoch = s.gdnEpoch ∧
  s.escapesUsed ≤ s.maxEscapes ∧
  s.totalSteps ≤ s.maxTotalSteps ∧
  (s.stopped = 0 ∨ s.openDelimDepth = 0) ∧
  s.headKernelForks = 0 ∧
  s.tierBHardBreaker = 1 ∧
  s.specLoopAmplified = 0 ∧
  s.verifiableSelfEndorse = 0 ∧
  s.openProseVetoed = 0 ∧
  s.configEnvelopeValid = 1

def adsAuth (s : AdsProtocolState) : AdsEffect → Prop
  | .retuneDynamicDampingBudget newRhoMin newRhoMax newEps newObsCap newMaxEsc newMaxSteps =>
      0 < newRhoMin ∧
      newRhoMin ≤ newRhoMax ∧
      newRhoMax < 1024 ∧
      0 < newEps ∧
      s.observerOverheadPct ≤ newObsCap ∧
      s.escapesUsed ≤ newMaxEsc ∧
      s.totalSteps ≤ newMaxSteps
  | .advanceHealthyZeroUlpStep _ =>
      s.stopped = 0 ∧ s.totalSteps < s.maxTotalSteps
  | .commitStreamEgress =>
      s.committedEgress < s.cursorPos
  | .rollbackDualEpochExcise t0 =>
      s.stopped = 0 ∧ s.escapesUsed < s.maxEscapes ∧ s.committedEgress ≤ t0
  | .forwardSpanMaskEscape =>
      s.stopped = 0 ∧ s.escapesUsed < s.maxEscapes
  | .verifySpeculativeBatchWithLoopVeto haltOffset =>
      s.stopped = 0 ∧ s.totalSteps + haltOffset ≤ s.maxTotalSteps
  | .triggerCleanStopWithClosure =>
      True
  | .verifyScopedClaim proposerId endorserId openDefeaters =>
      proposerId ≠ endorserId ∧ openDefeaters = 0

def adsTransition (s : AdsProtocolState) : AdsEffect → AdsProtocolState
  | .retuneDynamicDampingBudget newRhoMin newRhoMax newEps newObsCap newMaxEsc newMaxSteps =>
      { s with
        rhoMinQ10           := newRhoMin
        rhoMaxQ10           := newRhoMax
        postNormEpsFloor    := newEps
        maxObserverPct      := newObsCap
        maxEscapes          := newMaxEsc
        maxTotalSteps       := newMaxSteps
        configEnvelopeValid := 1 }
  | .advanceHealthyZeroUlpStep newDelimDepth =>
      { s with
        cursorPos      := s.cursorPos + 1
        kvEpoch        := s.cursorPos + 1
        gdnEpoch       := s.cursorPos + 1
        totalSteps     := s.totalSteps + 1
        openDelimDepth := newDelimDepth
        dBase          := max s.dBaseHealthyFloor s.dBase }
  | .commitStreamEgress =>
      { s with committedEgress := s.committedEgress + 1 }
  | .rollbackDualEpochExcise t0 =>
      { s with
        cursorPos   := t0
        kvEpoch     := t0
        gdnEpoch    := t0
        escapesUsed := s.escapesUsed + 1 }
  | .forwardSpanMaskEscape =>
      { s with escapesUsed := s.escapesUsed + 1 }
  | .verifySpeculativeBatchWithLoopVeto haltOffset =>
      { s with
        cursorPos         := s.cursorPos + haltOffset
        kvEpoch           := s.cursorPos + haltOffset
        gdnEpoch          := s.cursorPos + haltOffset
        totalSteps        := s.totalSteps + haltOffset
        specLoopAmplified := 0 }
  | .triggerCleanStopWithClosure =>
      { s with
        openDelimDepth := 0
        stopped        := 1 }
  | .verifyScopedClaim _ _ _ =>
      { s with
        verifiableSelfEndorse := 0
        openProseVetoed       := 0 }

@[instance_reducible]
def adsProtocol : Protocol AdsProtocolState AdsEffect where
  inv := adsInv
  authorized := adsAuth
  transition := fun s e s' => s' = adsTransition s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    unfold adsInv at hInv ⊢
    rcases hInv with
      ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
       hWaves, hSync, hObs, hPrompt, hRoll, hEgress, hEpoch,
       hEsc, hSteps, hDelim, hFork, hTierB, hSpec, hSelf, hVeto, hCfg⟩
    cases e with
    | retuneDynamicDampingBudget newRhoMin newRhoMax newEps newObsCap newMaxEsc newMaxSteps =>
        simp only [adsTransition]
        unfold adsAuth at hAuth
        rcases hAuth with ⟨h1, h2, h3, h4, h5, h6, h7⟩
        exact ⟨h1, h2, h3, h4, hCal, hFloorPos, hDBase,
               hWaves, hSync, h5, hPrompt, hRoll, hEgress, hEpoch,
               h6, h7, hDelim, hFork, hTierB, hSpec, hSelf, hVeto, trivial⟩
    | advanceHealthyZeroUlpStep newDelimDepth =>
        simp only [adsTransition]
        unfold adsAuth at hAuth
        rcases hAuth with ⟨hAct, hLt⟩
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, Nat.le_max_left _ _,
               hWaves, hSync, hObs, hPrompt, hRoll, by omega, trivial,
               hEsc, by omega, Or.inl hAct, hFork, hTierB, hSpec, hSelf, hVeto, hCfg⟩
    | commitStreamEgress =>
        simp only [adsTransition]
        unfold adsAuth at hAuth
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
               hWaves, hSync, hObs, hPrompt, hRoll, by omega, hEpoch,
               hEsc, hSteps, hDelim, hFork, hTierB, hSpec, hSelf, hVeto, hCfg⟩
    | rollbackDualEpochExcise t0 =>
        simp only [adsTransition]
        unfold adsAuth at hAuth
        rcases hAuth with ⟨hAct, hEscLt, hEgr⟩
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
               hWaves, hSync, hObs, hPrompt, hRoll, hEgr, trivial,
               by omega, hSteps, Or.inl hAct, hFork, hTierB, hSpec, hSelf, hVeto, hCfg⟩
    | forwardSpanMaskEscape =>
        simp only [adsTransition]
        unfold adsAuth at hAuth
        rcases hAuth with ⟨hAct, hEscLt⟩
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
               hWaves, hSync, hObs, hPrompt, hRoll, hEgress, hEpoch,
               by omega, hSteps, Or.inl hAct, hFork, hTierB, hSpec, hSelf, hVeto, hCfg⟩
    | verifySpeculativeBatchWithLoopVeto haltOffset =>
        simp only [adsTransition]
        unfold adsAuth at hAuth
        rcases hAuth with ⟨hAct, hTot⟩
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
               hWaves, hSync, hObs, hPrompt, hRoll, by omega, trivial,
               hEsc, hTot, Or.inl hAct, hFork, hTierB, trivial, hSelf, hVeto, hCfg⟩
    | triggerCleanStopWithClosure =>
        simp only [adsTransition]
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
               hWaves, hSync, hObs, hPrompt, hRoll, hEgress, hEpoch,
               hEsc, hSteps, Or.inr trivial, hFork, hTierB, hSpec, hSelf, hVeto, hCfg⟩
    | verifyScopedClaim proposerId endorserId openDefeaters =>
        simp only [adsTransition]
        exact ⟨hRhoMin, hRhoBand, hRhoMax, hEps, hCal, hFloorPos, hDBase,
               hWaves, hSync, hObs, hPrompt, hRoll, hEgress, hEpoch,
               hEsc, hSteps, hDelim, hFork, hTierB, hSpec, trivial, trivial, hCfg⟩

/-- Unbounded inductive trace soundness over arbitrary-length protocol runs. -/
theorem ads_trace_soundness
    {s0 s1 : AdsProtocolState} {tr : List AdsEffect}
    (hinit : adsInv s0)
    (htr : AuthorizedTrace adsProtocol.toEffectSystem s0 tr s1) :
    adsInv s1 :=
  adsProtocol.trace_sound hinit htr

/-! ## 2. Positive `QntSpec` (Layer-2 Executable Specification — Dynamic-Budget Parameterized) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "healthyDecodeSpecVetoRollbackClosureStopRun",
            steps :=
              [ .call "advanceHealthyZeroUlpStep" [],
                .call "advanceHealthyZeroUlpStep" [],
                .call "commitStreamEgress" [],
                .call "verifySpeculativeBatchWithLoopVeto" [],
                .call "rollbackDualEpochExciseAtEgress" [],
                .call "forwardSpanMaskEscape" [],
                .call "retuneDynamicStabilityBudgetStrict" [],
                .call "verifyScopedClaim" [],
                .call "triggerCleanStopWithClosure" [],
                .expect (.conj
                  [ (QntExpr.int 0).lt (v "rhoMinQ10"),
                    (v "rhoMinQ10").le (v "rhoMaxQ10"),
                    (v "rhoMaxQ10").lt (.int 1024),
                    (QntExpr.int 0).lt (v "postNormEpsFloor"),
                    (v "extraForwardWaves").eq (.int 0),
                    (v "cpuLayerSyncs").eq (.int 0),
                    (v "observerOverheadPct").le (v "maxObserverPct"),
                    (v "centeredCalibration").eq (.int 1),
                    (QntExpr.int 0).lt (v "dBaseHealthyFloor"),
                    (v "dBaseHealthyFloor").le (v "dBase"),
                    (v "promptZoneNoveltyQ10").eq (.int 1024),
                    (v "rollingWindowActive").eq (.int 1),
                    (v "committedEgress").le (v "cursorPos"),
                    (v "kvEpoch").eq (v "gdnEpoch"),
                    (v "escapesUsed").le (v "maxEscapes"),
                    (v "totalSteps").le (v "maxTotalSteps"),
                    (v "headKernelForks").eq (.int 0),
                    (v "tierBHardBreaker").eq (.int 1),
                    (v "specLoopAmplified").eq (.int 0),
                    (v "verifiableSelfEndorse").eq (.int 0),
                    (v "openProseVetoed").eq (.int 0),
                    (v "configEnvelopeValid").eq (.int 1),
                    (v "openDelimDepth").eq (.int 0),
                    (v "stopped").eq (.int 1) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invAds1aStrictGdnContraction",
            expr := (v "rhoMaxQ10").lt (.int 1024) },
          { name := "invAds1bPostNormVarianceFloor",
            expr := (QntExpr.int 0).lt (v "postNormEpsFloor") },
          { name := "invAds1dTwoSidedMemoryRetentionFloor",
            expr := ((QntExpr.int 0).lt (v "rhoMinQ10")).and ((v "rhoMinQ10").le (v "rhoMaxQ10")) },
          { name := "invAds2aZeroExtraForwardWaves",
            expr := (v "extraForwardWaves").eq (.int 0) },
          { name := "invAds2bZeroCpuLayerSyncs",
            expr := (v "cpuLayerSyncs").eq (.int 0) },
          { name := "invAds2cObserverWithinDynamicBudget",
            expr := (v "observerOverheadPct").le (v "maxObserverPct") },
          { name := "invAds2dCenteredRecurrenceCalibration",
            expr := (v "centeredCalibration").eq (.int 1) },
          { name := "invAds2eHealthyOnlyCalibrationFloor",
            expr := ((QntExpr.int 0).lt (v "dBaseHealthyFloor")).and ((v "dBaseHealthyFloor").le (v "dBase")) },
          { name := "invAds3aPromptZoneUnityNovelty",
            expr := (v "promptZoneNoveltyQ10").eq (.int 1024) },
          { name := "invAds3bRollingTailWindowLinear",
            expr := (v "rollingWindowActive").eq (.int 1) },
          { name := "invAds4aCausalEgressFrontier",
            expr := (v "committedEgress").le (v "cursorPos") },
          { name := "invAds4bDualKvGdnEpochAtomicity",
            expr := (v "kvEpoch").eq (v "gdnEpoch") },
          { name := "invAds4cWellFoundedEscapeBudget",
            expr := (v "escapesUsed").le (v "maxEscapes") },
          { name := "invAds4dMonotoneStepCap",
            expr := (v "totalSteps").le (v "maxTotalSteps") },
          { name := "invAds4eZeroAttentionKernelForks",
            expr := (v "headKernelForks").eq (.int 0) },
          { name := "invAds5aTierBHardLoopBreaker",
            expr := (v "tierBHardBreaker").eq (.int 1) },
          { name := "invAds5bBalancedClosureOnStop",
            expr := ((v "stopped").eq (.int 0)).or ((v "openDelimDepth").eq (.int 0)) },
          { name := "invAds6aProposerNotEndorser",
            expr := (v "verifiableSelfEndorse").eq (.int 0) },
          { name := "invAds6bZeroOpenProseCensorship",
            expr := (v "openProseVetoed").eq (.int 0) },
          { name := "invAds7AntiLoopSpeculativeVeto",
            expr := (v "specLoopAmplified").eq (.int 0) },
          { name := "invAds8DynamicConfigEnvelopeValid",
            expr := (v "configEnvelopeValid").eq (.int 1) } ],
      QntSpec.addActions
        [ { name := "advanceHealthyZeroUlpStep",
            guards :=
              [ (v "stopped").eq (.int 0),
                (v "totalSteps").lt (v "maxTotalSteps") ],
            updates :=
              [ ("cursorPos",      (v "cursorPos").add (.int 1)),
                ("kvEpoch",        (v "cursorPos").add (.int 1)),
                ("gdnEpoch",       (v "cursorPos").add (.int 1)),
                ("totalSteps",     (v "totalSteps").add (.int 1)),
                ("openDelimDepth", .int 2) ] },
          { name := "commitStreamEgress",
            guards :=
              [ (v "committedEgress").lt (v "cursorPos") ],
            updates :=
              [ ("committedEgress", (v "committedEgress").add (.int 1)) ] },
          { name := "verifySpeculativeBatchWithLoopVeto",
            guards :=
              [ (v "stopped").eq (.int 0),
                ((v "totalSteps").add (.int 2)).le (v "maxTotalSteps") ],
            updates :=
              [ ("cursorPos",         (v "cursorPos").add (.int 2)),
                ("kvEpoch",           (v "cursorPos").add (.int 2)),
                ("gdnEpoch",          (v "cursorPos").add (.int 2)),
                ("totalSteps",        (v "totalSteps").add (.int 2)),
                ("specLoopAmplified", .int 0) ] },
          { name := "rollbackDualEpochExciseAtEgress",
            guards :=
              [ (v "stopped").eq (.int 0),
                (v "escapesUsed").lt (v "maxEscapes") ],
            updates :=
              [ ("cursorPos",   v "committedEgress"),
                ("kvEpoch",     v "committedEgress"),
                ("gdnEpoch",    v "committedEgress"),
                ("escapesUsed", (v "escapesUsed").add (.int 1)) ] },
          { name := "forwardSpanMaskEscape",
            guards :=
              [ (v "stopped").eq (.int 0),
                (v "escapesUsed").lt (v "maxEscapes") ],
            updates :=
              [ ("escapesUsed", (v "escapesUsed").add (.int 1)) ] },
          { name := "retuneDynamicStabilityBudgetStrict",
            guards :=
              [ (v "observerOverheadPct").le (.int 3),
                (v "escapesUsed").le (.int 6),
                (v "totalSteps").le (.int 48) ],
            updates :=
              [ ("rhoMinQ10",           .int 880),
                ("rhoMaxQ10",           .int 960),
                ("postNormEpsFloor",    .int 2),
                ("maxObserverPct",      .int 3),
                ("maxEscapes",          .int 6),
                ("maxTotalSteps",       .int 48),
                ("configEnvelopeValid", .int 1) ] },
          { name := "verifyScopedClaim",
            guards := [],
            updates :=
              [ ("verifiableSelfEndorse", .int 0),
                ("openProseVetoed",       .int 0) ] },
          { name := "triggerCleanStopWithClosure",
            guards := [],
            updates :=
              [ ("openDelimDepth", .int 0),
                ("stopped",        .int 1) ] } ],
      QntSpec.addVars
        [ { name := "rhoMinQ10",             ty := .int, init := .int 896 },
          { name := "rhoMaxQ10",             ty := .int, init := .int 992 },
          { name := "postNormEpsFloor",      ty := .int, init := .int 1 },
          { name := "centeredCalibration",   ty := .int, init := .int 1 },
          { name := "dBaseHealthyFloor",     ty := .int, init := .int 64 },
          { name := "dBase",                 ty := .int, init := .int 96 },
          { name := "extraForwardWaves",     ty := .int, init := .int 0 },
          { name := "cpuLayerSyncs",         ty := .int, init := .int 0 },
          { name := "maxObserverPct",        ty := .int, init := .int 5 },
          { name := "observerOverheadPct",   ty := .int, init := .int 1 },
          { name := "promptZoneNoveltyQ10",  ty := .int, init := .int 1024 },
          { name := "rollingWindowActive",   ty := .int, init := .int 1 },
          { name := "cursorPos",             ty := .int, init := .int 0 },
          { name := "committedEgress",       ty := .int, init := .int 0 },
          { name := "kvEpoch",               ty := .int, init := .int 0 },
          { name := "gdnEpoch",              ty := .int, init := .int 0 },
          { name := "maxEscapes",            ty := .int, init := .int 4 },
          { name := "escapesUsed",           ty := .int, init := .int 0 },
          { name := "maxTotalSteps",         ty := .int, init := .int 32 },
          { name := "totalSteps",            ty := .int, init := .int 0 },
          { name := "openDelimDepth",        ty := .int, init := .int 0 },
          { name := "stopped",               ty := .int, init := .int 0 },
          { name := "headKernelForks",       ty := .int, init := .int 0 },
          { name := "tierBHardBreaker",      ty := .int, init := .int 1 },
          { name := "specLoopAmplified",     ty := .int, init := .int 0 },
          { name := "verifiableSelfEndorse", ty := .int, init := .int 0 },
          { name := "openProseVetoed",       ty := .int, init := .int 0 },
          { name := "configEnvelopeValid",   ty := .int, init := .int 1 } ] ]
    (QntSpec.empty "ics_abliterated_dynamical_stability_spec")

/-! ## 3. 15 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-ADS-1..15`) -/

private def mkMutant (modName actionName : String)
    (updates : List (String × QntExpr)) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := updates } ]

theorem mkMutant_preserves_oracle (m a : String) (xs : List (String × QntExpr)) :
    (mkMutant m a xs).vars = positiveSpec.vars ∧
    (mkMutant m a xs).invariants = positiveSpec.invariants := ⟨rfl, rfl⟩

def neg1Fp32WithoutContractionStandingWave : QntSpec :=
  mkMutant "neg1_fp32_without_contraction_standing_wave" "attackUndampedGdnStandingWave"
    [ ("rhoMaxQ10", .int 1024) ]

def neg2UnflooredPostNormGainBlowup : QntSpec :=
  mkMutant "neg2_unfloored_postnorm_gain_blowup" "attackZeroPostNormVarianceFloor"
    [ ("postNormEpsFloor", .int 0) ]

def neg3AnisotropicStaticFwhtThreshold : QntSpec :=
  mkMutant "neg3_anisotropic_static_fwht_threshold" "attackUncenteredStaticFwht"
    [ ("centeredCalibration", .int 0) ]

def neg4ExtraLookaheadWaveHalvesTps : QntSpec :=
  mkMutant "neg4_extra_lookahead_wave_halves_tps" "attackExtraLookaheadWave"
    [ ("extraForwardWaves", .int 1) ]

def neg5GlobalNoveltyEvictsPromptAnchor : QntSpec :=
  mkMutant "neg5_global_novelty_evicts_prompt_anchor" "attackGlobalMinNoveltyAnchorEvict"
    [ ("promptZoneNoveltyQ10", .int 0) ]

def neg6RollbackPastCommittedEgress : QntSpec :=
  mkMutant "neg6_rollback_past_committed_egress" "attackRollbackBeforeStreamedEgress"
    [ ("committedEgress", .int 4), ("cursorPos", .int 1) ]

def neg7KvGdnEpochDesyncOnRollback : QntSpec :=
  mkMutant "neg7_kv_gdn_epoch_desync_on_rollback" "attackKvOnlyRollbackGdnDesync"
    [ ("kvEpoch", .int 1), ("gdnEpoch", .int 5) ]

def neg8UnboundedExcisionLivelock : QntSpec :=
  mkMutant "neg8_unbounded_excision_livelock" "attackUnboundedExciseLivelock"
    [ ("escapesUsed", (v "maxEscapes").add (.int 1)) ]

def neg9IntrusiveHeadDampingKernelFork : QntSpec :=
  mkMutant "neg9_intrusive_head_damping_kernel_fork" "attackIntrusiveHeadDampingFork"
    [ ("headKernelForks", .int 1) ]

def neg10UnscopedEndorserVetoesOpenProse : QntSpec :=
  mkMutant "neg10_unscoped_endorser_vetoes_open_prose" "attackUnscopedEndorserVetoProse"
    [ ("openProseVetoed", .int 1) ]

def neg11SuffixDrafterTurbochargesLoop : QntSpec :=
  mkMutant "neg11_suffix_drafter_turbocharges_loop" "attackSpeculativeLoopAmplifier"
    [ ("specLoopAmplified", .int 1) ]

def neg12EmaCalibrationLoopPoisoning : QntSpec :=
  mkMutant "neg12_ema_calibration_loop_poisoning" "attackUnguardedEmaBaselineCollapse"
    [ ("dBase", .int 4) ]

def neg13OverdampedGdnMemoryAmnesia : QntSpec :=
  mkMutant "neg13_overdamped_gdn_memory_amnesia" "attackOverdampedGdnAmnesia"
    [ ("rhoMinQ10", .int 0) ]

def neg14UnclosedStopCorruptsParser : QntSpec :=
  mkMutant "neg14_unclosed_stop_corrupts_parser" "attackRawTruncationUnclosedSpan"
    [ ("openDelimDepth", .int 3), ("stopped", .int 1) ]

def neg15UnvalidatedDynamicConfigDisablesGov : QntSpec :=
  mkMutant "neg15_unvalidated_dynamic_config_disables_gov" "attackOutOfEnvelopeDynamicConfig"
    [ ("configEnvelopeValid", .int 0) ]

theorem neg1_preserves_oracle :
    neg1Fp32WithoutContractionStandingWave.vars = positiveSpec.vars ∧
    neg1Fp32WithoutContractionStandingWave.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg2_preserves_oracle :
    neg2UnflooredPostNormGainBlowup.vars = positiveSpec.vars ∧
    neg2UnflooredPostNormGainBlowup.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg3_preserves_oracle :
    neg3AnisotropicStaticFwhtThreshold.vars = positiveSpec.vars ∧
    neg3AnisotropicStaticFwhtThreshold.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg4_preserves_oracle :
    neg4ExtraLookaheadWaveHalvesTps.vars = positiveSpec.vars ∧
    neg4ExtraLookaheadWaveHalvesTps.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg5_preserves_oracle :
    neg5GlobalNoveltyEvictsPromptAnchor.vars = positiveSpec.vars ∧
    neg5GlobalNoveltyEvictsPromptAnchor.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg6_preserves_oracle :
    neg6RollbackPastCommittedEgress.vars = positiveSpec.vars ∧
    neg6RollbackPastCommittedEgress.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg7_preserves_oracle :
    neg7KvGdnEpochDesyncOnRollback.vars = positiveSpec.vars ∧
    neg7KvGdnEpochDesyncOnRollback.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg8_preserves_oracle :
    neg8UnboundedExcisionLivelock.vars = positiveSpec.vars ∧
    neg8UnboundedExcisionLivelock.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg9_preserves_oracle :
    neg9IntrusiveHeadDampingKernelFork.vars = positiveSpec.vars ∧
    neg9IntrusiveHeadDampingKernelFork.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg10_preserves_oracle :
    neg10UnscopedEndorserVetoesOpenProse.vars = positiveSpec.vars ∧
    neg10UnscopedEndorserVetoesOpenProse.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg11_preserves_oracle :
    neg11SuffixDrafterTurbochargesLoop.vars = positiveSpec.vars ∧
    neg11SuffixDrafterTurbochargesLoop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg12_preserves_oracle :
    neg12EmaCalibrationLoopPoisoning.vars = positiveSpec.vars ∧
    neg12EmaCalibrationLoopPoisoning.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg13_preserves_oracle :
    neg13OverdampedGdnMemoryAmnesia.vars = positiveSpec.vars ∧
    neg13OverdampedGdnMemoryAmnesia.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg14_preserves_oracle :
    neg14UnclosedStopCorruptsParser.vars = positiveSpec.vars ∧
    neg14UnclosedStopCorruptsParser.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

theorem neg15_preserves_oracle :
    neg15UnvalidatedDynamicConfigDisablesGov.vars = positiveSpec.vars ∧
    neg15UnvalidatedDynamicConfigDisablesGov.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _

/-! ## 4. Packaged `QntArtifact` for Zero-Drift Emission -/

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_abliterated_dynamical_stability_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsAbliteratedDynamicalStabilitySpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + 15 oracle-preserving delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1Fp32WithoutContractionStandingWave,
      neg2UnflooredPostNormGainBlowup,
      neg3AnisotropicStaticFwhtThreshold,
      neg4ExtraLookaheadWaveHalvesTps,
      neg5GlobalNoveltyEvictsPromptAnchor,
      neg6RollbackPastCommittedEgress,
      neg7KvGdnEpochDesyncOnRollback,
      neg8UnboundedExcisionLivelock,
      neg9IntrusiveHeadDampingKernelFork,
      neg10UnscopedEndorserVetoesOpenProse,
      neg11SuffixDrafterTurbochargesLoop,
      neg12EmaCalibrationLoopPoisoning,
      neg13OverdampedGdnMemoryAmnesia,
      neg14UnclosedStopCorruptsParser,
      neg15UnvalidatedDynamicConfigDisablesGov ]
  deltaBase := some "ics_abliterated_dynamical_stability_base"

end Kontinuum.QuintProjection.IcsAbliteratedDynamicalStability
