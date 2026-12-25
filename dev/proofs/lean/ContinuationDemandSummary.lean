-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.ContinuationDemandSummary

inductive Port where
  | ret | stopped | handoff | parked (site : Nat)
  deriving DecidableEq, Repr

/-- Only a normal return or a named resume edge can enter a suffix. -/
inductive Join where
  | next | resumeAt (site : Nat)
  deriving Repr

def Join.port : Join → Port | .next => .ret | .resumeAt k => .parked k

abbrev Event := Option Nat  -- none is an effect outside the qualified row catalog
abbrev Trace := List Event
inductive Code where
  | emit (exit : Port) (events : Trace)
  | opaque
  | alt (a b : Code)
  | select (key : Nat) (yes no : Code)
  | attach (edge : Join) (body tail : Code)
  deriving Repr

/-- Independent operational reference. Unknown code may return, stop or suspend
    after any finite prefix. One valuation is threaded through both fragments. -/
def Runs (w : Nat → Bool) : Code → Port → Trace → Prop
  | .emit tag rows, e, xs => tag = e ∧ rows = xs
  | .opaque, _, _ => True
  | .alt a b, e, xs => Runs w a e xs ∨ Runs w b e xs
  | .select k a b, e, xs => if w k then Runs w a e xs else Runs w b e xs
  | .attach edge a b, e, xs =>
    (e ≠ edge.port ∧ Runs w a e xs) ∨
      ∃ p s, Runs w a edge.port p ∧ Runs w b e s ∧ p ++ s = xs

def outside (allows : Nat → Bool) : Event → Bool
  | none => true
  | some k => !(allows k)

def dirty (allows : Nat → Bool) (xs : Trace) := xs.any (outside allows)

-- A declarative circuit over an authorized row membership and immutable choice facts.
inductive Gate where
  | lit (v : Bool) | row (id : Nat) | choice (id : Nat)
  | neg (x : Gate) | conj (x y : Gate) | disj (x y : Gate)
  deriving Repr

def Gate.eval (row choice : Nat → Bool) : Gate → Bool
  | .lit v => v | .row k => row k | .choice k => choice k
  | .neg a => !(a.eval row choice)
  | .conj a b => a.eval row choice && b.eval row choice
  | .disj a b => a.eval row choice || b.eval row choice

def anyOutside : Trace → Gate
  | [] => .lit false
  | none :: _ => .lit true
  | some i :: xs => .disj (.neg (.row i)) (anyOutside xs)

private theorem anyOutside_ok (xs : Trace) : (anyOutside xs).eval q w = dirty q xs := by
  induction xs with
  | nil => rfl
  | cons x xs ih => cases x <;> simp [anyOutside,Gate.eval,dirty,outside] at ih ⊢ <;> simp_all

structure Bits where
  clean : Gate
  escaped : Gate

def Bits.atMode (b : Bits) (d : Bool) := if d then b.escaped else b.clean
def empty : Bits := ⟨.lit false,.lit false⟩
def opaqueBits : Bits := ⟨.lit true,.lit true⟩
def either (a b : Bits) : Bits := ⟨.disj a.clean b.clean,.disj a.escaped b.escaped⟩
def selectBits (k : Nat) (a b : Bits) : Bits :=
  let mux := fun x y => Gate.disj (.conj (.choice k) x) (.conj (.neg (.choice k)) y)
  ⟨mux a.clean b.clean,mux a.escaped b.escaped⟩
def sequenceBits (a b : Bits) : Bits :=
  ⟨.conj a.clean b.clean,
   .disj (.conj a.escaped (.disj b.clean b.escaped)) (.conj a.clean b.escaped)⟩

/-- Equations for a shared (instruction, exit) table. Materializing the unfolded
    Gate tree is also correct but can duplicate subexpressions. -/
def compile : Code → Port → Bits
  | .emit k xs, e => if k = e then ⟨.neg (anyOutside xs),anyOutside xs⟩ else empty
  | .opaque, _ => opaqueBits
  | .alt a b, e => either (compile a e) (compile b e)
  | .select k a b, e => selectBits k (compile a e) (compile b e)
  | .attach edge a b, e => either (if e = edge.port then empty else compile a e)
      (sequenceBits (compile a edge.port) (compile b e))

def Represents (b : Bits) (q w : Nat → Bool) (lang : Trace → Prop) :=
  ∀ d, (b.atMode d).eval q w = true ↔ ∃ xs, lang xs ∧ dirty q xs = d

private theorem vacuous : Represents empty q w (fun _ => False) := by
  intro d; cases d <;> simp [Bits.atMode,empty,Gate.eval]

private theorem union_ok (a : Represents x q w f) (b : Represents y q w g) :
    Represents (either x y) q w (fun xs => f xs ∨ g xs) := by
  intro d
  have eval : ((either x y).atMode d).eval q w =
      ((x.atMode d).eval q w || (y.atMode d).eval q w) := by cases d <;> rfl
  rw [eval,Bool.or_eq_true,a d,b d]
  constructor
  · rintro (⟨s,h,d⟩ | ⟨s,h,d⟩)
    · exact ⟨s,Or.inl h,d⟩
    · exact ⟨s,Or.inr h,d⟩
  · rintro ⟨s,(h|h),eq⟩
    · exact Or.inl ⟨s,h,eq⟩
    · exact Or.inr ⟨s,h,eq⟩

private theorem product_ok (a : Represents x q w f) (b : Represents y q w g) :
    Represents (sequenceBits x y) q w (fun xs => ∃ p s, f p ∧ g s ∧ p ++ s = xs) := by
  intro d
  have bits : ((sequenceBits x y).atMode d).eval q w = true ↔
      ∃ i j : Bool, (x.atMode i).eval q w = true ∧ (y.atMode j).eval q w = true ∧ (i || j) = d := by
    cases d <;> simp [sequenceBits,Bits.atMode,Gate.eval,Bool.exists_bool] <;> grind
  rw [bits]
  constructor
  · rintro ⟨i,j,h,t,rfl⟩
    obtain ⟨p,fp,ep⟩ := (a i).mp h
    obtain ⟨s,gs,es⟩ := (b j).mp t
    exact ⟨p++s,⟨p,s,fp,gs,rfl⟩,by simp only [dirty,List.any_append]; change (dirty q p || dirty q s) = _; rw [ep,es]⟩
  · rintro ⟨_,⟨p,s,fp,gs,rfl⟩,eq⟩
    exact ⟨_,_,(a _).mpr ⟨p,fp,rfl⟩,(b _).mpr ⟨s,gs,rfl⟩,by simpa [dirty] using eq⟩

theorem compiler_exact (c : Code) (e : Port) (q w : Nat → Bool) :
    Represents (compile c e) q w (Runs w c e) := by
  induction c generalizing e with
  | emit k rows =>
    intro d
    by_cases same : k = e
    · cases d <;> simp [compile,same,Bits.atMode,Gate.eval,Runs,anyOutside_ok]
    · cases d <;> simp [compile,same,empty,Bits.atMode,Gate.eval,Runs]
  | «opaque» =>
    intro d
    cases d with
    | false => exact ⟨fun _ => ⟨[],True.intro,rfl⟩,fun _ => rfl⟩
    | true => exact ⟨fun _ => ⟨[none],True.intro,rfl⟩,fun _ => rfl⟩
  | alt a b ia ib => exact union_ok (ia e) (ib e)
  | select k a b ia ib =>
    intro d
    cases h : w k <;> cases d <;>
      simp [compile,Runs,selectBits,Bits.atMode,Gate.eval,h] <;>
      first | exact ib e false | exact ib e true | exact ia e false | exact ia e true
  | attach edge body tail ih it =>
    apply union_ok _ (product_ok (ih edge.port) (it e))
    by_cases same : e = edge.port
    · simpa [same] using (vacuous (q := q) (w := w))
    · simpa [same] using ih e

/-- Any actual trace included by the published effect contract is protected,
    including tools with a more precise concrete behavior than opaque. -/
theorem guards_actual {actual : Trace → Prop} (included : ∀ xs, actual xs → Runs w c e xs)
    (absent : ((compile c e).atMode d).eval q w = false) :
    ∀ xs, actual xs → dirty q xs ≠ d := by
  intro xs hx eq
  have := (compiler_exact c e q w d).mpr ⟨xs,included xs hx,eq⟩
  simp_all

/-- A cheap portfolio is rejected if it cannot cover any admitted complete
    trace at the selected exits. Actual observations must refine the source
    projection. Each query includes the credited crossing and sunk jobs. -/
theorem residual_floor {Job : Type} (fee : Job → Nat) (covered : Job → Nat → Bool)
    (actual : Port → Trace → Prop) (included : ∀ e xs, actual e xs → Runs w c e xs)
    (screen : ∀ p, fee p < bid → ∀ e, ((compile c e).clean).eval (covered p) w = false)
    {p : Job} (observed : actual e xs) (fullyCovered : dirty (covered p) xs = false) : bid ≤ fee p := by
  apply Nat.le_of_not_gt
  intro cheap
  exact guards_actual (actual := actual e) (included e) (d := false)
    (screen p cheap e) xs observed fullyCovered

/-- Each gate is applied pointwise to a word of Profile lanes. Width, world
    and coverage can differ by lane. Exit structure is common to the group. -/
def Gate.word (rows choices : Nat → BitVec n) : Gate → BitVec n
  | .lit v => if v then BitVec.allOnes n else 0
  | .row k => rows k | .choice k => choices k
  | .neg a => ~~~(a.word rows choices)
  | .conj a b => a.word rows choices &&& b.word rows choices
  | .disj a b => a.word rows choices ||| b.word rows choices

theorem lane_exact (g : Gate) (rows choices : Nat → BitVec n) (i : Fin n) :
    (g.word rows choices)[i.val] =
    g.eval (fun k => (rows k)[i.val]) (fun k => (choices k)[i.val]) := by
  induction g with
  | lit v => cases v <;> simp [Gate.word,Gate.eval]
  | row | choice => rfl
  | neg a ih => simp [Gate.word,Gate.eval,ih]
  | conj a b ia ib => simp [Gate.word,Gate.eval,ia,ib]
  | disj a b ia ib => simp [Gate.word,Gate.eval,ia,ib]
inductive Input where
  | row (id : Nat) | choice (id : Nat)
  deriving DecidableEq

def Gate.support : Gate → List Input
  | .lit _ => [] | .row i => [.row i] | .choice i => [.choice i]
  | .neg a => a.support
  | .disj a b | .conj a b => a.support ++ b.support

def lookup (q w : Nat → Bool) : Input → Bool | .row i => q i | .choice i => w i

theorem survives_delta (g : Gate) (q w q' w' : Nat → Bool)
    (agree : ∀ i ∈ g.support, lookup q w i = lookup q' w' i) :
    g.eval q w = g.eval q' w' := by
  induction g with
  | lit => rfl
  | row k => exact agree (.row k) List.mem_cons_self
  | choice k => exact agree (.choice k) List.mem_cons_self
  | neg _ ih => simp [Gate.eval, ih agree]
  | conj _ _ ia ib | disj _ _ ia ib =>
    simp only [Gate.eval,ia (fun i h => agree i (List.mem_append_left _ h)),
      ib (fun i h => agree i (List.mem_append_right _ h))]

/-- Both observations and the exit must agree before reusing a fragment
    inside a caller. Fixing only the clean bit can hide a new escaping read. -/
def Alike (q w : Nat → Bool) (x y : Bits) :=
  x.clean.eval q w = y.clean.eval q w ∧ x.escaped.eval q w = y.escaped.eval q w

private theorem alike_refl (x : Bits) : Alike q w x x := ⟨rfl,rfl⟩
private theorem alike_alt (h : Alike q w a b) (i : Alike q w c d) :
    Alike q w (either a c) (either b d) := by
  simp [Alike,either,Gate.eval,h.1,h.2,i.1,i.2]
private theorem alike_seq (h : Alike q w a b) (i : Alike q w c d) :
    Alike q w (sequenceBits a c) (sequenceBits b d) := by
  simp [Alike,sequenceBits,Gate.eval,h.1,h.2,i.1,i.2]
private theorem alike_sel (h : Alike q w a b) (i : Alike q w c d) (k : Nat) :
    Alike q w (selectBits k a c) (selectBits k b d) := by
  simp [Alike,selectBits,Gate.eval,h.1,h.2,i.1,i.2]

/-- A fragment table is keyed by every control exit and shared choice.
    Substitution works on either side of a handler, for any admitted lane. -/
def EquivAt (q w : Nat → Bool) (a b : Code) := ∀ e, Alike q w (compile a e) (compile b e)
theorem linked_equiv (h : EquivAt q w a b) (t : EquivAt q w c d) (k : Join) :
    EquivAt q w (.attach k a c) (.attach k b d) := by
  intro e
  apply alike_alt _ (alike_seq (h k.port) (t e))
  by_cases eq : e = k.port
  · simp [eq,alike_refl]
  · simpa [eq] using h e
theorem alternatives_equiv (h : EquivAt q w a b) (t : EquivAt q w c d) :
    EquivAt q w (.alt a c) (.alt b d) ∧ ∀ k, EquivAt q w (.select k a c) (.select k b d) :=
  ⟨fun e => alike_alt (h e) (t e),fun k e => alike_sel (h e) (t e) k⟩

/-- Source-bound dispatch cut. 0 is entry to vm-race-verified!, 1 is
    its parallel verifier. The ordinary generation arm exits at its entry.
    Keys: winner, shutdown, any active, quota exhausted, prior suspended. -/
def verifier (nonempty : Bool) : Code :=
  .emit .ret (if nonempty then [some 0,some 1] else [some 0])
def waveCut : Code :=
  let stop := Code.emit .stopped []
  .select 0 stop (.select 1 stop
    (.select 2 (.select 3 (verifier true) (.emit .handoff []))
      (.select 4 (verifier true) (verifier false))))

/-- Truth table for the source projection checker. Each column describes one
    mode at one exit for a specified coverage mask and snapshot of branch facts. -/
def observation (bits mask : Nat) : String := Id.run do
  let w := fun i : Nat => bits.testBit i
  let q := fun i : Nat => mask.testBit i
  let fields := [Port.ret,.stopped,.handoff].flatMap fun e =>
    [false,true].map fun d => if ((compile waveCut e).atMode d).eval q w then "1" else "0"
  return String.join fields

/-- Specialized return-only block with independent alternatives and reachable
    tails. All alternatives are actual reads of one of two known rows. -/
def chain : List (Nat × Nat) → Code
  | [] => .emit .ret []
  | (a,b) :: xs => .attach .next (.alt (.emit .ret [some a]) (.emit .ret [some b])) (chain xs)

def pairChecks (q : Nat → Bool) (xs : List (Nat × Nat)) :=
  (xs.all (fun (a,b) => q a || q b), !(xs.all (fun (a,b) => q a && q b)))

theorem chain_factored (xs : List (Nat × Nat)) (q w : Nat → Bool) :
    ((compile (chain xs) .ret).clean.eval q w, (compile (chain xs) .ret).escaped.eval q w) =
    pairChecks q xs := by
  induction xs with
  | nil => rfl
  | cons ab xs ih =>
    obtain ⟨a,b⟩ := ab
    have ic := congrArg Prod.fst ih
    have ie := congrArg Prod.snd ih
    have reachable : (xs.all fun (a,b) => q a && q b) = true →
        (xs.all fun (a,b) => q a || q b) = true := by
      simp only [List.all_eq_true]
      intro all x mem
      have := all x mem
      cases h : q x.1 <;> cases h' : q x.2 <;> simp_all
    simp [chain,compile,either,sequenceBits,Join.port,empty,Gate.eval,anyOutside,
          pairChecks] at *
    grind

/-- Single-exit specialization. Keep a clean-path result and an all-paths
    clean result, then complement the latter once at the final output. -/
def pairCircuit (first : Nat × Nat) : List (Nat × Nat) → Gate × Gate
  | [] => (.disj (.row first.1) (.row first.2),.conj (.row first.1) (.row first.2))
  | x :: xs =>
    let tail := pairCircuit x xs
    (.conj (.disj (.row first.1) (.row first.2)) tail.1,
     .conj (.conj (.row first.1) (.row first.2)) tail.2)

theorem pairCircuit_exact (first : Nat × Nat) (xs : List (Nat × Nat)) (q w : Nat → Bool) :
    ((pairCircuit first xs).1.eval q w,(pairCircuit first xs).2.eval q w) =
    ((first :: xs).all (fun (a,b) => q a || q b),(first :: xs).all (fun (a,b) => q a && q b)) := by
  induction xs generalizing first with
  | nil => simp [pairCircuit,Gate.eval]
  | cons x xs ih =>
    obtain ⟨h1,h2⟩ := Prod.mk.inj (ih x)
    simp only [pairCircuit,Gate.eval,h1,h2,List.all_cons]

def Gate.ops : Gate → Nat
  | .lit _ | .row _ | .choice _ => 0
  | .neg a => 1 + a.ops
  | .conj a b | .disj a b => 1 + a.ops + b.ops

theorem pairCircuit_ops (first : Nat × Nat) (xs : List (Nat × Nat)) :
    (pairCircuit first xs).1.ops + (Gate.neg (pairCircuit first xs).2).ops = 3 + 4*xs.length := by
  induction xs generalizing first with
  | nil => rfl
  | cons x xs ih =>
    have h := ih x
    simp only [pairCircuit,Gate.ops,List.length_cons,Nat.mul_add] at h ⊢
    omega

/-- Fixed circuit comparison after grouping identical, already-cached columns.
    Counts are operations in the stipulated dense price model. -/
theorem cohort_pays (scalarUnit wordUnit lanes words overhead : Nat) :
    wordUnit * words + overhead < scalarUnit * lanes ↔
    overhead < scalarUnit * lanes - wordUnit * words := by omega
theorem example_bill (overhead : Nat) :
    31 + overhead < 64*31 ↔ overhead < 1953 := by omega
theorem example_tenfold (overhead : Nat) :
    10 * (31 + overhead) ≤ 64*31 ↔ overhead ≤ 167 := by omega

/-- A baseline with the same cached circuit and already packed columns pays
    the same gate bill. Extra preparation alone cannot yield a strict saving. -/
theorem equally_packed (gates extra : Nat) : ¬ (gates + extra < gates) := by omega

/-- Two sites use one tool choice. Swapping the arms at the second site
    preserves its marginal read set across all possible worlds. -/
def toolSite (swapped : Bool) : Code :=
  let left := Code.emit .ret [some 0]
  let right := Code.emit .ret [some 1]
  if swapped then .select 0 right left else .select 0 left right

def marginal (swapped : Bool) (row : Nat) : Prop :=
  ∃ w : Nat → Bool, Runs w (toolSite swapped) .ret [some row]

theorem marginal_swap : marginal true = marginal false := by
  funext r
  apply propext
  constructor <;> rintro ⟨w, h⟩ <;> refine ⟨fun _ => !(w 0), ?_⟩ <;>
    cases hw : w 0 <;> simpa [toolSite, Runs, hw] using h

def mayCoverBoth (swapped : Bool) : Prop :=
  ∃ w : Nat → Bool, (compile (.attach .next (toolSite false) (toolSite swapped)) .ret).clean.eval
    (fun r => decide (r = 0)) w = true

private theorem aligned_possible : mayCoverBoth false := ⟨fun _ => true, rfl⟩
private theorem crossed_impossible : ¬ mayCoverBoth true := by
  rintro ⟨w, h⟩
  cases hw : w 0 <;> simp [toolSite, compile, either, sequenceBits, selectBits, Join.port,
    anyOutside, Gate.eval, empty, hw] at h

abbrev PastView (H : Type) := H × (Nat → Prop) × (Nat → Prop)
def priorAndMarginals (history : H) (swapped : Bool) : PastView H :=
  (history, marginal false, marginal swapped)

/-- Even perfect access to identical past execution and both sites' marginal
    read sets cannot answer this future-coverage question for both contracts. -/
theorem future_information_needed (history : H) :
    ¬ ∃ answer : PastView H → Prop, ∀ swapped,
      answer (priorAndMarginals history swapped) ↔ mayCoverBoth swapped := by
  rintro ⟨answer, correct⟩
  have same : priorAndMarginals history true = priorAndMarginals history false := by
    simp only [priorAndMarginals,marginal_swap]
  have covered := (correct false).mpr aligned_possible
  exact crossed_impossible ((correct true).mp (same ▸ covered))
end Kontinuum.ContinuationDemandSummary

def main : IO Unit := do
  for i in List.range 32 do
    for q in List.range 4 do
      IO.println s!"{i} {q} {Kontinuum.ContinuationDemandSummary.observation i q}"
