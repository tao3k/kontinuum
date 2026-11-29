-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.MetalRowOrder

inductive Mode | pairOfQuads | quad | scalar deriving DecidableEq
def denseMode (h : Nat) : Mode :=
  if h % 8 = 0 then .pairOfQuads else if h % 4 = 0 then .quad else .scalar

/-- Interpreted as either rounded words or an ordered compiler expression.
    All operands to plus, including initial zeroes, are explicit. -/
structure Ops (α : Type) where
  zero : α
  plus : α → α → α
  product : Nat → α

def quad (op : Ops α) (g : Nat) : α :=
  let k := 4*g
  op.plus (op.plus (op.product k) (op.product (k+1)))
          (op.plus (op.product (k+2)) (op.product (k+3)))

def accumulate (op : Ops α) (blocks lane : Nat) (value : Nat → α) :=
  (List.range ((blocks+31)/32)).foldl (fun acc pass =>
    let block := lane+32*pass
    if block < blocks then op.plus acc (value block) else acc) op.zero

def lane (op : Ops α) (mode : Mode) (h l : Nat) := match mode with
  | .pairOfQuads => op.plus (accumulate op (h/8) l (fun g => quad op (2*g)))
                            (accumulate op (h/8) l (fun g => quad op (2*g+1)))
  | .quad => accumulate op (h/4) l (quad op)
  | .scalar => accumulate op h l op.product

def score (op : Ops α) (mode : Mode) (h : Nat) :=
  ([16,8,4,2,1].foldl
    (fun lanes offset l => op.plus (lanes l) (lanes (l+offset))) (lane op mode h)) 0

structure Interprets (f : α → β) (a : Ops α) (b : Ops β) : Prop where
  zero : f a.zero = b.zero
  plus : ∀ x y, f (a.plus x y) = b.plus (f x) (f y)
  product : ∀ i, f (a.product i) = b.product i

private theorem map_quad {f : α → β} {a : Ops α} {b : Ops β} (ok : Interprets f a b) (g : Nat) :
    f (quad a g) = quad b g := by simp [quad,ok.plus,ok.product]

private theorem map_acc {f : α → β} {a : Ops α} {b : Ops β} (ok : Interprets f a b)
    (blocks l : Nat) (v : Nat → α) (w : Nat → β) (relation : ∀ i, f (v i) = w i) :
    f (accumulate a blocks l v) = accumulate b blocks l w := by
  unfold accumulate
  rw [← List.foldl_hom f (g₂ := fun acc pass =>
    if l+32*pass < blocks then b.plus acc (w (l+32*pass)) else acc)]
  · rw [ok.zero]
  · intro acc pass
    by_cases within : l+32*pass < blocks <;> simp [within,ok.plus,relation]

/-- Evaluating a compiled expression follows the lane loop and all five
    shuffles for every width. The algebra needs no associative law. -/
theorem map_score {f : α → β} {a : Ops α} {b : Ops β} (ok : Interprets f a b) (mode : Mode) (h : Nat) :
    f (score a mode h) = score b mode h := by
  have same : ∀ l, f (lane a mode h l) = lane b mode h l := by
    intro l
    cases mode with
    | scalar => exact map_acc ok _ _ _ _ ok.product
    | quad => exact map_acc ok _ _ _ _ (map_quad ok)
    | pairOfQuads =>
      simp only [lane,ok.plus]
      rw [map_acc ok _ _ _ (fun g => quad b (2*g)) (fun g => map_quad ok (2*g)),
          map_acc ok _ _ _ (fun g => quad b (2*g+1)) (fun g => map_quad ok (2*g+1))]
  simp [score,ok.plus,same]
private def checks (h : Nat) : Ops Bool := ⟨true,(· && ·),fun k => decide (k < h)⟩

private theorem accum_true (h blocks l : Nat) (v : Nat → Bool) (valid : ∀ k, k < blocks → v k = true) :
    accumulate (checks h) blocks l v = true := by
  have visit (passes : List Nat) : passes.foldl (fun (acc : Bool) pass =>
      let k := l+32*pass
      if k < blocks then acc && v k else acc) true = true := by
    induction passes with
    | nil => rfl
    | cons x xs ih =>
      simp only [List.foldl_cons]
      by_cases inside : l+32*x < blocks <;> simp [inside,valid,ih]
  exact visit _

/-- Every weight coordinate visited by the source loops is within the
    declared hidden width, including a final partial scalar pass. -/
theorem source_bounds (h : Nat) :
    ∀ col ∈ score (⟨[],List.append,fun k => [k]⟩ : Ops (List Nat)) (denseMode h) h, col < h := by
  have quadOk (g : Nat) (last : 4*g+3 < h) : quad (checks h) g = true := by
    simp [quad,checks]; omega
  have lanes (l : Nat) : lane (checks h) (denseMode h) h l = true := by
    unfold denseMode
    split
    · simp only [lane]
      rw [accum_true _ _ _ _ (fun k hk => quadOk (2*k) (by omega)),
          accum_true _ _ _ _ (fun k hk => quadOk (2*k+1) (by omega))]
      rfl
    · split
      · exact accum_true _ _ _ _ (fun k hk => quadOk k (by omega))
      · exact accum_true _ _ _ _ (fun k hk => by simpa [checks] using hk)
  have ok : score (checks h) (denseMode h) h = true := by
    unfold score
    rw [show lane (checks h) (denseMode h) h = (fun _ => true) from funext lanes]
    rfl
  let visited : Ops (List Nat) := ⟨[],List.append,fun k => [k]⟩
  have law : Interprets (fun xs : List Nat => xs.all (fun k => decide (k<h))) visited (checks h) := by
    constructor
    · rfl
    · intro x y; simp [visited,checks,List.all_append]
    · intro k; simp [visited,checks]
  have all := (map_score law (denseMode h) h).trans ok
  intro col member
  exact of_decide_eq_true (List.all_eq_true.mp all col member)

end Kontinuum.MetalRowOrder
