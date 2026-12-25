-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.GraphKvResidualDispatch

/-- Signed arithmetic in the proof avoids truncated subtraction. A deployed
    encoding must prove an injective ID mapping and bounds for intermediates. -/
structure Summary where
  count : Nat
  total : Int
  squares : Int
  deriving DecidableEq, Repr

def add (a b : Summary) : Summary :=
  ⟨a.count+b.count, a.total+b.total, a.squares+b.squares⟩

def summarize : List Int → Summary
  | [] => ⟨0,0,0⟩
  | x :: xs => add ⟨1,x,x*x⟩ (summarize xs)

theorem merge (a b : List Int) : summarize (a++b) = add (summarize a) (summarize b) := by
  induction a with
  | nil => simp [summarize, add]
  | cons x xs ih =>
    simp [summarize, ih, add, Nat.add_assoc, Int.add_assoc]

theorem order_independent {a b : List Int} (h : a.Perm b) : summarize a = summarize b := by
  induction h with
  | nil => rfl
  | cons _ _ ih => simp [summarize, ih]
  | swap x y xs => simp [summarize, add, Int.add_left_comm]
  | trans _ _ ih1 ih2 => exact ih1.trans ih2

def difference (a b : Summary) : Summary :=
  ⟨a.count-b.count, a.total-b.total, a.squares-b.squares⟩

/-- The owner supplies a partition of distinct addressed obligations. Old or
    duplicated receipts cannot stand in for the subset/disjointness contract. -/
theorem residual_summary (d covered rest : List Int) (partition : d.Perm (covered++rest)) :
    difference (summarize d) (summarize covered) = summarize rest := by
  rw [order_independent partition, merge]
  cases hc : summarize covered <;> cases hr : summarize rest
  simp [difference, add]
  omega

theorem two_ids {x y u v : Int} (s : x+y=u+v)
    (q : x*x+y*y=u*u+v*v) : (x=u ∧ y=v) ∨ (x=v ∧ y=u) := by
  have zero : (x-u)*(x-v)=0 := by grind
  rcases Int.mul_eq_zero.mp zero with hu | hv
  · exact Or.inl ⟨by omega, by omega⟩
  · exact Or.inr ⟨by omega, by omega⟩

/-- A short decoded list validated against all three fields denotes the exact
    residual multiset. Reference effect order is restored from the original plan. -/
theorem unique_short (a b : List Int) (short : a.length ≤ 2)
    (same : summarize a = summarize b) : a.Perm b := by
  have len (xs : List Int) : (summarize xs).count = xs.length := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [summarize, add, ih, Nat.add_comm]
  have n : a.length = b.length := by simpa only [← len] using congrArg Summary.count same
  match a, b with
  | [], [] => exact .nil
  | [x], [u] =>
    have val := congrArg Summary.total same
    simp [summarize, add] at val
    simp [val]
  | [x,y], [u,v] =>
    have s := congrArg Summary.total same
    have q := congrArg Summary.squares same
    simp [summarize, add] at s q
    rcases two_ids s q with ⟨rfl,rfl⟩ | ⟨rfl,rfl⟩
    · exact .refl _
    · exact .swap _ _ []
  | [], _::_ | _::_, [] | [_], _::_::_ | _::_::_, [_] => simp_all
  | _::_::_::_ :: _, _ | _, _::_::_::_ :: _ => simp_all <;> omega

theorem short_boundary :
    summarize [1,5,6] = summarize [2,3,7] ∧
    ¬ ([1,5,6] : List Int).Perm [2,3,7] := by decide

/-- Decoding uses the nonnegative integer square root of this discriminant
    and re-encodes the result. All arithmetic is exact in the model. -/
theorem square_gap (x y : Int) :
    2*(x*x+y*y) - (x+y)*(x+y) = (y-x)*(y-x) := by grind

/-- Active demand is frozen. The receipt owner can maintain the complement
    using only changes to covered membership after an atomic seed handoff. -/
theorem advance_seed {A : Type} (d covered added retired : A → Prop)
    (grant : ∀ x, retired x → d x) :
    ∀ x, (d x ∧ ¬ ((covered x ∨ added x) ∧ ¬ retired x)) ↔
      ((d x ∧ ¬ covered x) ∧ ¬ added x) ∨ retired x := by
  classical
  intro x
  specialize grant x
  by_cases h : retired x <;> simp_all [not_or, and_assoc]

/-- With the receiver's state fixed and two possible residuals, a sender
    cannot transmit zero bits on every world and recover exact addressed work. -/
theorem zero_message_impossible : ¬ ∃ read : Unit → List Nat,
    read () = [3] ∧ read () = [4] := by
  rintro ⟨read, a, b⟩
  have e := a.symm.trans b
  contradiction

/-- Exhibit an apparently well-formed singleton even after checking the
    candidate is in D and absent from C. The cover itself violates the seal. -/
theorem false_subset :
    difference (summarize [1,5,6,8]) (summarize [2,3,7]) = summarize [8] ∧
    (8:Int) ∈ [1,5,6,8] ∧ (8:Int) ∉ [2,3,7] ∧ (1:Int) ∉ [2,3,7] := by decide

/-- A bounded wire envelope for raw moments. At most 1024 admitted IDs
    each below 1024 imply the respective bounds on the first two powers. -/
theorem word_roundtrip (n s q : Nat) (hn : n ≤ 1024) (hs : s ≤ 1024*1023)
    (hq : q ≤ 1024*1023*1023) :
    let w := n + 2048*s + 2147483648*q
    w < 2^64 ∧ w%2048=n ∧ (w/2048)%1048576=s ∧ w/2147483648=q := by
  dsimp
  omega

/-- Validate the decoded residual, then preserve each original address and
    its delivery order. Missing side-effect receipts go to reconciliation. -/
inductive Next where
  | useReceipt | score | reconcile
  deriving DecidableEq, Repr

def delivery (missing : Int → Bool) (isPure : Int → Bool) (order : List Int) :=
  order.map (fun id => (id, if missing id then
    (if isPure id then Next.score else Next.reconcile) else Next.useReceipt))

theorem dispatch_exact (decoded rest : List Int) (p : decoded.Perm rest)
    (isPure : Int → Bool) (originalOrder : List Int) :
    delivery (fun i => decoded.contains i) isPure originalOrder =
    delivery (fun i => rest.contains i) isPure originalOrder := by
  have eq : (fun i => decoded.contains i) = (fun i => rest.contains i) := by
    funext i
    apply Bool.eq_iff_iff.mpr
    simpa only [List.contains_iff_mem] using (p.mem_iff (a := i))
  rw [eq]

/-- Tariffs compare first full reconciliation plus r subsequent cuts. Each
    unreadable lineage edge costs 'refresh' instead of 'delta'. -/
def deltaBill (initial delta refresh repeats gaps : Nat) :=
  initial + delta * (repeats-gaps) + refresh*gaps
def seedBill (initial handshake localUpdate snapshot repeats : Nat) :=
  initial + handshake + (localUpdate+snapshot)*repeats

theorem seed_threshold (initial delta extra penalty handshake repeats gaps : Nat)
    (hg : gaps ≤ repeats) :
    seedBill initial handshake extra delta repeats <
      deltaBill initial delta (delta+penalty) repeats gaps ↔
    handshake + extra*repeats < penalty*gaps := by
  have count : repeats = (repeats-gaps)+gaps := by omega
  have cost := congrArg (delta * ·) count
  simp only [Nat.mul_add] at cost
  simp only [seedBill, deltaBill, Nat.add_mul]
  omega

def common (r : Nat) := 1022 + 28*(r+1) + 4*r
def moments (r : Nat) := 4*1022 + 17*(1+r) + 8*r
def bitmap (r : Nat) := 96*(1+r)
theorem moment_threshold (r : Nat) : moments r < bitmap r ↔ 57 ≤ r := by
  simp [moments, bitmap]
  omega

/-- An overflow pays for the failed short attempt and the complete bitmap.
    The shared work on those cuts may differ and cancels from this comparison. -/
theorem overflow_threshold (r misses : Nat) :
    moments r + 96*misses < bitmap r ↔ 4009 + 96*misses < 71*r := by
  simp [moments, bitmap]
  omega

theorem accounts :
    common 63 = 3066 ∧ common 63 + bitmap 63 = 9210 ∧ common 63 + moments 63 = 8746 ∧
    common 63 + deltaBill 96 8 96 63 0 = 3666 ∧
    common 63 + deltaBill 96 8 96 63 1 = 3754 ∧
    common 63 + deltaBill 96 8 96 63 2 = 3842 ∧
    common 63 + seedBill 96 10 2 8 63 = 3802 ∧ common 63 + (8+10*63) = 3704 := by decide

/-- Decision at a cut before the next edge. Once handed off, the owner
    maintains to the end of this fixed horizon. Both branches of wait have
    identical information up to the next actually observed edge. -/
inductive Policy : Nat → Type where
  | done : Policy 0
  | buy {n : Nat} : Policy (n+1)
  | wait {n : Nat} (intact lost : Policy n) : Policy (n+1)

/-- Regret relative to the cheaper of always-delta and immediate handoff on
    that realized trace. When buying, no further gaps maximizes regret because
    future cost is fixed and the hindsight comparator is monotone in gaps. -/
def regret (paid gaps : Nat) := paid - min (88*gaps) 136
def worst : {n : Nat} → Policy n → Nat → Nat
  | _, .done, g => regret (88*g) g
  | _, @Policy.buy n, g => regret (88*g + 10 + 2*(n+1)) g
  | _, .wait a b, g => max (worst a g) (worst b (g+1))

inductive Events : Nat → Type where
  | done : Events 0
  | next {n : Nat} (gap : Bool) (tail : Events n) : Events (n+1)

def gapCount : {n : Nat} → Events n → Nat
  | _, .done => 0
  | _, .next flag tail => (if flag then 1 else 0) + gapCount tail

def cleanTrace : (n : Nat) → Events n
  | 0 => .done
  | n+1 => .next false (cleanTrace n)

private theorem clean_count (n : Nat) : gapCount (cleanTrace n) = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [gapCount, cleanTrace, ih]

def realized : {n : Nat} → Policy n → Events n → Nat → Nat
  | _, .done, .done, g => regret (88*g) g
  | _, @Policy.buy n, t, g => regret (88*g+10+2*(n+1)) (g+gapCount t)
  | _, .wait a b, .next flag t, g =>
    if flag then realized b t (g+1) else realized a t g

theorem worst_exact {n : Nat} (p : Policy n) (g : Nat) :
    (∀ t, realized p t g ≤ worst p g) ∧ ∃ t, realized p t g = worst p g := by
  induction p generalizing g with
  | done =>
    exact ⟨fun t => by cases t; exact Nat.le_refl _, .done, rfl⟩
  | @buy n =>
    constructor
    · intro t
      simp only [realized, worst, regret]
      omega
    · exact ⟨cleanTrace (n+1), by simp [realized, clean_count, worst]⟩
  | wait a b ia ib =>
    obtain ⟨ha, ta, ea⟩ := ia g
    obtain ⟨hb, tb, eb⟩ := ib (g+1)
    constructor
    · intro t
      cases t with
      | next flag t =>
        cases flag
        · exact Nat.le_trans (ha t) (Nat.le_max_left _ _)
        · exact Nat.le_trans (hb t) (Nat.le_max_right _ _)
    · by_cases h : worst a g ≤ worst b (g+1)
      · exact ⟨.next true tb, by simpa [worst, realized, Nat.max_eq_right h] using eb⟩
      · exact ⟨.next false ta, by simpa [worst, realized, Nat.max_eq_left (by omega : worst b (g+1) ≤ worst a g)] using ea⟩

def buyIfRemaining : (n : Nat) → Policy n
  | 0 => .done
  | _+1 => .buy

def waitFirst : (n : Nat) → Policy n
  | 0 => .done
  | n+1 => .wait (waitFirst n) (buyIfRemaining n)

/-- The adversary supplies gaps until the first handoff, then intact edges.
    For i=0,1 or >=2 paid gaps this forces regret >=134. -/
private theorem adversary {n : Nat} (p : Policy n) (g : Nat) (h : g+n=63) :
    134 ≤ worst p g := by
  induction p generalizing g with
  | done => simp [worst, regret]; omega
  | buy => simp only [worst, regret]; omega
  | wait a b _ ih =>
    simp only [worst]
    exact Nat.le_trans (ih (g+1) (by omega)) (Nat.le_max_right _ _)

private theorem worst_buyIfRemaining_one (k : Nat) :
    worst (buyIfRemaining (k + 1)) 1 = 10 + 2 * (k + 1) := by
  simp only [buyIfRemaining, worst, regret]
  omega

private theorem worst_waitFirst_zero : ∀ n : Nat,
    worst (waitFirst (n + 2)) 0 = 10 + 2 * (n + 1)
  | 0 => rfl
  | n + 1 => by
      have ih := worst_waitFirst_zero n
      have hbuy := worst_buyIfRemaining_one (n + 1)
      show max (worst (waitFirst (n + 2)) 0) (worst (buyIfRemaining (n + 2)) 1) = 10 + 2 * (n + 2)
      rw [ih, hbuy]
      omega

theorem online_minimax :
    worst (waitFirst 63) 0 = 134 ∧ ∀ p : Policy 63, 134 ≤ worst p 0 := by
  exact ⟨worst_waitFirst_zero 61, fun p => adversary p 0 rfl⟩

#print axioms worst_exact
#print axioms online_minimax
#print axioms word_roundtrip
#print axioms dispatch_exact
#print axioms advance_seed
#print axioms square_gap
#print axioms zero_message_impossible
#print axioms false_subset
#print axioms seed_threshold
#print axioms moment_threshold
#print axioms overflow_threshold
#print axioms accounts
#print axioms merge
#print axioms order_independent
#print axioms residual_summary
#print axioms two_ids
#print axioms unique_short
#print axioms short_boundary
end Kontinuum.GraphKvResidualDispatch
