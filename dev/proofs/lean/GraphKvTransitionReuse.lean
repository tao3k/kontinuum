-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.GraphKvTransitionReuse

/-- Exact scalar instance of a block map. A provider can supply a richer
    summary only if applying it refines the observed transition on every
    admitted incoming state. -/
structure Affine where
  scale : Int
  bias : Int
deriving DecidableEq, Repr

def applyTo (op : Affine) (x : Int) := op.scale * x + op.bias

/-- Run earlier, then later. Noncommutative even over exact integers. -/
def followedBy (earlier later : Affine) : Affine :=
  ⟨later.scale * earlier.scale, later.scale * earlier.bias + later.bias⟩

theorem order_exact (a b : Affine) (x : Int) :
    applyTo (followedBy a b) x = applyTo b (applyTo a x) := by
  simp [applyTo, followedBy, Int.mul_add, Int.mul_assoc, Int.add_assoc]

def summarize : List Affine → Affine
  | [] => ⟨1,0⟩
  | a :: rest => followedBy a (summarize rest)

theorem apply_fresh_input (ops : List Affine) (x : Int) :
    applyTo (summarize ops) x = ops.foldl (fun s op => applyTo op s) x := by
  induction ops generalizing x with
  | nil => simp [summarize, applyTo]
  | cons a rest ih => simpa [summarize, order_exact] using ih (applyTo a x)

def sample : List Affine := [⟨2,1⟩, ⟨3,-4⟩]
example : summarize sample = ⟨6,-1⟩ ∧ applyTo (summarize sample) 5 = 29 ∧
    applyTo (summarize sample) 2 = 11 ∧ summarize sample.reverse ≠ summarize sample := by decide

/-- A terminal map alone cannot reconstruct an observation inside the block. -/
example : let a : List Affine := [⟨1,2⟩, ⟨1,-2⟩]
          let b : List Affine := [⟨1,3⟩, ⟨1,-3⟩]
          summarize a = summarize b ∧ summarize (a.take 1) ≠ summarize (b.take 1) := by decide

-- Binary32 round-to-nearest-even fixture at 2^24. The real-algebra
-- translation summary evaluates differently from the original operation order.
#guard (let x : Float32 := 16777216; ((x + 1) - x) == 0 && (x + (1 - x)) == 1)

theorem break_even (visits setup applyCost saved : Nat) :
    setup + visits * applyCost < visits * (applyCost + saved) ↔ setup < visits * saved := by
  rw [Nat.mul_add]
  omega

end Kontinuum.GraphKvTransitionReuse
