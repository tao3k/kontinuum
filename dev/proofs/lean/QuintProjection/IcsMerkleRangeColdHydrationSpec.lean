import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Single-Source-of-Truth Specification & Unbounded
`LeanPoo.Proof.Protocol` Proof for Constitutional Law 30:
Merkle-Authenticated `O(|M-Cone| log V)` Byte-Range `KONTGAR1` Cold Hydration
& Direct Structured Focal-Cut Closure (`IcsMerkleRangeColdHydrationSpec.lean`).
-/

namespace Kontinuum.QuintProjection.IcsMerkleRangeColdHydration

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (name : String) : QntExpr := .var name

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Trace Soundness Proof -/

structure MerkleHydrationState where
  archiveColdBytes      : Nat
  rangeBytesRead        : Nat
  fullColdReads         : Nat
  anchorEpoch           : Nat
  activeHeadEpoch       : Nat
  activeTenantId        : Nat
  hotCacheTenantId      : Nat
  hotCacheHits          : Nat
  openDeviceHandles     : Nat
  verifiedSlices        : Nat
  eagerOrgReparses      : Nat
  deferredOrgParityOk   : Nat
  merkleTamperErr       : Nat
  offsetSpliceErr       : Nat
  fullColdReadErr       : Nat
  staleAnchorErr        : Nat
  zombieRangeReadErr    : Nat
  crossTenantBleedErr   : Nat
  handleLeakErr         : Nat

inductive MerkleHydrationEffect where
  | sealMerkleAnchor
  | hydrateColdRangeDirect
  | hydrateWarmHotCacheRangeDirect
  | demandMaterializeOrgSsot
  | appendDeltaAndReseal
  | rejectTamperedSliceCleanly

def merkleHydrationInv (s : MerkleHydrationState) : Prop :=
  s.fullColdReads = 0 ∧
  s.eagerOrgReparses = 0 ∧
  s.openDeviceHandles = 0 ∧
  s.deferredOrgParityOk = 1 ∧
  s.hotCacheTenantId = s.activeTenantId ∧
  s.merkleTamperErr = 0 ∧
  s.offsetSpliceErr = 0 ∧
  s.fullColdReadErr = 0 ∧
  s.staleAnchorErr = 0 ∧
  s.zombieRangeReadErr = 0 ∧
  s.crossTenantBleedErr = 0 ∧
  s.handleLeakErr = 0

def merkleHydrationAuth (s : MerkleHydrationState) : MerkleHydrationEffect → Prop
  | .sealMerkleAnchor =>
      s.openDeviceHandles = 0
  | .hydrateColdRangeDirect =>
      s.anchorEpoch = s.activeHeadEpoch ∧
      s.openDeviceHandles = 0 ∧
      s.fullColdReads = 0
  | .hydrateWarmHotCacheRangeDirect =>
      s.anchorEpoch = s.activeHeadEpoch ∧
      s.hotCacheTenantId = s.activeTenantId ∧
      s.openDeviceHandles = 0
  | .demandMaterializeOrgSsot =>
      s.verifiedSlices ≥ 1 ∧
      s.deferredOrgParityOk = 1
  | .appendDeltaAndReseal =>
      s.openDeviceHandles = 0
  | .rejectTamperedSliceCleanly =>
      s.openDeviceHandles = 0

def merkleHydrationStep (s : MerkleHydrationState) :
    MerkleHydrationEffect → MerkleHydrationState
  | .sealMerkleAnchor =>
      { s with anchorEpoch := s.activeHeadEpoch }
  | .hydrateColdRangeDirect =>
      { s with
        rangeBytesRead := s.rangeBytesRead + 8976,
        verifiedSlices := s.verifiedSlices + 4,
        openDeviceHandles := 0 }
  | .hydrateWarmHotCacheRangeDirect =>
      { s with
        rangeBytesRead := s.rangeBytesRead + 8976,
        hotCacheHits := s.hotCacheHits + 1,
        verifiedSlices := s.verifiedSlices + 4,
        openDeviceHandles := 0 }
  | .demandMaterializeOrgSsot =>
      { s with deferredOrgParityOk := 1 }
  | .appendDeltaAndReseal =>
      { s with
        activeHeadEpoch := s.activeHeadEpoch + 1,
        anchorEpoch := s.activeHeadEpoch + 1 }
  | .rejectTamperedSliceCleanly =>
      { s with openDeviceHandles := 0 }

def merkleHydrationInit : MerkleHydrationState :=
  { archiveColdBytes    := 25719361,
    rangeBytesRead      := 0,
    fullColdReads       := 0,
    anchorEpoch         := 1,
    activeHeadEpoch     := 1,
    activeTenantId      := 1,
    hotCacheTenantId    := 1,
    hotCacheHits        := 0,
    openDeviceHandles   := 0,
    verifiedSlices      := 0,
    eagerOrgReparses    := 0,
    deferredOrgParityOk := 1,
    merkleTamperErr     := 0,
    offsetSpliceErr     := 0,
    fullColdReadErr     := 0,
    staleAnchorErr      := 0,
    zombieRangeReadErr  := 0,
    crossTenantBleedErr := 0,
    handleLeakErr       := 0 }

@[instance_reducible]
def merkleHydrationProtocol : Protocol MerkleHydrationState MerkleHydrationEffect where
  inv := merkleHydrationInv
  authorized := merkleHydrationAuth
  transition := fun s e s' => s' = merkleHydrationStep s e
  step_sound := by
    intro s e s' hInv _hAuth hStep
    subst hStep
    rcases hInv with ⟨hFcr, hEor, hOdh, hPar, hTen, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩
    cases e <;> simp only [merkleHydrationStep, merkleHydrationInv]
    all_goals
      exact ⟨hFcr, hEor, by first | trivial | exact hOdh, by first | trivial | exact hPar,
             hTen, hE1, hE2, hE3, hE4, hE5, hE6, hE7⟩

theorem merkleHydrationInit_inv : merkleHydrationInv merkleHydrationInit := by
  refine ⟨rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem merkleHydration_trace_soundness
    {s0 s1 : MerkleHydrationState} {tr : List MerkleHydrationEffect}
    (hinit : merkleHydrationProtocol.inv s0)
    (htr : AuthorizedTrace merkleHydrationProtocol.toEffectSystem s0 tr s1) :
    merkleHydrationInv s1 :=
  merkleHydrationProtocol.trace_sound hinit htr

/-! ## 2. Declarative `LeanPoo.Quint` Positive Model + 7 Kernel-Checked Delta Mutants -/

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "happyPathMerkleRangeDirectAndDeferredOrgRun",
            steps :=
              [ .call "sealMerkleAnchor" [],
                .call "hydrateColdRangeDirect" [],
                .call "hydrateWarmHotCacheRangeDirect" [],
                .call "demandMaterializeOrgSsot" [],
                .call "appendDeltaAndReseal" [],
                .call "hydrateColdRangeDirect" [],
                .call "rejectTamperedSliceCleanly" [],
                .expect (.conj
                  [ (v "fullColdReads").eq (.int 0),
                    (v "eagerOrgReparses").eq (.int 0),
                    (v "openDeviceHandles").eq (.int 0),
                    (v "deferredOrgParityOk").eq (.int 1),
                    (v "hotCacheTenantId").eq (v "activeTenantId"),
                    (v "merkleTamperErr").eq (.int 0),
                    (v "offsetSpliceErr").eq (.int 0),
                    (v "fullColdReadErr").eq (.int 0),
                    (v "staleAnchorErr").eq (.int 0),
                    (v "zombieRangeReadErr").eq (.int 0),
                    (v "crossTenantBleedErr").eq (.int 0),
                    (v "handleLeakErr").eq (.int 0) ]) ] } ],
      QntSpec.addInvariants
        [ { name := "merkleRangeDirectAndHandleInv",
            expr := .conj
              [ (v "fullColdReads").eq (.int 0),
                (v "eagerOrgReparses").eq (.int 0),
                (v "openDeviceHandles").eq (.int 0),
                (v "deferredOrgParityOk").eq (.int 1),
                (v "hotCacheTenantId").eq (v "activeTenantId") ] },
          { name := "zeroMerkleRangeHydrationFaultsInv",
            expr := .conj
              [ (v "merkleTamperErr").eq (.int 0),
                (v "offsetSpliceErr").eq (.int 0),
                (v "fullColdReadErr").eq (.int 0),
                (v "staleAnchorErr").eq (.int 0),
                (v "zombieRangeReadErr").eq (.int 0),
                (v "crossTenantBleedErr").eq (.int 0),
                (v "handleLeakErr").eq (.int 0) ] } ],
      QntSpec.addActions
        [ { name := "sealMerkleAnchor",
            guards := [(v "openDeviceHandles").eq (.int 0)],
            updates := [("anchorEpoch", v "activeHeadEpoch")] },
          { name := "hydrateColdRangeDirect",
            guards :=
              [ (v "anchorEpoch").eq (v "activeHeadEpoch"),
                (v "openDeviceHandles").eq (.int 0),
                (v "fullColdReads").eq (.int 0),
                (v "verifiedSlices").lt (.int 64) ],
            updates :=
              [ ("rangeBytesRead", (v "rangeBytesRead").add (.int 8976)),
                ("verifiedSlices", (v "verifiedSlices").add (.int 4)),
                ("openDeviceHandles", .int 0) ] },
          { name := "hydrateWarmHotCacheRangeDirect",
            guards :=
              [ (v "anchorEpoch").eq (v "activeHeadEpoch"),
                (v "hotCacheTenantId").eq (v "activeTenantId"),
                (v "openDeviceHandles").eq (.int 0),
                (v "hotCacheHits").lt (.int 32) ],
            updates :=
              [ ("rangeBytesRead", (v "rangeBytesRead").add (.int 8976)),
                ("hotCacheHits", (v "hotCacheHits").add (.int 1)),
                ("verifiedSlices", (v "verifiedSlices").add (.int 4)),
                ("openDeviceHandles", .int 0) ] },
          { name := "demandMaterializeOrgSsot",
            guards :=
              [ (v "verifiedSlices").ge (.int 1),
                (v "deferredOrgParityOk").eq (.int 1) ],
            updates := [("deferredOrgParityOk", .int 1)] },
          { name := "appendDeltaAndReseal",
            guards :=
              [ (v "openDeviceHandles").eq (.int 0),
                (v "activeHeadEpoch").lt (.int 16) ],
            updates :=
              [ ("activeHeadEpoch", (v "activeHeadEpoch").add (.int 1)),
                ("anchorEpoch", (v "activeHeadEpoch").add (.int 1)) ] },
          { name := "rejectTamperedSliceCleanly",
            guards := [(v "openDeviceHandles").eq (.int 0)],
            updates := [("openDeviceHandles", .int 0)] } ],
      QntSpec.addVars
        [ { name := "archiveColdBytes",    ty := .int, init := .int 25719361 },
          { name := "rangeBytesRead",      ty := .int, init := .int 0 },
          { name := "fullColdReads",       ty := .int, init := .int 0 },
          { name := "anchorEpoch",         ty := .int, init := .int 1 },
          { name := "activeHeadEpoch",     ty := .int, init := .int 1 },
          { name := "activeTenantId",      ty := .int, init := .int 1 },
          { name := "hotCacheTenantId",    ty := .int, init := .int 1 },
          { name := "hotCacheHits",        ty := .int, init := .int 0 },
          { name := "openDeviceHandles",   ty := .int, init := .int 0 },
          { name := "verifiedSlices",      ty := .int, init := .int 0 },
          { name := "eagerOrgReparses",    ty := .int, init := .int 0 },
          { name := "deferredOrgParityOk", ty := .int, init := .int 1 },
          { name := "merkleTamperErr",     ty := .int, init := .int 0 },
          { name := "offsetSpliceErr",     ty := .int, init := .int 0 },
          { name := "fullColdReadErr",     ty := .int, init := .int 0 },
          { name := "staleAnchorErr",      ty := .int, init := .int 0 },
          { name := "zombieRangeReadErr",  ty := .int, init := .int 0 },
          { name := "crossTenantBleedErr", ty := .int, init := .int 0 },
          { name := "handleLeakErr",       ty := .int, init := .int 0 } ] ]
    (QntSpec.empty "ics_merkle_range_cold_hydration_spec")

def neg1TamperedColdSliceAdmitted : QntSpec :=
  positiveSpec.deriveMutant "neg1_tampered_cold_slice_without_merkle_reject"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAdmitTamperedColdSliceBypassingMerkleRoot",
          guards := [(v "merkleTamperErr").eq (.int 0)],
          updates := [("merkleTamperErr", .int 1)] } ]

def neg2OffsetSpliceWithoutIndexBinding : QntSpec :=
  positiveSpec.deriveMutant "neg2_offset_splice_without_index_binding"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugAcceptSplicedColdOffsetFromForeignVertex",
          guards := [(v "offsetSpliceErr").eq (.int 0)],
          updates := [("offsetSpliceErr", .int 1)] } ]

def neg3FullColdFileReadOnMerklePath : QntSpec :=
  positiveSpec.deriveMutant "neg3_full_cold_file_read_on_merkle_path"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugReadEntire25MbColdFileDuringMerkleHydrate",
          guards := [(v "fullColdReadErr").eq (.int 0)],
          updates := [("fullColdReadErr", .int 1), ("fullColdReads", .int 1)] } ]

def neg4StaleAnchorAcrossDeltaEpoch : QntSpec :=
  positiveSpec.deriveMutant "neg4_stale_merkle_anchor_across_delta_epoch"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugHydrateWithStaleMerkleAnchorAfterDeltaCommit",
          guards := [(v "staleAnchorErr").eq (.int 0)],
          updates := [("staleAnchorErr", .int 1)] } ]

def neg5DefeatedZombieRangeRead : QntSpec :=
  positiveSpec.deriveMutant "neg5_defeated_zombie_range_read_or_admitted"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugRangeReadDefeatedZombieIntoDirectCut",
          guards := [(v "zombieRangeReadErr").eq (.int 0)],
          updates := [("zombieRangeReadErr", .int 1)] } ]

def neg6CrossTenantHotCacheBleed : QntSpec :=
  positiveSpec.deriveMutant "neg6_cross_tenant_hot_cache_or_anchor_bleed"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugServeForeignTenantHotProjectionCache",
          guards := [(v "crossTenantBleedErr").eq (.int 0)],
          updates := [("crossTenantBleedErr", .int 1), ("hotCacheTenantId", .int 2)] } ]

def neg7DeviceHandleLeakOnReject : QntSpec :=
  positiveSpec.deriveMutant "neg7_block_device_handle_leak_on_merkle_reject"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "bugLeakBlockDeviceHandleWhenMerkleRejects",
          guards := [(v "handleLeakErr").eq (.int 0)],
          updates := [("handleLeakErr", .int 1), ("openDeviceHandles", .int 1)] } ]

theorem neg1_preserves_oracle :
    neg1TamperedColdSliceAdmitted.vars = positiveSpec.vars ∧
    neg1TamperedColdSliceAdmitted.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg2_preserves_oracle :
    neg2OffsetSpliceWithoutIndexBinding.vars = positiveSpec.vars ∧
    neg2OffsetSpliceWithoutIndexBinding.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg3_preserves_oracle :
    neg3FullColdFileReadOnMerklePath.vars = positiveSpec.vars ∧
    neg3FullColdFileReadOnMerklePath.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg4_preserves_oracle :
    neg4StaleAnchorAcrossDeltaEpoch.vars = positiveSpec.vars ∧
    neg4StaleAnchorAcrossDeltaEpoch.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg5_preserves_oracle :
    neg5DefeatedZombieRangeRead.vars = positiveSpec.vars ∧
    neg5DefeatedZombieRangeRead.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg6_preserves_oracle :
    neg6CrossTenantHotCacheBleed.vars = positiveSpec.vars ∧
    neg6CrossTenantHotCacheBleed.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

theorem neg7_preserves_oracle :
    neg7DeviceHandleLeakOnReject.vars = positiveSpec.vars ∧
    neg7DeviceHandleLeakOnReject.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving _
  · exact QntSpec.injectAction_oraclePreserving _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/inference-context-system/ics_merkle_range_cold_hydration_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsMerkleRangeColdHydrationSpec.lean`\n" ++
    "// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).\n" ++
    "// Do not hand-edit; run `just emit-leanpoo-quint`."
  positive := positiveSpec
  mutants :=
    [ neg1TamperedColdSliceAdmitted,
      neg2OffsetSpliceWithoutIndexBinding,
      neg3FullColdFileReadOnMerklePath,
      neg4StaleAnchorAcrossDeltaEpoch,
      neg5DefeatedZombieRangeRead,
      neg6CrossTenantHotCacheBleed,
      neg7DeviceHandleLeakOnReject ]
  deltaBase := some "ics_merkle_range_cold_hydration_base"

end Kontinuum.QuintProjection.IcsMerkleRangeColdHydration
