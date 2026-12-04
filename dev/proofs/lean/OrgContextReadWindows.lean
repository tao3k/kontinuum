-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

namespace Kontinuum.OrgContextReadWindows

/-- Closed ticks in one calendar. A read gives earliest handoff and deadline.
An offer gives certified availability of the same exact physical value. -/
structure Span where
  lo : Nat
  hi : Nat
  deriving DecidableEq, Repr

def Meets (s r : Span) := s.lo ≤ r.hi ∧ r.lo ≤ s.hi

theorem handoff (s r : Span) (hs : s.lo ≤ s.hi) (hr : r.lo ≤ r.hi) :
    Meets s r ↔ ∃ t, r.lo ≤ t ∧ t ≤ r.hi ∧ s.lo ≤ t ∧ t ≤ s.hi := by
  constructor
  · rintro ⟨a,b⟩
    exact ⟨max r.lo s.lo, by omega, by omega, by omega, by omega⟩
  · rintro ⟨_,a,b,c,d⟩
    exact ⟨by omega, by omega⟩

/-- The best ready-by-deadline offer. The tail wins equal expiries. -/
def latestEnd (due : Nat) : List Span → Option Span
  | [] => none
  | s::ss =>
    let tail := latestEnd due ss
    if s.lo > due then tail else
      match tail with
      | none => some s
      | some old => if old.hi < s.hi then some s else some old

def Best (due : Nat) (pool : List Span) : Option Span → Prop
  | none => ∀ s ∈ pool, due < s.lo
  | some s => s ∈ pool ∧ s.lo ≤ due ∧ ∀ a ∈ pool, a.lo ≤ due → a.hi ≤ s.hi

theorem latestEnd_spec (due : Nat) (pool : List Span) :
    Best due pool (latestEnd due pool) := by
  induction pool with
  | nil => simp [latestEnd,Best]
  | cons s ss ih =>
    by_cases late : s.lo > due
    · simp only [latestEnd,late, ↓reduceIte]
      cases h : latestEnd due ss with
      | none => rw [h] at ih; simpa [Best,late] using (show due < s.lo ∧ _ from ⟨late,ih⟩)
      | some a =>
        rw [h] at ih
        exact ⟨by simp [ih.1],ih.2.1,by simpa [late, Nat.not_le.mpr late] using ih.2.2⟩
    · have onTime : s.lo ≤ due := by omega
      simp only [latestEnd,late, ↓reduceIte]
      cases h : latestEnd due ss with
      | none =>
        rw [h] at ih
        exact ⟨by simp,onTime,by
          intro a ha ok
          rcases List.mem_cons.mp ha with e | mem
          · simp [e]
          · have := ih a mem; omega⟩
      | some a =>
        rw [h] at ih
        rcases ih with ⟨mem,ok,upper⟩
        dsimp only
        split
        · rename_i farther
          exact ⟨by simp,onTime,by
            intro p hp timely
            rcases List.mem_cons.mp hp with e | rest
            · simp [e]
            · exact Nat.le_trans (upper p rest timely) (Nat.le_of_lt farther)⟩
        · rename_i shorter
          exact ⟨by simp [mem],ok,by
            intro p hp timely
            rcases List.mem_cons.mp hp with e | rest
            · subst p; omega
            · exact upper p rest timely⟩

/-- front is one past the last available tick, or zero initially. Its producer
was ready by the previous deadline. Input here is in deadline order. -/
def scan (offer : Nat → Option Span) (front : Nat) : List Span → Option (List Span)
  | [] => some []
  | r::rs =>
    if r.lo < front then scan offer front rs else do
      let s ← offer r.hi
      if r.lo ≤ s.hi then
        return s :: (← scan offer (s.hi+1) rs)
      else none

def Covers (front : Nat) (plan reads : List Span) :=
  ∀ r ∈ reads, r.lo < front ∨ ∃ s ∈ plan, Meets s r

def From (pool plan : List Span) := ∀ s ∈ plan, s ∈ pool

theorem scan_minimum (offer : Nat → Option Span) (pool : List Span)
    (index : ∀ d, Best d pool (offer d)) (reads : List Span) (front : Nat)
    (order : reads.Pairwise (fun a b => a.hi ≤ b.hi))
    (possible : Covers front pool reads) :
    ∃ plan, scan offer front reads = some plan ∧ From pool plan ∧ Covers front plan reads ∧
      ∀ rival, From pool rival → Covers front rival reads → plan.length ≤ rival.length := by
  induction reads generalizing front with
  | nil => exact ⟨[],rfl,by simp [From],by simp [Covers],by simp⟩
  | cons r rs ih =>
    obtain ⟨later,sorted⟩ := List.pairwise_cons.mp order
    have tail {f p} (h : Covers f p (r::rs)) : Covers f p rs :=
      fun x hx => h x (List.mem_cons_of_mem _ hx)
    by_cases hit : r.lo < front
    · obtain ⟨plan,eq,legal,cov,best⟩ := ih front sorted (tail possible)
      refine ⟨plan,by simpa [scan,hit] using eq,legal,?_,fun rival mem ok => best rival mem (tail ok)⟩
      intro x hx
      rcases List.mem_cons.mp hx with e | rest
      · simpa [e] using Or.inl (b := ∃ s ∈ plan, Meets s r) hit
      · exact cov x rest
    · obtain ⟨p,hp,pReady,pEnd⟩ := (possible r (by simp)).resolve_left hit
      have spec := index r.hi
      cases h : offer r.hi with
      | none =>
        rw [h] at spec
        have := spec p hp
        omega
      | some s =>
        rw [h] at spec
        obtain ⟨member,ready,upper⟩ := spec
        have enough : r.lo ≤ s.hi := Nat.le_trans pEnd (upper p hp pReady)
        have monotone : front ≤ s.hi+1 := by omega
        have possible' : Covers (s.hi+1) pool rs := by
          intro x hx
          exact (tail possible x hx).imp_left (fun h => by omega)
        obtain ⟨plan,eq,legal,cov,best⟩ := ih _ sorted possible'
        refine ⟨s::plan,by simp [scan,hit,h,enough,eq],?_,?_,?_⟩
        · intro q hq
          rcases List.mem_cons.mp hq with e | rest
          · simpa [e] using member
          · exact legal q rest
        · intro x hx
          right
          rcases List.mem_cons.mp hx with e | rest
          · exact ⟨s,by simp,e ▸ ⟨ready,enough⟩⟩
          · rcases cov x rest with kept | ⟨v,mem,works⟩
            · exact ⟨s,by simp, Nat.le_trans ready (later x rest), by omega⟩
            · exact ⟨v,by simp [mem],works⟩
        · intro rival source covers
          obtain ⟨q,hq,qReady,_⟩ := (covers r (by simp)).resolve_left hit
          have qLimit := upper q (source q hq) qReady
          have restLegal : From pool (rival.erase q) :=
            fun v hv => source v (List.mem_of_mem_erase hv)
          have restCovers : Covers (s.hi+1) (rival.erase q) rs := by
            intro x hx
            rcases tail covers x hx with old | ⟨v,mem,start,finish⟩
            · left; omega
            · by_cases same : v = q
              · subst v; left; omega
              · exact Or.inr ⟨v,(List.mem_erase_of_ne same).mpr mem,start,finish⟩
          have bound := best _ restLegal restCovers
          have size := List.length_erase_of_mem hq
          have positive := List.length_pos_of_mem hq
          simp only [List.length_cons]
          omega

def byDeadline (a b : Span) : Bool := decide (a.hi ≤ b.hi)
def plan (pool reads : List Span) :=
  scan (fun due => latestEnd due pool) 0 (reads.mergeSort byDeadline)

private theorem deadline_order (reads : List Span) :
    (reads.mergeSort byDeadline).Pairwise (fun a b => a.hi ≤ b.hi) := by
  simpa [byDeadline] using (List.pairwise_mergeSort (le := byDeadline)
    (by intro a b c; simp [byDeadline]; omega) (by intro a b; simp [byDeadline]; omega) reads)

/-- Success itself certifies feasibility, including cases with missing offers. -/
theorem scan_sound (pool : List Span) (reads : List Span) (front : Nat) (out : List Span)
    (order : reads.Pairwise (fun a b => a.hi ≤ b.hi))
    (ok : scan (fun d => latestEnd d pool) front reads = some out) :
    From pool out ∧ Covers front out reads := by
  induction reads generalizing front out with
  | nil =>
    simp [scan] at ok
    subst out
    simp [From,Covers]
  | cons r rs ih =>
    obtain ⟨later,sorted⟩ := List.pairwise_cons.mp order
    by_cases hit : r.lo < front
    · simp [scan,hit] at ok
      obtain ⟨legal,cov⟩ := ih _ _ sorted ok
      refine ⟨legal,fun x hx => ?_⟩
      rcases List.mem_cons.mp hx with e | rest
      · subst x; exact Or.inl hit
      · exact cov x rest
    · cases h : latestEnd r.hi pool with
      | none => simp [scan,hit,h] at ok
      | some s =>
        have spec := latestEnd_spec r.hi pool
        rw [h] at spec
        by_cases fits : r.lo ≤ s.hi
        · cases rest : scan (fun d => latestEnd d pool) (s.hi+1) rs with
          | none => simp [scan,hit,h,fits,rest] at ok
          | some tail =>
            simp [scan,hit,h,fits,rest] at ok
            subst out
            obtain ⟨legal,cov⟩ := ih _ _ sorted rest
            constructor
            · intro q hq
              rcases List.mem_cons.mp hq with e | mem
              · subst q; exact spec.1
              · exact legal q mem
            · intro x hx
              right
              rcases List.mem_cons.mp hx with e | mem
              · subst x; exact ⟨s,by simp,spec.2.1,fits⟩
              · rcases cov x mem with old | ⟨v,hv,bound⟩
                · exact ⟨s,by simp,Nat.le_trans spec.2.1 (later x mem),by omega⟩
                · exact ⟨v,by simp [hv],bound⟩
        · simp [scan,hit,h,fits] at ok

/-- A legal witness and a lower bound against every selection of physical
offers. The oracle can select any offers from the original calendar. -/
theorem minimum_builds (pool reads : List Span) (feasible : Covers 0 pool reads) :
    ∃ out, plan pool reads = some out ∧ From pool out ∧ Covers 0 out reads ∧
      ∀ rival, From pool rival → Covers 0 rival reads → out.length ≤ rival.length := by
  let sorted := reads.mergeSort byDeadline
  have mem (r : Span) : r ∈ sorted ↔ r ∈ reads := (List.mergeSort_perm ..).mem_iff
  have convert (p : List Span) : Covers 0 p sorted ↔ Covers 0 p reads :=
    ⟨fun c r h => c r ((mem r).mpr h),fun c r h => c r ((mem r).mp h)⟩
  have sortedOk := deadline_order reads
  obtain ⟨p,ok,legal,cov,best⟩ := scan_minimum _ pool (fun d => latestEnd_spec d _) sorted 0
    sortedOk ((convert _).mpr feasible)
  exact ⟨p,ok,legal,(convert _).mp cov,fun r m c => best r m ((convert _).mpr c)⟩


/-- A finite budget decision, exact in both directions even for infeasible reads. -/
theorem within_build_budget (pool reads : List Span) (budget : Nat) :
    (∃ out, plan pool reads = some out ∧ out.length ≤ budget) ↔
    ∃ rival, From pool rival ∧ Covers 0 rival reads ∧ rival.length ≤ budget := by
  constructor
  · rintro ⟨out,ok,bound⟩
    obtain ⟨legal,cov⟩ := scan_sound pool _ 0 out (deadline_order reads) ok
    exact ⟨out,legal,fun r hr => cov r ((List.mergeSort_perm ..).mem_iff.mpr hr),bound⟩
  · rintro ⟨rival,legal,covers,bound⟩
    have feasible : Covers 0 pool reads := by
      intro r hr
      rcases covers r hr with h | ⟨s,hs,fit⟩
      · exact Or.inl h
      · exact Or.inr ⟨s,legal s hs,fit⟩
    obtain ⟨out,ok,_,_,best⟩ := minimum_builds _ _ feasible
    exact ⟨out,ok,Nat.le_trans (best rival legal covers) bound⟩

/-- An untrusted proposer may submit a plan and a packing of real reads.
No physically available activation can cover two reads in the packing. -/
def Separate (pool : List Span) (a b : Span) :=
  ∀ s ∈ pool, Meets s a → ¬ Meets s b

theorem packing_lower (pool witnesses rival : List Span)
    (apart : witnesses.Pairwise (Separate pool)) (legal : From pool rival)
    (covered : Covers 0 rival witnesses) : witnesses.length ≤ rival.length := by
  induction witnesses generalizing rival with
  | nil => simp
  | cons r rs ih =>
    obtain ⟨other,tail⟩ := List.pairwise_cons.mp apart
    obtain ⟨s,hs,hit⟩ := (covered r (by simp)).resolve_left (Nat.not_lt_zero _)
    have restLegal : From pool (rival.erase s) :=
      fun v hv => legal v (List.mem_of_mem_erase hv)
    have restCovered : Covers 0 (rival.erase s) rs := by
      intro x hx
      obtain ⟨v,hv,ok⟩ := (covered x (by simp [hx])).resolve_left (Nat.not_lt_zero _)
      have ne : v ≠ s := by
        intro eq
        exact other x hx s (legal _ hs) hit (eq ▸ ok)
      exact Or.inr ⟨v,(List.mem_erase_of_ne ne).mpr hv,ok⟩
    have bound := ih _ tail restLegal restCovered
    have size := List.length_erase_of_mem hs
    have positive := List.length_pos_of_mem hs
    simp only [List.length_cons]; omega

theorem certified_proposal (pool reads proposal witnesses : List Span)
    (legal : From pool proposal) (delivery : Covers 0 proposal reads)
    (realReads : From reads witnesses) (apart : witnesses.Pairwise (Separate pool))
    (equalSize : witnesses.length = proposal.length) :
    From pool proposal ∧ Covers 0 proposal reads ∧
    ∀ rival, From pool rival → Covers 0 rival reads → proposal.length ≤ rival.length := by
  refine ⟨legal,delivery,?_⟩
  intro rival eligible covers
  rw [← equalSize]
  exact packing_lower _ _ _ apart eligible (fun r hr => covers r (realReads r hr))

theorem witness_gap (pool : List Span) (a b best : Span)
    (index : Best a.hi pool (some best)) (gap : best.hi < b.lo) :
    Separate pool a b := by
  intro s hs first second
  have cap := index.2.2 s hs first.1
  have need := second.2
  omega

def tighten (w : Nat) (r : Span) : Span := ⟨r.lo,min r.hi (r.lo+w)⟩

/-- Solve for a read's earliest possible service with this lease. -/
theorem wait_limit (s r : Span) (hs : s.lo ≤ s.hi) (hr : r.lo ≤ r.hi) (w : Nat) :
    Meets s (tighten w r) ↔
    ∃ t, r.lo ≤ t ∧ t ≤ r.hi ∧ t-r.lo ≤ w ∧ s.lo ≤ t ∧ t ≤ s.hi := by
  have valid : (tighten w r).lo ≤ (tighten w r).hi := by dsimp [tighten]; omega
  rw [handoff _ _ hs valid]
  simp [tighten]
  constructor <;> rintro ⟨t,h⟩ <;> exact ⟨t,by omega⟩

/-- At fixed physical-build budget the feasible delay bounds are upward closed. -/
theorem delay_frontier (pool reads : List Span) (budget a b : Nat) (ab : a ≤ b)
    (fits : ∃ out, plan pool (reads.map (tighten a)) = some out ∧ out.length ≤ budget) :
    ∃ out, plan pool (reads.map (tighten b)) = some out ∧ out.length ≤ budget := by
  obtain ⟨p,legal,cov,cap⟩ := (within_build_budget ..).mp fits
  apply (within_build_budget ..).mpr
  refine ⟨p,legal,?_,cap⟩
  intro x hx
  obtain ⟨r,hr,rfl⟩ := List.mem_map.mp hx
  rcases cov _ (List.mem_map.mpr ⟨r,hr,rfl⟩) with h | ⟨s,hs,lo,hi⟩
  · exact Or.inl h
  · refine Or.inr ⟨s,hs,?_,hi⟩
    simp only [tighten] at lo ⊢
    omega

/-- An extension by offers that are newly ready at a later deadline only
needs the old winning offer. This licenses a sorted calendar prefix index. -/
theorem prefix_summary (due next : Nat) (old added : List Span) (prior : Span)
    (best : Best due old (some prior)) (later : due ≤ next)
    (sealed : ∀ s ∈ old, s.lo ≤ next → s.lo ≤ due) :
    Best next (old ++ added) (latestEnd next (prior :: added)) := by
  have result := latestEnd_spec next (prior :: added)
  cases h : latestEnd next (prior :: added) with
  | none =>
    rw [h] at result
    have impossible := result prior (by simp)
    have ready := best.2.1
    omega
  | some s =>
    rw [h] at result
    obtain ⟨mem,ready,upper⟩ := result
    refine ⟨?_,ready,?_⟩
    · rcases List.mem_cons.mp mem with e | rest
      · subst s; exact List.mem_append_left _ best.1
      · exact List.mem_append_right _ rest
    · intro a ha timely
      rcases List.mem_append.mp ha with fromOld | fromAdded
      · exact Nat.le_trans (best.2.2 a fromOld (sealed a fromOld timely))
          (upper prior (by simp) (Nat.le_trans best.2.1 later))
      · exact upper a (by simp [fromAdded]) timely

/-- The actor can obtain a promised issue turn in time when the notice,
dispatch bound and backend tail all fit the proposed availability tick. -/
theorem issue_cut (visible dispatch cold ready : Nat) :
    (∃ t, visible+dispatch ≤ t ∧ t+cold ≤ ready) ↔ visible+dispatch+cold ≤ ready := by
  constructor
  · rintro ⟨t,h,k⟩; omega
  · intro h; exact ⟨visible+dispatch,by omega,h⟩

def uniform (n slack : Nat) : List Span := (List.range n).map (fun i => ⟨i,i+slack⟩)
def leaseAt (tick hold : Nat) : Span := ⟨tick,tick+hold⟩

/-- Uniform availability gives a causal maximizer at the due tick itself. -/
theorem uniform_index (last hold due : Nat) :
    Best due (uniform (last+1) hold) (some (leaseAt (min due last) hold)) := by
  refine ⟨List.mem_map.mpr ⟨min due last,List.mem_range.mpr (by omega),rfl⟩,by dsimp [leaseAt]; omega,?_⟩
  intro s hs ready
  obtain ⟨t,ht,rfl⟩ := List.mem_map.mp hs
  have lim := List.mem_range.mp ht
  dsimp [leaseAt] at ready ⊢
  omega

/-- A stream of deadline buckets. The first component is the exclusive
expiry carried across bucket boundaries. The second lists paid activations. -/
def turns (hold front : Nat) : List Span → Nat × List Span
  | [] => (front,[])
  | r::rs =>
    if r.lo < front then turns hold front rs else
      let s := leaseAt r.hi hold
      let tail := turns hold (s.hi+1) rs
      (tail.1,s::tail.2)

theorem causal_prefix (hold front : Nat) (past future : List Span) :
    turns hold front (past++future) =
      let done := turns hold front past
      let remaining := turns hold done.1 future
      (remaining.1,done.2++remaining.2) := by
  induction past generalizing front with
  | nil => simp [turns]
  | cons r rs ih =>
    by_cases hit : r.lo < front
    · simp [turns,hit,ih]
    · simp [turns,hit,ih]

theorem causal_scan (last hold front : Nat) (rs : List Span)
    (bounds : ∀ r ∈ rs, r.lo ≤ r.hi ∧ r.hi ≤ last) :
    scan (fun d => some (leaseAt (min d last) hold)) front rs =
      some (turns hold front rs).2 := by
  induction rs generalizing front with
  | nil => rfl
  | cons r rs ih =>
    have ⟨well,inRange⟩ := bounds r (by simp)
    have tail := fun x hx => bounds x (List.mem_cons_of_mem _ hx)
    by_cases hit : r.lo < front
    · simp [scan,turns,hit,ih _ tail]
    · have fits : r.lo ≤ r.hi+hold := by omega
      simp [scan,turns,hit,Nat.min_eq_left inRange,leaseAt,fits]
      rw [show scan (fun d => some {lo := min d last, hi := min d last + hold : Span})
          (r.hi+hold+1) rs = _ from ih _ tail]
      rfl

theorem causal_optimum (last hold : Nat) (rs : List Span)
    (sorted : rs.Pairwise (fun a b => a.hi ≤ b.hi))
    (bounds : ∀ r ∈ rs, r.lo ≤ r.hi ∧ r.hi ≤ last) :
    let result := (turns hold 0 rs).2
    From (uniform (last+1) hold) result ∧ Covers 0 result rs ∧
    ∀ other, From (uniform (last+1) hold) other → Covers 0 other rs → result.length ≤ other.length := by
  have possible : Covers 0 (uniform (last+1) hold) rs := by
    intro r hr
    have ⟨valid,inRange⟩ := bounds r hr
    exact Or.inr ⟨leaseAt r.hi hold,List.mem_map.mpr ⟨r.hi,List.mem_range.mpr (by omega),rfl⟩,
      Nat.le_refl _,by dsimp [leaseAt]; omega⟩
  obtain ⟨p,ok,legal,cov,lower⟩ := scan_minimum _ _ (uniform_index last hold) rs 0 sorted possible
  rw [causal_scan _ _ _ _ bounds] at ok
  cases ok
  exact ⟨legal,cov,lower⟩

/-- Pre-existing guaranteed resident intervals have zero incremental builds. -/
def residual (resident reads : List Span) :=
  reads.filter (fun r => !(resident.any (fun s => decide (s.lo ≤ r.hi ∧ r.lo ≤ s.hi))))

theorem warm_residual (resident reads cold : List Span) :
    Covers 0 (resident ++ cold) reads ↔ Covers 0 cold (residual resident reads) := by
  simp only [Covers,Nat.not_lt_zero,false_or,residual,List.mem_filter,Bool.not_eq_true',
    List.any_eq_false,List.mem_append,Meets]
  constructor
  · intro all r hr
    obtain ⟨s,h,meet⟩ := all r hr.1
    rcases h with old | new
    · have excluded := hr.2 s old
      simp [meet.1,meet.2] at excluded
    · exact ⟨s,new,meet⟩
  · intro rest r hr
    by_cases warm : ∃ s ∈ resident, s.lo ≤ r.hi ∧ r.lo ≤ s.hi
    · obtain ⟨s,hs,h⟩ := warm; exact ⟨s,Or.inl hs,h⟩
    · obtain ⟨s,hs,h⟩ := rest r ⟨hr,by simpa using warm⟩
      exact ⟨s,Or.inr hs,h⟩

/-- Consecutive release ticks and common slack. Each chosen activation
pays for one block of slack + hold + 1 distinct release ticks. -/
theorem uniform_blocks (n slack hold : Nat) :
    let width := slack+hold+1
    let done := turns hold 0 (uniform n slack)
    done.1 = done.2.length*width ∧ n ≤ done.1 ∧ done.1 < n+width := by
  dsimp only
  induction n with
  | zero => simp [uniform,turns]
  | succ n ih =>
    have step : uniform (n+1) slack = uniform n slack ++ [⟨n,n+slack⟩] := by
      simp [uniform,List.range_succ]
    rw [step,causal_prefix]
    generalize he : turns hold 0 (uniform n slack) = done at *
    rcases done with ⟨front,calls⟩
    simp only at ih
    by_cases hit : n < front
    · simp [turns,hit]
      omega
    · have edge : n = front := by omega
      simp [turns,hit,leaseAt,List.length_append,Nat.add_mul]
      omega

theorem dense_budget (n slack hold budget : Nat) :
    (turns hold 0 (uniform n slack)).2.length ≤ budget ↔
      n ≤ budget*(slack+hold+1) := by
  obtain ⟨aligned,lower,upper⟩ := uniform_blocks n slack hold
  constructor
  · intro fits; rw [aligned] at lower
    exact Nat.le_trans lower (Nat.mul_le_mul_right _ fits)
  · intro fits
    apply Nat.le_of_not_gt
    intro small
    have below := Nat.mul_le_mul_right (slack+hold+1) (show budget+1 ≤ _ from small)
    rw [Nat.add_mul,Nat.one_mul,← aligned] at below
    omega

/-- The complete budget/slack frontier compares with every physical cover,
including any schedule that sees all future arrivals. -/
theorem dense_feasible (n slack hold budget : Nat) :
    (∃ rival, From (uniform (n+slack+1) hold) rival ∧
        Covers 0 rival (uniform n slack) ∧ rival.length ≤ budget) ↔
      n ≤ budget*(slack+hold+1) := by
  have sorted : (uniform n slack).Pairwise (fun a b => a.hi ≤ b.hi) := by
    apply List.pairwise_map.mpr
    exact (List.pairwise_lt_range (n := n)).imp (by intro i j lt; dsimp; omega)
  have bounds (r : Span) (mem : r ∈ uniform n slack) : r.lo ≤ r.hi ∧ r.hi ≤ n+slack := by
    obtain ⟨i,hi,rfl⟩ := List.mem_map.mp mem
    have := List.mem_range.mp hi
    dsimp; omega
  obtain ⟨legal,cov,best⟩ := causal_optimum (n+slack) hold _ sorted bounds
  rw [← dense_budget]
  exact ⟨fun ⟨r,m,c,b⟩ => Nat.le_trans (best r m c) b,fun b => ⟨_,legal,cov,b⟩⟩

/-- With four usable ticks per evaluation, a tenfold reduction from 160
immediate builds to at most 16 requires at least 36 ticks of read slack. -/
theorem tenfold_wait (slack : Nat) :
    (∃ rival, From (uniform (640+slack+1) 3) rival ∧
        Covers 0 rival (uniform 640 slack) ∧ rival.length ≤ 16) ↔ 36 ≤ slack := by
  rw [dense_feasible]; omega

def builds (n slack lease : Nat) :=
  (plan (uniform (n+slack) lease) (uniform n slack)).map List.length

set_option maxRecDepth 8192 in
theorem sixty_four_reads :
    builds 64 0 3 = some 16 ∧ builds 64 12 0 = some 5 ∧ builds 64 12 3 = some 4 ∧
    builds 64 11 3 = some 5 ∧ builds 64 0 63 = some 1 := by native_decide

theorem adopt_saving (refill waitPrice extra : Nat) :
    4*refill+312*waitPrice+extra < 16*refill ↔ 312*waitPrice+extra < 12*refill := by omega

end Kontinuum.OrgContextReadWindows
