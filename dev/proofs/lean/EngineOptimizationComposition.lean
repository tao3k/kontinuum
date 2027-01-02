-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.EngineOptimizationComposition

/-- Cold-page units must be additive, exclusive to this wave, and the first
    window must be reclaimable before the second starts. An outstanding pin
    or asynchronous eviction has to be charged separately. -/
def peak (total left : Nat) := max left (total-left)

structure Cut where
  layer : Nat
  pages : Nat
  deriving DecidableEq, Repr

/-- Enumerate cumulative pages once. Caller supplies an independently checked
    legal-cut predicate (restart state, page layout and no split fused region). -/
def prefixes : Nat → Nat → List Nat → List Cut
  | _, _, [] => []
  | i, p, w :: ws => ⟨i+1,p+w⟩ :: prefixes (i+1) (p+w) ws

def cheaper (score : Cut → Nat) (a b : Cut) : Cut :=
  if score a ≤ score b then a else b

def optimum (score : Cut → Nat) : Cut → List Cut → Cut
  | seed, [] => seed
  | seed, c :: cs => optimum score (cheaper score seed c) cs

theorem optimum_attained (score : Cut → Nat) (seed : Cut) (cs : List Cut) :
    optimum score seed cs ∈ seed :: cs := by
  induction cs generalizing seed with
  | nil => simp [optimum]
  | cons c cs ih =>
    have h := ih (cheaper score seed c)
    simp only [optimum,List.mem_cons] at *
    rcases h with h | h
    · rw [h]; unfold cheaper; split <;> simp
    · exact Or.inr (Or.inr h)

theorem optimum_minimal (score : Cut → Nat) (seed : Cut) (cs : List Cut) (c : Cut)
    (member : c ∈ seed :: cs) :
    score (optimum score seed cs) ≤ score c := by
  induction cs generalizing seed with
  | nil => simp_all [optimum]
  | cons x xs ih =>
    -- Apply the induction hypothesis to the cheaper seed when c was one of the first two cuts.
    have seedBound : score (optimum score (cheaper score seed x) xs) ≤ score (cheaper score seed x) :=
      (optimum_min_seed score (cheaper score seed x) xs)
    rcases List.mem_cons.mp member with rfl | mem
    · exact Nat.le_trans seedBound (by unfold cheaper; split <;> omega)
    · rcases List.mem_cons.mp mem with rfl | tail
      · exact Nat.le_trans seedBound (by unfold cheaper; split <;> omega)
      · exact ih _ (List.mem_cons_of_mem _ tail)
where
  optimum_min_seed (score : Cut → Nat) (s : Cut) (xs : List Cut) :
      score (optimum score s xs) ≤ score s := by
    induction xs generalizing s with
    | nil => exact Nat.le_refl _
    | cons a as ih =>
      exact Nat.le_trans (ih (cheaper score s a)) (by unfold cheaper; split <;> omega)

def selectCut (weights : List Nat) (legal : Nat → Bool) (score : Cut → Nat) : Option Cut :=
  match (prefixes 0 0 weights).filter (fun c => c.layer < weights.length && legal c.layer) with
  | [] => none
  | c :: cs => some (optimum score c cs)

theorem prefix_at (ws : List Nat) (i p j : Nat) (hj : j < ws.length) :
    ⟨i+j+1,p+(ws.take (j+1)).sum⟩ ∈ prefixes i p ws := by
  induction ws generalizing i p j with
  | nil => simp at hj
  | cons w ws ih =>
    cases j with
    | zero => simp [prefixes]
    | succ j =>
      apply List.mem_cons_of_mem
      simpa [Nat.add_assoc,Nat.add_comm,Nat.add_left_comm] using
        ih (i+1) (p+w) j (by simpa using hj)

theorem select_minimum (ws : List Nat) (legal : Nat → Bool) (score : Cut → Nat) (j : Nat)
    (inside : j+1 < ws.length) (allowed : legal (j+1) = true) :
    ∃ c, selectCut ws legal score = some c ∧
      score c ≤ score ⟨j+1,(ws.take (j+1)).sum⟩ := by
  let cut : Cut := ⟨j+1,(ws.take (j+1)).sum⟩
  have mem : cut ∈ (prefixes 0 0 ws).filter (fun c => c.layer < ws.length && legal c.layer) := by
    apply List.mem_filter.mpr
    exact ⟨by simpa [cut] using prefix_at ws 0 0 j (by omega),by simp [cut,inside,allowed]⟩
  unfold selectCut
  split
  next he => simp [he] at mem
  next first rest he =>
    rw [he] at mem
    exact ⟨_, rfl, optimum_minimal _ _ _ cut mem⟩

/-- The winning score always belongs to an actual admissible cut. -/
theorem select_attained {ws : List Nat} {legal : Nat → Bool} {score : Cut → Nat} {c : Cut}
    (found : selectCut ws legal score = some c) :
    c ∈ prefixes 0 0 ws ∧ c.layer < ws.length ∧ legal c.layer = true := by
  unfold selectCut at found
  split at found
  next => contradiction
  next first rest eq =>
    cases found
    have h := optimum_attained score first rest
    rw [← eq] at h
    simpa using List.mem_filter.mp h

def weightedCut (weights : List Nat) (legal : Nat → Bool) :=
  let total := weights.sum
  selectCut weights legal (fun c => peak total c.pages)

theorem weighted_minimum (ws : List Nat) (legal : Nat → Bool) (j : Nat)
    (inside : j+1 < ws.length) (allowed : legal (j+1) = true) :
    ∃ c, weightedCut ws legal = some c ∧
      peak ws.sum c.pages ≤ peak ws.sum (ws.take (j+1)).sum :=
  select_minimum ws legal _ j inside allowed

/-- A certified cap on outstanding exclusive pages can depend on the cut.
    If every residual up to the cap is allowed, this cost is the attained
    worst case, including the case where the OS has reclaimed nothing. -/
def retainedPeak (total : Nat) (cap : Cut → Nat) (c : Cut) :=
  max c.pages (total-c.pages + min c.pages (cap c))

theorem worst_retained (total : Nat) (cap : Cut → Nat) (c : Cut) :
    (∀ r, r ≤ c.pages → r ≤ cap c → max c.pages (total-c.pages+r) ≤ retainedPeak total cap c) ∧
    (∃ r, r ≤ c.pages ∧ r ≤ cap c ∧ max c.pages (total-c.pages+r) = retainedPeak total cap c) := by
  unfold retainedPeak
  constructor
  · intro r h k; omega
  · exact ⟨min c.pages (cap c), Nat.min_le_left .., Nat.min_le_right .., rfl⟩

/-- Samples are (residual first-window pages, currently resident second-window
    pages) at every allocation or release relevant to this two-window bound. -/
def tracePeak (first : Nat) (samples : List (Nat × Nat)) :=
  samples.foldr (fun held high => max (held.1 + held.2) high) first

theorem trace_cap_sound (first second cap : Nat) (samples : List (Nat × Nat))
    (bounds : ∀ v ∈ samples, v.1 ≤ first ∧ v.1 ≤ cap ∧ v.2 ≤ second) :
    tracePeak first samples ≤ max first (second + min first cap) := by
  induction samples with
  | nil => exact Nat.le_max_left ..
  | cons v vs ih =>
    have head := bounds v (by simp)
    have tail := ih (fun w hw => bounds w (List.mem_cons_of_mem _ hw))
    change max (v.1+v.2) (tracePeak first vs) ≤ _
    omega

example : tracePeak 18 [(18,9),(0,10)] = 27 ∧ max 18 (10+0) = 18 := by decide

/-- A suspended CUDA slice may reuse X only while the physical allocation
    stays protected. Merely comparing logical generations cannot make a
    shared scratch pointer immutable during another command. -/
structure XKey where
  device : Nat
  allocation : Nat
  generation : Nat
  submission : Nat
  rowLayout : Nat
  deriving DecidableEq

def writeX (image : Nat → α) (write : Nat × α) (i : Nat) :=
  if i = write.1 then write.2 else image i

theorem isolated_image (image : Nat → α) (p : Nat) (writes : List (Nat × α))
    (isolated : ∀ w ∈ writes, w.1 ≠ p) :
    (writes.foldl writeX image) p = image p := by
  induction writes generalizing image with
  | nil => rfl
  | cons w ws ih =>
    have away := isolated w (List.mem_cons_self ..)
    rw [List.foldl_cons, ih _ (fun a ha => isolated a (List.mem_cons_of_mem _ ha))]
    simp [writeX,Ne.symm away]

/-- The provider resolves every view to addresses in one physical backing.
    Protect the entire half-open checkpoint range, including its interior.
    An ordered list models writes that completed before the consuming read. -/
theorem isolated_span (image : Nat → α) (base bytes : Nat) (writes : List (Nat × α))
    (outside : ∀ w ∈ writes, w.1 < base ∨ base + bytes ≤ w.1) :
    (fun i : Fin bytes => (writes.foldl writeX image) (base + i.val)) =
    (fun i : Fin bytes => image (base + i.val)) := by
  funext i
  apply isolated_image
  intro w hw
  have h := outside w hw
  have hi := i.isLt
  omega

-- Different view starts can still alias the last byte of a checkpoint.
example : (8 : Nat) ≠ 7 ∧
    ([((8 : Nat), 99)].foldl writeX (fun _ => 3)) (7 + 1) ≠ 3 := by decide

/-- The ordinary host save freezes the state at the cut; the resident
    alternative must reproduce that value at the consumer. Other required
    state, execution regime and the producer fence are common admission terms. -/
theorem resident_resume (original requested : XKey) (key : requested = original)
    (image : Nat → α) (writes : List (Nat × α)) (continueWith : α → β)
    (isolated : ∀ w ∈ writes, w.1 ≠ original.allocation) :
    continueWith ((writes.foldl writeX image) requested.allocation) =
      continueWith (image original.allocation) := by
  subst requested
  rw [isolated_image image original.allocation writes isolated]

example : ([((7 : Nat), 99)].foldl writeX (fun _ => 3)) 7 = 99 := by decide

theorem cuda_checkpoint_bytes (boundaries batch hidden : Nat) :
    boundaries * (batch * hidden * 4 + batch * hidden * 4) = boundaries * (batch * hidden) * 8 := by
  rw [← Nat.mul_add]
  simp [Nat.mul_assoc]

theorem robust_minimum (ws : List Nat) (legal : Nat → Bool) (cap : Cut → Nat) (j : Nat)
    (inside : j+1 < ws.length) (allowed : legal (j+1) = true) :
    ∃ c, selectCut ws legal (retainedPeak ws.sum cap) = some c ∧
      retainedPeak ws.sum cap c ≤ retainedPeak ws.sum cap ⟨j+1,(ws.take (j+1)).sum⟩ :=
  select_minimum ws legal _ j inside allowed

private def cold := [9,9,1,1,1,1,1,1,1,1,1,1]
example : weightedCut cold (fun _ => true) = some ⟨2,18⟩ ∧
    peak 28 22 = 22 ∧ peak 28 18 = 18 ∧ 18+10=28 := by decide
example : selectCut cold (fun _ => true)
    (retainedPeak cold.sum (fun c => if c.layer == 2 then 18 else 0)) = some ⟨1,9⟩ ∧
    retainedPeak cold.sum (fun _ => 0) ⟨1,9⟩ = 19 := by decide
example : weightedCut cold (fun i => i == 6) = some ⟨6,22⟩ ∧
    weightedCut cold (fun _ => false) = none := by decide

/-- Execute all logical effects in order. An absorbing failure and an external
    commit trace can both be included in σ. The join assumes the actual admitted
    slice restore preserves this state and the same operation stream. -/
theorem ordered_slices (step : σ → op → σ) (s : σ) (windows : List (List op)) :
    windows.foldl (fun acc xs => xs.foldl step acc) s = windows.flatten.foldl step s := by
  induction windows generalizing s with
  | nil => rfl
  | cons xs rest ih => simp [List.foldl_append,ih]

/-- Work IDs designate original occurrences (scope, command, layer, row,
    ordinal). Count only within one named unit. Baseline memo hits do not
    create an occurrence. Repeated values may designate separate occurrences. -/
def debit (units : α → Nat) (cut : α → Bool) : List α → Nat
  | [] => 0
  | x :: xs => (if cut x then units x else 0) + debit units cut xs

theorem joint_debit (units : α → Nat) (a b : α → Bool) (work : List α) :
    debit units a work + debit units b work =
      debit units (fun x => a x || b x) work + debit units (fun x => a x && b x) work := by
  induction work with
  | nil => rfl
  | cons x xs ih => cases ha : a x <;> cases hb : b x <;> simp [debit,ha,hb] at * <;> omega

theorem profitable (base saved maintenance : Nat) (h : saved ≤ base) :
    base-saved+maintenance < base ↔ maintenance < saved := by omega

/-- The same saved work count allows both outcomes if its per-unit time and
    qualification cost have no calibrated bounds. Even when an optimization
    is faster, an unaffected critical path can defeat a task-level 2x claim. -/
theorem time_not_identified (n : Nat) (positive : 0 < n) :
    (∃ price overhead : Nat, overhead < n*price) ∧
    (∃ price overhead : Nat, n*price < overhead) := by
  exact ⟨⟨1,0,by simpa⟩,⟨1,n+1,by simp⟩⟩

theorem overlap_peak (left right retained : Nat) (h : retained ≤ left) :
    max left right ≤ max left (right+retained) ∧ max left (right+retained) ≤ left+right := by omega

/-- Each pass can decide using the current full state, including model,
    cursor, RNG, output transaction and command generation. A declined pass
    delegates before publishing effects. A verified rewrite is local to
    exactly those states where that pass is admitted. -/
structure Pass (σ : Type) where
  baseline : σ → σ
  candidate : σ → Option σ
  qualified : ∀ s t, candidate s = some t → t = baseline s

def perform (p : Pass σ) (s : σ) := (p.candidate s).getD (p.baseline s)
theorem guarded_pipeline (ps : List (Pass σ)) (initial : σ) :
    ps.foldl (fun s p => perform p s) initial = ps.foldl (fun s p => p.baseline s) initial := by
  induction ps generalizing initial with
  | nil => rfl
  | cons p rest ih =>
    have step : perform p initial = p.baseline initial := by
      unfold perform
      cases h : p.candidate initial with
      | none => rfl
      | some t => exact p.qualified _ _ h
    simp only [List.foldl_cons,step,ih]

/-- Per-stage numerical error bounds compose with certified amplification
    factors. Units are exact scaled integers, with each conversion rounded
    conservatively by the producer of the bound. -/
def envelope (start : Nat) (stages : List (Nat × Nat)) :=
  stages.foldl (fun e a => a.1*e+a.2) start

theorem envelope_sound (err : σ → Nat) (run : σ → Nat × Nat → σ)
    (cert : ∀ s a, err (run s a) ≤ a.1 * err s + a.2)
    (s : σ) (initial : Nat) (bounded : err s ≤ initial) (stages : List (Nat × Nat)) :
    err (stages.foldl run s) ≤ envelope initial stages := by
  induction stages generalizing s initial with
  | nil => exact bounded
  | cons a rest ih =>
    exact ih _ _ (Nat.le_trans (cert s a) (Nat.add_le_add_right (Nat.mul_le_mul_left _ bounded) _))

example : envelope 0 [(1,1),(4,1)] = 5 := by decide

/-- Structural CST fields observed by the pinned reverse checker omit the
    operator in an otherwise identical kernel body. Exact integral values
    below are also exactly representable in binary32 for the witness. -/
inductive Body | addOne | subOne deriving DecidableEq
structure Kernel where
  target : Nat
  names : List String
  sram : Nat
  audit : Bool
  body : Body
  deriving DecidableEq

def signature (k : Kernel) := (k.target,k.names,k.sram,k.audit)
def eval (b : Body) (x : Int) := match b with | .addOne => x+1 | .subOne => x-1
def correct : Kernel := ⟨1,["out"],0,true,.addOne⟩
def altered := {correct with body := .subOne}
theorem projection_collision :
    signature correct = signature altered ∧ eval correct.body 3 ≠ eval altered.body 3 := by decide

/-- Slice-local last and model-final coincide only on the final slice.
    Suppressing a downstream state producer on every local last changes its
    trace. A future slice needs it even when the current slice emits no logits. -/
def tailTrace (useSliceEnd : Bool) (ends : List Bool) : List Bool :=
  ends.zipIdx |>.map fun (atEnd,i) => !(if useSliceEnd then atEnd else i+1==ends.length)
example : tailTrace true [true,true] = [false,false] ∧
    tailTrace false [true,true] = [true,false] := by decide

/-- A resource vector uses separate units. At each transition, peakPages
    counts the entire live set including inherited holds and in-flight work. -/
structure Cost where
  rows : Nat
  bytes : Nat
  host : Nat
  peakPages : Nat
  deriving DecidableEq, Repr

def Cost.join (a b : Cost) : Cost :=
  ⟨a.rows+b.rows,a.bytes+b.bytes,a.host+b.host,max a.peakPages b.peakPages⟩

def Cost.within (a b : Cost) : Bool :=
  a.rows ≤ b.rows && a.bytes ≤ b.bytes && a.host ≤ b.host && a.peakPages ≤ b.peakPages

/-- Additive work under one common tariff. Peak pages are an admission
    constraint. An overlapped critical path needs its own service model. -/
def Cost.bill (w : Cost) (row byte host : Nat) :=
  row*w.rows + byte*w.bytes + host*w.host

/-- A workload reduction holds independently of the three prices exactly
    when it holds on each axis. Unit tariffs identify the failing resource. -/
theorem tariff_ratio_iff (factor : Nat) (a b : Cost) :
    (∀ r d h, factor * a.bill r d h ≤ b.bill r d h) ↔
      factor*a.rows ≤ b.rows ∧ factor*a.bytes ≤ b.bytes ∧ factor*a.host ≤ b.host := by
  constructor
  · intro all
    exact ⟨by simpa [Cost.bill] using all 1 0 0,
           by simpa [Cost.bill] using all 0 1 0,
           by simpa [Cost.bill] using all 0 0 1⟩
  · rintro ⟨hr, hd, hh⟩ r d h
    simpa [Cost.bill, Nat.mul_add, Nat.mul_left_comm factor] using
      Nat.add_le_add (Nat.add_le_add (Nat.mul_le_mul_left r hr) (Nat.mul_le_mul_left d hd))
        (Nat.mul_le_mul_left h hh)

/-- Both runs pay the same serial critical path. The candidate includes
    maintenance and fallback in its remaining variable cost. -/
theorem tenfold_with_fixed_work (fixed candidate reference : Nat) :
    10*(fixed+candidate) ≤ fixed+reference ↔ 9*fixed+10*candidate ≤ reference := by omega

private theorem cost_refl (a : Cost) : a.within a = true := by simp [Cost.within]
private theorem cost_trans {a b c : Cost} (h : a.within b) (j : b.within c) : a.within c := by
  simp [Cost.within] at *; omega
private theorem extend_cost {a b : Cost} (h : a.within b) (v : Cost) :
    (a.join v).within (b.join v) := by
  simp [Cost.within,Cost.join] at *
  exact ⟨h.1,decide_eq_true (by omega)⟩

abbrev Path (σ : Type) := σ × Cost
def dominates [DecidableEq σ] (a b : Path σ) : Bool := a.1 == b.1 && a.2.within b.2
def covers [DecidableEq σ] (small big : List (Path σ)) : Prop :=
  ∀ b ∈ big, ∃ a ∈ small, dominates a b

private theorem dom_trans [DecidableEq σ] {a b c : Path σ}
    (ab : dominates a b) (bc : dominates b c) : dominates a c := by
  simp [dominates] at *; exact ⟨ab.1.trans bc.1,cost_trans ab.2 bc.2⟩

/-- Drop a candidate only if an actual retained state can replace it.
    The tail-first implementation also collapses exact ties. -/
def prune [DecidableEq σ] : List (Path σ) → List (Path σ)
  | [] => []
  | p :: ps =>
    let kept := prune ps
    if kept.any (fun q => dominates q p) then kept
    else p :: kept.filter (fun q => !(dominates p q))

theorem prune_exact [DecidableEq σ] (ps : List (Path σ)) :
    prune ps ⊆ ps ∧ covers (prune ps) ps := by
  induction ps with
  | nil => simp [prune,covers]
  | cons p ps ih =>
    have self (x : Path σ) : dominates x x := by simp [dominates,cost_refl]
    unfold prune
    dsimp only
    split
    next found =>
      obtain ⟨q,hq,qp⟩ := List.any_eq_true.mp found
      exact ⟨fun a ha => List.mem_cons_of_mem _ (ih.1 ha),fun b hb => by
        rcases List.mem_cons.mp hb with rfl | tail
        · exact ⟨q,hq,qp⟩
        · exact ih.2 b tail⟩
    next missing =>
      constructor
      · intro a ha
        rcases List.mem_cons.mp ha with rfl | tail
        · simp
        · exact List.mem_cons_of_mem _ (ih.1 (List.mem_filter.mp tail).1)
      · intro b hb
        rcases List.mem_cons.mp hb with rfl | tail
        · exact ⟨_,List.mem_cons_self ..,self _⟩
        · obtain ⟨q,hq,qb⟩ := ih.2 b tail
          by_cases kill : dominates p q = true
          · exact ⟨p,List.mem_cons_self ..,dom_trans kill qb⟩
          · exact ⟨q,List.mem_cons_of_mem _ (List.mem_filter.mpr ⟨hq,by simp [kill]⟩),qb⟩

def expand (nextStage : σ → List (Path σ)) (ps : List (Path σ)) :=
  ps.flatMap fun p => (nextStage p.1).map fun edge => (edge.1,p.2.join edge.2)

theorem expand_covers [DecidableEq σ] (nextStage : σ → List (Path σ)) {xs ys : List (Path σ)}
    (prior : covers xs ys) : covers (expand nextStage xs) (expand nextStage ys) := by
  intro y hy
  obtain ⟨p,hp,hm⟩ := List.mem_flatMap.mp hy
  obtain ⟨edge,he,rfl⟩ := List.mem_map.mp hm
  obtain ⟨q,hq,dom⟩ := prior p hp
  have d := Bool.and_eq_true_iff.mp dom
  have eq : q.1 = p.1 := beq_iff_eq.mp d.1
  exact ⟨(edge.1,q.2.join edge.2),List.mem_flatMap.mpr
    ⟨q,hq,List.mem_map.mpr ⟨edge,eq.symm ▸ he,rfl⟩⟩,by simp [dominates,extend_cost d.2]⟩

def search [DecidableEq σ] (compact : Bool) (initial : List (Path σ)) :
    List (σ → List (Path σ)) → List (Path σ)
  | [] => initial
  | nextStage :: stages =>
    let expanded := expand nextStage initial
    search compact (if compact then prune expanded else expanded) stages

theorem search_exact [DecidableEq σ] (stages : List (σ → List (Path σ))) (xs ys : List (Path σ))
    (sub : xs ⊆ ys) (cover : covers xs ys) :
    search true xs stages ⊆ search false ys stages ∧ covers (search true xs stages) (search false ys stages) := by
  induction stages generalizing xs ys with
  | nil => exact ⟨sub,cover⟩
  | cons f fs ih =>
    apply ih
    · intro a ha
      obtain ⟨p,hp,m⟩ := List.mem_flatMap.mp ((prune_exact _).1 ha)
      exact List.mem_flatMap.mpr ⟨p,sub hp,m⟩
    · intro b hb
      obtain ⟨q,hq,qb⟩ := expand_covers f cover b hb
      obtain ⟨p,hp,pq⟩ := (prune_exact _).2 q hq
      exact ⟨p,hp,dom_trans pq qb⟩

end Kontinuum.EngineOptimizationComposition
