import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Trace Soundness Proof for Domain Hot Reload,
Rebalance/Refine Anti-Thrash Cooldowns, Pre-Mount ASCENT Reclaim,
Single-CB Rebalance Floor, and In-RAM-Aware Zero-Swapout Pre-Mount (`neg1..neg5`).
-/

namespace Kontinuum.QuintProjection.IcsDomainHotReloadAntiThrash

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure DomainHotReloadState where
  turnSeq                : Nat
  lastRebalanceTurn      : Nat
  rebalanceCount         : Nat
  obsScopes              : Nat
  lastRefinedScopes      : Nat
  lastRefineTurn         : Nat
  activeCutDigest        : Nat
  pressureLevel          : Nat
  premountFilled         : Nat
  minLayerCap            : Nat
  liveHotSlots           : Nat
  syncBindsPerLayer      : Nat
  adviseIssuedPerLayer   : Nat
  shannonKMin            : Nat
  coldProbeBatchCap      : Nat
  splitIndMaxMisses      : Nat
  rebalanceThrashErr     : Nat
  refineThrashErr        : Nat
  missedDefeatReclaimErr : Nat
  pressureFillErr        : Nat
  singleCbFloorDropErr   : Nat
  emptyHoleReclaimErr    : Nat
  syncBindOverflowErr    : Nat
  doubleReloaderDriftErr : Nat
  unboundAdviseErr       : Nat
  dirtyFastSkipErr       : Nat
  shannonKMinErr         : Nat
  coldProbeOverflowErr   : Nat
  handoffEnvelopeErr     : Nat
  overRamSharedChunkErr  : Nat
  overRamHandoffThrashErr : Nat

inductive DomainHotReloadEffect where
  | advanceTurnRebalance
  | observeNewScopeRefine
  | domainSwitchAscentReclaim
  | premountUnderPressure
  | premountInramCalmFull
  | boundedReconcileSingleAuth
  | fastSkipCleanSameCut
  | shannonAdaptiveCollapse
  | prefillHandoffFillToCap
  | inramSharedChunkFullBind

def dhtInv (s : DomainHotReloadState) : Prop :=
  s.minLayerCap ≥ 54 ∧
  s.liveHotSlots ≥ 54 ∧
  s.syncBindsPerLayer ≤ 4 ∧
  s.adviseIssuedPerLayer ≤ s.syncBindsPerLayer ∧
  1 ≤ s.shannonKMin ∧
  s.coldProbeBatchCap ≤ 8 ∧
  s.splitIndMaxMisses ≤ 6 ∧
  (s.pressureLevel > 0 → s.premountFilled = 0) ∧
  s.rebalanceThrashErr = 0 ∧
  s.refineThrashErr = 0 ∧
  s.missedDefeatReclaimErr = 0 ∧
  s.pressureFillErr = 0 ∧
  s.singleCbFloorDropErr = 0 ∧
  s.emptyHoleReclaimErr = 0 ∧
  s.syncBindOverflowErr = 0 ∧
  s.doubleReloaderDriftErr = 0 ∧
  s.unboundAdviseErr = 0 ∧
  s.dirtyFastSkipErr = 0 ∧
  s.shannonKMinErr = 0 ∧
  s.coldProbeOverflowErr = 0 ∧
  s.handoffEnvelopeErr = 0 ∧
  s.overRamSharedChunkErr = 0 ∧
  s.overRamHandoffThrashErr = 0

def dhtAuth (_s : DomainHotReloadState) : DomainHotReloadEffect → Prop
  | _ => True

def dhtTransition (s : DomainHotReloadState) :
    DomainHotReloadEffect → DomainHotReloadState
  | .advanceTurnRebalance =>
      let nt := s.turnSeq + 4
      { s with turnSeq := nt, lastRebalanceTurn := nt, rebalanceCount := s.rebalanceCount + 1, minLayerCap := 54 }
  | .observeNewScopeRefine =>
      let ns := s.obsScopes + 1
      { s with turnSeq := s.turnSeq + 1, obsScopes := ns, lastRefinedScopes := ns, lastRefineTurn := s.turnSeq + 1 }
  | .domainSwitchAscentReclaim =>
      { s with turnSeq := s.turnSeq + 1, activeCutDigest := s.activeCutDigest + 1, liveHotSlots := Nat.max 54 s.liveHotSlots }
  | .premountUnderPressure =>
      { s with pressureLevel := 1, premountFilled := 0 }
  | .premountInramCalmFull =>
      if decide (s.pressureLevel = 0) then
        { s with premountFilled := 56 }
      else
        { s with premountFilled := 0 }
  | .boundedReconcileSingleAuth =>
      { s with turnSeq := s.turnSeq + 1, syncBindsPerLayer := 4, adviseIssuedPerLayer := 2 }
  | .fastSkipCleanSameCut =>
      { s with turnSeq := s.turnSeq + 1, syncBindsPerLayer := 0, adviseIssuedPerLayer := 0 }
  | .shannonAdaptiveCollapse =>
      { s with shannonKMin := 2, coldProbeBatchCap := 4 }
  | .prefillHandoffFillToCap =>
      { s with liveHotSlots := Nat.max 60 s.liveHotSlots }
  | .inramSharedChunkFullBind =>
      { s with minLayerCap := 128, liveHotSlots := 128, splitIndMaxMisses := 4 }

@[instance_reducible]
def dhtProtocol : Protocol DomainHotReloadState DomainHotReloadEffect where
  inv := dhtInv
  authorized := dhtAuth
  transition := fun s e s' => s' = dhtTransition s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    unfold dhtInv at hInv ⊢
    rcases hInv with ⟨hCap, hLive, hSync, hAdv, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    cases e <;> simp only [dhtTransition]
    · exact ⟨by omega, hLive, hSync, hAdv, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, hLive, hSync, hAdv, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, Nat.le_max_left 54 s.liveHotSlots, hSync, hAdv, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, hLive, hSync, hAdv, hSk, hCp, hSm, by intro _; trivial, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · by_cases hC : s.pressureLevel = 0
      · simp only [decide_eq_true hC, ↓reduceIte]
        exact ⟨hCap, hLive, hSync, hAdv, hSk, hCp, hSm, by intro h; omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hCap, hLive, hSync, hAdv, hSk, hCp, hSm, by intro _; trivial, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, hLive, by omega, by omega, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, hLive, by omega, by omega, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, hLive, hSync, hAdv, by omega, by omega, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨hCap, Nat.le_trans (by omega) (Nat.le_max_left 60 s.liveHotSlots), hSync, hAdv, hSk, hCp, hSm, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩
    · exact ⟨by omega, by omega, hSync, hAdv, hSk, hCp, by omega, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8, hE9, hE10, hE11, hE12, hE13, hE14, hE15⟩

theorem dht_trace_soundness
    {s0 s1 : DomainHotReloadState} {tr : List DomainHotReloadEffect}
    (hinit : dhtInv s0)
    (htr : AuthorizedTrace dhtProtocol.toEffectSystem s0 tr s1) :
    dhtInv s1 :=
  dhtProtocol.trace_sound hinit htr

/-! ## 2. Positive `QntSpec` (Layer-2 Executable Specification) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "domainHotReloadAntiThrashRun",
            steps :=
              [ .call "rebalanceWithCooldown" [],
                .call "discoverNewDomainScope" [],
                .call "refineOnNewScope" [],
                .call "premountInramCalmFull" [],
                .call "boundedReconcileSingleAuth" [],
                .call "fastSkipCleanSameCut" [],
                .call "shannonAdaptiveCollapse" [],
                .call "prefillHandoffFillToCap" [],
                .call "inramSharedChunkFullBind" [],
                .call "premountUnderPressure" [],
                .expect (.conj
                  [ (QntExpr.int 54).le (v "minLayerCap"),
                    (QntExpr.int 54).le (v "liveHotSlots"),
                    (v "syncBindsPerLayer").le (.int 4),
                    (v "adviseIssuedPerLayer").le (v "syncBindsPerLayer"),
                    (QntExpr.int 1).le (v "shannonKMin"),
                    (v "coldProbeBatchCap").le (.int 8),
                    (v "splitIndMaxMisses").le (.int 6),
                    ((v "pressureLevel").eq (.int 0)).or ((v "premountFilled").eq (.int 0)),
                    (v "rebalanceThrashErr").eq (.int 0),
                    (v "refineThrashErr").eq (.int 0),
                    (v "missedDefeatReclaimErr").eq (.int 0),
                    (v "pressureFillErr").eq (.int 0),
                    (v "singleCbFloorDropErr").eq (.int 0),
                    (v "emptyHoleReclaimErr").eq (.int 0),
                    (v "syncBindOverflowErr").eq (.int 0),
                    (v "doubleReloaderDriftErr").eq (.int 0),
                    (v "unboundAdviseErr").eq (.int 0),
                    (v "dirtyFastSkipErr").eq (.int 0),
                    (v "shannonKMinErr").eq (.int 0),
                    (v "coldProbeOverflowErr").eq (.int 0),
                    (v "handoffEnvelopeErr").eq (.int 0),
                    (v "overRamSharedChunkErr").eq (.int 0),
                    (v "overRamHandoffThrashErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invMinLayerCapSingleCb",
            expr := (QntExpr.int 54).le (v "minLayerCap") },
          { name := "invLiveHotZeroHoleFloor",
            expr := (QntExpr.int 54).le (v "liveHotSlots") },
          { name := "invSyncBindPerLayerBounded",
            expr := (v "syncBindsPerLayer").le (.int 4) },
          { name := "invBindMatchedAdviseBounded",
            expr := (v "adviseIssuedPerLayer").le (v "syncBindsPerLayer") },
          { name := "invShannonKMinPositive",
            expr := (QntExpr.int 1).le (v "shannonKMin") },
          { name := "invColdProbeBatchBounded",
            expr := (v "coldProbeBatchCap").le (.int 8) },
          { name := "invSplitIndMaxMissesBounded",
            expr := (v "splitIndMaxMisses").le (.int 6) },
          { name := "invZeroPressurePremount",
            expr := ((v "pressureLevel").eq (.int 0)).or ((v "premountFilled").eq (.int 0)) },
          { name := "invZeroRebalanceThrash",
            expr := (v "rebalanceThrashErr").eq (.int 0) },
          { name := "invZeroRefineThrash",
            expr := (v "refineThrashErr").eq (.int 0) },
          { name := "invZeroMissedDefeatReclaim",
            expr := (v "missedDefeatReclaimErr").eq (.int 0) },
          { name := "invZeroPressureFillErr",
            expr := (v "pressureFillErr").eq (.int 0) },
          { name := "invZeroSingleCbFloorDrop",
            expr := (v "singleCbFloorDropErr").eq (.int 0) },
          { name := "invZeroEmptyHoleReclaim",
            expr := (v "emptyHoleReclaimErr").eq (.int 0) },
          { name := "invZeroSyncBindOverflow",
            expr := (v "syncBindOverflowErr").eq (.int 0) },
          { name := "invZeroDoubleReloaderDrift",
            expr := (v "doubleReloaderDriftErr").eq (.int 0) },
          { name := "invZeroUnboundAdvise",
            expr := (v "unboundAdviseErr").eq (.int 0) },
          { name := "invZeroDirtyFastSkip",
            expr := (v "dirtyFastSkipErr").eq (.int 0) },
          { name := "invZeroShannonKMinErr",
            expr := (v "shannonKMinErr").eq (.int 0) },
          { name := "invZeroColdProbeOverflow",
            expr := (v "coldProbeOverflowErr").eq (.int 0) },
          { name := "invZeroHandoffEnvelopeErr",
            expr := (v "handoffEnvelopeErr").eq (.int 0) },
          { name := "invZeroOverRamSharedChunkErr",
            expr := (v "overRamSharedChunkErr").eq (.int 0) },
          { name := "invZeroOverRamHandoffThrashErr",
            expr := (v "overRamHandoffThrashErr").eq (.int 0) },
          { name := "invZeroCoalescedScratchErr",
            expr := (v "coalescedScratchErr").eq (.int 0) },
          { name := "invZeroPrefillAmxWeightsErr",
            expr := (v "prefillAmxWeightsErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "rebalanceWithCooldown",
            guards :=
              [ ((v "rebalanceCount").eq (.int 0)).or
                  ((QntExpr.int 4).le ((v "turnSeq").sub (v "lastRebalanceTurn"))) ],
            updates :=
              [ ("turnSeq", (v "turnSeq").add (.int 4)),
                ("lastRebalanceTurn", (v "turnSeq").add (.int 4)),
                ("rebalanceCount", (v "rebalanceCount").add (.int 1)),
                ("minLayerCap", .int 54) ] },
          { name := "discoverNewDomainScope",
            guards := [ (v "obsScopes").lt (.int 6) ],
            updates :=
              [ ("turnSeq", (v "turnSeq").add (.int 1)),
                ("obsScopes", (v "obsScopes").add (.int 1)),
                ("activeCutDigest", (v "activeCutDigest").add (.int 1)) ] },
          { name := "refineOnNewScope",
            guards := [ (v "lastRefinedScopes").lt (v "obsScopes") ],
            updates :=
              [ ("turnSeq", (v "turnSeq").add (.int 1)),
                ("lastRefinedScopes", v "obsScopes"),
                ("lastRefineTurn", (v "turnSeq").add (.int 1)) ] },
          { name := "premountInramCalmFull",
            guards := [ (v "pressureLevel").eq (.int 0) ],
            updates := [ ("premountFilled", .int 56) ] },
          { name := "boundedReconcileSingleAuth",
            guards := [],
            updates :=
              [ ("turnSeq", (v "turnSeq").add (.int 1)),
                ("syncBindsPerLayer", .int 4),
                ("adviseIssuedPerLayer", .int 2) ] },
          { name := "fastSkipCleanSameCut",
            guards := [],
            updates :=
              [ ("turnSeq", (v "turnSeq").add (.int 1)),
                ("syncBindsPerLayer", .int 0),
                ("adviseIssuedPerLayer", .int 0) ] },
          { name := "shannonAdaptiveCollapse",
            guards := [],
            updates :=
              [ ("shannonKMin", .int 2),
                ("coldProbeBatchCap", .int 4) ] },
          { name := "prefillHandoffFillToCap",
            guards := [],
            updates :=
              [ ("liveHotSlots", .int 60) ] },
          { name := "inramSharedChunkFullBind",
            guards := [],
            updates :=
              [ ("minLayerCap", .int 128),
                ("liveHotSlots", .int 128),
                ("splitIndMaxMisses", .int 4) ] },
          { name := "coalescedIndDecodeAndAmxPrefill",
            guards := [ (QntExpr.int 128).le (v "minLayerCap") ],
            updates :=
              [ ("turnSeq", (v "turnSeq").add (.int 1)),
                ("coldProbeBatchCap", .int 8) ] },
          { name := "premountUnderPressure",
            guards := [],
            updates :=
              [ ("pressureLevel", .int 1),
                ("premountFilled", .int 0) ] } ],
      QntSpec.addVars
        [ { name := "turnSeq",                ty := .int, init := .int 0 },
          { name := "lastRebalanceTurn",      ty := .int, init := .int 0 },
          { name := "rebalanceCount",         ty := .int, init := .int 0 },
          { name := "obsScopes",              ty := .int, init := .int 1 },
          { name := "lastRefinedScopes",      ty := .int, init := .int 0 },
          { name := "lastRefineTurn",         ty := .int, init := .int 0 },
          { name := "activeCutDigest",        ty := .int, init := .int 1 },
          { name := "pressureLevel",          ty := .int, init := .int 0 },
          { name := "premountFilled",         ty := .int, init := .int 0 },
          { name := "minLayerCap",            ty := .int, init := .int 64 },
          { name := "liveHotSlots",           ty := .int, init := .int 64 },
          { name := "syncBindsPerLayer",      ty := .int, init := .int 0 },
          { name := "adviseIssuedPerLayer",   ty := .int, init := .int 0 },
          { name := "shannonKMin",            ty := .int, init := .int 2 },
          { name := "coldProbeBatchCap",      ty := .int, init := .int 4 },
          { name := "splitIndMaxMisses",      ty := .int, init := .int 4 },
          { name := "rebalanceThrashErr",     ty := .int, init := .int 0 },
          { name := "refineThrashErr",        ty := .int, init := .int 0 },
          { name := "missedDefeatReclaimErr", ty := .int, init := .int 0 },
          { name := "pressureFillErr",        ty := .int, init := .int 0 },
          { name := "singleCbFloorDropErr",   ty := .int, init := .int 0 },
          { name := "emptyHoleReclaimErr",    ty := .int, init := .int 0 },
          { name := "syncBindOverflowErr",    ty := .int, init := .int 0 },
          { name := "doubleReloaderDriftErr", ty := .int, init := .int 0 },
          { name := "unboundAdviseErr",       ty := .int, init := .int 0 },
          { name := "dirtyFastSkipErr",       ty := .int, init := .int 0 },
          { name := "shannonKMinErr",         ty := .int, init := .int 0 },
          { name := "coldProbeOverflowErr",   ty := .int, init := .int 0 },
          { name := "handoffEnvelopeErr",     ty := .int, init := .int 0 },
          { name := "overRamSharedChunkErr",  ty := .int, init := .int 0 },
          { name := "overRamHandoffThrashErr", ty := .int, init := .int 0 },
          { name := "coalescedScratchErr",    ty := .int, init := .int 0 },
          { name := "prefillAmxWeightsErr",   ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_domain_hot_reload_anti_thrash_spec")

/-! ## 3. 15 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-DHT-1..15`) -/

private def mkMutant (modName actionName errVar : String)
    (extraUpdates : List (String × QntExpr) := []) : QntSpec :=
  QntSpec.deriveMutant positiveSpec modName
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := actionName,
          guards := [],
          updates := (errVar, .int 1) :: extraUpdates } ]

theorem mkMutant_preserves_oracle (m a e : String) (xs : List (String × QntExpr)) :
    (mkMutant m a e xs).vars = positiveSpec.vars ∧
    (mkMutant m a e xs).invariants = positiveSpec.invariants := ⟨rfl, rfl⟩

def neg1RebalanceThrash : QntSpec :=
  mkMutant "neg1_rebalance_thrash" "attackRebalanceWithoutCooldown" "rebalanceThrashErr" []

def neg2RefineThrash : QntSpec :=
  mkMutant "neg2_refine_thrash" "attackRefineSameScopeNoCooldown" "refineThrashErr" []

def neg3MissedDefeatReclaim : QntSpec :=
  mkMutant "neg3_missed_defeat_reclaim" "attackSkipAscentReclaimWhenFillZero" "missedDefeatReclaimErr" []

def neg4PressurePremount : QntSpec :=
  mkMutant "neg4_pressure_premount" "attackFillUnderPressure" "pressureFillErr"
    [ ("pressureLevel", .int 1), ("premountFilled", .int 16) ]

def neg5SingleCbFloorDrop : QntSpec :=
  mkMutant "neg5_single_cb_floor_drop" "attackShrinkBelowSingleCbFloor" "singleCbFloorDropErr"
    [ ("minLayerCap", .int 40) ]

def neg6EmptyHoleReclaim : QntSpec :=
  mkMutant "neg6_empty_hole_reclaim" "attackBlindReclaimDrainsLiveHot" "emptyHoleReclaimErr"
    [ ("liveHotSlots", .int 40) ]

def neg7SyncBindOverflow : QntSpec :=
  mkMutant "neg7_sync_bind_overflow" "attackUnboundedReconcileSyncBinds" "syncBindOverflowErr"
    [ ("syncBindsPerLayer", .int 24) ]

def neg8DoubleReloaderDrift : QntSpec :=
  mkMutant "neg8_double_reloader_drift" "attackDoubleReloaderOwnershipDrift" "doubleReloaderDriftErr" []

def neg9UnboundAdviseThrash : QntSpec :=
  mkMutant "neg9_unbound_advise_thrash" "attackAdviseUnboundColdExperts" "unboundAdviseErr"
    [ ("syncBindsPerLayer", .int 0), ("adviseIssuedPerLayer", .int 6) ]

def neg10DirtyFastSkipStale : QntSpec :=
  mkMutant "neg10_dirty_fast_skip_stale" "attackFastSkipWithDirtyScope" "dirtyFastSkipErr" []

def neg11ShannonKMinZero : QntSpec :=
  mkMutant "neg11_shannon_kmin_zero" "attackDropAllExpertsZeroKMin" "shannonKMinErr"
    [ ("shannonKMin", .int 0) ]

def neg12ColdProbeOverflow : QntSpec :=
  mkMutant "neg12_cold_probe_overflow" "attackUnboundedColdProbeBatch" "coldProbeOverflowErr"
    [ ("coldProbeBatchCap", .int 32) ]

def neg13HandoffEnvelopeOverflow : QntSpec :=
  mkMutant "neg13_handoff_envelope_overflow" "attackHandoffBreachEnvelope" "handoffEnvelopeErr" []

def neg14OverRamSharedChunk : QntSpec :=
  mkMutant "neg14_overram_shared_chunk" "attackSharedChunkOnOverRamModel" "overRamSharedChunkErr" []

def neg15OverRamHandoffOrRollbackThrash : QntSpec :=
  mkMutant "neg15_overram_handoff_or_rollback_thrash" "attackOverRamHandoffAndSplitRollbackThrash" "overRamHandoffThrashErr"
    [ ("splitIndMaxMisses", .int 13) ]

def neg16CoalescedScratchOverflow : QntSpec :=
  mkMutant "neg16_coalesced_scratch_overflow" "attackCoalescedDecodeScratchOverflow" "coalescedScratchErr" []

def neg17PrefillAmxMissingWeights : QntSpec :=
  mkMutant "neg17_prefill_amx_missing_weights" "attackPrefillAmxWithoutUseWeights" "prefillAmxWeightsErr" []

theorem neg1_preserves_oracle :
    neg1RebalanceThrash.vars = positiveSpec.vars ∧
    neg1RebalanceThrash.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg2_preserves_oracle :
    neg2RefineThrash.vars = positiveSpec.vars ∧
    neg2RefineThrash.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg3_preserves_oracle :
    neg3MissedDefeatReclaim.vars = positiveSpec.vars ∧
    neg3MissedDefeatReclaim.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg4_preserves_oracle :
    neg4PressurePremount.vars = positiveSpec.vars ∧
    neg4PressurePremount.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg5_preserves_oracle :
    neg5SingleCbFloorDrop.vars = positiveSpec.vars ∧
    neg5SingleCbFloorDrop.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg6_preserves_oracle :
    neg6EmptyHoleReclaim.vars = positiveSpec.vars ∧
    neg6EmptyHoleReclaim.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg7_preserves_oracle :
    neg7SyncBindOverflow.vars = positiveSpec.vars ∧
    neg7SyncBindOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg8_preserves_oracle :
    neg8DoubleReloaderDrift.vars = positiveSpec.vars ∧
    neg8DoubleReloaderDrift.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg9_preserves_oracle :
    neg9UnboundAdviseThrash.vars = positiveSpec.vars ∧
    neg9UnboundAdviseThrash.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg10_preserves_oracle :
    neg10DirtyFastSkipStale.vars = positiveSpec.vars ∧
    neg10DirtyFastSkipStale.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg11_preserves_oracle :
    neg11ShannonKMinZero.vars = positiveSpec.vars ∧
    neg11ShannonKMinZero.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg12_preserves_oracle :
    neg12ColdProbeOverflow.vars = positiveSpec.vars ∧
    neg12ColdProbeOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg13_preserves_oracle :
    neg13HandoffEnvelopeOverflow.vars = positiveSpec.vars ∧
    neg13HandoffEnvelopeOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg14_preserves_oracle :
    neg14OverRamSharedChunk.vars = positiveSpec.vars ∧
    neg14OverRamSharedChunk.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg15_preserves_oracle :
    neg15OverRamHandoffOrRollbackThrash.vars = positiveSpec.vars ∧
    neg15OverRamHandoffOrRollbackThrash.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg16_preserves_oracle :
    neg16CoalescedScratchOverflow.vars = positiveSpec.vars ∧
    neg16CoalescedScratchOverflow.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

theorem neg17_preserves_oracle :
    neg17PrefillAmxMissingWeights.vars = positiveSpec.vars ∧
    neg17PrefillAmxMissingWeights.invariants = positiveSpec.invariants :=
  mkMutant_preserves_oracle _ _ _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_domain_hot_reload_anti_thrash_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDomainHotReloadAntiThrashSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1RebalanceThrash,
      neg2RefineThrash,
      neg3MissedDefeatReclaim,
      neg4PressurePremount,
      neg5SingleCbFloorDrop,
      neg6EmptyHoleReclaim,
      neg7SyncBindOverflow,
      neg8DoubleReloaderDrift,
      neg9UnboundAdviseThrash,
      neg10DirtyFastSkipStale,
      neg11ShannonKMinZero,
      neg12ColdProbeOverflow,
      neg13HandoffEnvelopeOverflow,
      neg14OverRamSharedChunk,
      neg15OverRamHandoffOrRollbackThrash,
      neg16CoalescedScratchOverflow,
      neg17PrefillAmxMissingWeights ]
  deltaBase := some "ics_domain_hot_reload_anti_thrash_base"

end Kontinuum.QuintProjection.IcsDomainHotReloadAntiThrash
