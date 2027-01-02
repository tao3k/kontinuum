-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationDemandSummary

namespace Kontinuum.ContinuationChoiceElimination
open ContinuationDemandSummary

abbrev World := Nat → Bool
def agree (keys : List Nat) (u v : World) := ∀ i ∈ keys, u i = v i
def assign (w : World) (k : Nat) (b : Bool) : World := fun i => if i = k then b else w i

def cube : List Nat → List World
  | [] => [fun _ => false]
  | k :: ks => (cube ks).flatMap fun w => [assign w k false, assign w k true]

theorem cube_complete (ks : List Nat) (w : World) : ∃ v ∈ cube ks, agree ks v w := by
  induction ks with
  | nil => exact ⟨_,List.mem_cons_self,fun _ h => False.elim (List.not_mem_nil h)⟩
  | cons k ks ih =>
    obtain ⟨v,hv,ha⟩ := ih
    refine ⟨assign v k (w k), List.mem_flatMap.mpr ⟨v,hv,?_⟩,?_⟩
    · cases w k <;> simp
    · intro i hi
      by_cases h : i = k
      · simp [assign,h]
      · simpa [assign,h] using ha i (by simpa [h] using hi)

theorem cube_size (ks : List Nat) : (cube ks).length = 2 ^ ks.length := by
  induction ks with
  | nil => rfl
  | cons k ks ih =>
    have twice (ws : List World) :
        (ws.flatMap fun w => [assign w k false,assign w k true]).length = 2 * ws.length := by
      induction ws with
      | nil => rfl
      | cons a l h => simp [List.flatMap_cons,h,Nat.mul_add]
    simp [cube,twice,ih,Nat.pow_succ,Nat.mul_comm]

/-- Executable extensional relation. Every lookup sees only the listed bits.
    Positive rows are a reference representation, with no constant-time lookup claim. -/
structure Factor where
  keys : List Nat
  rows : List (List Bool)
  deriving Repr, DecidableEq

def Factor.eval (f : Factor) (w : World) := f.rows.contains (f.keys.map w)
def table (ks : List Nat) (p : World → Bool) : Factor :=
  ⟨ks, ((cube ks).filter p).map (fun v => ks.map v)⟩

theorem table_exact (locality : ∀ u v, agree ks u v → p u = p v) :
    (table ks p).eval w = true ↔ p w = true := by
  simp only [table,Factor.eval,List.contains_iff_mem,List.mem_map,List.mem_filter]
  constructor
  · rintro ⟨v,⟨_,hp⟩,h⟩
    rw [← locality v w (List.map_inj_left.mp h)]
    exact hp
  · intro hp
    obtain ⟨v,hv,ha⟩ := cube_complete ks w
    exact ⟨v,⟨hv,(locality v w ha).trans hp⟩,List.map_congr_left ha⟩

def allOK (fs : List Factor) (w : World) := fs.all (fun f => f.eval w)
def keysOf (fs : List Factor) := (fs.flatMap Factor.keys).eraseDups
theorem all_local (h : agree (keysOf fs) u v) : allOK fs u = allOK fs v := by
  have point (f : Factor) (hf : f ∈ fs) : f.eval u = f.eval v := by
    apply congrArg (fun row => f.rows.contains row)
    exact List.map_congr_left (fun k hk => h k (List.mem_eraseDups.mpr (List.mem_flatMap.mpr ⟨f,hf,hk⟩)))
  apply Bool.eq_iff_iff.mpr
  simp only [allOK,List.all_eq_true]
  exact ⟨fun a f hf => (point f hf).symm.trans (a f hf),fun a f hf => (point f hf).trans (a f hf)⟩

def bucket (k : Nat) (fs : List Factor) := fs.filter (fun f => f.keys.contains k)
def rest (k : Nat) (fs : List Factor) := fs.filter (fun f => !(f.keys.contains k))
def survivors (k : Nat) (fs : List Factor) := (keysOf fs).filter (· != k)
def marginalize (k : Nat) (fs : List Factor) :=
  table (survivors k fs) (fun w => allOK fs (assign w k false) || allOK fs (assign w k true))

theorem marginal_exact (k : Nat) (fs : List Factor) (w : World) :
    (marginalize k fs).eval w = true ↔ ∃ b, allOK fs (assign w k b) = true := by
  unfold marginalize
  rw [table_exact]
  · cases h : allOK fs (assign w k false) <;> cases t : allOK fs (assign w k true) <;>
      simp [Bool.exists_bool,h,t]
  · intro u v ha
    have eq (b : Bool) : allOK fs (assign u k b) = allOK fs (assign v k b) := by
      apply all_local
      intro i hi
      by_cases h : i = k
      · simp [assign,h]
      · simpa [assign,h] using ha i (by simp [survivors,hi,h])
    rw [eq false,eq true]

private theorem fixed {f : Factor} (h : k ∉ f.keys) : f.eval (assign w k b) = f.eval w := by
  apply congrArg (fun row => f.rows.contains row)
  apply List.map_congr_left
  intro i hi
  have ne : i ≠ k := fun eq => h (eq ▸ hi)
  simp [assign,ne]

def step (k : Nat) (fs : List Factor) := marginalize k (bucket k fs) :: rest k fs

theorem step_exact (k : Nat) (fs : List Factor) (w : World) :
    allOK (step k fs) w = true ↔ ∃ b, allOK fs (assign w k b) = true := by
  change ((marginalize k (bucket k fs)).eval w && allOK (rest k fs) w) = true ↔ _
  rw [Bool.and_eq_true,marginal_exact]
  simp only [allOK,List.all_eq_true]
  constructor
  · rintro ⟨⟨b,hb⟩,hr⟩
    refine ⟨b,fun f hf => ?_⟩
    by_cases h : k ∈ f.keys
    · exact hb f (by simp [bucket,hf,h])
    · rw [fixed h]
      exact hr f (by simp [rest,hf,h])
  · rintro ⟨b,h⟩
    refine ⟨⟨b,fun f hf => h f ((List.mem_filter.mp hf).1)⟩,fun f hf => ?_⟩
    obtain ⟨mem, skip⟩ := List.mem_filter.mp hf
    have notRead : k ∉ f.keys := by simpa using skip
    rw [← fixed (w := w) (b := b) notRead]
    exact h f mem

def eliminate : List Nat → List Factor → List Factor
  | [], fs => fs
  | k :: ks, fs => eliminate ks (step k fs)

def Sat (fs : List Factor) := ∃ w, allOK fs w = true

/-- The same exterior can answer every local Profile whose keys survive.
    This quantifies over later proposals, including ones unknown at build time. -/
theorem reuse_exterior (order : List Nat) (exterior localPlan : List Factor)
    (cut : ∀ k ∈ order, ∀ f ∈ localPlan, k ∉ f.keys) :
    Sat (eliminate order exterior ++ localPlan) ↔ Sat (exterior ++ localPlan) := by
  induction order generalizing exterior with
  | nil => rfl
  | cons k ks ih =>
    rw [eliminate, ih _ (fun i hi => cut i (List.mem_cons_of_mem _ hi))]
    simp only [Sat,allOK,List.all_append,Bool.and_eq_true]
    constructor
    · rintro ⟨w,h,localOk⟩
      obtain ⟨b,hb⟩ := (step_exact k exterior w).mp h
      refine ⟨assign w k b,hb,List.all_eq_true.mpr (fun f hf => ?_)⟩
      rw [fixed (cut k List.mem_cons_self f hf)]
      exact List.all_eq_true.mp localOk f hf
    · rintro ⟨w,h,localOk⟩
      refine ⟨w,(step_exact k exterior w).mpr ⟨w k,?_⟩,localOk⟩
      have self : assign w k (w k) = w := by funext i; by_cases p : i = k <;> simp [assign,p]
      simpa only [self,allOK] using h

def choiceKeys (g : Gate) := (g.support.filterMap fun
  | .row _ => none | .choice k => some k).eraseDups

private theorem gate_local (g : Gate) (q : World) (h : agree (choiceKeys g) u v) :
    g.eval q u = g.eval q v := by
  apply survives_delta
  intro i hi
  cases i with
  | row => rfl
  | choice k =>
    exact h k (List.mem_eraseDups.mpr (List.mem_filterMap.mpr ⟨.choice k,hi,rfl⟩))

/-- Split positive conjunctions. Other gates can be materialized only if their
    complete support fits the build budget. -/
def lower (q : World) : Gate → List Factor
  | .conj g h => lower q g ++ lower q h
  | g => [table (choiceKeys g) (fun w => g.eval q w)]

def leafFits (cap : Nat) : Gate → Bool
  | .conj a b => leafFits cap a && leafFits cap b
  | g => decide ((choiceKeys g).length ≤ cap)

def lowerWithin (cap : Nat) (q : World) (g : Gate) : Option (List Factor) :=
  if leafFits cap g then some (lower q g) else none

theorem leaf_cap (g : Gate) (fits : leafFits cap g = true) :
    ∀ f ∈ lower q g, f.keys.length ≤ cap := by
  induction g with
  | conj a b ia ib =>
    simp only [leafFits,Bool.and_eq_true] at fits
    obtain ⟨ha,hb⟩ := fits
    intro f hf
    exact (List.mem_append.mp hf).elim (ia ha f) (ib hb f)
  | _ =>
    intro f hf
    simp only [lower,List.mem_singleton] at hf
    subst f
    exact of_decide_eq_true fits

theorem lower_exact (q w : World) (g : Gate) : allOK (lower q g) w = true ↔ g.eval q w = true := by
  induction g with
  | conj a b ia ib => simpa [allOK,lower,Gate.eval] using and_congr ia ib
  | _ =>
    simp only [lower,allOK,List.all_cons,List.all_nil,Bool.and_true]
    exact table_exact (fun _ _ h => gate_local _ q h)

/-- Compose with the existing compiler's two exact exit observations and a
    governed world relation. The query explicitly selects clean or escaped. -/
theorem trace_query (order : List Nat) (law : List Factor) (c : Code) (e : Port)
    (d : Bool) (q : World) :
    Sat (eliminate order (law ++ lower q ((compile c e).atMode d))) ↔
      ∃ w xs, allOK law w = true ∧ Runs w c e xs ∧ dirty q xs = d := by
  have noLocal := reuse_exterior order (law ++ lower q ((compile c e).atMode d)) []
    (by intro _ _ _ h; simp at h)
  simp only [List.append_nil] at noLocal
  rw [noLocal]
  change (∃ w, ((law ++ lower q ((compile c e).atMode d)).all _) = true) ↔ _
  simp only [List.all_append,Bool.and_eq_true]
  constructor
  · rintro ⟨w,legal,h⟩
    obtain ⟨xs,run,hx⟩ := (compiler_exact c e q w d).mp ((lower_exact ..).mp h)
    exact ⟨w,xs,legal,run,hx⟩
  · rintro ⟨w,xs,legal,run,hx⟩
    exact ⟨w,legal,(lower_exact ..).mpr ((compiler_exact c e q w d).mpr ⟨xs,run,hx⟩)⟩

/-- Compact the retained factors into one relation if every remaining key
    belongs to the selected boundary. A caller must handle a missing key. -/
def sealBoundary (ks : List Nat) (fs : List Factor) : Option Factor :=
  if (keysOf fs).all (ks.contains ·) then some (table ks (allOK fs)) else none

theorem seal_exact (h : sealBoundary ks fs = some m) : m.eval w = true ↔ allOK fs w = true := by
  unfold sealBoundary at h
  split at h
  next contained =>
    cases h
    apply table_exact
    intro u v ha
    exact all_local (fun k hk => ha k (List.contains_iff_mem.mp (List.all_eq_true.mp contained _ hk)))
  next => contradiction

/-- Scope-only planning. One candidate visit tests one removed-bit assignment
    for one retained row. Leaf construction, incidence and row tests are extra. -/
structure Estimate where
  remaining : List (List Nat)
  peakBits : Nat
  visits : Nat
  deriving Repr, DecidableEq

def estimate : List Nat → List (List Nat) → Estimate
  | [], scopes => ⟨scopes,scopes.foldl (fun a s => max a s.length) 0,0⟩
  | k :: ks, scopes =>
    let touched := scopes.filter (·.contains k)
    let other := scopes.filter (fun s => !(s.contains k))
    let next := touched.flatten.eraseDups.filter (· != k)
    let tail := estimate ks (next :: other)
    ⟨tail.remaining,max (next.length + 1) tail.peakBits,2 ^ (next.length + 1) + tail.visits⟩

private theorem flattenKeys (fs : List Factor) : (fs.map Factor.keys).flatten = fs.flatMap Factor.keys := by
  induction fs with
  | nil => rfl
  | cons f fs ih => simp [List.flatMap_cons,ih]

/-- Account for the candidates in the executed bucket tables, separately from
    the scope-only estimate. Each retained row has two removed-bit cases. -/
def visits : List Nat → List Factor → Nat
  | [], _ => 0
  | k :: ks, fs => 2 * (cube (survivors k (bucket k fs))).length + visits ks (step k fs)

theorem estimate_exact (order : List Nat) (fs : List Factor) :
    (estimate order (fs.map Factor.keys)).remaining = (eliminate order fs).map Factor.keys ∧
    (estimate order (fs.map Factor.keys)).visits = visits order fs := by
  induction order generalizing fs with
  | nil => exact ⟨rfl,rfl⟩
  | cons k ks ih =>
    have inc : (fs.map Factor.keys).filter (·.contains k) = (bucket k fs).map Factor.keys := List.filter_map
    have exc : (fs.map Factor.keys).filter (fun s => !(s.contains k)) = (rest k fs).map Factor.keys := List.filter_map
    have shape : (step k fs).map Factor.keys = survivors k (bucket k fs) :: (rest k fs).map Factor.keys := rfl
    obtain ⟨he,hv⟩ := ih (step k fs)
    rw [shape] at he hv
    simp only [estimate,inc,exc,flattenKeys,visits,cube_size,eliminate]
    exact ⟨he,by rw [← hv]; simp [survivors,keysOf,Nat.pow_succ,Nat.mul_comm]⟩

def build? (cap : Nat) (boundary order : List Nat) (fs : List Factor) : Option Factor :=
  if boundary.Nodup && boundary.length ≤ cap &&
      order.all (fun k => !(boundary.contains k)) &&
      fs.all (fun f => f.keys.length ≤ cap) &&
      (estimate order (fs.map Factor.keys)).peakBits ≤ cap
  then sealBoundary boundary (eliminate order fs)
  else none

theorem built_query {cap : Nat} {boundary order : List Nat} {fs : List Factor} {m : Factor}
    (built : build? cap boundary order fs = some m)
    (localPlan : List Factor) (inside : ∀ f ∈ localPlan, ∀ k ∈ f.keys, k ∈ boundary) :
    Sat (m :: localPlan) ↔ Sat (fs ++ localPlan) := by
  unfold build? at built
  split at built
  next ok =>
    have avoid : ∀ k ∈ order, k ∉ boundary := by
      simp only [Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true,Bool.not_eq_true'] at ok
      intro k hk mem
      have absent := ok.1.1.2 k hk
      simp [mem] at absent
    rw [← reuse_exterior order fs localPlan (fun k hk f hf inc => avoid k hk (inside f hf k inc))]
    simp only [Sat,allOK,List.all_cons,List.all_append,Bool.and_eq_true]
    exact exists_congr (fun _ => and_congr_left (fun _ => seal_exact built))
  next => contradiction

/-- The factor split is checkable against the actual lowered exit, including
    the governance law. Semantic agreement also admits a certified reordering. -/
theorem routed_trace (c : Code) (e : Port) (d : Bool) (q : World) (law fs localPlan : List Factor)
    (partitionOK : ∀ w, allOK (fs ++ localPlan) w = allOK (law ++ lower q ((compile c e).atMode d)) w)
    (built : build? cap boundary order fs = some m)
    (inside : ∀ f ∈ localPlan, ∀ k ∈ f.keys, k ∈ boundary) :
    Sat (m :: localPlan) ↔ ∃ w xs, allOK law w = true ∧ Runs w c e xs ∧ dirty q xs = d := by
  rw [built_query built localPlan inside, ← trace_query [] law c e d q]
  exact exists_congr (fun w => by change allOK _ w = true ↔ allOK _ w = true; rw [partitionOK]; rfl)

def factorsFor (q : World) (parts : List Gate) := parts.flatMap (lower q)

theorem parts_exact (parts : List Gate) (q w : World) :
    allOK (factorsFor q parts) w = true ↔ ∀ g ∈ parts, g.eval q w = true := by
  induction parts with
  | nil => simp [allOK,factorsFor]
  | cons g gs ih =>
    change allOK (lower q g ++ factorsFor q gs) w = true ↔ _
    rw [show allOK (lower q g ++ factorsFor q gs) w =
        (allOK (lower q g) w && allOK (factorsFor q gs) w) from List.all_append]
    simp [lower_exact,ih]

/-- Reuse a sealed exterior across a coverage change using only row support
    of its fixed gates. Both sides still use the same governed world relation. -/
theorem carry_local_edit (parts : List Gate) (q q' : World) (law localPlan : List Factor)
    (stable : ∀ g ∈ parts, ∀ k, Input.row k ∈ g.support → q k = q' k)
    (built : build? cap boundary order (law ++ factorsFor q parts) = some m)
    (inside : ∀ f ∈ localPlan, ∀ k ∈ f.keys, k ∈ boundary) :
    Sat (m :: localPlan) ↔ Sat ((law ++ factorsFor q' parts) ++ localPlan) := by
  rw [built_query built localPlan inside]
  apply exists_congr
  intro w
  have hg (g : Gate) (inParts : g ∈ parts) : g.eval q w = g.eval q' w := by
    apply survives_delta
    intro i hi
    cases i with
    | row k => exact stable g inParts k hi
    | choice => rfl
  have h : allOK (factorsFor q parts) w = allOK (factorsFor q' parts) w := by
    apply Bool.eq_iff_iff.mpr
    rw [parts_exact,parts_exact]
    exact ⟨fun a g m => (hg g m).symm.trans (a g m),fun a g m => (hg g m).trans (a g m)⟩
  simp only [allOK,List.all_append] at h ⊢
  rw [h]

def chainScopes : List (List Nat) := (List.range 15).map (fun k => [k,k+1])
def peelOrder := List.range 6 ++ (List.range 7).map (fun i => 15-i)
example : (estimate peelOrder chainScopes).visits = 52 ∧
    (estimate peelOrder chainScopes).peakBits = 2 := by decide

/-- Prices for the worked trace, with all candidate masks ready to probe.
    Extra is the differential cost against the named control. -/
theorem warm_break_even (queries extra : Nat) :
    60 + queries + extra < 52 + 8 * queries ↔ extra + 8 < 7 * queries := by omega
theorem cold_tenfold (extra : Nat) :
    10 * (60 + 64 + extra) ≤ 64 * 61 ↔ extra ≤ 266 := by omega
theorem warm_ceiling (extra : Nat) :
    ¬ (10 * (60 + 64 + extra) ≤ 52 + 8 * 64) := by omega

/-- Query completeness characterizes the exact observable summary, independent
    of its representation. Singleton probes suffice in an authorized catalog. -/
def answers (m p : α → Prop) := ∃ v, m v ∧ p v

theorem distinguishable_iff (m n : α → Prop) :
    (∀ p, answers m p ↔ answers n p) ↔ ∀ v, m v ↔ n v := by
  constructor
  · intro h v
    simpa [answers] using h (fun t => t = v)
  · intro h p
    simp only [answers]
    exact exists_congr (fun v => and_congr_left (fun _ => h v))

theorem word_probe (m p : BitVec n) :
    (m &&& p) ≠ 0 ↔ ∃ i : Fin n, m[i.val] = true ∧ p[i.val] = true := by
  classical
  constructor
  · intro ne
    apply Classical.byContradiction
    intro absent
    apply ne
    apply BitVec.eq_of_getElem_eq
    intro i hi
    have no := fun a b => absent ⟨⟨i,hi⟩,a,b⟩
    cases h : m[i] <;> cases g : p[i] <;> simp_all
  · rintro ⟨i,hm,hp⟩ eq
    have h := congrArg (fun b : BitVec n => b[i.val]) eq
    simp [hm,hp] at h

theorem negative_delta (h : ¬ answers old p) :
    answers fresh p ↔ answers (fun v => fresh v ∧ ¬ old v) p := by
  constructor
  · rintro ⟨v,hv,hp⟩
    exact ⟨v,⟨hv,fun ho => h ⟨v,ho,hp⟩⟩,hp⟩
  · rintro ⟨v,⟨hv,_⟩,hp⟩
    exact ⟨v,hv,hp⟩

theorem surviving_witness (hp : p v) (freshHit : fresh v) : answers fresh p := ⟨v,freshHit,hp⟩

/-- Retained existential answers after the exterior table was evicted.
    All predicates belong to the identical port, mode, governed cut and
    boundary schema. α ranges over boundary valuations. -/
structure Evidence (α : Type) where
  positive : List (α → Prop)
  negative : List (α → Prop)

def Fits (b : Evidence α) (m : α → Prop) :=
  (∀ p ∈ b.positive, answers m p) ∧ (∀ p ∈ b.negative, ¬ answers m p)
def allowed (b : Evidence α) (x : α) := ∀ p ∈ b.negative, ¬ p x
def coherent (b : Evidence α) := ∀ p ∈ b.positive, answers (allowed b) p
def forces (b : Evidence α) (q : α → Prop) :=
  ∃ p ∈ b.positive, ∀ x, allowed b x → p x → q x

private theorem upper (h : Fits b m) (hx : m x) : allowed b x :=
  fun p hp obs => h.2 p hp ⟨x,hx,obs⟩

theorem book_possible (b : Evidence α) : coherent b ↔ ∃ m, Fits b m := by
  constructor
  · intro h
    exact ⟨allowed b,h,fun p hp ⟨_,permit,obs⟩ => permit p hp obs⟩
  · rintro ⟨m,h⟩ p hp
    obtain ⟨x,hx,obs⟩ := h.1 p hp
    exact ⟨x,upper h hx,obs⟩

private theorem lower_fits (miss : ¬ forces b q) : Fits b (fun x => allowed b x ∧ ¬ q x) := by
  classical
  constructor
  · intro p hp
    apply Classical.byContradiction
    intro none
    apply miss
    refine ⟨p,hp,fun x permit obs => ?_⟩
    exact Classical.byContradiction (fun hn => none ⟨x,⟨permit,hn⟩,obs⟩)
  · rintro p hp ⟨_,⟨permit,_⟩,obs⟩
    exact permit p hp obs

theorem sound_negative (includes : ∀ x, actual x → upperBound x) (miss : ¬ answers upperBound q) :
    ¬ answers actual q := fun ⟨x,hx,hq⟩ => miss ⟨x,includes x hx,hq⟩

theorem forced_yes (b : Evidence α) (q : α → Prop) :
    (∀ m, Fits b m → answers m q) ↔ forces b q := by
  constructor
  · intro yes
    apply Classical.byContradiction
    intro miss
    obtain ⟨_,⟨_,hn⟩,hit⟩ := yes _ (lower_fits miss)
    exact hn hit
  · rintro ⟨p,hp,entails⟩ m h
    obtain ⟨x,hx,obs⟩ := h.1 p hp
    exact ⟨x,hx,entails x (upper h hx) obs⟩

theorem forced_no (ok : coherent b) :
    (∀ m, Fits b m → ¬ answers m q) ↔ ¬ answers (allowed b) q := by
  constructor
  · intro no
    exact no _ ⟨ok,fun p hp ⟨_,permit,obs⟩ => permit p hp obs⟩
  · rintro no m h ⟨x,hx,obs⟩
    exact no ⟨x,upper h hx,obs⟩

theorem ambiguous_witnesses (ok : coherent b) (may : answers (allowed b) q)
    (miss : ¬ forces b q) : ∃ yes no, Fits b yes ∧ Fits b no ∧ answers yes q ∧ ¬ answers no q :=
  ⟨allowed b,fun x => allowed b x ∧ ¬q x,⟨ok,fun p hp ⟨_,perm,obs⟩ => perm p hp obs⟩,
    lower_fits miss,may,fun ⟨_,⟨_,hn⟩,hit⟩ => hn hit⟩

/-- The cold baseline fetches once for an entire cohort. Each undecided
    proposal invokes the normal resident probe after the shared fetch. -/
def bookBill (setup queries check undecided fetch probe : Nat) :=
  setup + queries * check + (if undecided = 0 then 0 else fetch + undecided * probe)

theorem mixed_break_even (h : undecided ≠ 0) :
    bookBill setup queries check undecided fetch probe < fetch + queries * probe ↔
    setup + queries * check + undecided * probe < queries * probe := by
  simp [bookBill,h, Nat.add_assoc, Nat.add_comm, Nat.add_left_comm] <;> omega

theorem no_reload_price (setup queries check fetch probe : Nat) :
    bookBill setup queries check 0 fetch probe < fetch + queries * probe ↔
    setup + queries * check < fetch + queries * probe := by simp [bookBill]

/-- Positive rows emitted by table have actual cube witnesses even if the
    caller supplies an arbitrary local factor with the same ordered schema. -/
theorem table_probe (ks : List Nat) (p : World → Bool) (localPlan : Factor) (same : localPlan.keys = ks)
    (locality : ∀ u v, agree ks u v → p u = p v) :
    (table ks p).rows.any localPlan.rows.contains = true ↔
    ∃ w, p w = true ∧ localPlan.eval w = true := by
  simp only [table,List.any_eq_true,List.mem_map,List.mem_filter]
  constructor
  · rintro ⟨row,⟨w,⟨_,hp⟩,eq⟩,hit⟩
    exact ⟨w,hp,by simpa [Factor.eval,same,eq] using hit⟩
  · rintro ⟨w,hp,hit⟩
    obtain ⟨v,hv,ha⟩ := cube_complete ks w
    exact ⟨ks.map w,⟨v,⟨hv,(locality v w ha).trans hp⟩,List.map_congr_left ha⟩,
      by simpa [Factor.eval,same] using hit⟩

/-- Instrument only the published dispatch cut. Keep the active and exhausted
    choices visible and existentially eliminate winner, shutdown and roster. -/
def waveBoundary (ongoing : Bool) (coverage : Nat) (exit : Port) (mode : Bool) : Option Factor :=
  let law := if ongoing then [table [0,1] (fun w => !(w 0 || w 1))] else []
  let q := fun k => coverage.testBit k
  (lowerWithin 5 q ((compile waveCut exit).atMode mode)).bind fun fs =>
    build? 5 [2,3] [0,1,4] (law ++ fs)

def printWaveAnswers : IO Unit := do
  for frame in List.range 2 do
    for coverage in List.range 4 do
      for (e,port) in [(Port.ret,0),(.stopped,1),(.handoff,2)] do
        for mode in List.range 2 do
          let some m := waveBoundary (frame == 1) coverage e (mode == 1)
            | throw (IO.userError "boundary failed qualification")
          for probe in List.range 16 do
            let localPlan := table [2,3] (fun w => probe.testBit ((w 2).toNat + 2*(w 3).toNat))
            if m.keys != localPlan.keys then throw (IO.userError "different boundary schema")
            let yes := m.rows.any localPlan.rows.contains
            IO.println s!"{frame} {coverage} {port} {mode} {probe} {yes.toNat}"

end Kontinuum.ContinuationChoiceElimination
