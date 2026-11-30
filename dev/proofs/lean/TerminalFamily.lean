-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CausalChunk
import GreedyScoreReturn

namespace Kontinuum.TerminalFamily
open CausalChunk GreedyScoreReturn

/-- A qualified terminal graph region. Only the state write uses the branch
    address. The suffix can observe its position and entire ordered visible
    prefix. Both actors use the same loaded operations and numerical order. -/
structure Ops (H K V : Type) where
  kv : Nat → H → K
  finish : Nat → H → List K → H
  normalize : H → V

def layer (op : Ops H K V) (mem : Mem K) : Layer H K :=
  ⟨fun r => op.kv r.1.2 r.2, fun r ks => op.finish r.1.2 r.2 ks, mem⟩

structure Cut (H K : Type) where
  pos : Nat
  input : H
  visibleKV : List K

def freeze (op : Ops H K V) (mem : Mem K) (r : Row H) : Cut H K :=
  ⟨r.1.2, r.2, readPrefix (putKV (layer op mem) mem r) r.1⟩

def evaluate (op : Ops H K V) (c : Cut H K) : V :=
  op.normalize (op.finish c.pos c.input c.visibleKV)

/-- Independent serial oracle. A can complete its own state write even if
    its hidden result will be supplied by a different, qualified root. -/
theorem independent_state_shared_value (op : Ops H K V) (ma mb : Mem K) (a b : Row H)
    (same : freeze op ma a = freeze op mb b) :
    (serialOne (layer op ma) ma a).1 = putKV (layer op ma) ma a ∧
    op.normalize (serialOne (layer op ma) ma a).2.2 =
      op.normalize (serialOne (layer op mb) mb b).2.2 := by
  exact ⟨rfl, congrArg (evaluate op) same⟩

/-- The client row denotes its reference operands. It need not have a
    physical hidden allocation. Only the leader's signed result is read. -/
theorem receipt_at_cut (table : List (Issued O)) (q : Issued O) (placed : table[i]? = some q)
    (receipt : retain (table.map Issued.owner) (table.map Issued.word) i = some (q.owner,.token winner))
    (op : Ops H K (Fin q.hidden → Word)) (ma mb : Mem K) (a b : Row H)
    (same : freeze op ma a = freeze op mb b) (client : MaskedHead.Row q.hidden)
    (spec : MaskedHead.Loaded q.profile client) (binding : q.row.binding = client.binding)
    (math : q.row.math = client.math) (weights : ∀ n, n < q.profile.rows*q.hidden →
      q.row.physical n = client.physical n)
    (producer : q.row.input (MaskedHead.operand q.profile) = evaluate op (freeze op mb b))
    (consumer : client.input (MaskedHead.operand q.profile) = evaluate op (freeze op ma a))
    (evidence : (selected = winner ∧ winner ∈ client.candidates ∧
        ∀ t ∈ client.candidates, t ∈ q.row.candidates) ∨
      (client.candidates = [selected] ∧ selected ∈ q.row.candidates)) :
    serial q.profile.rows (MaskedHead.eligible q.profile client) (MaskedHead.logicalWord q.profile client)
      (List.range q.profile.rows) = .token selected := by
  have shared : SharedProjection.SameOperands q.profile q.row client :=
    ⟨binding,math,producer.trans ((congrArg (evaluate op) same.symm).trans consumer.symm),weights⟩
  rcases evidence with ⟨rfl,allowed,within⟩ | ⟨only,old⟩
  · exact LateMask.retained_subset table q placed receipt client spec shared allowed within
  · exact LateMask.retained_singleton table q placed receipt client spec shared only old

abbrev Support := Nat → Prop
def Within (x y : Support) := ∀ i, x i → y i
def AtMostOne (m : Support) := ∀ i j, m i → m j → i = j
def MemoCovers (prior : Support) (winner : Nat) (m : Support) :=
  Within m prior ∧ (m winner ∨ AtMostOne m)

/-- The largest allowed mask and the largest winner-free mask suffice
    for a complete interval of possible masks. -/
theorem envelope_exact (prior lo hi : Support) (winner : Nat) (valid : Within lo hi) :
    (∀ m, Within lo m → Within m hi → MemoCovers prior winner m) ↔
      Within hi prior ∧ (lo winner ∨ AtMostOne (fun t => hi t ∧ t ≠ winner)) := by
  constructor
  · intro allMasks
    refine ⟨(allMasks hi valid (fun _ h => h)).1, ?_⟩
    by_cases forced : lo winner
    · exact Or.inl forced
    · right
      let without : Support := fun t => hi t ∧ t ≠ winner
      have lower : Within lo without := fun i h =>
        ⟨valid i h,fun eq => forced (eq ▸ h)⟩
      rcases (allMasks without lower (fun _ h => h.1)).2 with h | h
      · exact False.elim (h.2 rfl)
      · exact h
  · rintro ⟨cover, bound⟩ m lower upper
    refine ⟨fun i h => cover i (upper i h), ?_⟩
    rcases bound with w | small
    · exact Or.inl (lower winner w)
    · by_cases w : m winner
      · exact Or.inl w
      · exact Or.inr (fun i j a b => small i j
          ⟨upper i a, fun eq => w (eq ▸ a)⟩ ⟨upper j b, fun eq => w (eq ▸ b)⟩)

/-- After the first uncovered demand has claimed production, later
    demands can join in-flight work or read the sealed value. A single
    generation stays resident throughout this demand horizon. -/
def evaluations (claimed : Bool) : List Bool → Nat
  | [] => 0
  | miss :: rest => (if miss && !claimed then 1 else 0) + evaluations (claimed || miss) rest

theorem one_replay (demands : List Bool) (claimed : Bool) :
    evaluations claimed demands = if !claimed && demands.contains true then 1 else 0 := by
  induction demands generalizing claimed with
  | nil => cases claimed <;> rfl
  | cons miss ds ih => cases claimed <;> cases miss <;> simp [evaluations,ih]

def lazyWork (hold replay : Nat) (demands : List Bool) :=
  hold + replay * evaluations false demands

/-- Hold includes the cut and pins at the same horizon; save includes
    capture and lease of B's normalized row. Common work has cancelled.
    The empty trace and one uncovered request witness the exact bounds. -/
theorem eager_dominates (save hold replay : Nat) :
    (∀ ds, save ≤ lazyWork hold replay ds) ↔ save ≤ hold := by
  constructor
  · intro h; simpa [lazyWork,evaluations] using h []
  · intro h ds; exact Nat.le_trans h (Nat.le_add_right ..)

theorem lazy_dominates (save hold replay : Nat) :
    (∀ ds, lazyWork hold replay ds ≤ save) ↔ hold+replay ≤ save := by
  constructor
  · intro h; simpa [lazyWork,evaluations] using h [true]
  · intro h ds
    simp only [lazyWork,one_replay]
    split <;> simp_all <;> omega

#print axioms independent_state_shared_value
#print axioms receipt_at_cut
#print axioms LateMask.retained_singleton
#print axioms envelope_exact
#print axioms one_replay
#print axioms eager_dominates
#print axioms lazy_dominates
end Kontinuum.TerminalFamily
