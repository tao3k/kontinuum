import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` POO Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 9C:
`Hardware exclude_mask Zero-Re-Prefill Retraction in Uncompressed EMUU-KV ×
K=1 M-Cone Multi-Hole Acceleration × Cross-Session .org SSOT Persistence of
Calibrated LLM Enrichments` (`IcsHardwareExcludeMconeOrgEnrichSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsHardwareExcludeMconeOrgEnrich

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure Law9CState where
  mountedUncompKv        : Bool
  hasGdnLayers           : Bool
  aligned32Mount         : Bool
  retractedOutsideSwa    : Bool
  hasRetractedResident   : Bool
  hwExcludeMaskActive    : Bool
  kvCompressionLoss      : Nat
  baseRePrefillCount     : Nat
  mconeHolesCompleted    : Nat
  persistedOrgEdges      : Nat
  coldReloadEdgeHits     : Nat
  excludeLeakErr         : Nat
  gdnOrSwaUnsafeExclErr  : Nat
  whatIfPersistErr       : Nat
  unalignedCollateralErr : Nat
  causalEchoLeakErr      : Nat

inductive Law9CEffect where
  | mountUncompressedCorpus (hasGdn : Bool) (aligned32 : Bool)
  | retractSection (outsideSwa : Bool)
  | queryHardwareExcludeRetarget
  | queryFailClosedDredReassembly
  | executeUncompressedMconeWave (holes : Nat)
  | persistCalibratedEnrichment (branchId : Nat) (sccZero : Bool)
  | coldRestartAndQueryPersistedOrg

def law9CInv (s : Law9CState) : Prop :=
  s.kvCompressionLoss = 0 ∧
  s.excludeLeakErr = 0 ∧
  s.gdnOrSwaUnsafeExclErr = 0 ∧
  s.whatIfPersistErr = 0 ∧
  s.unalignedCollateralErr = 0 ∧
  s.causalEchoLeakErr = 0

def law9CAuth (s : Law9CState) : Law9CEffect → Prop
  | .mountUncompressedCorpus _ _ => True
  | .retractSection _ => s.mountedUncompKv = true
  | .queryHardwareExcludeRetarget =>
      s.mountedUncompKv = true ∧
      s.hasRetractedResident = true ∧
      s.hasGdnLayers = false ∧
      s.aligned32Mount = true ∧
      s.retractedOutsideSwa = true
  | .queryFailClosedDredReassembly =>
      s.mountedUncompKv = true ∧ s.hasRetractedResident = true
  | .executeUncompressedMconeWave holes =>
      s.mountedUncompKv = true ∧ holes ≥ 2 ∧
      (s.hasRetractedResident = false ∨ s.hwExcludeMaskActive = true)
  | .persistCalibratedEnrichment branchId _ =>
      s.mountedUncompKv = true ∧ (branchId = 0 ∨ branchId = 2)
  | .coldRestartAndQueryPersistedOrg =>
      s.persistedOrgEdges > 0

def law9CNext (s : Law9CState) : Law9CEffect → Law9CState
  | .mountUncompressedCorpus hasGdn aligned32 =>
      { s with
        mountedUncompKv := true,
        hasGdnLayers := hasGdn,
        aligned32Mount := aligned32,
        retractedOutsideSwa := true,
        hasRetractedResident := false,
        hwExcludeMaskActive := false }
  | .retractSection outsideSwa =>
      { s with
        hasRetractedResident := true,
        retractedOutsideSwa := outsideSwa,
        hwExcludeMaskActive := false }
  | .queryHardwareExcludeRetarget =>
      { s with hwExcludeMaskActive := true }
  | .queryFailClosedDredReassembly =>
      { s with
        hasRetractedResident := false,
        hwExcludeMaskActive := false,
        baseRePrefillCount := s.baseRePrefillCount + 1 }
  | .executeUncompressedMconeWave holes =>
      { s with mconeHolesCompleted := s.mconeHolesCompleted + holes }
  | .persistCalibratedEnrichment branchId sccZero =>
      if branchId = 0 && sccZero then
        { s with persistedOrgEdges := s.persistedOrgEdges + 1 }
      else
        s
  | .coldRestartAndQueryPersistedOrg =>
      { s with
        mountedUncompKv := true,
        hasRetractedResident := false,
        hwExcludeMaskActive := false,
        coldReloadEdgeHits := s.coldReloadEdgeHits + 1 }

@[instance_reducible]
def law9CProtocol : Protocol Law9CState Law9CEffect where
  inv        := law9CInv
  authorized := law9CAuth
  transition := fun s e s' => s' = law9CNext s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    rcases hInv with ⟨hloss, h1, h2, h3, h4, h5⟩
    cases e with
    | mountUncompressedCorpus _ _ => exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | retractSection _ => exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | queryHardwareExcludeRetarget => exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | queryFailClosedDredReassembly => exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | executeUncompressedMconeWave _ => exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | persistCalibratedEnrichment branchId sccZero =>
        dsimp [law9CNext, law9CInv]
        split <;> exact ⟨hloss, h1, h2, h3, h4, h5⟩
    | coldRestartAndQueryPersistedOrg => exact ⟨hloss, h1, h2, h3, h4, h5⟩

def law9CInit : Law9CState where
  mountedUncompKv        := false
  hasGdnLayers           := false
  aligned32Mount         := false
  retractedOutsideSwa    := true
  hasRetractedResident   := false
  hwExcludeMaskActive    := false
  kvCompressionLoss      := 0
  baseRePrefillCount     := 0
  mconeHolesCompleted    := 0
  persistedOrgEdges      := 0
  coldReloadEdgeHits     := 0
  excludeLeakErr         := 0
  gdnOrSwaUnsafeExclErr  := 0
  whatIfPersistErr       := 0
  unalignedCollateralErr := 0
  causalEchoLeakErr      := 0

theorem law9CInit_inv : law9CInv law9CInit := by
  simp [law9CInv, law9CInit]

theorem hardwareExcludeMconeOrgEnrich_unbounded_trace_sound
    {s0 s1 : Law9CState} {tr : List Law9CEffect}
    (hinit : law9CProtocol.inv s0)
    (htr : AuthorizedTrace law9CProtocol.toEffectSystem s0 tr s1) :
    law9CInv s1 :=
  law9CProtocol.trace_sound hinit htr

/-! ## 2. Composable `LeanPoo.Quint` POO `QntSpec` (Single Source of Truth) -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "hardwareExcludeMconeAndColdOrgPersistRun",
            steps :=
              [ .call "actMountGlobalSwaAligned32" [],
                .expect (.conj [(v "mountedUncompKv").eq (.int 1), (v "aligned32Mount").eq (.int 1), (v "kvCompressionLoss").eq (.int 0), v "invAll"]),
                .call "actRetractOutsideSwa" [],
                .expect (.conj [(v "hasRetractedResident").eq (.int 1), (v "retractedOutsideSwa").eq (.int 1), v "invAll"]),
                .call "actHardwareExcludeRetarget" [],
                .expect (.conj [(v "hwExcludeMaskActive").eq (.int 1), (v "baseRePrefillCount").eq (.int 0), v "invAll"]),
                .call "actExecuteUncompressedMconeWave" [],
                .expect (.conj [(v "mconeHolesCompleted").eq (.int 4), (v "baseRePrefillCount").eq (.int 0), v "invAll"]),
                .call "actPersistCalibratedCommittedEdge" [],
                .expect (.conj [(v "persistedOrgEdges").eq (.int 1), v "invAll"]),
                .call "actRejectWhatIfPersist" [],
                .expect (.conj [(v "persistedOrgEdges").eq (.int 1), (v "whatIfPersistErr").eq (.int 0), v "invAll"]),
                .call "actColdRestartAndRecallPersistedEdge" [],
                .expect (.conj [(v "coldReloadEdgeHits").eq (.int 1), v "invAll"]),
                .call "actMountHybridGdn" [],
                .call "actRetractOutsideSwa" [],
                .call "actFailClosedDredReassembly" [],
                .expect (.conj [(v "hasRetractedResident").eq (.int 0), (v "baseRePrefillCount").eq (.int 1), v "invAll"]) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroKvCompressionLoss",
            expr := (v "kvCompressionLoss").eq (.int 0) },
          { name := "invZeroExcludeLeak",
            expr := (v "excludeLeakErr").eq (.int 0) },
          { name := "invZeroGdnOrSwaUnsafeExclude",
            expr := (v "gdnOrSwaUnsafeExclErr").eq (.int 0) },
          { name := "invZeroWhatIfPersistPollution",
            expr := (v "whatIfPersistErr").eq (.int 0) },
          { name := "invZeroUnalignedCollateralMask",
            expr := (v "unalignedCollateralErr").eq (.int 0) },
          { name := "invZeroSerialCausalEchoLeak",
            expr := (v "causalEchoLeakErr").eq (.int 0) } ],
      QntSpec.addActions
        [ { name := "actMountGlobalSwaAligned32",
            guards := [(v "mountedUncompKv").eq (.int 0)],
            updates :=
              [ ("mountedUncompKv", .int 1),
                ("hasGdnLayers", .int 0),
                ("aligned32Mount", .int 1),
                ("retractedOutsideSwa", .int 1),
                ("hasRetractedResident", .int 0),
                ("hwExcludeMaskActive", .int 0) ] },
          { name := "actMountHybridGdn",
            guards := [(v "mountedUncompKv").eq (.int 1)],
            updates :=
              [ ("hasGdnLayers", .int 1),
                ("aligned32Mount", .int 1),
                ("hasRetractedResident", .int 0),
                ("hwExcludeMaskActive", .int 0) ] },
          { name := "actRetractOutsideSwa",
            guards :=
              [ (v "mountedUncompKv").eq (.int 1),
                (v "hasRetractedResident").eq (.int 0) ],
            updates :=
              [ ("hasRetractedResident", .int 1),
                ("retractedOutsideSwa", .int 1),
                ("hwExcludeMaskActive", .int 0) ] },
          { name := "actRetractInsideSwa",
            guards :=
              [ (v "mountedUncompKv").eq (.int 1),
                (v "hasRetractedResident").eq (.int 0) ],
            updates :=
              [ ("hasRetractedResident", .int 1),
                ("retractedOutsideSwa", .int 0),
                ("hwExcludeMaskActive", .int 0) ] },
          { name := "actHardwareExcludeRetarget",
            guards :=
              [ (v "mountedUncompKv").eq (.int 1),
                (v "hasRetractedResident").eq (.int 1),
                (v "hasGdnLayers").eq (.int 0),
                (v "aligned32Mount").eq (.int 1),
                (v "retractedOutsideSwa").eq (.int 1),
                (v "hwExcludeMaskActive").eq (.int 0) ],
            updates :=
              [ ("hwExcludeMaskActive", .int 1) ] },
          { name := "actFailClosedDredReassembly",
            guards :=
              [ (v "mountedUncompKv").eq (.int 1),
                (v "hasRetractedResident").eq (.int 1),
                (v "baseRePrefillCount").lt (.int 8) ],
            updates :=
              [ ("hasRetractedResident", .int 0),
                ("hwExcludeMaskActive", .int 0),
                ("baseRePrefillCount", (v "baseRePrefillCount").add (.int 1)) ] },
          { name := "actExecuteUncompressedMconeWave",
            guards :=
              [ (v "mountedUncompKv").eq (.int 1),
                .or ((v "hasRetractedResident").eq (.int 0)) ((v "hwExcludeMaskActive").eq (.int 1)),
                (v "mconeHolesCompleted").lt (.int 16) ],
            updates :=
              [ ("mconeHolesCompleted", (v "mconeHolesCompleted").add (.int 4)) ] },
          { name := "actPersistCalibratedCommittedEdge",
            guards :=
              [ (v "mountedUncompKv").eq (.int 1),
                (v "persistedOrgEdges").lt (.int 8) ],
            updates :=
              [ ("persistedOrgEdges", (v "persistedOrgEdges").add (.int 1)) ] },
          { name := "actRejectWhatIfPersist",
            guards := [(v "mountedUncompKv").eq (.int 1)],
            updates := [] },
          { name := "actColdRestartAndRecallPersistedEdge",
            guards :=
              [ (v "persistedOrgEdges").gt (.int 0),
                (v "coldReloadEdgeHits").lt (.int 8) ],
            updates :=
              [ ("mountedUncompKv", .int 1),
                ("hasRetractedResident", .int 0),
                ("hwExcludeMaskActive", .int 0),
                ("coldReloadEdgeHits", (v "coldReloadEdgeHits").add (.int 1)) ] } ],
      QntSpec.addVars
        [ { name := "mountedUncompKv",        ty := .int, init := .int 0 },
          { name := "hasGdnLayers",           ty := .int, init := .int 0 },
          { name := "aligned32Mount",         ty := .int, init := .int 0 },
          { name := "retractedOutsideSwa",    ty := .int, init := .int 1 },
          { name := "hasRetractedResident",   ty := .int, init := .int 0 },
          { name := "hwExcludeMaskActive",    ty := .int, init := .int 0 },
          { name := "kvCompressionLoss",      ty := .int, init := .int 0 },
          { name := "baseRePrefillCount",     ty := .int, init := .int 0 },
          { name := "mconeHolesCompleted",    ty := .int, init := .int 0 },
          { name := "persistedOrgEdges",      ty := .int, init := .int 0 },
          { name := "coldReloadEdgeHits",     ty := .int, init := .int 0 },
          { name := "excludeLeakErr",         ty := .int, init := .int 0 },
          { name := "gdnOrSwaUnsafeExclErr",  ty := .int, init := .int 0 },
          { name := "whatIfPersistErr",       ty := .int, init := .int 0 },
          { name := "unalignedCollateralErr", ty := .int, init := .int 0 },
          { name := "causalEchoLeakErr",      ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_hardware_exclude_mcone_org_enrich_spec")

/-! ## 3. Kernel-Checked Oracle-Preserving Red-Team Delta Mutants (`neg1..neg4`) -/

def neg1AnchorOverridesExcludeLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_anchor_overrides_exclude_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyAnchorOverridesExclude",
          guards := [(v "excludeLeakErr").eq (.int 0)],
          updates :=
            [ ("hwExcludeMaskActive", .int 1),
              ("excludeLeakErr", (v "excludeLeakErr").add (.int 1)) ] } ]

def neg2HybridGdnOrSwaUnsafeExclude : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_hybrid_gdn_or_swa_unsafe_exclude"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyExcludeOnHybridGdnOrSwaTail",
          guards := [(v "gdnOrSwaUnsafeExclErr").eq (.int 0)],
          updates :=
            [ ("hwExcludeMaskActive", .int 1),
              ("gdnOrSwaUnsafeExclErr", (v "gdnOrSwaUnsafeExclErr").add (.int 1)) ] } ]

def neg3WhatIfEnrichPersisted : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_whatif_enrich_persisted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyPersistWhatIfToOrg",
          guards := [(v "whatIfPersistErr").eq (.int 0)],
          updates :=
            [ ("persistedOrgEdges", (v "persistedOrgEdges").add (.int 1)),
              ("whatIfPersistErr", (v "whatIfPersistErr").add (.int 1)) ] } ]

def neg4UnalignedBlockCollateralMask : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_unaligned_block_collateral_mask"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyExcludeUnalignedSharedBlock",
          guards := [(v "unalignedCollateralErr").eq (.int 0)],
          updates :=
            [ ("hwExcludeMaskActive", .int 1),
              ("unalignedCollateralErr", (v "unalignedCollateralErr").add (.int 1)) ] } ]

def neg5SerialCausalEchoLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_serial_causal_echo_leak"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyExcludeNonIsolatedSerialMiddleSection",
          guards := [(v "causalEchoLeakErr").eq (.int 0)],
          updates :=
            [ ("hwExcludeMaskActive", .int 1),
              ("causalEchoLeakErr", (v "causalEchoLeakErr").add (.int 1)) ] } ]

theorem neg1_preserves_oracle :
    neg1AnchorOverridesExcludeLeak.vars = positiveSpec.vars ∧
    neg1AnchorOverridesExcludeLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2HybridGdnOrSwaUnsafeExclude.vars = positiveSpec.vars ∧
    neg2HybridGdnOrSwaUnsafeExclude.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3WhatIfEnrichPersisted.vars = positiveSpec.vars ∧
    neg3WhatIfEnrichPersisted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4UnalignedBlockCollateralMask.vars = positiveSpec.vars ∧
    neg4UnalignedBlockCollateralMask.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5SerialCausalEchoLeak.vars = positiveSpec.vars ∧
    neg5SerialCausalEchoLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_hardware_exclude_mcone_org_enrich_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHardwareExcludeMconeOrgEnrichSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1AnchorOverridesExcludeLeak,
      neg2HybridGdnOrSwaUnsafeExclude,
      neg3WhatIfEnrichPersisted,
      neg4UnalignedBlockCollateralMask,
      neg5SerialCausalEchoLeak ]
  deltaBase := some "ics_hardware_exclude_mcone_org_enrich_base"

end Kontinuum.QuintProjection.IcsHardwareExcludeMconeOrgEnrich
