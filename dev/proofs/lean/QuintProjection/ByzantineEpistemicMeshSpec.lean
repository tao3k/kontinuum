import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Super-Byzantine
Proof-Carrying CRDT Epistemic Mesh
(`dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `byzantineMesh_unbounded_trace_sound` proves for an arbitrary sound-hash
   verification oracle `isSound : Nat → Bool`, arbitrary honest node count `Nat`,
   arbitrary Sybil/Byzantine attackers, and arbitrary finite traces that:
   - zero poisoned hashes ever enter any honest node,
   - zero unconfined capabilities ever enter any honest node,
   - zero stale-revocation-epoch entries survive any revocation bump, and
   - anti-DoS clamped verification preserves 120Hz VSync headroom (`≥ 4333 us`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `byzantine_proof_carrying_epistemic_mesh_spec.qnt` directly
   by path with automatic framing across all 9 state variables and verifies all 5
   surgical Byzantine fault-injection refutations plus positive CRDT convergence.
-/

namespace Kontinuum.QuintProjection.ByzantineEpistemicMesh

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure AdmittedEntry where
  h : Nat
  cap : Bool
  rev : Nat
  deriving DecidableEq

structure ByzantineMeshState where
  nodes : Nat → List AdmittedEntry
  minRevEpoch : Nat
  byzantineAttacksDeflected : Nat
  capEscalationsBlocked : Nat
  phantomBitsIgnored : Nat
  lastFrameVerifyUs : Nat
  lastFrameFgUs : Nat

inductive ByzantineMeshEffect where
  | ingestPeerPacket (targetNode h revEpoch verifyBurstUs fgUs : Nat) (capConfined : Bool)
  | gossipMerge (src dst : Nat)
  | wireSyncPeer (targetNode revEpoch : Nat) (wireCapsules : List Nat) (capConfined : Bool)
  | bumpRevocationEpoch

def meshInv (isSound : Nat → Bool) (s : ByzantineMeshState) : Prop :=
  (∀ n e, e ∈ s.nodes n → isSound e.h = true ∧ e.cap = true ∧ e.rev ≥ s.minRevEpoch) ∧
  s.lastFrameVerifyUs ≤ 500 ∧
  s.lastFrameFgUs ≤ 3500 ∧
  s.lastFrameFgUs + s.lastFrameVerifyUs ≤ 4000 ∧
  8333 - (s.lastFrameFgUs + s.lastFrameVerifyUs) ≥ 4333

def meshAuth (_s : ByzantineMeshState) : ByzantineMeshEffect → Prop
  | .ingestPeerPacket _ _ _ _ fgUs _ => fgUs ≤ 3500
  | .gossipMerge _ _ => True
  | .wireSyncPeer _ _ _ _ => True
  | .bumpRevocationEpoch => True

def meshNext (isSound : Nat → Bool) (s : ByzantineMeshState) :
    ByzantineMeshEffect → ByzantineMeshState
  | .ingestPeerPacket targetNode h revEpoch verifyBurstUs fgUs capConfined =>
      let proofOk := isSound h
      let admitted := proofOk && capConfined && decide (revEpoch ≥ s.minRevEpoch)
      let recEntry : AdmittedEntry := { h := h, cap := capConfined, rev := revEpoch }
      let clampedVerify := min verifyBurstUs 500
      { s with
        nodes := fun n =>
          if admitted && decide (n = targetNode) then recEntry :: s.nodes n else s.nodes n
        byzantineAttacksDeflected :=
          if !proofOk then s.byzantineAttacksDeflected + 1 else s.byzantineAttacksDeflected
        capEscalationsBlocked :=
          if proofOk && !capConfined then s.capEscalationsBlocked + 1 else s.capEscalationsBlocked
        lastFrameVerifyUs := clampedVerify
        lastFrameFgUs := fgUs }
  | .gossipMerge src dst =>
      { s with
        nodes := fun n => if n = dst then s.nodes src ++ s.nodes n else s.nodes n }
  | .wireSyncPeer targetNode revEpoch wireCapsules capConfined =>
      let verifiedCaps : List AdmittedEntry :=
        if capConfined && decide (revEpoch ≥ s.minRevEpoch) then
          (wireCapsules.filter isSound).map fun h => { h := h, cap := capConfined, rev := revEpoch }
        else []
      { s with
        nodes := fun n => if n = targetNode then verifiedCaps ++ s.nodes n else s.nodes n }
  | .bumpRevocationEpoch =>
      let nextEpoch := s.minRevEpoch + 1
      { s with
        minRevEpoch := nextEpoch
        nodes := fun n => (s.nodes n).filter fun e => decide (e.rev ≥ nextEpoch) }

@[instance_reducible] def byzantineMeshProtocol (isSound : Nat → Bool) :
    Protocol ByzantineMeshState ByzantineMeshEffect where
  inv := meshInv isSound
  authorized := meshAuth
  transition := fun s e s' => s' = meshNext isSound s e
  step_sound := by
    intro s e s' hInv hAuth hTr
    subst hTr
    rcases hInv with ⟨hNodes, hVer, hFg, hSum, hHead⟩
    cases e with
    | ingestPeerPacket targetNode h revEpoch verifyBurstUs fgUs capConfined =>
        dsimp [meshNext, meshInv, meshAuth] at hAuth ⊢
        refine ⟨?_, by omega, hAuth, by omega, by omega⟩
        intro n e hMem
        by_cases hAdm :
            (isSound h && capConfined && decide (revEpoch ≥ s.minRevEpoch) && decide (n = targetNode)) = true
        · simp only [hAdm, ↓reduceIte, List.mem_cons] at hMem
          rcases hMem with rfl | hOld
          · simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
            exact ⟨hAdm.1.1.1, hAdm.1.1.2, hAdm.1.2⟩
          · exact hNodes n e hOld
        · simp only [hAdm, Bool.false_eq_true, ↓reduceIte] at hMem
          exact hNodes n e hMem
    | gossipMerge src dst =>
        dsimp [meshNext, meshInv]
        refine ⟨?_, hVer, hFg, hSum, hHead⟩
        intro n e hMem
        by_cases hEq : n = dst
        · simp only [hEq, ↓reduceIte, List.mem_append] at hMem
          rcases hMem with hSrc | hDst
          · exact hNodes src e hSrc
          · exact hNodes dst e hDst
        · simp only [hEq, ↓reduceIte] at hMem
          exact hNodes n e hMem
    | wireSyncPeer targetNode revEpoch wireCapsules capConfined =>
        dsimp [meshNext, meshInv]
        refine ⟨?_, hVer, hFg, hSum, hHead⟩
        intro n e hMem
        by_cases hEq : n = targetNode
        · simp only [hEq, ↓reduceIte, List.mem_append] at hMem
          rcases hMem with hNew | hOld
          · by_cases hGate : (capConfined && decide (revEpoch ≥ s.minRevEpoch)) = true
            · simp only [hGate, ↓reduceIte, List.mem_map, List.mem_filter] at hNew
              rcases hNew with ⟨hVal, ⟨_, hSound⟩, rfl⟩
              simp only [Bool.and_eq_true, decide_eq_true_eq] at hGate
              exact ⟨hSound, hGate.1, hGate.2⟩
            · simp only [hGate, Bool.false_eq_true, ↓reduceIte, List.not_mem_nil] at hNew
          · exact hNodes targetNode e hOld
        · simp only [hEq, ↓reduceIte] at hMem
          exact hNodes n e hMem
    | bumpRevocationEpoch =>
        dsimp [meshNext, meshInv]
        refine ⟨?_, hVer, hFg, hSum, hHead⟩
        intro n e hMem
        simp only [List.mem_filter, decide_eq_true_eq] at hMem
        have ⟨hS, hC, _⟩ := hNodes n e hMem.1
        exact ⟨hS, hC, hMem.2⟩

def initialMeshState : ByzantineMeshState where
  nodes := fun _ => []
  minRevEpoch := 1
  byzantineAttacksDeflected := 0
  capEscalationsBlocked := 0
  phantomBitsIgnored := 0
  lastFrameVerifyUs := 0
  lastFrameFgUs := 1200

theorem initialMeshState_inv (isSound : Nat → Bool) :
    meshInv isSound initialMeshState := by
  simp [meshInv, initialMeshState]

/-- Unbounded Lean 4 trace soundness theorem for the Super-Byzantine
Proof-Carrying CRDT Epistemic Mesh across arbitrary honest nodes, sound-hash
predicates, revocation epochs, and finite traces. -/
theorem byzantineMesh_unbounded_trace_sound
    (isSound : Nat → Bool)
    {s0 s1 : ByzantineMeshState} {tr : List ByzantineMeshEffect}
    (hInit : (byzantineMeshProtocol isSound).inv s0)
    (hTr : AuthorizedTrace (byzantineMeshProtocol isSound).toEffectSystem s0 tr s1) :
    (byzantineMeshProtocol isSound).inv s1 :=
  (byzantineMeshProtocol isSound).trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def inheritedVars : List String :=
  [ "nodeA",
    "nodeB",
    "nodeC",
    "minRevEpoch",
    "byzantineAttacksDeflected",
    "capEscalationsBlocked",
    "phantomBitsIgnored",
    "lastFrameVerifyUs",
    "lastFrameFgUs" ]

private def adversarialActions : List QntAction :=
  let mkEntry (h : Int) (cap : Bool) (rev : QntExpr) : QntExpr :=
    .record [("h", .int h), ("cap", .bool cap), ("rev", rev)]
  [ { name := "bugPhantomBitsetTrust",
      guards := [.bool true],
      updates :=
        [ ("nodeA", QntExpr.union (v "nodeA") (.setLit [mkEntry 90 true (v "minRevEpoch")])) ],
      includeInStep := false },
    { name := "bugMissingCapConfinement",
      guards := [.bool true],
      updates :=
        [ ("nodeA", QntExpr.union (v "nodeA") (.setLit [mkEntry 1 false (v "minRevEpoch")])) ],
      includeInStep := false },
    { name := "bugStaleRevocationReplay",
      guards := [QntExpr.gt (v "minRevEpoch") (.int 0)],
      updates :=
        [ ("nodeA", QntExpr.union (v "nodeA")
            (.setLit [mkEntry 1 true (QntExpr.sub (v "minRevEpoch") (.int 1))])) ],
      includeInStep := false },
    { name := "bugUnclampedDosBurst",
      guards := [.bool true],
      updates :=
        [ ("lastFrameVerifyUs", .int 50000),
          ("lastFrameFgUs", .int 3500) ],
      includeInStep := false },
    { name := "bugRevocationBumpRetainsStale",
      guards := [QntExpr.gt (QntExpr.size (v "nodeA")) (.int 0)],
      updates := [("minRevEpoch", QntExpr.add (v "minRevEpoch") (.int 1))],
      includeInStep := false } ]

private def adversarialRuns : List QntRun :=
  [ { name := "posCrossNodeMeshConvergenceAndRevocationTest",
      steps :=
        [ .call "ingestPeerPacket" [.int 0, .int 1, .bool true, .int 1, .int 100, .int 1500],
          .call "ingestPeerPacket" [.int 1, .int 2, .bool true, .int 2, .int 100, .int 1500],
          .call "gossipMerge" [.int 0, .int 1],
          .call "gossipMerge" [.int 1, .int 2],
          .call "gossipMerge" [.int 2, .int 0],
          .call "bumpRevocationEpoch" [],
          .expect (.conj
            [ v "invAllSafety",
              QntExpr.eq (v "minRevEpoch") (.int 2),
              QntExpr.eq (.call "entryHashes" [v "nodeA"]) (.setLit [.int 2]),
              QntExpr.eq (.call "entryHashes" [v "nodeB"]) (.setLit [.int 2]),
              QntExpr.eq (.call "entryHashes" [v "nodeC"]) (.setLit [.int 2]) ]) ] },
    { name := "negPhantomBitsetTrustCaughtTest",
      steps :=
        [ .call "bugPhantomBitsetTrust" [],
          .expect (QntExpr.not (v "invAllSafety")) ] },
    { name := "negMissingCapConfinementCaughtTest",
      steps :=
        [ .call "bugMissingCapConfinement" [],
          .expect (QntExpr.not (v "invAllSafety")) ] },
    { name := "negStaleRevocationReplayCaughtTest",
      steps :=
        [ .call "bumpRevocationEpoch" [],
          .call "bugStaleRevocationReplay" [],
          .expect (QntExpr.not (v "invAllSafety")) ] },
    { name := "negUnclampedDosBurstCaughtTest",
      steps :=
        [ .call "bugUnclampedDosBurst" [],
          .expect (QntExpr.not (v "invAllSafety")) ] },
    { name := "negRevocationBumpRetainsStaleCaughtTest",
      steps :=
        [ .call "ingestPeerPacket" [.int 0, .int 1, .bool true, .int 1, .int 100, .int 1500],
          .call "bugRevocationBumpRetainsStale" [],
          .expect (QntExpr.not (v "invAllSafety")) ] } ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions adversarialActions,
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.inheritFromFile
      "byzantine_proof_carrying_epistemic_mesh_adversarial"
      "./byzantine_proof_carrying_epistemic_mesh_spec"
      "byzantine_proof_carrying_epistemic_mesh_spec"
      inheritedVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/byzantine_proof_carrying_epistemic_mesh_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ByzantineEpistemicMeshSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Super-Byzantine Epistemic Mesh."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ByzantineEpistemicMesh
