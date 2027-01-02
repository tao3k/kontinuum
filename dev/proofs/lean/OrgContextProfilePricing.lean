-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.OrgContextProfilePricing

structure Window where
  lo : Nat
  hi : Nat
  deriving DecidableEq, Repr

def inside (a b : Window) : Bool := b.lo ≤ a.lo && a.hi ≤ b.hi
def hits (s r : Window) := s.lo ≤ r.hi ∧ r.lo ≤ s.hi
def served (p : List Window) (r : Window) := ∃ s ∈ p, hits s r

theorem wider (p : List Window) (a b : Window) (sub : inside a b) (ok : served p a) :
    served p b := by
  obtain ⟨s,hs,x,y⟩ := ok
  simp [inside] at sub
  exact ⟨s,hs,by omega,by omega⟩

def insertRead (r : Window) (rs : List Window) :=
  if rs.any (fun a => inside a r) then rs else r :: rs.filter (fun a => !(inside r a))

def basis : List Window → List Window
  | [] => []
  | r::rs => insertRead r (basis rs)

theorem insert_equiv (p : List Window) (r : Window) (rs : List Window) :
    (∀ x ∈ insertRead r rs, served p x) ↔ served p r ∧ ∀ x ∈ rs, served p x := by
  simp only [insertRead]
  split
  · rename_i h
    obtain ⟨x,hx,sub⟩ := List.any_eq_true.mp h
    exact ⟨fun all => ⟨wider _ _ _ sub (all x hx),all⟩,fun h => h.2⟩
  · simp only [List.mem_cons,List.mem_filter,Bool.not_eq_true',forall_eq_or_imp]
    constructor
    · rintro ⟨hr,rest⟩
      refine ⟨hr,fun x hx => ?_⟩
      cases sub : inside r x
      · exact rest _ ⟨hx,sub⟩
      · exact wider _ _ _ sub hr
    · rintro ⟨hr,rest⟩
      exact ⟨hr,fun x hx => rest x hx.1⟩

theorem basis_equiv (p rs : List Window) :
    (∀ r ∈ basis rs, served p r) ↔ ∀ r ∈ rs, served p r := by
  induction rs with
  | nil => rfl
  | cons r rs ih => simp [basis,insert_equiv,ih]

def Apart (a b : Window) := inside a b = false ∧ inside b a = false

theorem basis_antichain (rs : List Window) : (basis rs).Pairwise Apart := by
  induction rs with
  | nil => exact .nil
  | cons r rs ih =>
    simp only [basis,insertRead]
    split
    · exact ih
    · rename_i hn
      apply List.pairwise_cons.mpr
      constructor
      · intro x hx
        obtain ⟨mem,sub⟩ := List.mem_filter.mp hx
        have none := List.any_eq_false.mp (Bool.eq_false_iff.mpr hn) x mem
        exact ⟨by simpa using sub,Bool.eq_false_iff.mpr none⟩
      · exact ih.filter _

theorem ordered_starts (a b : Window) (different : Apart a b) (due : a.hi ≤ b.hi) :
    a.lo < b.lo := by
  have excl := different.1
  simp [inside,due] at excl
  omega

theorem consecutive_hits (s a b c : Window) (ends : a.hi ≤ b.hi) (starts : b.lo ≤ c.lo)
    (left : hits s a) (right : hits s c) : hits s b :=
  ⟨Nat.le_trans left.1 ends,Nat.le_trans starts right.2⟩

/-- The first and last qualifying reads determine all indices between them.
The outside checks can be obtained by binary searches on sorted endpoints. -/
theorem physical_range (readAt : Nat → Window) (s : Window) (first last n : Nat)
    (ordered : ∀ i j, i ≤ j → j < n →
      (readAt i).lo ≤ (readAt j).lo ∧ (readAt i).hi ≤ (readAt j).hi)
    (cap : last < n) (left : hits s (readAt first)) (right : hits s (readAt last))
    (before : ∀ i, i < first → ¬ hits s (readAt i))
    (after : ∀ i, last < i → i < n → ¬ hits s (readAt i)) (i : Nat) (member : i < n) :
    hits s (readAt i) ↔ first ≤ i ∧ i ≤ last := by
  constructor
  · intro ok
    constructor
    · by_cases h : i < first
      · exact False.elim (before i h ok)
      · omega
    · by_cases h : last < i
      · exact False.elim (after i h member ok)
      · omega
  · rintro ⟨a,b⟩
    exact consecutive_hits _ _ _ _ (ordered _ _ a member).2 (ordered _ _ b cap).1 left right

/-- Each offer becomes a half-open interval on the sorted basis. Its identity
distinguishes alternative reservations with equal intervals. Empty offers can be omitted. -/
structure Quote where
  id : Nat
  lo : Nat
  stop : Nat
  work : Nat
  transfer : Nat
  pageTicks : Nat
  deriving DecidableEq, Repr

structure Prices where
  work : Nat
  transfer : Nat
  pageTicks : Nat
  deriving Repr, DecidableEq

def cost (p : Prices) (q : Quote) := p.work*q.work+p.transfer*q.transfer+p.pageTicks*q.pageTicks
def bill (p : Prices) (qs : List Quote) := (qs.map (cost p)).sum

def From (pool plan : List Quote) := ∀ q ∈ plan, q ∈ pool
def Covers (plan : List Quote) (n : Nat) := ∀ i, i < n → ∃ q ∈ plan, q.lo ≤ i ∧ i < q.stop

def pick (p : Prices) : Option (List Quote) → Option (List Quote) → Option (List Quote)
  | none,b => b
  | a,none => a
  | some a,some b => if bill p a ≤ bill p b then some a else some b

def Within (p : Prices) (o : Option (List Quote)) (limit : Nat) :=
  ∃ qs, o = some qs ∧ bill p qs ≤ limit

theorem pick_within (p : Prices) (a b : Option (List Quote)) (limit : Nat) :
    Within p (pick p a b) limit ↔ Within p a limit ∨ Within p b limit := by
  cases a <;> cases b <;> simp [pick,Within]
  split <;> simp <;> omega

def offerPlan (q : Quote) (i : Nat) (prefixes : Nat → Option (List Quote)) :=
  if q.lo ≤ i ∧ i < q.stop then (prefixes q.lo).map (q :: ·) else none
def row (p : Prices) (xs : List Quote) (i : Nat) (prefixes : Nat → Option (List Quote)) :=
  xs.foldr (fun q old => pick p (offerPlan q i prefixes) old) none

theorem row_within (p : Prices) (xs : List Quote) (i : Nat)
    (prefixes : Nat → Option (List Quote)) (limit : Nat) :
    Within p (row p xs i prefixes) limit ↔ ∃ q ∈ xs, q.lo ≤ i ∧ i < q.stop ∧
      ∃ prior, prefixes q.lo = some prior ∧ cost p q + bill p prior ≤ limit := by
  induction xs with
  | nil => simp [row,Within]
  | cons q qs ih =>
    change Within p (pick p (offerPlan q i prefixes) (row p qs i prefixes)) limit ↔ _
    rw [pick_within,ih]
    simp [List.mem_cons,exists_eq_or_imp,offerPlan]
    by_cases fit : q.lo ≤ i ∧ i < q.stop
    · cases prefixes q.lo <;> simp [fit,Within,bill]
    · simp [fit,Within]
      intro a b; exact False.elim (fit ⟨a,b⟩)

def fetch (xs : Array (Option (List Quote))) (i : Nat) := xs[i]?.join
def table (p : Prices) (pool : List Quote) : Nat → Array (Option (List Quote))
  | 0 => #[some []]
  | i+1 =>
    let old := table p pool i
    old.push (row p pool i (fetch old))

theorem table_size (p : Prices) (pool : List Quote) (n : Nat) :
    (table p pool n).size = n+1 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [table,ih]

def solve (p : Prices) (pool : List Quote) (n : Nat) := fetch (table p pool n) n

theorem earlier_row (p : Prices) (pool : List Quote) {i n : Nat} (bound : i ≤ n) :
    fetch (table p pool n) i = solve p pool i := by
  induction n with
  | zero =>
    have z : i=0 := by omega
    subst i; rfl
  | succ n ih =>
    by_cases old : i ≤ n
    · have valid : i < (table p pool n).size := by rw [table_size]; omega
      simpa [table,fetch,Array.getElem?_push,valid,Nat.ne_of_lt valid] using ih old
    · have : i=n+1 := by omega
      subst i; rfl

theorem solve_succ (p : Prices) (pool : List Quote) (n : Nat) :
    solve p pool (n+1) = row p pool n (fetch (table p pool n)) := by
  unfold solve fetch
  simp only [table,Array.getElem?_push,table_size,ite_true,Option.join_some]
  rfl

theorem remove_charge (p : Prices) (plan : List Quote) (q : Quote) (member : q ∈ plan) :
    cost p q + bill p (plan.erase q) = bill p plan := by
  induction plan with
  | nil => simp at member
  | cons first rest ih =>
    by_cases eq : first=q
    · subst first; simp [bill]
    · have mem : q ∈ rest := (List.mem_cons.mp member).resolve_left (Ne.symm eq)
      have sub := ih mem
      simp [eq,bill] at sub ⊢
      omega

/-- All possible physical covers give an upper bound to the dynamic program.
The selected offer containing the last read can be removed from any rival
without losing coverage strictly before that offer's first read. -/
theorem beats_cover (p : Prices) (pool : List Quote) (n : Nat) (rival : List Quote)
    (legal : From pool rival) (covers : Covers rival n) :
    Within p (solve p pool n) (bill p rival) := by
  induction n using Nat.strongRecOn generalizing rival with
  | ind n ih =>
    cases n with
    | zero => exact ⟨[],rfl,Nat.zero_le _⟩
    | succ i =>
      obtain ⟨q,mem,lower,upper⟩ := covers i (by omega)
      have before : Covers (rival.erase q) q.lo := by
        intro j hj
        obtain ⟨s,hs,a,b⟩ := covers j (by omega)
        have ne : s ≠ q := by intro eq; subst s; omega
        exact ⟨s,(List.mem_erase_of_ne ne).mpr hs,a,b⟩
      obtain ⟨prior,atRow,price⟩ := ih q.lo (by omega) (rival.erase q)
        (fun s hs => legal s (List.mem_of_mem_erase hs)) before
      rw [solve_succ,row_within]
      have total := remove_charge p rival q mem
      exact ⟨q,legal q mem,lower,upper,prior,(earlier_row _ _ lower).trans atRow,by omega⟩

theorem pick_origin (p : Prices) (a b : Option (List Quote)) (out : List Quote)
    (chosen : pick p a b = some out) : a = some out ∨ b = some out := by
  cases a <;> cases b <;> simp_all [pick]
  split at chosen <;> simp_all

theorem row_origin (p : Prices) (xs : List Quote) (i : Nat)
    (prefixes : Nat → Option (List Quote)) (out : List Quote) (ok : row p xs i prefixes = some out) :
    ∃ q ∈ xs, q.lo ≤ i ∧ i < q.stop ∧ ∃ prior, prefixes q.lo = some prior ∧ out=q::prior := by
  induction xs with
  | nil => simp [row] at ok
  | cons q qs ih =>
    change pick p (offerPlan q i prefixes) (row p qs i prefixes) = some out at ok
    rcases pick_origin _ _ _ _ ok with left | right
    · by_cases fit : q.lo ≤ i ∧ i < q.stop
      · cases prev : prefixes q.lo with
        | none => simp [offerPlan,fit,prev] at left
        | some prior =>
          simp [offerPlan,fit,prev] at left
          exact ⟨q,by simp,fit.1,fit.2,prior,prev,left.symm⟩
      · simp [offerPlan,fit] at left
    · obtain ⟨s,mem,a,b,prior,idx,eq⟩ := ih right
      exact ⟨s,by simp [mem],a,b,prior,idx,eq⟩

theorem attainable (p : Prices) (pool : List Quote) (n : Nat) (out : List Quote)
    (ok : solve p pool n = some out) : From pool out ∧ Covers out n := by
  induction n using Nat.strongRecOn generalizing out with
  | ind n ih =>
    cases n with
    | zero =>
      change some [] = some out at ok
      cases ok; simp [From,Covers]
    | succ i =>
      rw [solve_succ] at ok
      obtain ⟨q,member,lower,upper,prior,entry,rfl⟩ := row_origin _ _ _ _ _ ok
      rw [earlier_row _ _ lower] at entry
      obtain ⟨legal,cov⟩ := ih q.lo (by omega) prior entry
      constructor
      · simpa [From] using And.intro member legal
      · intro j hj
        by_cases before : j < q.lo
        · obtain ⟨s,mem,a,b⟩ := cov j before
          exact ⟨s,by simp [mem],a,b⟩
        · exact ⟨q,by simp,by omega,by omega⟩

theorem exact_budget (p : Prices) (pool : List Quote) (n limit : Nat) :
    Within p (solve p pool n) limit ↔
      ∃ xs, From pool xs ∧ Covers xs n ∧ bill p xs ≤ limit := by
  constructor
  · rintro ⟨xs,eq,b⟩
    obtain ⟨legal,ok⟩ := attainable _ _ _ _ eq
    exact ⟨xs,legal,ok,b⟩
  · rintro ⟨xs,legal,ok,b⟩
    obtain ⟨out,eq,cheaper⟩ := beats_cover p pool n xs legal ok
    exact ⟨out,eq,Nat.le_trans cheaper b⟩


/-- A lower-bound potential on consecutive basis prefixes. Each complete quote
is checked once. Quoted endpoints are in [0,n]. -/
structure Potential (p : Prices) (pool : List Quote) (n : Nat) (d : Nat → Nat) : Prop where
  zero : d 0 = 0
  mono : ∀ i j, i ≤ j → j ≤ n → d i ≤ d j
  edge : ∀ q ∈ pool, d q.stop ≤ d q.lo + cost p q

def Bounded (pool : List Quote) (n : Nat) := ∀ q ∈ pool, q.lo < q.stop ∧ q.stop ≤ n

theorem dual_lower (p : Prices) (pool : List Quote) (n : Nat) (d : Nat → Nat)
    (dual : Potential p pool n d) (bound : Bounded pool n) (k : Nat) (small : k ≤ n)
    (plan : List Quote) (legal : From pool plan) (cover : Covers plan k) : d k ≤ bill p plan := by
  induction k using Nat.strongRecOn generalizing plan with
  | ind k ih =>
    cases k with
    | zero => simp [dual.zero]
    | succ i =>
      obtain ⟨q,mem,lo,hi⟩ := cover i (by omega)
      have before : Covers (plan.erase q) q.lo := by
        intro j hj
        obtain ⟨s,hs,a,b⟩ := cover j (by omega)
        have ne : s ≠ q := by intro e; subst s; omega
        exact ⟨s,(List.mem_erase_of_ne ne).mpr hs,a,b⟩
      have sub := ih q.lo (by omega) (by omega) _ (fun s hs => legal s (List.mem_of_mem_erase hs)) before
      have m := dual.mono (i+1) q.stop hi (bound q (legal q mem)).2
      have e := dual.edge q (legal q mem)
      have price := remove_charge p plan q mem
      omega

def value (p : Prices) (pool : List Quote) (i : Nat) :=
  ((solve p pool i).map (bill p)).getD 0

theorem value_le (p : Prices) (pool xs : List Quote) (i : Nat)
    (legal : From pool xs) (cv : Covers xs i) : value p pool i ≤ bill p xs := by
  obtain ⟨chosen,ok,cheap⟩ := beats_cover p pool i xs legal cv
  simpa [value,ok] using cheap

theorem at_value (p : Prices) (pool : List Quote) (i : Nat) (available : Covers pool i) :
    ∃ out, From pool out ∧ Covers out i ∧ bill p out = value p pool i := by
  obtain ⟨out,ok,_⟩ := beats_cover p pool i pool (fun _ hs => hs) available
  obtain ⟨legal,covered⟩ := attainable p pool i out ok
  exact ⟨out,legal,covered,by simp [value,ok]⟩

theorem complete_certificate (p : Prices) (pool : List Quote) (n : Nat)
    (bound : Bounded pool n) (available : Covers pool n) :
    Potential p pool n (value p pool) ∧
    ∃ out, From pool out ∧ Covers out n ∧ bill p out = value p pool n := by
  refine ⟨⟨rfl,?_,?_⟩,at_value _ _ _ available⟩
  · intro i j ij jn
    obtain ⟨xs,legal,cv,price⟩ := at_value p pool j (fun k hk => available k (by omega))
    rw [← price]
    exact value_le _ _ xs _ legal (fun k hk => cv k (by omega))
  · intro q mem
    have ⟨ordered,cap⟩ := bound q mem
    obtain ⟨xs,legal,cv,price⟩ := at_value p pool q.lo (fun k hk => available k (by omega))
    have ok : From pool (q::xs) := by simpa [From] using And.intro mem legal
    have coverage : Covers (q::xs) q.stop := by
      intro i hi
      by_cases before : i < q.lo
      · obtain ⟨s,hs,a,b⟩ := cv i before
        exact ⟨s,by simp [hs],a,b⟩
      · exact ⟨q,by simp,by omega,hi⟩
    have eq : bill p (q::xs) = cost p q + bill p xs := by simp [bill]
    have upper := value_le p pool (q::xs) q.stop ok coverage
    omega

def BestPlan (p : Prices) (pool : List Quote) (n : Nat) (xs : List Quote) :=
  From pool xs ∧ Covers xs n ∧ ∀ alt, From pool alt → Covers alt n → bill p xs ≤ bill p alt

theorem checked_profile (p : Prices) (pool xs : List Quote) (n : Nat) (d : Nat → Nat)
    (legal : From pool xs) (cover : Covers xs n) (equality : bill p xs = d n)
    (dual : Potential p pool n d) (bound : Bounded pool n) : BestPlan p pool n xs :=
  ⟨legal,cover,fun alt elig cv => equality ▸ dual_lower p pool n d dual bound n (Nat.le_refl _) alt elig cv⟩

def mix (a b : Nat) (x y : Prices) : Prices :=
  ⟨a*x.work+b*y.work,a*x.transfer+b*y.transfer,a*x.pageTicks+b*y.pageTicks⟩

theorem cost_mix (a b : Nat) (x y : Prices) (q : Quote) :
    cost (mix a b x y) q = a*cost x q+b*cost y q := by
  simp [cost,mix,Nat.add_mul,Nat.mul_add,Nat.mul_assoc,Nat.add_assoc,Nat.add_left_comm]

theorem bill_mix (a b : Nat) (x y : Prices) (qs : List Quote) :
    bill (mix a b x y) qs = a*bill x qs+b*bill y qs := by
  induction qs with
  | nil => simp [bill]
  | cons q qs ih =>
    change cost (mix a b x y) q + bill (mix a b x y) qs = _
    rw [cost_mix,ih]
    simp [bill,Nat.mul_add,Nat.add_assoc,Nat.add_left_comm,Nat.add_comm]

/-- Two endpoint certificates give a whole price region for one feasible set.
A common denominator permits rational prices without rounding. -/
theorem profile_cone (a b : Nat) (x y : Prices) (pool plan : List Quote) (n : Nat)
    (atX : BestPlan x pool n plan) (atY : BestPlan y pool n plan) :
    BestPlan (mix a b x y) pool n plan := by
  refine ⟨atX.1,atX.2.1,?_⟩
  intro alt legal cv
  rw [bill_mix,bill_mix]
  exact Nat.add_le_add (Nat.mul_le_mul_left _ (atX.2.2 alt legal cv))
    (Nat.mul_le_mul_left _ (atY.2.2 alt legal cv))

theorem certificate_mix (a b : Nat) (x y : Prices) (pool : List Quote) (n : Nat)
    (u v : Nat → Nat) (left : Potential x pool n u) (right : Potential y pool n v) :
    Potential (mix a b x y) pool n (fun i => a*u i+b*v i) := by
  constructor
  · simp [left.zero,right.zero]
  · intro i j ij jn
    exact Nat.add_le_add (Nat.mul_le_mul_left _ (left.mono i j ij jn))
      (Nat.mul_le_mul_left _ (right.mono i j ij jn))
  · intro q mem
    have bound := Nat.add_le_add (Nat.mul_le_mul_left a (left.edge q mem))
      (Nat.mul_le_mul_left b (right.edge q mem))
    simpa [cost_mix,Nat.mul_add,Nat.add_assoc,Nat.add_left_comm,Nat.add_comm] using bound

/-- The interval optimum lower-bounds any coupled capacity problem.
A replay that fits every tick makes the relaxed solution exact for the pool. -/
theorem feasible_relaxation {p : Prices} {pool xs : List Quote} {n : Nat}
    (fits : List Quote → Prop) (best : BestPlan p pool n xs) (replay : fits xs) :
    fits xs ∧ ∀ alt, From pool alt → Covers alt n → fits alt → bill p xs ≤ bill p alt :=
  ⟨replay,fun alt legal cover _ => best.2.2 alt legal cover⟩

def Affordable (fits : List Quote → Prop) (p : Prices) (pool : List Quote) (n cap : Nat) :=
  ∃ xs, From pool xs ∧ Covers xs n ∧ fits xs ∧ bill p xs ≤ cap

/-- Branch only on an actual incompatibility. All legal covers appear in at
least one child. A price-only proof never manufactures a physical conflict. -/
theorem conflict_split (fits : List Quote → Prop) (p : Prices) (pool : List Quote) (n cap : Nat)
    (a b : Quote) (clash : ∀ xs, fits xs → a ∈ xs → b ∈ xs → False) :
    Affordable fits p pool n cap ↔
    Affordable fits p (pool.filter (· != a)) n cap ∨ Affordable fits p (pool.filter (· != b)) n cap := by
  constructor
  · rintro ⟨xs,valid,cv,ok,paid⟩
    have ban (q : Quote) (absent : q ∉ xs) : From (pool.filter (· != q)) xs := by
      intro v mem
      have ne : v ≠ q := fun h => absent (h ▸ mem)
      simp [valid v mem,ne]
    by_cases absent : a ∈ xs
    · exact Or.inr ⟨xs,ban b (clash xs ok absent),cv,ok,paid⟩
    · exact Or.inl ⟨xs,ban a absent,cv,ok,paid⟩
  · have lift (q : Quote) : Affordable fits p (pool.filter (· != q)) n cap →
        Affordable fits p pool n cap := by
        rintro ⟨xs,legal,cv,ok,paid⟩
        exact ⟨xs,fun v h => (List.mem_filter.mp (legal v h)).1,cv,ok,paid⟩
    rintro (l|r)
    · exact lift a l
    · exact lift b r

/-- A proposal changes only normalized tuning values. Scope is the resolved
interface binding, independently of local display names in a macro call. -/
inductive Knob | work | transfer | pageTicks deriving DecidableEq, Repr
structure Decl where
  scope : Nat
  knob : Knob
  numeral : Nat
  deriving Repr

/-- The expander supplies binding identities. Display spelling is diagnostic.
Only a numeric literal on a declared tuning slot lowers to a patch. -/
inductive Binding | price (owner : Nat) (slot : Knob) | other (owner ident : Nat)
inductive Datum | numeral (n : Nat) | reference (binding : Nat) | application (callee : Nat)
structure FieldSyntax where
  spelling : String
  binding : Binding
  rhs : Datum

def lowerField (owner : Nat) (f : FieldSyntax) : Option Decl :=
  match f.binding, f.rhs with
  | .price home slot, .numeral n => if home = owner then some ⟨home,slot,n⟩ else none
  | _,_ => none

def elaborate (owner : Nat) (fields : List FieldSyntax) := fields.mapM (lowerField owner)

theorem hygienic_rename (owner : Nat) (fields : List FieldSyntax) (rename : String → String) :
    elaborate owner (fields.map (fun f => {f with spelling := rename f.spelling})) =
      elaborate owner fields := by
  induction fields with
  | nil => rfl
  | cons f fs ih =>
    simp only [elaborate,List.map_cons,List.mapM_cons] at ih ⊢
    rw [ih]
    rfl

theorem foreign_binding (owner home : Nat) (slot : Knob) (text : String) (n : Nat) (ne : home ≠ owner) :
    lowerField owner ⟨text,.price home slot,.numeral n⟩ = none := by simp [lowerField,ne]

theorem reject_call (owner : Nat) (f : FieldSyntax) (callee : Nat) :
    lowerField owner {f with rhs := .application callee} = none := by
  cases f with
  | mk label name rhs => cases name <;> rfl

def setValue (p : Prices) (d : Decl) : Prices := match d.knob with
  | .work => {p with work := d.numeral}
  | .transfer => {p with transfer := d.numeral}
  | .pageTicks => {p with pageTicks := d.numeral}

structure Root where
  incarnation : Nat
  calendar : Nat
  grant : Nat
  assuranceFloor : Nat
  prices : Prices
  pins : List Nat
  deriving DecidableEq, Repr

def publish (scope expected : Nat) (ds : List Decl) (old : Root) : Option Root :=
  if expected = old.incarnation ∧ (ds.map Decl.knob).Nodup ∧ ds.all (fun d => d.scope == scope) then
    some {old with incarnation := old.incarnation+1, prices := ds.foldl setValue old.prices}
  else none

theorem publication_frame (scope expected : Nat) (ds : List Decl) (old new : Root)
    (accepted : publish scope expected ds old = some new) :
    expected = old.incarnation ∧ new.incarnation = old.incarnation+1 ∧
    new.calendar = old.calendar ∧ new.grant = old.grant ∧
    new.assuranceFloor = old.assuranceFloor ∧ new.pins = old.pins ∧
    new.prices = ds.foldl setValue old.prices := by
  unfold publish at accepted
  split at accepted
  · rename_i ok
    cases accepted
    simp [ok.1]
  · contradiction

theorem competing_patches (scope expected : Nat) (a b : List Decl) (old installed : Root)
    (first : publish scope expected a old = some installed) :
    publish scope expected b installed = none := by
  obtain ⟨matchOld,fresh,_⟩ := publication_frame _ _ _ _ _ first
  have unequal : expected ≠ installed.incarnation := by omega
  simp [publish,unequal]

/-- Physical actions use three resource ledgers. These are fixture units. -/
def longLease : Quote := ⟨0,0,2,1,0,10⟩
def compactLease : Quote := ⟨1,0,2,2,2,5⟩
def soloA : Quote := ⟨2,0,1,4,0,1⟩
def soloB : Quote := ⟨3,1,2,4,0,1⟩
def catalogue := [longLease,compactLease,soloA,soloB]
def tariff (rent : Nat) : Prices := ⟨10,10,rent⟩

theorem price_regions (r : Nat) :
    (cost (tariff r) longLease ≤ cost (tariff r) compactLease ↔ r ≤ 6) ∧
    (cost (tariff r) compactLease ≤ bill (tariff r) [soloA,soloB] ↔ r ≤ 13) ∧
    (cost (tariff r) compactLease ≤ cost (tariff r) longLease ↔ 6 ≤ r) := by
  simp [cost,tariff,longLease,compactLease,soloA,soloB,bill]; omega

theorem three_prices :
    value (tariff 0) catalogue 2 = 10 ∧ value (tariff 9) catalogue 2 = 85 ∧
    value (tariff 20) catalogue 2 = 120 := by decide

/-- Direct endpoint certificates for the whole integer price axis. -/
def fixtureD (r i : Nat) :=
  if i=0 then 0 else if i=1 then min (10+10*r) (min (40+5*r) (40+r))
  else min (10+10*r) (min (40+5*r) (80+2*r))

private theorem fixture_bound : Bounded catalogue 2 := by
  intro q mem
  simp [catalogue] at mem
  rcases mem with rfl|rfl|rfl|rfl <;> decide

private theorem fixture_potential (r : Nat) : Potential (tariff r) catalogue 2 (fixtureD r) := by
  constructor
  · rfl
  · intro i j ij jn
    have casesIJ : i=0 ∨ i=j ∨ (i=1 ∧ j=2) := by omega
    rcases casesIJ with h | h | ⟨rfl,rfl⟩
    · subst i; exact Nat.zero_le _
    · subst j; exact Nat.le_refl _
    · simp [fixtureD]; omega
  · intro q mem
    simp [catalogue] at mem
    rcases mem with rfl|rfl|rfl|rfl <;>
      simp [fixtureD,longLease,compactLease,soloA,soloB,tariff,cost] <;> omega

def recommendation (r : Nat) :=
  if r ≤ 6 then [longLease] else if r ≤ 13 then [compactLease] else [soloA,soloB]

theorem optimal_profile_region (r : Nat) : BestPlan (tariff r) catalogue 2 (recommendation r) := by
  have tight (xs : List Quote) (legal : From catalogue xs) (cv : Covers xs 2)
      (eq : bill (tariff r) xs = fixtureD r 2) := checked_profile _ _ _ _ _ legal cv eq (fixture_potential r) fixture_bound
  by_cases low : r ≤ 6
  · simp only [recommendation,low, ↓reduceIte]
    apply tight
    · simp [From,catalogue]
    · intro i hi; exact ⟨longLease,by simp,Nat.zero_le _,hi⟩
    · simp [bill,tariff,cost,longLease,fixtureD]; omega
  · by_cases mid : r ≤ 13
    · simp only [recommendation,low,mid, ↓reduceIte]
      apply tight
      · simp [From,catalogue]
      · intro i hi; exact ⟨compactLease,by simp,Nat.zero_le _,hi⟩
      · simp [bill,tariff,cost,compactLease,fixtureD]; omega
    · simp only [recommendation,low,mid, ↓reduceIte]
      apply tight
      · simp [From,catalogue]
      · intro i hi
        have casesI : i=0 ∨ i=1 := by omega
        rcases casesI with rfl|rfl
        · exact ⟨soloA,by simp,by decide,by decide⟩
        · exact ⟨soloB,by simp,by decide,by decide⟩
      · simp [bill,tariff,cost,soloA,soloB,fixtureD]; omega

theorem region_lookup_saving (solveCost setup lookup : Nat) :
    5*solveCost+setup+101*lookup < 101*solveCost ↔ setup+101*lookup < 96*solveCost := by omega

end Kontinuum.OrgContextProfilePricing
