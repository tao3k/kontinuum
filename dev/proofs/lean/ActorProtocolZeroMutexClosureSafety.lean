/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorProtocolZeroMutexClosure
  Feature:   ActorProtocolZeroMutexClosure

  Unbounded universal Lean 4 formalization on `tao3k/lean-poo` (`v4.34.0`) for
  complete plane-wide zero-mutex closure across `server/actor-protocol/`:
    - Section A: Four-tier `LeanPoo.Prototype.C3` precedence & `SlotSpec`.
    - Section B: Typed `RecordDescription` cold-slot framing & arbitrary hot `Patch`/`Obligation` invariance.
    - Section C: `SharedCellRefinement` & `ComponentPublication` once-publication closure.
    - Section D: Unbounded bi-temporal retraction join-semilattice & anti-monotonicity (`single-flight-forest`, `merkle-kv-prefix`).
    - Section E: Unbounded monotonic valid-prefix shrinking & dropped-block conservation (`merkle-kv-prefix`).
    - Section F: Unbounded session snapshot rekey monotonicity & closed-state absorption (`offheap-session`).
    - Section G: Unbounded monotonic CAS-max worker epoch & exact-once directory removal (`cluster-placement`, `ensemble-host`).
    - Section H: Plane-wide zero-mutex closure over arbitrary module lists.

  Bounded fine-grained multi-Actor concurrent CAS interleavings are strictly
  separated into `dev/proofs/quint/actor_protocol_zero_mutex_closure_spec.qnt`
  with zero duplicated verification obligations.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.ActorProtocolZeroMutexClosure

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol `C3` Precedence & `SlotSpec` -/

def zeroMutexClosureHierarchy : List (String × List String) :=
  [ ("base-actor-protocol-closure",          [])
  , ("sharded-cas-singleflight-and-merkle",  ["base-actor-protocol-closure"])
  , ("actor-session-and-host-directory",     ["sharded-cas-singleflight-and-merkle"])
  , ("plane-wide-zero-mutex-cluster-closure", ["actor-session-and-host-directory"]) ]

#guard (LeanPoo.Prototype.C3.linearize zeroMutexClosureHierarchy "plane-wide-zero-mutex-cluster-closure").toOption ==
  some [ "plane-wide-zero-mutex-cluster-closure"
       , "actor-session-and-host-directory"
       , "sharded-cas-singleflight-and-merkle"
       , "base-actor-protocol-closure" ]

def optClosureMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeClosureProtocol
    (clusterOpt hostOpt shardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optClosureMethod clusterOpt)
    (Method.compose (optClosureMethod hostOpt)
      (Method.compose (optClosureMethod shardOpt) baseSpec.toMethod))

theorem planeWideClusterClosureWins
    (v : α)
    (hostOpt shardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeClosureProtocol (some (.constant v)) hostOpt shardOpt baseSpec self fallback = v :=
  rfl

theorem hostDirectoryWinsOverShardedCas
    (v : α)
    (shardOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeClosureProtocol none (some (.constant v)) shardOpt baseSpec self fallback = v :=
  rfl

theorem shardedCasWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeClosureProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

theorem baseClosureFallbackHolds
    (v : α)
    (self : Self) (fallback : Next α) :
    composeClosureProtocol none none none (.constant v) self fallback = v :=
  rfl

/-! ## Section B: Typed `RecordDescription` Cold-Slot Framing & Hot `Patch` Stability -/

inductive ClosureSlot where
  | actorProtocolMutexBudget
  | mutexGuardImportBudget
  | leakedSessionClientBudget
  | duplicateDisconnectHookBudget
  | maxActorProtocolModuleLines
  | hotSingleFlightShardOps
  | hotMerkleRetractOps
  | hotSessionRekeyEpoch
  | hotClusterEpoch
  deriving DecidableEq, Repr

def ClosureSlot.isCold : ClosureSlot → Bool
  | .actorProtocolMutexBudget      => true
  | .mutexGuardImportBudget        => true
  | .leakedSessionClientBudget     => true
  | .duplicateDisconnectHookBudget => true
  | .maxActorProtocolModuleLines   => true
  | .hotSingleFlightShardOps       => false
  | .hotMerkleRetractOps           => false
  | .hotSessionRekeyEpoch          => false
  | .hotClusterEpoch               => false

abbrev ClosureVal (_ : ClosureSlot) := Nat

def zeroClosureBudgetDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n = 0), display := toString }

def closureModuleLineBoundDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n ≤ 650), display := toString }

def unrestrictedClosureNatDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun _ => true, display := toString }

def closureRecordDesc : RecordDescription ClosureSlot ClosureVal :=
  { name := "KontinuumActorProtocolZeroMutexClosure"
    keys :=
      [ .actorProtocolMutexBudget, .mutexGuardImportBudget
      , .leakedSessionClientBudget, .duplicateDisconnectHookBudget
      , .maxActorProtocolModuleLines, .hotSingleFlightShardOps
      , .hotMerkleRetractOps, .hotSessionRekeyEpoch, .hotClusterEpoch ]
    label := fun
      | .actorProtocolMutexBudget      => "actor-protocol-mutex-budget"
      | .mutexGuardImportBudget        => "mutex-guard-import-budget"
      | .leakedSessionClientBudget     => "leaked-session-client-budget"
      | .duplicateDisconnectHookBudget => "duplicate-disconnect-hook-budget"
      | .maxActorProtocolModuleLines   => "max-actor-protocol-module-lines"
      | .hotSingleFlightShardOps       => "hot-single-flight-shard-ops"
      | .hotMerkleRetractOps           => "hot-merkle-retract-ops"
      | .hotSessionRekeyEpoch          => "hot-session-rekey-epoch"
      | .hotClusterEpoch               => "hot-cluster-epoch"
    field := fun
      | .actorProtocolMutexBudget      => zeroClosureBudgetDesc      "actor-protocol-mutex-zero"
      | .mutexGuardImportBudget        => zeroClosureBudgetDesc      "mutex-guard-import-zero"
      | .leakedSessionClientBudget     => zeroClosureBudgetDesc      "leaked-session-client-zero"
      | .duplicateDisconnectHookBudget => zeroClosureBudgetDesc      "duplicate-disconnect-hook-zero"
      | .maxActorProtocolModuleLines   => closureModuleLineBoundDesc "max-actor-protocol-module-lines-bound"
      | .hotSingleFlightShardOps       => unrestrictedClosureNatDesc "hot-single-flight-shard-ops-nat"
      | .hotMerkleRetractOps           => unrestrictedClosureNatDesc "hot-merkle-retract-ops-nat"
      | .hotSessionRekeyEpoch          => unrestrictedClosureNatDesc "hot-session-rekey-epoch-nat"
      | .hotClusterEpoch               => unrestrictedClosureNatDesc "hot-cluster-epoch-nat" }

theorem hotClusterEpochUpdatePreservesColdSlots
    (rec : Record ClosureSlot ClosureVal)
    (nextEpoch : Nat)
    (hAcc : closureRecordDesc.accepts rec = true)
    (other : ClosureSlot)
    (hNe : other ≠ .hotClusterEpoch) :
    (closureRecordDesc.set rec .hotClusterEpoch nextEpoch).map
        closureRecordDesc.accepts = .ok true ∧
    (closureRecordDesc.set rec .hotClusterEpoch nextEpoch).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : closureRecordDesc.keys.any
      (fun candidate => decide (candidate = ClosureSlot.hotClusterEpoch)) = true := by
    decide
  have hField : (closureRecordDesc.field .hotClusterEpoch).accepts nextEpoch = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      closureRecordDesc rec .hotClusterEpoch nextEpoch hAcc hDecl hField,
    RecordDescription.set_lookup_other
      closureRecordDesc rec .hotClusterEpoch other nextEpoch hNe hDecl hField
  ⟩

abbrev ClosureState := State ClosureSlot ClosureVal
abbrev ClosurePatch := Patch ClosureSlot ClosureVal

def ClosurePatch.noop : ClosurePatch where
  apply := fun st k => st k
  touched := []
  frame := by intro _ _ _; rfl
  obligations := []

def foldClosurePatches (ps : List ClosurePatch) : ClosurePatch :=
  ps.foldl Patch.then ClosurePatch.noop

def HotClosurePatch (p : ClosurePatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotClosurePatch
    (acc : ClosurePatch) (ps : List ClosurePatch)
    (hAcc : HotClosurePatch acc)
    (hPs : ∀ p ∈ ps, HotClosurePatch p) :
    HotClosurePatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih
      · intro k hk
        simp [Patch.then] at hk
        rcases hk with hInAcc | hInP
        · exact hAcc k hInAcc
        · exact hPs p (by simp) k hInP
      · intro q hq
        exact hPs q (by simp [hq])

theorem arbitraryHotClosurePatchesPreserveAllColdSlots
    (ps : List ClosurePatch)
    (hHot : ∀ p ∈ ps, HotClosurePatch p)
    (st : ClosureState)
    (slot : ClosureSlot)
    (hCold : slot.isCold = true) :
    (foldClosurePatches ps).apply st slot = st slot := by
  have hAllHot : HotClosurePatch (foldClosurePatches ps) :=
    foldlHotClosurePatch ClosurePatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldClosurePatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblZeroMutexClosureContract : Obligation ClosureSlot ClosureVal where
  dependencies :=
    [ .actorProtocolMutexBudget, .mutexGuardImportBudget
    , .leakedSessionClientBudget, .duplicateDisconnectHookBudget
    , .maxActorProtocolModuleLines ]
  holds := fun st =>
    st .actorProtocolMutexBudget = 0 ∧
    st .mutexGuardImportBudget = 0 ∧
    st .leakedSessionClientBudget = 0 ∧
    st .duplicateDisconnectHookBudget = 0 ∧
    st .maxActorProtocolModuleLines ≤ 650
  stable := by
    intro before after hAgree hHolds
    have hM := hAgree .actorProtocolMutexBudget (by simp)
    have hG := hAgree .mutexGuardImportBudget (by simp)
    have hL := hAgree .leakedSessionClientBudget (by simp)
    have hD := hAgree .duplicateDisconnectHookBudget (by simp)
    have hS := hAgree .maxActorProtocolModuleLines (by simp)
    rw [← hM, ← hG, ← hL, ← hD, ← hS]
    exact hHolds

def hotClosureStepPatch
    (nextSf nextMkv nextRekey nextCluster : Nat) : ClosurePatch where
  apply := fun st k => match k with
    | .hotSingleFlightShardOps => nextSf
    | .hotMerkleRetractOps     => nextMkv
    | .hotSessionRekeyEpoch    => nextRekey
    | .hotClusterEpoch         => nextCluster
    | other                    => st other
  touched :=
    [ .hotSingleFlightShardOps, .hotMerkleRetractOps
    , .hotSessionRekeyEpoch, .hotClusterEpoch ]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotClosureStepPreservesObligation
    (st : ClosureState)
    (nextSf nextMkv nextRekey nextCluster : Nat)
    (hHolds : oblZeroMutexClosureContract.holds st) :
    oblZeroMutexClosureContract.holds
      ((hotClosureStepPatch nextSf nextMkv nextRekey nextCluster).apply st) := by
  apply oblZeroMutexClosureContract.stable st
    ((hotClosureStepPatch nextSf nextMkv nextRekey nextCluster).apply st)
  · intro dep hDep
    simp [oblZeroMutexClosureContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: `SharedCellRefinement` & `ComponentPublication` Permanence -/

theorem sharedFallbackPoolSingleInstall
    {Pool : Type} (pool : Pool) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project pool st).code = some pool ∧ st.builds = 1 :=
  CellRefinement.ready_current pool events st htrans hready

theorem sharedFallbackPoolWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure ZeroMutexClosureCert where
  actorProtocolMutexCount   : Nat
  mutexGuardImportCount     : Nat
  leakedSessionClientCount  : Nat
  duplicateDisconnectHooks  : Nat
  maxActorProtocolLines     : Nat
  deriving DecidableEq, Repr

def closureCertAdmissible (c : ZeroMutexClosureCert) : Bool :=
  decide (c.actorProtocolMutexCount = 0 ∧
          c.mutexGuardImportCount = 0 ∧
          c.leakedSessionClientCount = 0 ∧
          c.duplicateDisconnectHooks = 0 ∧
          c.maxActorProtocolLines ≤ 650)

def publishZeroMutexClosureOnce
    (currentHead : Option ZeroMutexClosureCert)
    (cand : ZeroMutexClosureCert) :
    Result (Option ZeroMutexClosureCert) :=
  installChecked (none : Option ZeroMutexClosureCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (closureCertAdmissible cand)

theorem closureCertificateRejectsInvalidContract
    (currentHead : Option ZeroMutexClosureCert)
    (cand : ZeroMutexClosureCert)
    (hInvalid : closureCertAdmissible cand = false) :
    publishZeroMutexClosureOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishZeroMutexClosureOnce, installChecked, install, hInvalid]

theorem closureCertificateInstallsOnce
    (cand : ZeroMutexClosureCert)
    (hAdm : closureCertAdmissible cand = true) :
    publishZeroMutexClosureOnce none cand = ⟨some cand, true⟩ := by
  simp [publishZeroMutexClosureOnce, installChecked, install, hAdm]

theorem closureCertificateRejectsOverwrite
    (existing cand : ZeroMutexClosureCert) :
    publishZeroMutexClosureOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishZeroMutexClosureOnce, installChecked, install]

/-! ## Section D: Unbounded Bi-Temporal Retraction Join-Semilattice -/

structure RetractWatermark where
  dirtyMask : Nat
  maxKt     : Nat
  deriving DecidableEq, Repr

def joinWatermark (a b : RetractWatermark) : RetractWatermark :=
  { dirtyMask := a.dirtyMask ||| b.dirtyMask
    maxKt     := min a.maxKt b.maxKt }

theorem joinWatermarkComm (a b : RetractWatermark) :
    joinWatermark a b = joinWatermark b a := by
  cases a; cases b
  simp [joinWatermark, Nat.or_comm, Nat.min_comm]

theorem joinWatermarkAssoc (a b c : RetractWatermark) :
    joinWatermark (joinWatermark a b) c = joinWatermark a (joinWatermark b c) := by
  cases a; cases b; cases c
  simp [joinWatermark, Nat.or_assoc, Nat.min_assoc]

theorem joinWatermarkIdem (a : RetractWatermark) :
    joinWatermark a a = a := by
  cases a
  simp [joinWatermark, Nat.or_self]

def entryValidUnder (zoneMask factKt : Nat) (w : RetractWatermark) : Prop :=
  (zoneMask &&& w.dirtyMask) = 0 ∧ factKt ≤ w.maxKt

theorem retractionAntitoneValidity (zoneMask factKt : Nat) (a b : RetractWatermark) :
    entryValidUnder zoneMask factKt (joinWatermark a b) →
      entryValidUnder zoneMask factKt a ∧ entryValidUnder zoneMask factKt b := by
  rintro ⟨hMask, hKt⟩
  rw [joinWatermark] at hMask hKt
  dsimp at hMask hKt
  have hA : (zoneMask &&& a.dirtyMask) = 0 := by
    apply Nat.eq_of_testBit_eq
    intro i
    have hi := congrArg (fun n => n.testBit i) hMask
    simp only [Nat.testBit_and, Nat.testBit_or, Nat.zero_testBit] at hi ⊢
    cases hZ : zoneMask.testBit i <;> cases hDa : a.dirtyMask.testBit i <;>
      cases hDb : b.dirtyMask.testBit i <;> simp_all
  have hB : (zoneMask &&& b.dirtyMask) = 0 := by
    apply Nat.eq_of_testBit_eq
    intro i
    have hi := congrArg (fun n => n.testBit i) hMask
    simp only [Nat.testBit_and, Nat.testBit_or, Nat.zero_testBit] at hi ⊢
    cases hZ : zoneMask.testBit i <;> cases hDa : a.dirtyMask.testBit i <;>
      cases hDb : b.dirtyMask.testBit i <;> simp_all
  exact ⟨⟨hA, Nat.le_trans hKt (Nat.min_le_left _ _)⟩,
         ⟨hB, Nat.le_trans hKt (Nat.min_le_right _ _)⟩⟩

/-! ## Section E: Unbounded Monotonic Valid-Prefix Shrinking & Dropped-Block Conservation -/

def shrinkValidLen (cur candidate : Nat) : Nat :=
  min cur candidate

def shrinkFold (init : Nat) (updates : List Nat) : Nat :=
  updates.foldl shrinkValidLen init

def droppedFold (init : Nat) (updates : List Nat) : Nat :=
  (updates.foldl (fun (st : Nat × Nat) cand =>
    let nxt := shrinkValidLen st.1 cand
    (nxt, st.2 + (st.1 - nxt))) (init, 0)).2

theorem shrinkValidLenLe (cur candidate : Nat) :
    shrinkValidLen cur candidate ≤ cur :=
  Nat.min_le_left cur candidate

theorem shrinkFoldLeInit (init : Nat) (updates : List Nat) :
    shrinkFold init updates ≤ init := by
  induction updates generalizing init with
  | nil => exact Nat.le_refl init
  | cons u us ih =>
    simp only [shrinkFold, List.foldl]
    exact Nat.le_trans (ih (shrinkValidLen init u)) (shrinkValidLenLe init u)

theorem shrinkDroppedConservation (init : Nat) (updates : List Nat) :
    shrinkFold init updates + droppedFold init updates = init := by
  suffices h : ∀ (cur acc : Nat) (us : List Nat),
      let r := us.foldl (fun (st : Nat × Nat) cand =>
        let nxt := shrinkValidLen st.1 cand
        (nxt, st.2 + (st.1 - nxt))) (cur, acc)
      r.1 = shrinkFold cur us ∧ r.1 + r.2 = cur + acc by
    have hZero := h init 0 updates
    dsimp at hZero
    simpa [droppedFold, hZero.1] using hZero.2
  intro cur acc us
  induction us generalizing cur acc with
  | nil => simp [shrinkFold]
  | cons u us ih =>
    dsimp [shrinkFold, List.foldl]
    have hle : shrinkValidLen cur u ≤ cur := shrinkValidLenLe cur u
    have hstep := ih (shrinkValidLen cur u) (acc + (cur - shrinkValidLen cur u))
    dsimp at hstep
    refine ⟨hstep.1, ?_⟩
    omega

/-! ## Section F: Unbounded Session Snapshot Rekey Monotonicity & Closed Absorption -/

inductive SessionSnap where
  | openAt (epoch : Nat)
  | closed
  deriving DecidableEq, Repr

def tryRekeySnap (cur : SessionSnap) (nextEpoch : Nat) : SessionSnap :=
  match cur with
  | .closed => .closed
  | .openAt ep => if ep < nextEpoch then .openAt nextEpoch else .openAt ep

def closeSnap (_cur : SessionSnap) : SessionSnap := .closed

theorem closedSnapAbsorbing (nextEpoch : Nat) :
    tryRekeySnap .closed nextEpoch = .closed := rfl

theorem rekeySnapEpochMonotone (ep nextEpoch : Nat) :
    ∃ ep', tryRekeySnap (.openAt ep) nextEpoch = .openAt ep' ∧ ep ≤ ep' := by
  dsimp [tryRekeySnap]
  split
  · next hLt => exact ⟨nextEpoch, rfl, Nat.le_of_lt hLt⟩
  · exact ⟨ep, rfl, Nat.le_refl ep⟩

theorem rekeyAfterCloseNeverReopens (s : SessionSnap) (epochs : List Nat) :
    epochs.foldl tryRekeySnap (closeSnap s) = .closed := by
  induction epochs with
  | nil => rfl
  | cons e es ih => simpa [closeSnap, tryRekeySnap] using ih

/-! ## Section G: Unbounded Monotonic CAS-Max Worker Epoch & Exact-Once Directory Removal -/

def casMaxEpoch (cur candidate : Nat) : Nat :=
  max cur candidate

theorem casMaxEpochComm (a b : Nat) :
    casMaxEpoch a b = casMaxEpoch b a :=
  Nat.max_comm a b

theorem casMaxEpochAssoc (a b c : Nat) :
    casMaxEpoch (casMaxEpoch a b) c = casMaxEpoch a (casMaxEpoch b c) :=
  Nat.max_assoc a b c

theorem casMaxEpochFoldGe (init : Nat) (bumps : List Nat) :
    init ≤ bumps.foldl casMaxEpoch init := by
  induction bumps generalizing init with
  | nil => exact Nat.le_refl init
  | cons b bs ih =>
    simp only [List.foldl]
    exact Nat.le_trans (Nat.le_max_left init b) (ih (casMaxEpoch init b))

theorem casMaxEpochFoldGeMem (init : Nat) (bumps : List Nat) (x : Nat) (hx : x ∈ bumps) :
    x ≤ bumps.foldl casMaxEpoch init := by
  induction bumps generalizing init with
  | nil => cases hx
  | cons b bs ih =>
    simp only [List.foldl]
    cases hx with
    | head =>
      exact Nat.le_trans (Nat.le_max_right init x) (casMaxEpochFoldGe (casMaxEpoch init x) bs)
    | tail _ hmem =>
      exact ih (casMaxEpoch init b) hmem

def removeFirstEq {α : Type} [DecidableEq α] (target : α) : List α → List α × Bool
  | [] => ([], false)
  | x :: xs =>
    if x = target then
      (xs, true)
    else
      let (rest, found) := removeFirstEq target xs
      (x :: rest, found)

theorem removeFirstEqLengthConservation {α : Type} [DecidableEq α]
    (target : α) (xs : List α) :
    (removeFirstEq target xs).1.length + (if (removeFirstEq target xs).2 then 1 else 0) = xs.length := by
  induction xs with
  | nil => simp [removeFirstEq]
  | cons x rest ih =>
    unfold removeFirstEq
    split
    · simp
    · dsimp
      cases h : removeFirstEq target rest with
      | mk ys found =>
        rw [h] at ih
        dsimp at ih
        simp
        omega

theorem removeFirstEqNotMemOfNodup {α : Type} [DecidableEq α]
    (target : α) (xs : List α) (hNd : xs.Nodup) :
    target ∉ (removeFirstEq target xs).1 := by
  induction xs with
  | nil => simp [removeFirstEq]
  | cons x rest ih =>
    rw [List.nodup_cons] at hNd
    unfold removeFirstEq
    split
    · next hEq =>
      subst hEq
      exact hNd.1
    · next hNe =>
      dsimp
      intro hMem
      cases hMem with
      | head => exact hNe rfl
      | tail _ hTail => exact ih hNd.2 hTail

/-! ## Section H: Plane-Wide Zero-Mutex Closure Over Arbitrary Module Lists -/

def totalMutexCount (counts : List Nat) : Nat :=
  counts.foldl (· + ·) 0

theorem zeroMutexClosureAllZero (counts : List Nat)
    (hZero : ∀ c ∈ counts, c = 0) :
    totalMutexCount counts = 0 := by
  suffices h : ∀ (acc : Nat) (cs : List Nat), (∀ c ∈ cs, c = 0) → cs.foldl (· + ·) acc = acc by
    exact h 0 counts hZero
  intro acc cs hc
  induction cs generalizing acc with
  | nil => rfl
  | cons x xs ih =>
    have hx : x = 0 := hc x List.mem_cons_self
    have hxs : ∀ c ∈ xs, c = 0 := fun c hmem => hc c (List.mem_cons_of_mem x hmem)
    simpa [List.foldl, hx] using ih acc hxs

end Kontinuum.ActorProtocolZeroMutexClosure
