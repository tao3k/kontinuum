-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.LineagePrefixGeometry

/-- Physical IDs in native order, cropped to min(maxBlocks,(position+1)/tpb).
    Trimming the last partial page is part of the algorithm. -/
abbrev Row := List Int
def physicalLcp : Row → Row → Nat
  | a :: as', b :: bs => if 0 ≤ a ∧ a = b then 1 + physicalLcp as' bs else 0
  | _, _ => 0

def common : Nat → Row → Row → Prop
  | 0, _, _ => True
  | k+1, a :: as', b :: bs => 0 ≤ a ∧ a = b ∧ common k as' bs
  | _+1, _, _ => False

theorem native_threshold (k : Nat) (a b : Row) : k ≤ physicalLcp a b ↔ common k a b := by
  induction k generalizing a b with
  | zero => simp [common]
  | succ k ih =>
    cases a <;> cases b <;> simp [common, physicalLcp]
    split
    next h =>
      obtain ⟨nonneg,rfl⟩ := h
      rw [Nat.add_comm 1]
      simp [nonneg,ih]
    next h =>
      constructor
      · intro impossible; omega
      · intro test; exact False.elim (h ⟨test.1,test.2.1⟩)

private theorem flip {k a b} (h : common k a b) : common k b a := by
  induction k generalizing a b with
  | zero => trivial
  | succ k ih =>
    cases a <;> cases b <;> simp only [common] at *
    all_goals first | contradiction | exact ⟨h.2.1 ▸ h.1,h.2.1.symm,ih h.2.2⟩

private theorem chain {k a b c} (h : common k a b) (j : common k b c) : common k a c := by
  induction k generalizing a b c with
  | zero => trivial
  | succ k ih =>
    cases a <;> cases b <;> cases c <;> simp only [common] at *
    all_goals first | contradiction | exact ⟨h.1,h.2.1.trans j.2.1,ih h.2.2 j.2.2⟩

def adjacent (k : Nat) (first : Row) : List Row → Prop
  | [] => True
  | y :: ys => common k first y ∧ adjacent k y ys

/-- All group minima (the source scans from the first row) are reproduced
    by thresholding adjacent LCPs over that group's consecutive index range.
    Applies to maximal clusters and their smaller LIN4 subgroups. -/
theorem adjacent_exact (k : Nat) (first : Row) (tail : List Row) :
    adjacent k first tail ↔ ∀ y ∈ tail, common k first y := by
  induction tail generalizing first with
  | nil => simp [adjacent]
  | cons y ys ih =>
    simp only [adjacent,ih,List.mem_cons,forall_eq_or_imp]
    constructor
    · rintro ⟨head,rest⟩
      exact ⟨head,fun z hz => chain head (rest z hz)⟩
    · rintro ⟨head,rest⟩
      exact ⟨head,fun z hz => chain (flip head) (rest z hz)⟩

/-- A geometry plan is reusable within one command after the source's
    permutation and thresholds have been fixed. Layer bindings (including
    offset, Q and selection policy) are supplied at each use. -/
theorem encode_each_layer {G Plan Layer Out : Type} (geometry : Layer → G)
    (build : G → Plan) (encode : Layer → Plan → Out) (layers : List Layer) (sealed : G)
    (held : ∀ l ∈ layers, geometry l = sealed) :
    layers.map (fun l => encode l (build (geometry l))) =
      layers.map (fun l => encode l (build sealed)) := by
  exact List.map_congr_left (fun l mem => by rw [held l mem])

/-- Same first page and row count, but a COW on the second full page changes
    the shared bound. Reusing the old interval would include a private page. -/
example : common 2 [3,4] [3,4] ∧ ¬ common 2 [3,4] [3,7] := by simp [common]

example : physicalLcp [3,-1,4] [3,-1,4] = 1 := by decide

/-- A single qualified homogeneous LIN4 cluster. Discovery compares its
    first row against every follower, the cluster minimum repeats that pass,
    and each subgroup computes its own minimum. Each pair below names one
    call to the source's LCP helper, excluding the sorting comparator. -/
def anchorPairs (offset followers : Nat) :=
  (List.range followers).map (fun i => (offset,offset+1+i))

def lin4Calls (groups : Nat) :=
  let rows := groups*4
  let cluster := anchorPairs 0 (rows-1)
  cluster ++ cluster ++ (List.range groups).flatMap (fun g => anchorPairs (4*g) 3)

def neighborPairs (rows : Nat) := (List.range (rows-1)).map (fun i => (i,i+1))

example : (lin4Calls 8).length * 16 = 1376 ∧ (neighborPairs 32).length = 31 := by decide

/-- Boundary mask after the first row, in the already sorted source order.
    True starts a new cluster. The source keeps the cluster's anchor until
    a failure; the candidate tests each neighboring pair exactly once. -/
def boundaries (useNeighbor : Bool) (k : Nat) (anchor prev : Row) : List Row → List Bool
  | [] => []
  | row :: rest =>
    let probe := if useNeighbor then prev else anchor
    if k ≤ physicalLcp probe row then
      false :: boundaries useNeighbor k anchor row rest
    else true :: boundaries useNeighbor k row row rest

/-- Empty, sentinel-shortened and partial rows can start a singleton whose
    self LCP is below the threshold; equality handles that initial cut. -/
theorem boundaries_exact (k : Nat) (anchor prev : Row) (rest : List Row)
    (same : anchor = prev ∨ common k anchor prev) :
    boundaries true k anchor prev rest = boundaries false k anchor prev rest := by
  induction rest generalizing anchor prev with
  | nil => rfl
  | cons row tail ih =>
    have equiv : common k anchor row ↔ common k prev row := by
      rcases same with rfl | h
      · rfl
      · exact ⟨fun x => chain (flip h) x, fun x => chain h x⟩
    by_cases ok : k ≤ physicalLcp anchor row
    · have h := (native_threshold ..).mp ok
      have nxt := (native_threshold k prev row).mpr (equiv.mp h)
      simp [boundaries,ok,nxt,ih anchor row (Or.inr h)]
    · have nxt : ¬ k ≤ physicalLcp prev row := fun h =>
        ok ((native_threshold ..).mpr (equiv.mpr ((native_threshold ..).mp h)))
      simp [boundaries,ok,nxt,ih row row (Or.inl rfl)]

/-- Position is zero-based. The original SUPER32 loop converts both cuts to
    16-token tiles and includes the current tile when mt >= st. -/
def privateTiles (tpb sharedBlocks pos : Nat) : Nat :=
  let st := sharedBlocks*(tpb/16)
  let mt := pos/16
  if mt ≥ st then mt-st+1 else 0

structure Choice where
  audit : Bool
  selectSuper : Bool
  hasPipelines : Bool
  nonemptyTilesWithinCap : Bool

/-- After common D256 eligibility and a usable LIN4 grouping, and after the
    earlier FA2 override has been ruled out. The selector is sampled per use. -/
def superAllowed (choice : Choice) (tpb : Nat) (sharedPos : List (Nat × Nat)) : Bool :=
  !choice.audit && choice.selectSuper && choice.hasPipelines && choice.nonemptyTilesWithinCap &&
    sharedPos.all (fun sp => decide (privateTiles tpb sp.1 sp.2 ≤ 32))

theorem private_tile_projection (p q : Nat) (sameTile : p/16 = q/16) (tpb sh : Nat) :
    privateTiles tpb sh p = privateTiles tpb sh q := by simp [privateTiles,sameTile]

/-- The precise last admissible zero-based cursor for a shared extent.
    Native page sizes in this path are positive multiples of 16. -/
theorem super_tail_cut (blocks tileGroups pos : Nat) :
    privateTiles (16*tileGroups) blocks pos ≤ 32 ↔ pos < (blocks*tileGroups)*16+512 := by
  simp [privateTiles]
  split <;> omega

def maxPrivate (tpb : Nat) : List (Nat × Nat) → Nat
  | [] => 0
  | (sh,pos) :: rest => max (privateTiles tpb sh pos) (maxPrivate tpb rest)

theorem tail_max_exact (tpb : Nat) (rows : List (Nat × Nat)) :
    maxPrivate tpb rows ≤ 32 ↔ ∀ r ∈ rows, privateTiles tpb r.1 r.2 ≤ 32 := by
  induction rows with
  | nil => simp [maxPrivate]
  | cons r rs ih => cases r; simp [maxPrivate,Nat.max_le,ih]

/-- All dispatch choices remain late bound. A single tail maximum certifies
    all original row cursors for this immutable command image. -/
theorem select_with_max (choice : Choice) (tpb : Nat) (rows : List (Nat × Nat)) :
    superAllowed choice tpb rows =
      (!choice.audit && choice.selectSuper && choice.hasPipelines && choice.nonemptyTilesWithinCap &&
        decide (maxPrivate tpb rows ≤ 32)) := by
  have h : rows.all (fun sp => decide (privateTiles tpb sp.1 sp.2 ≤ 32)) =
      decide (maxPrivate tpb rows ≤ 32) := by
    apply Bool.eq_iff_iff.mpr
    simp [List.all_eq_true,tail_max_exact]
  simp only [superAllowed,h]

private def fast : Choice := ⟨false,true,true,true⟩
theorem same_pages_different_dispatch :
    (1023+1)/64 = (1024+1)/64 ∧ privateTiles 64 8 1023 = 32 ∧ privateTiles 64 8 1024 = 33 ∧
    superAllowed fast 64 [(8,1023)] = true ∧ superAllowed fast 64 [(8,1024)] = false ∧
    superAllowed {fast with audit := true} 64 [(8,1023)] = false := by decide

def serverIdwrOnlineCompactionStressAdmissible (tenantCorpusCount : Nat)
    (badPortOrU32OobAdmitted compactionStressSealed : Bool) : Bool :=
  decide (tenantCorpusCount = 4) && (!badPortOrU32OobAdmitted) && compactionStressSealed

theorem serverIdwrOnlineCompactionStressAdmissibleFailClosed (tenantCorpusCount : Nat)
    (badPortOrU32OobAdmitted compactionStressSealed : Bool)
    (h : serverIdwrOnlineCompactionStressAdmissible tenantCorpusCount badPortOrU32OobAdmitted compactionStressSealed = true) :
    tenantCorpusCount = 4 ∧ badPortOrU32OobAdmitted = false ∧ compactionStressSealed = true := by
  unfold serverIdwrOnlineCompactionStressAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyCompactionStressStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_port_or_u32_oob", (0, false))]
  | _ => []

private def buggyCompactionStressSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyCompactionStressStep

theorem backwardSearchRefutesCompactionStressBadPortOrU32Oob :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyCompactionStressSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_port_or_u32_oob", (0, false))] },
   by rfl, rfl⟩

private def fixedCompactionStressStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepCompact", (1, true))]
  | _ => []

private def fixedCompactionStressSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedCompactionStressStep

theorem backwardSearchProvesCompactionStressBadPortOrU32OobUnreachable :
    (LeanPoo.Verification.backwardSearch fixedCompactionStressSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard serverIdwrOnlineCompactionStressAdmissible 4 false true == true
#guard serverIdwrOnlineCompactionStressAdmissible 4 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverIdwrOnlineCompactionStressSafetyEntry
  proves: [
    native_threshold,
    adjacent_exact,
    boundaries_exact,
    private_tile_projection,
    super_tail_cut,
    tail_max_exact,
    select_with_max,
    same_pages_different_dispatch,
    serverIdwrOnlineCompactionStressAdmissibleFailClosed,
    backwardSearchRefutesCompactionStressBadPortOrU32Oob,
    backwardSearchProvesCompactionStressBadPortOrU32OobUnreachable
  ]

end Kontinuum.LineagePrefixGeometry
