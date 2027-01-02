import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Closed-Loop `OrgContext` × `ISO GQL` ×
`HolographicMoeCoRouter.` (`Plane 0` Write-Back & Cross-Tenant Fence) ×
Multi-Wave Causal `:AFTER:` `M-Cone` (`W <= 16`) × Monotone Causal Prefix-Chain
`EMUU-KV` + `GDN` Snapshot Reuse (`IcsOrgGqlHoloMconeMultiWaveSpec.lean`):
1. **Unbounded `LeanPoo.Proof.Protocol` Trace Soundness
   (`orgGqlHoloMultiWave_unbounded_trace_sound`)**:
   Proves across arbitrary unbounded `Nat` traces of:
   - Monotone causal prefix-chain `EMUU-KV` + `GDN` mount / sibling-swap fail-closed guard,
   - Cross-tenant `Plane 0` + `SLC Ring` fence & `C4RewriterStack.` `HolographicRouterTap.`
     write-back (`<= 128 B`),
   - Multi-wave causal `:AFTER:` handoff & `W <= 16` (`W <= 8` GDN) bounded dispatch,
   that ALL five error counters remain identically `0`:
   `plane0LeakErr = 0`, `gdnSwapAliasErr = 0`, `causalHandoffErr = 0`,
   `spineDropErr = 0`, and `gdnSlotOverflowErr = 0`.
2. **Composable `LeanPoo.Quint` POO `QntSpec` + 4 Kernel-Checked Oracle-Preserving
   Red-Team Delta Mutants (`QntSpec.deriveMutant` + `LeanPoo.Quint.Runner --mutants`)**.
-/

namespace Kontinuum.QuintProjection.IcsOrgGqlHoloMconeMultiWave

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure MwHoloGdnState where
  activeTenant       : Nat   -- 1 or 2
  plane0Owner        : Nat   -- 0 = cleared, else tenant ID
  slcCleared         : Bool
  gdnSlotsUsed       : Nat   -- bounded <= 3 (<< slotCap = 8)
  waveDepth          : Nat
  spineIntact        : Bool
  plane0LeakErr      : Nat
  gdnSwapAliasErr    : Nat
  causalHandoffErr   : Nat
  spineDropErr       : Nat
  gdnSlotOverflowErr : Nat

inductive MwHoloGdnEffect where
  | switchTenantAndSyncPlanes (nextTenant : Nat) (wakeAdmitted : Bool) (wakeOwner : Nat)
  | distillTapToOrgHologram (nCoords : Nat) (nAnchors : Nat)
  | mountGdnPrefixChain (swappedOrder : Bool) (nSections : Nat)
  | dispatchCausalMultiWave (waveWidth : Nat) (hasGdn : Bool) (depWave : Nat) (dstWave : Nat)
  | runSpineExactCoRoute (isSpineRow : Bool)

def mwHoloGdnInv (s : MwHoloGdnState) : Prop :=
  (s.plane0Owner = 0 ∨ s.plane0Owner = s.activeTenant) ∧
  s.gdnSlotsUsed ≤ 3 ∧
  s.spineIntact = true ∧
  s.plane0LeakErr = 0 ∧
  s.gdnSwapAliasErr = 0 ∧
  s.causalHandoffErr = 0 ∧
  s.spineDropErr = 0 ∧
  s.gdnSlotOverflowErr = 0

def mwHoloGdnAuth (_s : MwHoloGdnState) : MwHoloGdnEffect → Prop
  | .switchTenantAndSyncPlanes nextTenant _ _ => nextTenant = 1 ∨ nextTenant = 2
  | .distillTapToOrgHologram _ _ => True
  | .mountGdnPrefixChain _ _ => True
  | .dispatchCausalMultiWave _ _ _ _ => True
  | .runSpineExactCoRoute _ => True

def mwHoloGdnNext (s : MwHoloGdnState) : MwHoloGdnEffect → MwHoloGdnState
  | .switchTenantAndSyncPlanes nextTenant wakeAdmitted wakeOwner =>
      let newOwner := if wakeAdmitted && (wakeOwner == nextTenant) then nextTenant else 0
      { s with
          activeTenant := nextTenant
          plane0Owner  := newOwner
          slcCleared   := true }
  | .distillTapToOrgHologram _ _ =>
      { s with plane0Owner := s.activeTenant }
  | .mountGdnPrefixChain swappedOrder nSections =>
      let slots := if nSections = 0 then 0 else if nSections = 1 then 1 else if nSections ≥ 5 then 3 else 2
      if swappedOrder then
        -- Fail-closed on sibling swap (`[RED-NEG 97]`): fall back to Anchor slot (1 slot), 0 alias!
        { s with gdnSlotsUsed := 1 }
      else
        { s with gdnSlotsUsed := slots }
  | .dispatchCausalMultiWave waveWidth hasGdn depWave dstWave =>
      let cap := if hasGdn then 8 else 16
      if waveWidth ≥ 1 && waveWidth ≤ cap && depWave < dstWave then
        { s with waveDepth := dstWave }
      else
        s
  | .runSpineExactCoRoute _ =>
      { s with spineIntact := true }

@[instance_reducible]
def mwHoloGdnProtocol : Protocol MwHoloGdnState MwHoloGdnEffect where
  inv        := mwHoloGdnInv
  authorized := mwHoloGdnAuth
  transition := fun s e s' => s' = mwHoloGdnNext s e
  step_sound := by
    intro s e s' hinv hauth htr
    subst htr
    rcases hinv with ⟨hOwn, hGdn, hSp, hP0, hSw, hCh, hSd, hOv⟩
    cases e with
    | switchTenantAndSyncPlanes nextTenant wakeAdmitted wakeOwner =>
        simp only [mwHoloGdnInv, mwHoloGdnNext]
        refine ⟨?_, hGdn, hSp, hP0, hSw, hCh, hSd, hOv⟩
        by_cases h : (wakeAdmitted && (wakeOwner == nextTenant)) = true
        · simp [h]
        · simp [h]
    | distillTapToOrgHologram nCoords nAnchors =>
        simp [mwHoloGdnInv, mwHoloGdnNext, hGdn, hSp, hP0, hSw, hCh, hSd, hOv]
    | mountGdnPrefixChain swappedOrder nSections =>
        simp only [mwHoloGdnInv, mwHoloGdnNext]
        cases swappedOrder <;> simp only [Bool.false_eq_true, ↓reduceIte]
        · refine ⟨hOwn, ?_, hSp, hP0, hSw, hCh, hSd, hOv⟩
          by_cases h0 : nSections = 0
          · simp [h0]
          · by_cases h1 : nSections = 1
            · simp [h1]
            · by_cases h5 : nSections ≥ 5
              · simp [h0, h1, h5]
              · simp [h0, h1, h5]
        · exact ⟨hOwn, by omega, hSp, hP0, hSw, hCh, hSd, hOv⟩
    | dispatchCausalMultiWave waveWidth hasGdn depWave dstWave =>
        simp only [mwHoloGdnInv, mwHoloGdnNext]
        by_cases h : (decide (waveWidth ≥ 1) && decide (waveWidth ≤ if hasGdn = true then 8 else 16) && decide (depWave < dstWave)) = true
        · simp [h, hOwn, hGdn, hSp, hP0, hSw, hCh, hSd, hOv]
        · simp [h, hOwn, hGdn, hSp, hP0, hSw, hCh, hSd, hOv]
    | runSpineExactCoRoute isSpineRow =>
        simp [mwHoloGdnInv, mwHoloGdnNext, hOwn, hGdn, hP0, hSw, hCh, hSd, hOv]

def mwHoloGdnInit : MwHoloGdnState where
  activeTenant       := 1
  plane0Owner        := 0
  slcCleared         := true
  gdnSlotsUsed       := 0
  waveDepth          := 0
  spineIntact        := true
  plane0LeakErr      := 0
  gdnSwapAliasErr    := 0
  causalHandoffErr   := 0
  spineDropErr       := 0
  gdnSlotOverflowErr := 0

theorem mwHoloGdnInit_inv : mwHoloGdnInv mwHoloGdnInit := by
  simp [mwHoloGdnInv, mwHoloGdnInit]

/-- Unbounded inductive trace soundness over arbitrary sequences of tenant switches,
    live tap distillations, GDN prefix-chain mounts, multi-wave causal `:AFTER:` dispatches,
    and spine-exact co-routing waves. -/
theorem orgGqlHoloMultiWave_unbounded_trace_sound
    {s0 s1 : MwHoloGdnState} {tr : List MwHoloGdnEffect}
    (hinit : mwHoloGdnProtocol.inv s0)
    (htr : AuthorizedTrace mwHoloGdnProtocol.toEffectSystem s0 tr s1) :
    mwHoloGdnInv s1 :=
  mwHoloGdnProtocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "closedLoopMultiWaveTenantAndGdnRun",
            steps :=
              [ .call "actMountGdnPrefixChain" [],
                .expect (.conj [(v "gdnSlotsUsed").eq (.int 3), v "invAll"]),
                .call "actDistillTapWriteBack" [],
                .expect (.conj [(v "plane0Owner").eq (.int 1), v "invAll"]),
                .call "actDispatchCausalWave1" [],
                .expect (.conj [(v "waveDepth").eq (.int 1), (v "lastWaveWidth").eq (.int 16), v "invAll"]),
                .call "actSwitchTenantFailClosedClear" [],
                .expect (.conj [(v "activeTenant").eq (.int 2), (v "plane0Owner").eq (.int 0), v "slcCleared", v "invAll"]),
                .call "actRejectGdnSiblingSwap" [],
                .expect (.conj [(v "gdnSlotsUsed").eq (.int 1), (v "gdnSwapAliasErr").eq (.int 0), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invPlane0TenantFence",
            expr := .or ((v "plane0Owner").eq (.int 0)) ((v "plane0Owner").eq (v "activeTenant")) },
          { name := "invPlane0ZeroLeak",
            expr := (v "plane0LeakErr").eq (.int 0) },
          { name := "invGdnNonCommutativeSafe",
            expr := (v "gdnSwapAliasErr").eq (.int 0) },
          { name := "invGdnSlotPoolBounded",
            expr := .and ((v "gdnSlotsUsed").le (.int 3)) ((v "gdnSlotOverflowErr").eq (.int 0)) },
          { name := "invCausalHandoffPastOnly",
            expr := (v "causalHandoffErr").eq (.int 0) },
          { name := "invSpineZeroUlpExact",
            expr := .and (v "spineIntact") ((v "spineDropErr").eq (.int 0)) },
          { name := "invWaveWidthBounded",
            expr := (v "lastWaveWidth").le (.int 16) } ],
      QntSpec.addActions
        [ { name := "actMountGdnPrefixChain",
            guards := [(v "gdnSlotsUsed").le (.int 3)],
            updates :=
              [ ("gdnSlotsUsed", .int 3),
                ("gdnSlotOverflowErr", v "gdnSlotOverflowErr") ] },
          { name := "actRejectGdnSiblingSwap",
            guards := [(v "gdnSwapAliasErr").eq (.int 0)],
            updates :=
              [ ("gdnSlotsUsed", .int 1),
                ("gdnSwapAliasErr", v "gdnSwapAliasErr") ] },
          { name := "actDistillTapWriteBack",
            guards := [v "spineIntact"],
            updates :=
              [ ("plane0Owner", v "activeTenant"),
                ("slcCleared", .bool false) ] },
          { name := "actSwitchTenantFailClosedClear",
            guards := [(v "activeTenant").eq (.int 1)],
            updates :=
              [ ("activeTenant", .int 2),
                ("plane0Owner", .int 0),
                ("slcCleared", .bool true) ] },
          { name := "actSwitchBackTenant1Warm",
            guards := [(v "activeTenant").eq (.int 2)],
            updates :=
              [ ("activeTenant", .int 1),
                ("plane0Owner", .int 1),
                ("slcCleared", .bool true) ] },
          { name := "actDispatchCausalWave1",
            guards := [(v "waveDepth").lt (.int 4)],
            updates :=
              [ ("waveDepth", (v "waveDepth").add (.int 1)),
                ("lastWaveWidth", .int 16),
                ("causalHandoffErr", v "causalHandoffErr") ] } ],
      QntSpec.addVars
        [ { name := "activeTenant",       ty := .int,  init := .int 1 },
          { name := "plane0Owner",        ty := .int,  init := .int 0 },
          { name := "slcCleared",         ty := .bool, init := .bool true },
          { name := "gdnSlotsUsed",       ty := .int,  init := .int 0 },
          { name := "waveDepth",          ty := .int,  init := .int 0 },
          { name := "lastWaveWidth",      ty := .int,  init := .int 8 },
          { name := "spineIntact",        ty := .bool, init := .bool true },
          { name := "plane0LeakErr",      ty := .int,  init := .int 0 },
          { name := "gdnSwapAliasErr",    ty := .int,  init := .int 0 },
          { name := "causalHandoffErr",   ty := .int,  init := .int 0 },
          { name := "spineDropErr",       ty := .int,  init := .int 0 },
          { name := "gdnSlotOverflowErr", ty := .int,  init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "MAX_DENSE_LANES", value := .int 16 },
          { name := "MAX_GDN_LANES",   value := .int 8 },
          { name := "GDN_SLOT_CAP",    value := .int 8 } ] ]
    (QntSpec.empty "ics_org_gql_holo_mcone_multiwave_spec")

/-! ## 3. Four Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def neg1CrossTenantPlane0Bleed : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_cross_tenant_plane0_bleed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggySwitchTenantKeepsPlane0",
          guards := [(v "activeTenant").eq (.int 1)],
          updates :=
            [ ("activeTenant", .int 2),
              ("plane0Owner", .int 1),
              ("plane0LeakErr", (v "plane0LeakErr").add (.int 1)) ] } ]

def neg2GdnSwapFalseHit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_gdn_swap_false_hit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCommutativeGdnLookup",
          guards := [(v "gdnSwapAliasErr").eq (.int 0)],
          updates :=
            [ ("gdnSwapAliasErr", (v "gdnSwapAliasErr").add (.int 1)) ] } ]

def neg3OutOfOrderCausalHandoff : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_out_of_order_causal_handoff"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyInjectUnverifiedFutureSibling",
          guards := [(v "waveDepth").lt (.int 4)],
          updates :=
            [ ("waveDepth", (v "waveDepth").add (.int 1)),
              ("causalHandoffErr", (v "causalHandoffErr").add (.int 1)) ] } ]

def neg4SpineDroppedByCoRouter : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_spine_dropped_by_corouter"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPruneSpineExpert",
          guards := [v "spineIntact"],
          updates :=
            [ ("spineIntact", .bool false),
              ("spineDropErr", (v "spineDropErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1CrossTenantPlane0Bleed.vars = positiveSpec.vars ∧
    neg1CrossTenantPlane0Bleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2GdnSwapFalseHit.vars = positiveSpec.vars ∧
    neg2GdnSwapFalseHit.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3OutOfOrderCausalHandoff.vars = positiveSpec.vars ∧
    neg3OutOfOrderCausalHandoff.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4SpineDroppedByCoRouter.vars = positiveSpec.vars ∧
    neg4SpineDroppedByCoRouter.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_org_gql_holo_mcone_multiwave_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgGqlHoloMconeMultiWaveSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1CrossTenantPlane0Bleed,
      neg2GdnSwapFalseHit,
      neg3OutOfOrderCausalHandoff,
      neg4SpineDroppedByCoRouter ]
  deltaBase := some "ics_org_gql_holo_mcone_multiwave_base"

end Kontinuum.QuintProjection.IcsOrgGqlHoloMconeMultiWave
