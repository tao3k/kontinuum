import Std
import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

namespace Kontinuum.ContinuationSchedule

abbrev Store := Nat → Nat

/-- Addresses include the version, layout and offset. A tile declares every
read and writes one private cell. Its numerical update is an opaque function. -/
structure Access where
  reads : List Nat
  dest : Nat
  deriving Repr, DecidableEq

def disjoint (a b : Access) : Bool :=
  a.dest != b.dest && !(a.reads.contains b.dest) && !(b.reads.contains a.dest)

def write (s : Store) (addr value : Nat) : Store :=
  fun i => if i = addr then value else s i

def tile (a : Access) (eval : List Nat → Nat) (s : Store) : Store :=
  write s a.dest (eval (a.reads.map s))

private theorem read_other (xs : List Nat) (s : Store) (a v : Nat) (h : a ∉ xs) :
    xs.map (write s a v) = xs.map s := by
  apply List.map_congr_left
  intro x hx
  have ne : x ≠ a := fun eq => h (eq ▸ hx)
  simp [write, ne]

/-- Swapping two qualified tiles preserves the entire store before the next
capture/verify/commit, for every continuation observing it. -/
theorem swap_before_cut (a b : Access) (f g : List Nat → Nat)
    (s : Store) (k : Store → Out) (h : disjoint a b = true) :
    k (tile a f (tile b g s)) = k (tile b g (tile a f s)) := by
  simp [disjoint] at h
  obtain ⟨⟨ne,rb⟩,ra⟩ := h
  apply congrArg k
  funext i
  simp only [tile, read_other _ _ _ _ rb, read_other _ _ _ _ ra]
  by_cases ha : i = a.dest <;> by_cases hb : i = b.dest <;> simp_all [write]

/-- A rematerializable instruction reads one versioned dependency and changes
only private state. F can include the model image, RNG and parsing cursor. -/
structure Local (F : Type) where
  source : Nat
  update : F → Nat → F

def runPrefix (v : Store) : List (Local F) → F → F
  | [], x => x
  | op :: rest, x => runPrefix v rest (op.update x (v op.source))

theorem reconstruct (ops : List (Local F)) (v v' : Store) (x : F)
    (h : ∀ op ∈ ops, v op.source = v' op.source) :
    runPrefix v ops x = runPrefix v' ops x := by
  induction ops generalizing x with
  | nil => rfl
  | cons op rest ih =>
    simp only [runPrefix, h op (by simp)]
    exact ih _ (fun t ht => h t (List.mem_cons_of_mem _ ht))

/-- The world is shared and threaded through the ordered stream of resumes.
Each suffix receives the same saved frame. It may itself run a nested prompt. -/
def resumeAll (resume : I → W → W) (inputs : List I) (world : W) : W :=
  inputs.foldl (fun w i => resume i w) world

theorem multiShot (ops : List (Local F)) (v v' : Store) (x : F)
    (k : F → I → W → W) (inputs : List I) (world : W)
    (h : ∀ op ∈ ops, v op.source = v' op.source) :
    resumeAll (k (runPrefix v ops x)) inputs world =
    resumeAll (fun i w => k (runPrefix v' ops x) i w) inputs world := by
  rw [reconstruct ops v v' x h]

/-- An explicit residual program at a delimited cut. Validation can abort,
and publication checks the original offset in the shared commit log. -/
inductive Suffix (F E : Type)
  | emit (segment : F → List E)
  | localStep (op : F → F) (rest : Suffix F E)
  | verify (ok : F → Bool) (rest : Suffix F E)

def publishAt (offset : Nat) (draft journal : List E) : List E :=
  if journal.length = offset then journal ++ draft else journal

def interpret (offset : Nat) : Suffix F E → F → List E → List E
  | .emit segment, f, journal => publishAt offset (segment f) journal
  | .localStep op rest, f, journal => interpret offset rest (op f) journal
  | .verify ok rest, f, journal => if ok f then interpret offset rest f journal else journal

/-- Building closures and interpreting a saved program counter are two
different representations for this grammar. Both honor the same commit log. -/
def buildK (offset : Nat) : Suffix F E → (F → List E → List E)
  | .emit segment => fun f => publishAt offset (segment f)
  | .localStep op rest => (buildK offset rest) ∘ op
  | .verify ok rest =>
    let k := buildK offset rest
    fun f => if ok f then k f else id

theorem closure_frame_agree (off : Nat) (r : Suffix F E) (f : F) (journal : List E) :
    buildK off r f journal = interpret off r f journal := by
  induction r generalizing f with
  | emit => rfl
  | localStep _ _ ih => exact ih _
  | verify ok rest ih => cases test : ok f <;> simp [buildK, interpret, test, ih]

/-- Both physical choices implement the same sequence of resumed answers.
Branch inputs can vary, including facts read only after the cut. A replay
reconstructs the private frame from the immutable origin. -/
theorem lowering_refinement (ops : List (Local F)) (old now : Store) (anchor : F)
    (stable : ∀ op ∈ ops, old op.source = now op.source) (off : Nat)
    (select : I → Suffix F E) (install : F → I → F) (requests : List I) (log : List E) :
    resumeAll (fun i => buildK off (select i) (install (runPrefix old ops anchor) i)) requests log =
    resumeAll (fun i => interpret off (select i) (install (runPrefix now ops anchor) i)) requests log := by
  rw [reconstruct ops old now anchor stable]
  apply congrArg (fun resume => resumeAll resume requests log)
  funext i w
  exact closure_frame_agree ..

theorem publication_once (off : Nat) (draft log : List E)
    (atCut : log.length = off) (nonempty : draft ≠ []) :
    publishAt off draft (publishAt off draft log) = log ++ draft := by
  have positive : 0 < draft.length := List.length_pos_iff.mpr nonempty
  simp [publishAt, atCut]

/-- Rules may compose at a declared cut when each preserves the same set of
observables for all inputs, including validation and the ordered effect log. -/
def SoundAt (observe : P → I → O) (rewrite : P → P) : Prop :=
  ∀ p x, observe (rewrite p) x = observe p x

theorem composeRules (obs : P → I → O) {f g : P → P}
    (hf : SoundAt obs f) (hg : SoundAt obs g) : SoundAt obs (g ∘ f) :=
  fun p x => (hg (f p) x).trans (hf p x)

-- An external append inside the replayed prefix changes the visible trace.
example : (([7] : List Nat) ++ [7]) ≠ [7] := by decide
-- Reusing the old prefix after a change to a declared input changes the answer.
example : runPrefix (fun _ => 1) [Local.mk 0 Nat.add] 0 ≠
          runPrefix (fun _ => 2) [Local.mk 0 Nat.add] 0 := by decide

inductive Layout | replay | keep deriving Repr, DecidableEq
inductive Width | serial | paired deriving Repr, DecidableEq
inductive Ready | one | two (a b : Access) deriving Repr, DecidableEq
structure Window where
  ready : Ready
  orphanPages : Nat
  deriving Repr, DecidableEq

/-- Common forward cost includes initial verification. 'extra' is additional
work per replay over restoration. One service includes suffix validation and
staging. 'pairTax' includes contention and ordered publication overhead. -/
structure Profile where
  forward : Nat
  setup : Nat
  restore : Nat
  extra : Nat
  suffix : Nat
  pairTax : Layout → Nat
  basePages : Nat
  savedPages : Nat
  lanePages : Layout → Nat
  coldPeak : Layout → Nat
  budget : Nat

def entry (p : Profile) : Layout → Nat
  | .replay => p.forward
  | .keep => p.forward + p.setup

def service (p : Profile) : Layout → Nat
  | .replay => p.restore + p.extra + p.suffix
  | .keep => p.restore + p.suffix

def peak (p : Profile) (l : Layout) (w : Window) (width : Width) : Nat :=
  p.basePages + w.orphanPages + (if l = .keep then p.savedPages else 0) +
    (if width = .paired then 2 else 1) * p.lanePages l

def ticks (p : Profile) (l : Layout) (w : Window) (m : Width) : Nat :=
  match w.ready, m with
  | .two .., .serial => 2 * service p l
  | .two .., .paired => service p l + p.pairTax l
  | .one, _ => service p l

def admitted (p : Profile) (l : Layout) (w : Window) (m : Width) : Bool :=
  peak p l w m ≤ p.budget && match m, w.ready with
    | .serial, _ => true
    | .paired, .one => false
    | .paired, .two a b => disjoint a b

def offer (p : Profile) (l : Layout) (w : Window) (m : Width) : Option Nat :=
  if admitted p l w m then some (ticks p l w m) else none

def cheaper : Option Nat → Option Nat → Option Nat
  | none, b => b
  | a, none => a
  | some a, some b => some (min a b)

def plus : Option Nat → Option Nat → Option Nat
  | some a, some b => some (a + b)
  | _, _ => none

def bestWindows (p : Profile) (l : Layout) : List Window → Option Nat
  | [] => some 0
  | w :: ws => plus (cheaper (offer p l w .serial) (offer p l w .paired)) (bestWindows p l ws)

def coldPages (p : Profile) (l : Layout) : Nat :=
  max (p.coldPeak l) (p.basePages + if l = .keep then p.savedPages else 0)

def cold (p : Profile) (l : Layout) : Option Nat :=
  if coldPages p l ≤ p.budget then some (entry p l) else none

def layoutTime (p : Profile) (l : Layout) (ws : List Window) : Option Nat :=
  plus (cold p l) (bestWindows p l ws)

def joint (p : Profile) (ws : List Window) : Option Nat :=
  cheaper (layoutTime p .replay ws) (layoutTime p .keep ws)

/-- Specification quantifies over complete schedules, independently of the
dynamic program. A layout is chosen once. Width may change at each window. -/
inductive Runs (p : Profile) (l : Layout) : List Window → Nat → Prop
  | done : Runs p l [] 0
  | step (m : Width) (hw : admitted p l w m = true) (rest : Runs p l ws n) :
      Runs p l (w :: ws) (ticks p l w m + n)

def Fastest (feasible : Nat → Prop) : Option Nat → Prop
  | none => ∀ n, ¬ feasible n
  | some n => feasible n ∧ ∀ t, feasible t → n ≤ t

private theorem alternatives {A B : Nat → Prop} {x y : Option Nat}
    (hx : Fastest A x) (hy : Fastest B y) :
    Fastest (fun n => A n ∨ B n) (cheaper x y) := by
  cases x <;> cases y <;> simp only [Fastest, cheaper] at *
  · intro n h; rcases h with ha | hb
    · exact hx n ha
    · exact hy n hb
  · exact ⟨Or.inr hy.1, fun t h => h.elim (fun ha => (hx t ha).elim) (hy.2 t)⟩
  · exact ⟨Or.inl hx.1, fun t h => h.elim (hx.2 t) (fun hb => (hy t hb).elim)⟩
  · rename_i a b
    constructor
    · by_cases h : a ≤ b
      · rw [Nat.min_eq_left h]; exact Or.inl hx.1
      · rw [Nat.min_eq_right (by omega)]; exact Or.inr hy.1
    · intro t h
      exact h.elim (fun ha => Nat.le_trans (Nat.min_le_left ..) (hx.2 _ ha))
                   (fun hb => Nat.le_trans (Nat.min_le_right ..) (hy.2 _ hb))

private theorem consecutive {A B : Nat → Prop} {x y : Option Nat}
    (hx : Fastest A x) (hy : Fastest B y) :
    Fastest (fun t => ∃ a b, A a ∧ B b ∧ t = a+b) (plus x y) := by
  cases x <;> cases y <;> simp only [Fastest, plus] at *
  all_goals first
    | exact fun _ ⟨a, _, ha, _, _⟩ => hx a ha
    | exact fun _ ⟨_, b, _, hb, _⟩ => hy b hb
    | exact ⟨⟨_, _, hx.1, hy.1, rfl⟩,
          fun _ ⟨_, _, ha, hb, eq⟩ => eq ▸ Nat.add_le_add (hx.2 _ ha) (hy.2 _ hb)⟩

private theorem singleOffer (b : Bool) (v : Nat) :
    Fastest (fun n => b = true ∧ n = v) (if b then some v else none) := by
  cases b <;> simp [Fastest]

private theorem transfer {A B : Nat → Prop} {v : Option Nat} (h : Fastest A v)
    (same : ∀ t, B t ↔ A t) : Fastest B v := by
  have eq : B = A := funext fun t => propext (same t)
  exact eq ▸ h

theorem minWindows (p : Profile) (l : Layout) (ws : List Window) :
    Fastest (Runs p l ws) (bestWindows p l ws) := by
  induction ws with
  | nil =>
    exact ⟨Runs.done, fun t _ => Nat.zero_le t⟩
  | cons w ws ih =>
    have alt := alternatives (singleOffer (admitted p l w .serial) (ticks p l w .serial))
                             (singleOffer (admitted p l w .paired) (ticks p l w .paired))
    have both := consecutive alt ih
    apply transfer both
    intro t
    constructor
    · intro h
      cases h with
      | step m ok rest =>
        cases m
        · exact ⟨_, _, Or.inl ⟨ok, rfl⟩, rest, rfl⟩
        · exact ⟨_, _, Or.inr ⟨ok, rfl⟩, rest, rfl⟩
    · rintro ⟨_, _, opt, rest, eq⟩
      rcases opt with ⟨ok,rfl⟩ | ⟨ok,rfl⟩ <;> subst t
      · exact Runs.step .serial ok rest
      · exact Runs.step .paired ok rest

def Realizable (p : Profile) (ws : List Window) (t : Nat) : Prop :=
  ∃ l n, coldPages p l ≤ p.budget ∧ Runs p l ws n ∧ t = entry p l + n

theorem joint_optimum (p : Profile) (ws : List Window) :
    Fastest (Realizable p ws) (joint p ws) := by
  have forLayout (l : Layout) := consecutive
    (singleOffer (decide (coldPages p l ≤ p.budget)) (entry p l)) (minWindows p l ws)
  have result := alternatives (forLayout .replay) (forLayout .keep)
  simp only [decide_eq_true_eq] at result
  apply transfer result
  intro t
  constructor
  · rintro ⟨l,n,ok,r,eq⟩
    cases l
    · exact Or.inl ⟨_, n, ⟨ok,rfl⟩, r, eq⟩
    · exact Or.inr ⟨_, n, ⟨ok,rfl⟩, r, eq⟩
  · intro h
    rcases h with ⟨_, n, ⟨ok,rfl⟩, r, eq⟩ | ⟨_, n, ⟨ok,rfl⟩, r, eq⟩
    · exact ⟨.replay,n,ok,r,eq⟩
    · exact ⟨.keep,n,ok,r,eq⟩

/-- Fixed feasible widths on both layouts. Waves count serial service slots
(two for a serial pair). Pairs counts only successfully co-scheduled pairs. -/
theorem keep_wins_iff (p : Profile) (waves pairs : Nat) :
    entry p .keep + waves * service p .keep + pairs * p.pairTax .keep <
      entry p .replay + waves * service p .replay + pairs * p.pairTax .replay ↔
    p.setup + pairs * p.pairTax .keep < waves * p.extra + pairs * p.pairTax .replay := by
  unfold entry service
  simp only [Nat.mul_add]
  omega

/-- Count abstract service waves and pair joins directly from a schedule. -/
def countWaves (w : Window) (m : Width) : Nat :=
  match w.ready, m with | .two .., .serial => 2 | _, _ => 1

def countJoins (w : Window) (m : Width) : Nat :=
  match w.ready, m with | .two .., .paired => 1 | _, _ => 0

theorem schedule_accounting (p : Profile) (l : Layout) (xs : List (Window × Width)) :
    (xs.map (fun z => ticks p l z.1 z.2)).sum =
      (xs.map (fun z => countWaves z.1 z.2)).sum * service p l +
      (xs.map (fun z => countJoins z.1 z.2)).sum * p.pairTax l := by
  induction xs with
  | nil => simp
  | cons head rest ih =>
    obtain ⟨w,m⟩ := head
    have cost : ticks p l w m = countWaves w m * service p l + countJoins w m * p.pairTax l := by
      cases w with
      | mk arity pins =>
        cases arity <;> cases m <;> simp [ticks, countWaves, countJoins]
    simp only [List.map_cons, List.sum_cons, Nat.add_mul]
    rw [ih, cost]
    omega

def exampleProfile (budget : Nat) : Profile :=
  ⟨10, 9, 2, 4, 4, fun _ => 1, 1, 2, (fun | .replay => 4 | .keep => 1),
   fun _ => 5, budget⟩

def siblings (pins : Nat) : Window := ⟨.two ⟨[7],0⟩ ⟨[7],1⟩,pins⟩

def fixed (p : Profile) (l : Layout) (w : Window) (m : Width) :=
  plus (cold p l) (offer p l w m)

theorem coupled_example :
    let p := exampleProfile 6
    let w := siblings 0
    fixed p .replay w .serial = some 30 ∧ fixed p .replay w .paired = none ∧
    fixed p .keep w .serial = some 31 ∧ fixed p .keep w .paired = some 26 ∧
    joint p [w] = some 26 ∧ joint (exampleProfile 9) [w] = some 21 ∧
    joint p [] = some 10 ∧ joint (exampleProfile 4) [w] = none := by decide

theorem pinned_example :
    let p := exampleProfile 6
    let w := siblings 2
    joint p [w] = some 31 ∧ fixed p .keep w .paired = none ∧
    fixed p .keep (siblings 0) .paired = some 26 ∧
    ∀ d : Nat, d + 26 < 31 ↔ d < 5 := by
  refine ⟨by decide, by decide, by decide, ?_⟩
  omega

theorem no_universal_layout :
    ¬ ∃ l, ∀ ws, layoutTime (exampleProfile 6) l ws = joint (exampleProfile 6) ws := by
  rintro ⟨l,h⟩
  cases l with
  | replay => exact (by decide : layoutTime (exampleProfile 6) .replay [siblings 0] ≠ _) (h [siblings 0])
  | keep => exact (by decide : layoutTime (exampleProfile 6) .keep [] ≠ _) (h [])

theorem workload_crossover (clean branched : Nat) :
    clean * (layoutTime (exampleProfile 6) .keep []).get! +
      branched * (layoutTime (exampleProfile 6) .keep [siblings 0]).get! <
    clean * (layoutTime (exampleProfile 6) .replay []).get! +
      branched * (layoutTime (exampleProfile 6) .replay [siblings 0]).get! ↔
    9 * (clean + branched) < 13 * branched := by
  change clean * 19 + branched * 26 < clean * 10 + branched * 30 ↔ _
  omega

/-! ### Constructive Cost-Domination Refutation & Real Code Contract -/

def scheduleNonEmptyBranchPrecond (hasBranch : Bool) : Bool :=
  hasBranch

def scheduleAlwaysReplayCost (hasBranch : Bool) : Nat :=
  if hasBranch then (layoutTime (exampleProfile 6) .replay [siblings 0]).getD 99 else 10

def scheduleJointOptimalCost (hasBranch : Bool) : Nat :=
  if hasBranch then (joint (exampleProfile 6) [siblings 0]).getD 99 else 10

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    a naive fixed `always-replay` policy fails to dominate the joint
    `(layout, dispatch-width)` optimum (`30 > 26` on `[siblings 0]`), matching
    `kernel/tile-schedule/funcs.ss` and `kernel/tile-schedule/online-solver.ss`. -/
theorem online_continuation_schedule_naive_fixed_layout_cost_refuted :
    ¬ (∀ b, scheduleNonEmptyBranchPrecond b = true →
        scheduleAlwaysReplayCost b ≤ scheduleJointOptimalCost b) :=
  LeanPoo.Verification.refuteCostDomination_disproves
    [true]
    scheduleNonEmptyBranchPrecond
    scheduleAlwaysReplayCost
    scheduleJointOptimalCost
    true
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract onlineContinuationScheduleContract
  entry:          onlineContinuationScheduleEntry
  require_probes: [conformanceProbe "online-continuation-schedule:quint-loader-check",
                   goalAttackProbe "online-continuation-schedule:goal:online-continuation-schedule-fairness-corner",
                   goalAttackProbe "online-continuation-schedule:goal:online-continuation-schedule-master-safety",
                   theoreticalBoundRefuteProbe "online-continuation-schedule:attack:online-continuation-schedule-naive-fixed-layout-cost-domination"]
  proves:         [online_continuation_schedule_naive_fixed_layout_cost_refuted,
                   coupled_example,
                   no_universal_layout]

end RealCodeBinding

end Kontinuum.ContinuationSchedule
