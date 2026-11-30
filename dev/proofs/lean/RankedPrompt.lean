-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.RankedPrompt

@[elab_as_elim] theorem pairInduction {P : List α → Prop} (nil : P []) (singleton : ∀ x, P [x])
    (cons : ∀ x y xs, P xs → P (y::xs) → P (x::y::xs)) : ∀ xs, P xs
  | [] => nil
  | [x] => singleton x
  | x::y::xs => cons x y xs (pairInduction nil singleton cons xs) (pairInduction nil singleton cons (y::xs))

structure Rule where
  a : Nat
  b : Nat
  out : Nat
  deriving DecidableEq

def hit (r : Rule) (x y : Nat) := x = r.a ∧ y = r.b
instance (r : Rule) (x y : Nat) : Decidable (hit r x y) := inferInstanceAs (Decidable (_ ∧ _))
def front (r : Rule) (x : Nat) : List Nat → Prop
  | [] => True
  | y::_ => ¬ hit r x y
def quiet (r : Rule) : List Nat → Prop
  | [] => True
  | x::xs => front r x xs ∧ quiet r xs

/-- The first occurrence of the selected rank, counted from the left. -/
inductive First (r : Rule) : List Nat → List Nat → Prop
  | here (xs) : First r (r.a::r.b::xs) (r.out::xs)
  | later {x y xs zs} : ¬ hit r x y → First r (y::xs) zs → First r (x::y::xs) (x::zs)

def scan (r : Rule) : List Nat → Option (List Nat)
  | x::y::xs => if hit r x y then some (r.out::xs) else (scan r (y::xs)).map (x::·)
  | _ => none

theorem scan_spec (r : Rule) (xs : List Nat) :
    (scan r xs = none ∧ quiet r xs) ∨ ∃ ys, scan r xs = some ys ∧ First r xs ys := by
  induction xs using pairInduction with
  | nil => exact .inl ⟨rfl,trivial⟩
  | singleton x => exact .inl ⟨rfl,trivial,trivial⟩
  | cons x y xs _ ih =>
    by_cases h : hit r x y
    · obtain ⟨rfl,rfl⟩ := h
      exact .inr ⟨_,by simp [scan,hit],.here xs⟩
    · rcases ih with ⟨hn,hq⟩ | ⟨zs,he,hz⟩
      · exact .inl ⟨by simp [scan,h,hn],h,hq⟩
      · exact .inr ⟨_,by simp [scan,h,he],.later h hz⟩

theorem quiet_scan {r xs} (h : quiet r xs) : scan r xs = none := by
  induction xs using pairInduction with
  | nil => rfl
  | singleton x => rfl
  | cons x y xs _ ih => simp [scan,show ¬ hit r x y from h.1,ih h.2]

theorem First.shorter {r xs ys} (m : First r xs ys) : ys.length < xs.length := by
  induction m <;> simp_all

theorem First.head_after {r x xs ys} (m : First r (x::xs) ys) :
    ∃ z rest, ys = z::rest ∧ (z = x ∨ z = r.out) := by
  cases m with
  | here => exact ⟨_,_,rfl,Or.inr rfl⟩
  | later => exact ⟨_,_,rfl,Or.inl rfl⟩

theorem First.preserves {s xs ys} (m : First s xs ys) (r : Rule)
    (noA : s.out ≠ r.a) (noB : s.out ≠ r.b) (h : quiet r xs) : quiet r ys := by
  induction m with
  | here tail =>
    refine ⟨?_,h.2.2⟩
    cases tail <;> simp [front,hit,noA]
  | @later x y xs zs _ inner ih =>
    refine ⟨?_,ih h.2⟩
    obtain ⟨z,rest,rfl,hz⟩ := inner.head_after
    rcases hz with rfl | rfl
    · exact h.1
    · simp [front,hit,noB]

def pass (r : Rule) : List Nat → List Nat
  | [] => []
  | [x] => [x]
  | x::y::xs => if hit r x y then r.out :: pass r xs else x :: pass r (y::xs)

theorem pass_quiet {r xs} (h : quiet r xs) : pass r xs = xs := by
  induction xs using pairInduction with
  | nil => rfl
  | singleton x => rfl
  | cons x y xs _ ih => simp [pass,show ¬ hit r x y from h.1,ih h.2]

theorem First.same_pass {r xs ys} (m : First r xs ys) (ha : r.out ≠ r.a) (hb : r.out ≠ r.b) :
    pass r ys = pass r xs := by
  induction m with
  | here tail =>
    change pass r (r.out::tail) = (if hit r r.a r.b then r.out::pass r tail else _)
    simp only [show hit r r.a r.b from ⟨rfl,rfl⟩, ↓reduceIte]
    cases tail <;> simp [pass,hit,ha]
  | @later x y xs zs miss inner ih =>
    obtain ⟨z,rest,rfl,hz⟩ := inner.head_after
    have miss' : ¬ hit r x z := by rcases hz with rfl | rfl <;> simp_all [hit]
    simp only [pass,miss,miss',↓reduceIte]
    exact congrArg (x::·) ih

/-- An ordered list of distinct priorities. Later results cannot recreate
    an operand of an already exhausted rank. The predicate admits multiple
    rules that produce the same symbol when their dependencies allow it. -/
def ordered : List Rule → Prop
  | [] => True
  | r::rs => (r.out ≠ r.a ∧ r.out ≠ r.b) ∧
      (∀ s ∈ rs, s.out ≠ r.a ∧ s.out ≠ r.b) ∧ ordered rs

def nextRank : List Rule → List Nat → Option (List Nat)
  | [], _ => none
  | r::rs, xs => (scan r xs).orElse (fun _ => nextRank rs xs)

inductive Runs (rs : List Rule) : List Nat → List Nat → Prop
  | stop {xs} : nextRank rs xs = none → Runs rs xs xs
  | step {xs ys zs} : nextRank rs xs = some ys → Runs rs ys zs → Runs rs xs zs

theorem deterministic {rs xs u v} (run : Runs rs xs u) (other : Runs rs xs v) : u = v := by
  induction run with
  | stop h => cases other <;> simp_all
  | step h _ ih => cases other <;> simp_all

theorem picked {rs xs ys} (m : nextRank rs xs = some ys) : ∃ r ∈ rs, First r xs ys := by
  induction rs with
  | nil => simp [nextRank] at m
  | cons r rs ih =>
    rcases scan_spec r xs with ⟨hn,_⟩ | ⟨z,he,hz⟩
    · have p : nextRank rs xs = some ys := by simpa [nextRank,hn] using m
      obtain ⟨s,member,step⟩ := ih p
      exact ⟨s,List.mem_cons_of_mem _ member,step⟩
    · have eq : z = ys := by simpa [nextRank,he] using m
      exact ⟨r,by simp,eq ▸ hz⟩

theorem lift_run {rs xs zs} (run : Runs rs xs zs) (r : Rule)
    (safe : ∀ s ∈ rs, s.out ≠ r.a ∧ s.out ≠ r.b) (hq : quiet r xs) : Runs (r::rs) xs zs := by
  induction run with
  | stop h => exact .stop (by simp [nextRank,quiet_scan hq,h])
  | step h _ ih =>
    obtain ⟨s,hs,merge⟩ := picked h
    exact .step (by simpa [nextRank,quiet_scan hq] using h)
      (ih (merge.preserves r (safe s hs).1 (safe s hs).2 hq))

def staged : List Rule → List Nat → List Nat
  | [], xs => xs
  | r::rs, xs => staged rs (pass r xs)

/-- The staged encoder attains the reference terminal vector for every
    finite chunk, with the serial oracle free to rescan all ranks every time. -/
theorem staged_runs (rs : List Rule) (h : ordered rs) (xs : List Nat) : Runs rs xs (staged rs xs) := by
  induction rs generalizing xs with
  | nil => exact .stop rfl
  | cons r rs rest =>
    induction lenEq : xs.length using Nat.strongRecOn generalizing xs with
    | ind n ih =>
      rcases scan_spec r xs with ⟨_,hq⟩ | ⟨ys,he,m⟩
      · simpa [staged,pass_quiet hq] using lift_run (rest h.2.2 xs) r h.2.1 hq
      · have shorter : ys.length < n := lenEq ▸ m.shorter
        have sub := ih ys.length shorter ys rfl
        exact .step (ys:=ys) (by simp [nextRank,he]) (by simpa only [staged,m.same_pass h.1.1 h.1.2] using sub)

/-- Inside a certified plain chunk a rank withholds at most its own left
    operand. A real chunk end releases it. A request fork does not. -/
def carry (r : Rule) (held : Bool) : List Nat := if held then [r.a] else []
def emit (id : Nat) (s : List Nat × Bool) := (id :: s.1, s.2)
def feed (r : Rule) : List Nat → List Nat × Bool
  | [] => ([],false)
  | [x] => if x = r.a then ([],true) else ([x],false)
  | x::y::xs => if hit r x y then emit r.out (feed r xs) else emit x (feed r (y::xs))

theorem feed_law (r : Rule) (xs more : List Nat) :
    pass r (xs++more) = (feed r xs).1 ++ pass r (carry r (feed r xs).2 ++ more) := by
  induction xs using pairInduction with
  | nil => simp [feed,carry]
  | singleton x =>
    by_cases eq : x = r.a
    · subst x; simp [feed,carry]
    · cases more <;> simp [feed,pass,carry,hit,eq]
  | cons x y xs tail suffix =>
    by_cases eq : hit r x y
    · simp [feed,pass,emit,eq,tail]
    · simpa only [List.cons_append,pass,feed,eq,↓reduceIte,emit,List.cons.injEq,true_and] using congrArg (x::·) suffix

structure Cut where
  ids : List Nat
  held : List Bool

def joinOut (ids : List Nat) (s : List Nat × Bool) := (ids++s.1,s.2)

theorem feed_append (r : Rule) (xs more : List Nat) :
    feed r (xs++more) = joinOut (feed r xs).1 (feed r (carry r (feed r xs).2 ++ more)) := by
  induction xs using pairInduction with
  | nil => simp [feed,carry,joinOut]
  | singleton x =>
    by_cases eq : x = r.a
    · subst x; simp [feed,carry,joinOut]
    · cases more <;> simp [feed,carry,joinOut,hit,eq,emit]
  | cons x y xs tail suffix =>
    by_cases eq : hit r x y
    · simp [feed,emit,eq,tail,joinOut]
    · simpa only [List.cons_append,feed,eq,↓reduceIte,emit,joinOut] using congrArg (emit x) suffix

def tick (r : Rule) (b : Bool) (x : Nat) : List Nat × Bool :=
  if b && x == r.b then ([r.out],false)
  else (carry r b ++ (if x = r.a then [] else [x]), decide (x = r.a))

theorem tick_spec (r : Rule) (b : Bool) (x : Nat) : tick r b x = feed r (carry r b ++ [x]) := by
  cases b <;> by_cases a : x = r.a <;> by_cases y : x = r.b <;> simp_all [tick,feed,carry,emit,hit]

def walk (r : Rule) (b : Bool) : List Nat → List Nat × Bool
  | [] => ([],b)
  | x::xs =>
    let z := tick r b x
    joinOut z.1 (walk r z.2 xs)

theorem walk_spec (r : Rule) (b : Bool) (xs : List Nat) :
    walk r b xs = feed r (carry r b ++ xs) := by
  induction xs generalizing b with
  | nil => cases b <;> simp [walk,feed,carry]
  | cons x xs ih =>
    rw [walk,tick_spec,ih]
    simpa only [List.append_assoc,List.singleton_append] using (feed_append r (carry r b ++ [x]) xs).symm

def capture : List Rule → List Nat → Cut
  | [], xs => ⟨xs,[]⟩
  | r::rs, xs =>
    let (out,held) := feed r xs
    let c := capture rs out
    ⟨c.ids,held :: c.held⟩

theorem close_walk (r : Rule) (b : Bool) (xs : List Nat) :
    (walk r b xs).1 ++ carry r (walk r b xs).2 = pass r (carry r b ++ xs) := by
  rw [walk_spec]
  have h := feed_law r (carry r b ++ xs) []
  have last (bit : Bool) : pass r (carry r bit) = carry r bit := by cases bit <;> rfl
  simpa only [List.append_nil,last] using h.symm

def finish : List Rule → List Bool → List Nat → List Nat
  | [], _, xs => xs
  | r::rs, b::bs, xs => finish rs bs (pass r (carry r b ++ xs))
  | _::_, [], _ => []  -- unreachable for states from capture

theorem cut_law (rs : List Rule) (xs more : List Nat) :
    staged rs (xs++more) = (capture rs xs).ids ++ finish rs (capture rs xs).held more := by
  induction rs generalizing xs more with
  | nil => rfl
  | cons r rs ih =>
    change staged rs (pass r (xs++more)) = _
    rw [feed_law]
    exact ih _ _

theorem carry_width (rs : List Rule) (xs : List Nat) : (capture rs xs).held.length = rs.length := by
  induction rs generalizing xs with
  | nil => rfl
  | cons r rs ih => simp [capture,ih]

theorem fork_refines (rs : List Rule) (ok : ordered rs) (common tail : List Nat) {ids : List Nat}
    (serial : Runs rs (common++tail) ids) :
    ids = (capture rs common).ids ++ finish rs (capture rs common).held tail :=
  (deterministic serial (staged_runs rs ok _)).trans (cut_law ..)

/-- A plugin can select a shorter source suffix as a restart seed. At the
    same rank image, replaying that seed must emit nothing yet and recreate
    every carry. The branch can then use the ordinary serial merge kernel.
    The law quantifies over future bytes, including ones absent at capture. -/
theorem replay_suffix (rs : List Rule) (ok : ordered rs) (stem seed more : List Nat)
    (silent : (capture rs seed).ids = []) (same : (capture rs seed).held = (capture rs stem).held)
    {whole replay : List Nat} (fullRun : Runs rs (stem++more) whole)
    (shortRun : Runs rs (seed++more) replay) : whole = (capture rs stem).ids ++ replay := by
  rw [fork_refines rs ok stem more fullRun, fork_refines rs ok seed more shortRun, silent, same]
  simp

/-- Both quotes use the same tokenizer primitive and include the common
    scanner/rank work once per private branch. Guard includes all EXTRA
    booking, copying and synchronization compared to that private route. -/
theorem reuse_wins (extraBranches sharedWork suffixWork guard : Nat) :
    sharedWork+suffixWork+guard < (extraBranches+1)*sharedWork+suffixWork ↔
    guard < extraBranches*sharedWork := by rw [Nat.add_mul]; simp; omega

#print axioms staged_runs
#print axioms fork_refines
#print axioms replay_suffix
#print axioms carry_width
#print axioms close_walk
#print axioms reuse_wins
end Kontinuum.RankedPrompt
