-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.OrgContextRegionPlacement

/- A sealed read wave contains distinct demanded leaf producers followed by
one item per shared upstream producer. The compiler supplies exact read sets.
A held intermediate is usable only under the pinned binding and grant.
B is the optional page capacity after mandatory and transient reservations. -/
inductive Role (s : Nat) where
  | leaf (reads : BitVec s)
  | parent (index : Fin s)
  deriving Repr

structure Item (s : Nat) where
  role : Role s
  pages : Nat
  qualified : Bool
  rebuild : Nat
  holding : Nat
  deriving Repr

def needed (x : Item s) (u : BitVec s) := match x.role with
  | .leaf reads => u ||| reads
  | .parent _ => u

def missCharge (x : Item s) (u : BitVec s) := match x.role with
  | .leaf _ => x.rebuild
  | .parent i => if u.getLsbD i.val then x.rebuild else 0

/-- Independent specification of all legal placements and their costs. -/
inductive Feasible : List (Item s) → Nat → BitVec s → Nat → Prop where
  | endWave : Feasible [] b u 0
  | miss : Feasible xs b (needed x u) c → Feasible (x::xs) b u (missCharge x u + c)
  | retain : x.qualified = true → x.pages ≤ b → Feasible xs (b-x.pages) u c →
      Feasible (x::xs) b u (x.holding + c)

def relax (x : Item s) (rest : Nat → BitVec s → Nat) (b : Nat) (u : BitVec s) :=
  let miss := missCharge x u + rest b (needed x u)
  if x.qualified && decide (x.pages ≤ b) then min miss (x.holding + rest (b-x.pages) u)
  else miss

def optimum : List (Item s) → Nat → BitVec s → Nat
  | [], _, _ => 0
  | x :: xs, b, u => relax x (optimum xs) b u

theorem lower_bound {xs : List (Item s)} {b u c} (h : Feasible xs b u c) :
    optimum xs b u ≤ c := by
  induction h with
  | endWave => exact Nat.le_refl 0
  | miss _ ih => simp only [optimum,relax]; split <;> omega
  | retain ok fits _ ih => simp [optimum,relax,ok,fits]; omega

theorem attainable (xs : List (Item s)) (b : Nat) (u : BitVec s) :
    Feasible xs b u (optimum xs b u) := by
  induction xs generalizing b u with
  | nil => exact .endWave
  | cons x xs ih =>
    have miss := Feasible.miss (x := x) (ih b (needed x u))
    by_cases ok : x.qualified = true ∧ x.pages ≤ b
    · have keep := Feasible.retain (x := x) ok.1 ok.2 (ih (b-x.pages) u)
      simp only [optimum,relax,ok.1,ok.2,decide_true,Bool.and_self,ite_true,Nat.min_def]
      split <;> assumption
    · simpa [optimum,relax,ok] using miss

/-- Executable bottom-up table. Tail costs are read from the already
materialized vector. Page indices beyond capacity are never requested. -/
abbrev Table (s B : Nat) := Vector (Vector Nat (2^s)) (B+1)

def layer (s B : Nat) (f : Fin (B+1) → BitVec s → Nat) : Table s B :=
  Vector.ofFn fun b => Vector.ofFn fun u => f b (BitVec.ofFin u)

def readCell (t : Table s B) (b : Fin (B+1)) (u : BitVec s) := t[b.val][u.toFin.val]

@[simp] theorem read_layer (f : Fin (B+1) → BitVec s → Nat) (b : Fin (B+1)) (u : BitVec s) :
    readCell (layer s B f) b u = f b u := by simp [readCell,layer]

def advance (x : Item s) (tail : Table s B) : Table s B :=
  layer s B fun b u =>
    let miss := missCharge x u + readCell tail b (needed x u)
    if x.qualified && decide (x.pages ≤ b.val) then
      min miss (x.holding + readCell tail ⟨b.val-x.pages,by omega⟩ u)
    else miss

def tabulate (B : Nat) (xs : List (Item s)) : Table s B :=
  xs.foldr advance (layer s B (fun _ _ => 0))

theorem table_exact (xs : List (Item s)) (b : Fin (B+1)) (u : BitVec s) :
    readCell (tabulate B xs) b u = optimum xs b.val u := by
  induction xs generalizing b u with
  | nil => simp [tabulate,optimum]
  | cons x xs ih =>
    change readCell (advance x (tabulate B xs)) b u = _
    simp [advance,ih,optimum,relax]

/-- The table gives an attainable minimum over every feasible placement. -/
theorem optimum_certificate (xs : List (Item s)) (b : Fin (B+1)) (u : BitVec s) :
    let c := readCell (tabulate B xs) b u
    Feasible xs b.val u c ∧ ∀ d, Feasible xs b.val u d → c ≤ d := by
  rw [table_exact]
  exact ⟨attainable xs b.val u,fun _ h => lower_bound h⟩

/-- Save the tail table at each item for backtracking. Each suffix is built
once. Score-only evaluation above can discard the preceding layer. -/
def prepare (B : Nat) : List (Item s) → Table s B × List (Item s × Table s B)
  | [] => (layer s B (fun _ _ => 0),[])
  | x::xs =>
    let (tail,rows) := prepare B xs
    (advance x tail,(x,tail)::rows)

theorem prepare_cost (xs : List (Item s)) (B : Nat) : (prepare B xs).1 = tabulate B xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih => simp [prepare,tabulate] at ih ⊢; rw [ih]

def decode (rows : List (Item s × Table s B)) (b : Fin (B+1)) (u : BitVec s) : List Bool :=
  match rows with
  | [] => []
  | (x,t)::rest =>
    let spare : Fin (B+1) := ⟨b.val-x.pages,by omega⟩
    let dropCost := missCharge x u + readCell t b (needed x u)
    if x.qualified && decide (x.pages ≤ b.val) &&
        decide (x.holding + readCell t spare u < dropCost) then
      true :: decode rest spare u
    else false :: decode rest b (needed x u)

/-- Replay checks page usage and qualification independently of table lookup. -/
def replay : List (Item s) → List Bool → Nat → BitVec s → Option Nat
  | [], [], _, _ => some 0
  | x::xs, true::ds, b, u =>
    if x.qualified && decide (x.pages ≤ b) then (replay xs ds (b-x.pages) u).map (x.holding + ·)
    else none
  | x::xs, false::ds, b, u =>
    (replay xs ds b (needed x u)).map (missCharge x u + ·)
  | _, _, _, _ => none

theorem decoded_cost (xs : List (Item s)) (b : Fin (B+1)) (u : BitVec s) :
    replay xs (decode (prepare B xs).2 b u) b.val u = some (optimum xs b.val u) := by
  induction xs generalizing b u with
  | nil => rfl
  | cons x xs ih =>
    simp only [prepare,decode,prepare_cost,table_exact]
    split
    · rename_i h
      simp only [Bool.and_eq_true,decide_eq_true_eq] at h
      have hrec := ih (⟨b.val-x.pages,by omega⟩ : Fin (B+1)) u
      simp only [replay,h.1.1,h.1.2,decide_true,Bool.and_self,ite_true,hrec,Option.map_some,
        optimum,relax,Nat.min_eq_right (Nat.le_of_lt h.2)]
    · rename_i h
      simp only [Bool.and_eq_true,decide_eq_true_eq] at h
      simp only [replay,ih,Option.map_some,optimum,relax]
      split <;> rename_i ok
      · simp only [Bool.and_eq_true,decide_eq_true_eq] at ok
        rw [Nat.min_eq_left (Nat.le_of_not_gt (fun lt => h ⟨ok,lt⟩))]
      · rfl

/-- Physical interpretation of the cost for a decoded placement. The map of
parent IDs to entries must be injective and cover every reachable read bit. -/
abbrev Tagged (s : Nat) := Item s × Bool

def physical (u : BitVec s) : List (Tagged s) → Nat
  | [] => 0
  | (x,keep)::rest =>
    if keep then x.holding + physical u rest
    else missCharge x u + physical (needed x u) rest

theorem replay_prices (xs : List (Tagged s)) (b : Nat) (u : BitVec s) (c : Nat)
    (ok : replay (xs.map Prod.fst) (xs.map Prod.snd) b u = some c) : c = physical u xs := by
  induction xs generalizing b u c with
  | nil => simpa [replay,physical] using ok.symm
  | cons pair xs ih =>
    obtain ⟨x,keep⟩ := pair
    cases keep <;> simp only [List.map_cons,replay,physical,Bool.false_eq_true,ite_false,ite_true] at ok ⊢
    · cases r : replay (xs.map Prod.fst) (xs.map Prod.snd) b (needed x u) <;> simp [r] at ok
      rw [← ih _ _ _ r,ok]
    · split at ok
      · cases r : replay (xs.map Prod.fst) (xs.map Prod.snd) (b-x.pages) u <;> simp [r] at ok
        rw [← ih _ _ _ r,ok]
      · contradiction

/-- Accumulate the misses before charging any shared parent. The returned
mask is the union of read edges of missed leaves plus the incoming mask. -/
def leafBill (u : BitVec s) : List (Tagged s) → Nat × BitVec s
  | [] => (0,u)
  | (x,keep)::rest =>
    let later := leafBill (if keep then u else needed x u) rest
    ((if keep then x.holding else x.rebuild) + later.1,later.2)

def parentBill (u : BitVec s) (xs : List (Tagged s)) :=
  (xs.map fun (x,keep) => if keep then x.holding else missCharge x u).sum

theorem union_bill (ls ps : List (Tagged s)) (u : BitVec s)
    (leaves : ∀ x ∈ ls, ∃ r, x.1.role = .leaf r)
    (parents : ∀ x ∈ ps, ∃ i, x.1.role = .parent i) :
    physical u (ls++ps) = (leafBill u ls).1 + parentBill (leafBill u ls).2 ps := by
  induction ls generalizing u with
  | nil =>
    simp only [List.nil_append,leafBill,Nat.zero_add]
    induction ps with
    | nil => rfl
    | cons pair rest ih =>
      obtain ⟨x,k⟩ := pair
      obtain ⟨i,h⟩ := parents (x,k) (by simp)
      change x.role = .parent i at h
      have tailOk := ih (fun p hp => parents p (by simp [hp]))
      cases k <;> simp [physical,parentBill,needed,h] at tailOk ⊢ <;> exact tailOk
  | cons pair rest ih =>
    obtain ⟨x,k⟩ := pair
    obtain ⟨r,h⟩ := leaves (x,k) (by simp)
    change x.role = .leaf r at h
    have tailOk := fun m => ih m (fun p hp => leaves p (by simp [hp]))
    cases k <;> simp [physical,leafBill,missCharge,h,tailOk,Nat.add_assoc]

/-- A miss that reads a parent already demanded by an earlier miss pays
for one physical producer at its parent entry. -/
theorem union_membership (u readers : BitVec s) (p : Fin s) :
    (u ||| readers).getLsbD p.val = (u.getLsbD p.val || readers.getLsbD p.val) := by simp

/- A legal cached leaf denotes the cold result. On a missed leaf any
retained parent has to supply the exact value on that leaf's read set.
This extensional law also applies to bit-pattern-valued outputs. -/
theorem leaf_equivalence {V O : Type} (reads : BitVec s)
    (cold actual : Fin s → V) (emit : (Fin s → V) → O) (saved : Option O)
    (law : ∀ a b, (∀ i : Fin s, reads.getLsbD i.val = true → a i = b i) → emit a = emit b)
    (parents : ∀ i : Fin s, reads.getLsbD i.val = true → actual i = cold i)
    (leaf : ∀ o, saved = some o → o = emit cold) :
    saved.getD (emit actual) = emit cold := by
  cases saved with
  | none => exact law actual cold parents
  | some o => exact leaf o rfl

/-- At a suffix boundary, only parent rows still to be priced can observe
incoming need bits. All other incoming bits can be forgotten exactly. -/
def agreeOnTail (xs : List (Item s)) (u v : BitVec s) : Prop :=
  ∀ x ∈ xs, ∀ i : Fin s, x.role = .parent i → u.getLsbD i.val = v.getLsbD i.val

theorem same_suffix_cost (xs : List (Item s)) (b : Nat) (u v : BitVec s)
    (agree : agreeOnTail xs u v) : optimum xs b u = optimum xs b v := by
  induction xs generalizing b u v with
  | nil => rfl
  | cons x xs ih =>
    have tailOk : agreeOnTail xs u v := fun y mem i h => agree y (by simp [mem]) i h
    have nxt : agreeOnTail xs (needed x u) (needed x v) := by
      intro y mem i h
      have bits := tailOk y mem i h
      simp at bits
      cases hx : x.role <;> simp [needed,hx,bits]
    have fee : missCharge x u = missCharge x v := by
      cases hx : x.role with
      | leaf => simp [missCharge,hx]
      | parent i =>
        have bits := agree x (by simp) i hx
        simp at bits
        simp [missCharge,hx,bits]
    simp only [optimum,relax,fee,ih _ _ _ nxt,ih _ _ _ tailOk]

/-- A parent charge may move left over any leaf that cannot read it.
This prices the same tagged placement, provided both items belong to
the same simultaneous retention decision. -/
theorem move_parent_charge (p l : Item s) (i : Fin s) (reads u : BitVec s)
    (hp : p.role = .parent i) (hl : l.role = .leaf reads)
    (noEdge : reads.getLsbD i.val = false) (keepP keepL : Bool) (tail : List (Tagged s)) :
    physical u ((p,keepP)::(l,keepL)::tail) = physical u ((l,keepL)::(p,keepP)::tail) := by
  simp at noEdge
  cases keepP <;> cases keepL <;> simp [physical,needed,hp,hl,missCharge,noEdge,Nat.add_left_comm]

/-- Find a minimizing budget split. Ties keep the earlier split. -/
def argmin (f : Nat → Nat) : Nat → Nat
  | 0 => 0
  | n+1 =>
    let old := argmin f n
    if f (n+1) < f old then n+1 else old

theorem argmin_spec (f : Nat → Nat) (n : Nat) :
    argmin f n ≤ n ∧ ∀ i ≤ n, f (argmin f n) ≤ f i := by
  induction n with
  | zero => simp [argmin]
  | succ n ih =>
    simp only [argmin]
    split <;> constructor
    · omega
    · intro i hi
      by_cases h : i ≤ n
      · have := ih.2 i h; omega
      · have : i = n+1 := by omega
        simp [this]
    · omega
    · intro i hi
      by_cases h : i ≤ n
      · exact ih.2 i h
      · have : i = n+1 := by omega
        rw [this]; omega

/-- Applies to physically disjoint graphs whose only coupling is optional
capacity. Shared scratch reservations and mandatory pins are already removed. -/
def splitCost (left : List (Item s)) (right : List (Item t)) (B share : Nat) :=
  optimum left share 0 + optimum right (B-share) 0

theorem disjoint_budget (left : List (Item s)) (right : List (Item t)) (B : Nat) :
    let price := splitCost left right B
    let i := argmin price B
    i ≤ B ∧ (∃ a b, Feasible left i 0 a ∧ Feasible right (B-i) 0 b ∧ a+b = price i) ∧
      ∀ j ≤ B, ∀ a b, Feasible left j 0 a → Feasible right (B-j) 0 b → price i ≤ a+b := by
  dsimp only
  obtain ⟨fits,best⟩ := argmin_spec (splitCost left right B) B
  refine ⟨fits,⟨_,_,attainable _ _ _,attainable _ _ _,rfl⟩,?_⟩
  intro j h a b hl hr
  exact Nat.le_trans (best j h) (Nat.add_le_add (lower_bound hl) (lower_bound hr))

/-- Physical union valuation supplies the disjointness test for splitting.
At each producer charge one rebuild if either side needs it. The difference
between summing the component bills and the physical bill is the overlap. -/
def bill (tariff : P → Nat) (uses : P → Bool) (producers : List P) :=
  (producers.map fun p => if uses p then tariff p else 0).sum

theorem shared_bill (tariff : P → Nat) (a b : P → Bool) (ps : List P) :
    bill tariff a ps + bill tariff b ps =
      bill tariff (fun p => a p || b p) ps + bill tariff (fun p => a p && b p) ps := by
  induction ps with
  | nil => rfl
  | cons p rest ih =>
    cases ha : a p <;> cases hb : b p <;>
      simp [bill,ha,hb] at ih ⊢ <;> omega

/-- If the true cut is one of the enumerated scenarios and a fixed candidate
dominates a fixed incumbent in each, paying the extra planning price is safe. -/
theorem guarded_switch {world : W} (support : List W) (actual : world ∈ support)
    (candidate incumbent : W → Nat) (extra : Nat)
    (gate : support.all (fun w => decide (candidate w + extra ≤ incumbent w)) = true) :
    candidate world + extra ≤ incumbent world :=
  of_decide_eq_true ((List.all_eq_true.mp gate) world actual)

/-- Cheap relaxation gives every upstream value away and prices an optional
page at a nonnegative multiplier. It requires one pass over the wave. -/
def relaxedItem (x : Item s) (price : Nat) := match x.role with
  | .parent _ => 0
  | .leaf _ => if x.qualified then min x.rebuild (x.holding + price*x.pages) else x.rebuild

def relaxedSum (xs : List (Item s)) (price : Nat) := (xs.map (relaxedItem · price)).sum

private theorem relaxed_miss (x : Item s) (u : BitVec s) (price : Nat) :
    relaxedItem x price ≤ missCharge x u := by
  cases x with
  | mk role _ qual _ _ => cases role <;> cases qual <;> simp [relaxedItem,missCharge] <;> omega

private theorem relaxed_keep (x : Item s) (price : Nat) (ok : x.qualified = true) :
    relaxedItem x price ≤ x.holding + price*x.pages := by
  cases hr : x.role <;> simp [relaxedItem,hr,ok] <;> omega

theorem lower_certificate {xs : List (Item s)} {b u c} (h : Feasible xs b u c) (price : Nat) :
    relaxedSum xs price ≤ c + price*b := by
  induction h with
  | endWave => simp [relaxedSum]
  | @miss xs b x u c _ ih =>
    have m := relaxed_miss x u price
    change relaxedItem x price + relaxedSum xs price ≤ _
    omega
  | @retain b xs u c x ok fits _ ih =>
    have k := relaxed_keep x price ok
    have pages : price * (b-x.pages) + price*x.pages = price*b := by
      rw [← Nat.mul_add,Nat.sub_add_cancel fits]
    change relaxedItem x price + relaxedSum xs price ≤ _
    omega

theorem skip_exact_solve (xs : List (Item s)) (b : Nat) (u : BitVec s) (price fee incumbent : Nat)
    (gate : incumbent ≤ (relaxedSum xs price - price*b) + fee) :
    incumbent ≤ optimum xs b u + fee := by
  have bound := lower_certificate (attainable xs b u) price
  omega

private def twig (mask : BitVec 1) (work : Nat) : Item 1 :=
  ⟨.leaf mask,1,true,work,0⟩
private def hub (pages : Nat) : Item 1 := ⟨.parent 0,pages,true,240,0⟩
private def wave (pages : Nat) := [twig 1 1,twig 1 1,twig 0 12,hub pages]
example : readCell (tabulate 2 (wave 3)) 2 0 = 12 ∧
    readCell (tabulate 2 (wave 1)) 2 0 = 2 := by decide

example : decode (prepare 2 (wave 3)).2 2 0 = [true,true,false,false] ∧
    decode (prepare 2 (wave 1)).2 2 0 = [false,false,true,true] := by decide

-- Dense table includes the base layer. Merging all residual budgets
-- takes one split check per (total, left share) with left share <= total.
def tableCells (items parents pages : Nat) := (items+1)*(pages+1)*2^parents
def splitChecks (pages : Nat) := (List.range (pages+1)).foldl (fun n b => n+b+1) 0
example : tableCells 80 16 8 = 47775744 ∧ 16 * tableCells 5 1 8 = 1728 ∧
    15 * splitChecks 8 = 675 := by decide

-- T is the common task cost, P the extra planning/validation price compared
-- with the marginal policy. Prices are illustrative units of one objective.
theorem tenfold_boundary (T P : Nat) :
    10 * (T+12+P) ≤ T+241 ↔ 9*T+10*P ≤ 121 := by omega

end Kontinuum.OrgContextRegionPlacement
