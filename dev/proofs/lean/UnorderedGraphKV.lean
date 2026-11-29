-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import TwoRoundCustody

namespace Kontinuum.UnorderedGraphKV
open TwoRoundCustody

/-- Edges already restricted to live tickets. T and P include their incarnations.
A mask describes tickets remaining after any subset of independent completions. -/
abbrev Edges (T P : Type) := T → P → Prop
def pinned (g : Edges T P) (remaining : T → Prop) (p : P) :=
  ∃ t, remaining t ∧ g t p
def release (g : Edges T P) (done : T) : Edges T P :=
  fun t p => t ≠ done ∧ g t p

theorem minimal_incidence (g h : Edges T P) :
    (∀ remaining p, pinned g remaining p ↔ pinned h remaining p) ↔ g = h := by
  constructor
  · intro eq
    funext t p
    apply propext
    simpa [pinned] using eq (fun x => x = t) p
  · rintro rfl
    simp

theorem retire_idempotent (g : Edges T P) (t : T) :
    release (release g t) t = release g t := by
  funext j p; simp [release]

theorem retire_commutes (g : Edges T P) (a b : T) :
    release (release g a) b = release (release g b) a := by
  funext j p; simp [release,and_left_comm]

/-- One ticket may bind an immutable descriptor for many pages. -/
def throughRoot (leases : T → R → Prop) (covers : R → P → Prop) : Edges T P :=
  fun t p => ∃ root, leases t root ∧ covers root p

theorem factored_exact (leases : T → R → Prop) (covers : R → P → Prop)
    (s : T → Prop) (p : P) :
    pinned (throughRoot leases covers) s p ↔
      ∃ root, covers root p ∧ ∃ t, s t ∧ leases t root := by
  constructor
  · rintro ⟨t,ht,r,hl,hp⟩; exact ⟨r,hp,t,ht,hl⟩
  · rintro ⟨r,hp,t,ht,hl⟩; exact ⟨t,ht,r,hl,hp⟩

/-- Logical round trip through archive-local consecutive IDs. The two
inverse laws are obligations for an exporter/reader pair, not assumptions
about native page handles surviving a restart. -/
theorem archive_round_trip (g : Edges T P) (tid : T → I) (pid : P → J)
    (readT : I → T) (readP : J → P) (ht : ∀ t, readT (tid t) = t)
    (hp : ∀ p, readP (pid p) = p) (t : T) (p : P) :
    g (readT (tid t)) (readP (pid p)) ↔ g t p := by rw [ht,hp]

theorem stale_archive :
    let g : Edges Unit Unit := fun _ _ => True
    pinned g (fun _ => True) () ∧ ¬ pinned (release g ()) (fun _ => True) () := by
  simp [pinned,release]

/-- Logical dependency queries on a heterogeneous graph use typed, versioned
vertices (e.g. fact, operator and cut) and only admitted influence edges. -/
inductive Reaches (g : V → V → Prop) : V → V → Prop where
  | direct {a b} : g a b → Reaches g a b
  | extend {a b c} : Reaches g a b → g b c → Reaches g a c

theorem map_reaches (g : V → V → Prop) (h : J → J → Prop) (key : V → J)
    (edges : ∀ a b, g a b → h (key a) (key b)) (path : Reaches g x y) :
    Reaches h (key x) (key y) := by
  induction path with
  | direct e => exact .direct (edges _ _ e)
  | extend _ e ih => exact .extend ih (edges _ _ e)

/-- Exact offline transitive impact requires both edge preservation and
reflection, including negative-query/membership dependencies in the source. -/
theorem archive_impact (g : V → V → Prop) (h : J → J → Prop) (enc : V → J)
    (dec : J → V) (back : ∀ v, dec (enc v) = v)
    (save : ∀ a b, g a b → h (enc a) (enc b))
    (load : ∀ a b, h a b → g (dec a) (dec b)) (x y : V) :
    Reaches g x y ↔ Reaches h (enc x) (enc y) := by
  constructor
  · exact map_reaches g h enc save
  · intro path; simpa [back] using map_reaches h g dec load path

/-- k is the external page count of the *named*, second-issued ticket.
No argument of the time-zero policy names the ticket that will finish first. -/
abbrev Split := Fin 4
def residualCount (k : Split) (secondFirst : Bool) :=
  if secondFirst then 3-k.val else k.val
def oldBit (k : Split) := k.val == 3
def extreme (k : Split) := k.val == 0 || k.val == 3

theorem partitions : worlds.all (fun w =>
  decide (outside w ≤ 3 ∧ outside (firstPages w) = 3-outside w ∧ firstPages w ∈ worlds)) = true := by decide

/-- Reuse the previous restore/replay footprints and service prices. The input
w is the actual survivor after observing the event, whichever ticket it was. -/
structure Price where
  tick : Nat
  pairFee : Nat
  serialFee : Nat
  replayFee : Nat
  observe : Nat
def freePrice : Price := ⟨1,0,0,0,0⟩
/-- Elapsed times if deciding after the first event at u, when just its
identity has become visible; v is the other event's stipulated tick. -/
def afterEvent (u v h : Nat) : Action → Nat
  | .pair => (if h ≤ 1 then u else v) + work .pair
  | .serial => (if h ≤ 2 then u else v) + work .serial
  | .replay => u + work .replay

theorem after_event_regions (u v : Nat) :
    (afterEvent u v 2 .serial ≤ afterEvent u v 2 .pair ↔ u+5 ≤ v) ∧
    (afterEvent u v 3 .replay ≤ afterEvent u v 3 .pair ↔ u+13 ≤ v) := by
  change (u+12 ≤ v+7 ↔ _) ∧ (u+20 ≤ v+7 ↔ _)
  omega

def afterCost (p : Price) (h : Nat) : Action → Nat
  | .pair => afterEvent 2 16 h .pair*p.tick + p.pairFee
  | .serial => afterEvent 2 16 h .serial*p.tick + p.serialFee
  | .replay => afterEvent 2 16 h .replay*p.tick + p.replayFee

theorem matches_fifo_footprints : worlds.all (fun w =>
    [Action.pair,.serial,.replay].all (fun a => afterCost freePrice (outside w) a == finish w a 2)) = true := by decide

def pick (p : Price) (h : Nat) : Action :=
  let c := afterCost p h
  if c .pair ≤ c .serial ∧ c .pair ≤ c .replay then .pair
  else if c .serial ≤ c .replay then .serial else .replay

theorem pick_le (p : Price) (h : Nat) (a : Action) :
    afterCost p h (pick p h) ≤ afterCost p h a := by
  simp only [pick]; split <;> (try split) <;> cases a <;> omega

def now (p : Price) := 20*p.tick + p.replayFee
def later (p : Price) (h : Nat) := p.observe + afterCost p h (pick p h)

inductive Policy | replay | waitFor (next : Nat → Action)
def cost (p : Price) (k : Split) (order : Bool) : Policy → Nat
  | .replay => now p
  | .waitFor next => let h := residualCount k order; p.observe + afterCost p h (next h)

def worst (p : Price) (k : Split) (policy : Policy) :=
  max (cost p k false policy) (cost p k true policy)
def waitBound (p : Price) (k : Split) := max (later p k.val) (later p (3-k.val))
def robust (p : Price) (k : Split) : Policy :=
  if now p ≤ waitBound p k then .replay else .waitFor (pick p)

theorem minimax (p : Price) (k : Split) :
    worst p k (robust p k) = min (now p) (waitBound p k) ∧
    ∀ π, worst p k (robust p k) ≤ worst p k π := by
  have attain : worst p k (robust p k) = min (now p) (waitBound p k) := by
    simp only [robust]; split <;> simp_all [worst,cost,residualCount,waitBound,later] <;> omega
  refine ⟨attain,fun π => ?_⟩
  rw [attain]
  cases π with
  | replay => simpa [worst,cost] using Nat.min_le_left (now p) (waitBound p k)
  | waitFor f =>
    have a := pick_le p k.val (f k.val)
    have b := pick_le p (3-k.val) (f (3-k.val))
    unfold worst waitBound later; simp [cost,residualCount]; omega

def robustReplay (k : Split) := decide (now freePrice ≤ waitBound freePrice k)

theorem smallest_robust_tag :
    (∀ k, robustReplay k = extreme k) ∧
    (oldBit 0 = oldBit 1 ∧ robustReplay 0 ≠ robustReplay 1) ∧
    (∀ k, now freePrice ≠ waitBound freePrice k) := by decide

/-- If only ticket identity is available at the first event, the four named
splits produce four different pairs of optimal continuations. -/
def answers (k : Split) :=
  (pick freePrice (residualCount k false),pick freePrice (residualCount k true))

theorem named_split_exact : ∀ a b, answers a = answers b ↔ a = b := by decide

def robustAnswers (k : Split) := if extreme k then none else some (answers k)
theorem robust_identity_only : ∀ a b, robustAnswers a = robustAnswers b ↔
    a = b ∨ (extreme a = true ∧ extreme b = true) := by decide

/-- Identical pre-event graph, incompatible strictly optimal commitments.
The only pre-event submission that fits is replay. An earlier delayed replay
is dominated by replay at zero under stationary nonnegative prices. -/
theorem no_clairvoyance :
    later freePrice (residualCount 0 false) < now freePrice ∧
    now freePrice < later freePrice (residualCount 0 true) := by decide

/-- Bad/good multiplicities describe an order prior conditional on an extreme
split. Good pairs finish at 9; bad survivors lead to replay finishing at 22. -/
theorem prior_threshold (bad good : Nat) :
    22*bad + 9*good ≤ 20*(bad+good) ↔ 2*bad ≤ 11*good := by omega

def splits : List Split := [0,1,2,3]
def mult (k : Split) := if extreme k then 1 else 9
def both (k : Split) (π : Policy) := cost freePrice k false π + cost freePrice k true π
def waitBoth := Policy.waitFor (pick freePrice)
def expectWinner (p : Price) (k : Split) (n₁ n₂ : Nat) :=
  min ((n₁+n₂)*now p) (n₁*later p k.val+n₂*later p (3-k.val))

theorem weighted_optimum (p : Price) (k : Split) (n₁ n₂ : Nat) :
    let score := fun π => n₁*cost p k false π + n₂*cost p k true π
    (∃ π, score π = expectWinner p k n₁ n₂) ∧
      ∀ π, expectWinner p k n₁ n₂ ≤ score π := by
  dsimp only
  have e : n₁*cost p k false .replay + n₂*cost p k true .replay = (n₁+n₂)*now p := by
    simp [cost,Nat.add_mul]
  have w : n₁*cost p k false (.waitFor (pick p)) + n₂*cost p k true (.waitFor (pick p)) =
      n₁*later p k.val + n₂*later p (3-k.val) := by simp [later,cost,residualCount]
  unfold expectWinner
  constructor
  · by_cases first : (n₁+n₂)*now p ≤ n₁*later p k.val + n₂*later p (3-k.val)
    · exact ⟨.replay,by rw [e,Nat.min_eq_left first]⟩
    · exact ⟨.waitFor (pick p),by rw [w,Nat.min_eq_right (by omega)]⟩
  · intro π
    cases π with
    | replay => rw [e]; exact Nat.min_le_left ..
    | waitFor f =>
      apply Nat.le_trans (Nat.min_le_right ..)
      apply Nat.add_le_add
      · exact Nat.mul_le_mul_left n₁ (Nat.add_le_add_left (pick_le p _ _) _)
      · exact Nat.mul_le_mul_left n₂ (Nat.add_le_add_left (pick_le p _ _) _)

theorem balanced_prior : (∀ k : Split, both k waitBoth < both k .replay) ∧
    (splits.map (fun k => mult k * both k waitBoth)).sum = 476 ∧
    (splits.map (fun k => mult k * both k (robust freePrice k))).sum = 494 ∧
    (splits.map (fun k => mult k * (min (now freePrice) (later freePrice k.val) +
      min (now freePrice) (later freePrice (3-k.val))))).sum = 472 := by decide

/-- Score one adversarial order per layout, then aggregate across all 20
layouts. The shared worst-case guarantee alone is 20 for both observers. -/
theorem class_budget :
    (splits.map (fun k => mult k * worst freePrice k (robust freePrice k))).sum = 292 ∧
    (splits.map (fun k => mult k * worst freePrice k (if oldBit k then .replay else waitBoth))).sum = 294 ∧
    (splits.map (fun k => mult k * worst freePrice k waitBoth)).sum = 296 ∧
    (splits.map (fun k => mult k * worst freePrice k .replay)).sum = 400 := by decide

/-- A capacity read costs o per wait. A specialized handoff classifier costs
b including all maintenance and one query. Compare the stated policies. -/
theorem tag_net (z b o : Nat) :
    292*z + 20*b + 18*o < min (400*z) (296*z + 20*o) ↔
      20*b + 18*o < 108*z ∧ 20*b < 4*z + 2*o := by omega

theorem priced_switch : pick ⟨10,0,100,0,0⟩ 2 = .replay ∧
    pick ⟨10,0,0,20,0⟩ 3 = .pair := by decide

end Kontinuum.UnorderedGraphKV
