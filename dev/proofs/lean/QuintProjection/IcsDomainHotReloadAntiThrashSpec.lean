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
  rebalanceThrashErr     : Nat
  refineThrashErr        : Nat
  missedDefeatReclaimErr : Nat
  pressureFillErr        : Nat
  singleCbFloorDropErr   : Nat
  emptyHoleReclaimErr    : Nat
  syncBindOverflowErr    : Nat
  doubleReloaderDriftErr : Nat

inductive DomainHotReloadEffect where
  | advanceTurnRebalance
  | observeNewScopeRefine
  | domainSwitchAscentReclaim
  | premountUnderPressure
  | premountInramCalmFull
  | boundedReconcileSingleAuth

def dhtInv (s : DomainHotReloadState) : Prop :=
  s.minLayerCap ≥ 54 ∧
  s.liveHotSlots ≥ 54 ∧
  s.syncBindsPerLayer ≤ 4 ∧
  (s.pressureLevel > 0 → s.premountFilled = 0) ∧
  s.rebalanceThrashErr = 0 ∧
  s.refineThrashErr = 0 ∧
  s.missedDefeatReclaimErr = 0 ∧
  s.pressureFillErr = 0 ∧
  s.singleCbFloorDropErr = 0 ∧
  s.emptyHoleReclaimErr = 0 ∧
  s.syncBindOverflowErr = 0 ∧
  s.doubleReloaderDriftErr = 0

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
      { s with turnSeq := s.turnSeq + 1, syncBindsPerLayer := 4 }

@[instance_reducible]
def dhtProtocol : Protocol DomainHotReloadState DomainHotReloadEffect where
  inv := dhtInv
  authorized := dhtAuth
  transition := fun s e s' => s' = dhtTransition s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    unfold dhtInv at hInv ⊢
    rcases hInv with ⟨hCap, hLive, hSync, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    cases e <;> simp only [dhtTransition]
    · exact ⟨by omega, hLive, hSync, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    · exact ⟨hCap, hLive, hSync, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    · exact ⟨hCap, Nat.le_max_left 54 s.liveHotSlots, hSync, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    · exact ⟨hCap, hLive, hSync, by intro _; trivial, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    · by_cases hC : s.pressureLevel = 0
      · simp only [decide_eq_true hC, ↓reduceIte]
        exact ⟨hCap, hLive, hSync, by intro h; omega, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
      · simp only [decide_eq_false hC, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hCap, hLive, hSync, by intro _; trivial, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩
    · exact ⟨hCap, hLive, by omega, hPr, hE1, hE2, hE3, hE4, hE5, hE6, hE7, hE8⟩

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
                .call "premountUnderPressure" [],
                .expect (.conj
                  [ (QntExpr.int 54).le (v "minLayerCap"),
                    (QntExpr.int 54).le (v "liveHotSlots"),
                    (v "syncBindsPerLayer").le (.int 4),
                    ((v "pressureLevel").eq (.int 0)).or ((v "premountFilled").eq (.int 0)),
                    (v "rebalanceThrashErr").eq (.int 0),
                    (v "refineThrashErr").eq (.int 0),
                    (v "missedDefeatReclaimErr").eq (.int 0),
                    (v "pressureFillErr").eq (.int 0),
                    (v "singleCbFloorDropErr").eq (.int 0),
                    (v "emptyHoleReclaimErr").eq (.int 0),
                    (v "syncBindOverflowErr").eq (.int 0),
                    (v "doubleReloaderDriftErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "invMinLayerCapSingleCb",
            expr := (QntExpr.int 54).le (v "minLayerCap") },
          { name := "invLiveHotZeroHoleFloor",
            expr := (QntExpr.int 54).le (v "liveHotSlots") },
          { name := "invSyncBindPerLayerBounded",
            expr := (v "syncBindsPerLayer").le (.int 4) },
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
            expr := (v "doubleReloaderDriftErr").eq (.int 0) } ],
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
                ("syncBindsPerLayer", .int 4) ] },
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
          { name := "rebalanceThrashErr",     ty := .int, init := .int 0 },
          { name := "refineThrashErr",        ty := .int, init := .int 0 },
          { name := "missedDefeatReclaimErr", ty := .int, init := .int 0 },
          { name := "pressureFillErr",        ty := .int, init := .int 0 },
          { name := "singleCbFloorDropErr",   ty := .int, init := .int 0 },
          { name := "emptyHoleReclaimErr",    ty := .int, init := .int 0 },
          { name := "syncBindOverflowErr",    ty := .int, init := .int 0 },
          { name := "doubleReloaderDriftErr", ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_domain_hot_reload_anti_thrash_spec")

/-! ## 3. 8 Oracle-Preserving Adversarial Delta Mutants (`RED-NEG-DHT-1..8`) -/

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
      neg8DoubleReloaderDrift ]
  deltaBase := some "ics_domain_hot_reload_anti_thrash_base"

end Kontinuum.QuintProjection.IcsDomainHotReloadAntiThrash
