-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SharedOrgDocumentOrder
import AgentTopologyRetention

namespace Kontinuum.ContinuationRetentionChoice

/-- Interned event IDs include the plan cut, owner and branch generation.
    Alternative clauses for one head are disjunctive, receipts within a
    clause are conjunctive. Inputs are positive, single-cut demand events. -/
structure Rule where
  head : Nat
  needs : List Nat
  deriving DecidableEq

def enabled (rules : List Rule) (done : List Nat) (event : Nat) :=
  rules.any fun r => r.head == event && r.needs.all done.contains

/-- Check a source-provided legal sequence while withholding one event.
    Receipt availability grows monotonically within this cut. -/
def replay (rules : List Rule) (avoid : Nat) (done : List Nat) : List Nat → Option (List Nat)
  | [] => some done
  | e::es => if e != avoid && !done.contains e && enabled rules done e
             then replay rules avoid (e::done) es else none

def closed (rules : List Rule) (avoid : Nat) (known : List Nat) :=
  rules.all fun r => r.head == avoid || !(r.needs.all known.contains) || known.contains r.head

def certify (rules : List Rule) (avoid : Nat) (initial witness : List Nat) : Option (List Nat) :=
  if avoid ∈ initial then none else
    match replay rules avoid initial witness with
    | none => none
    | some known => if closed rules avoid known then some known else none

private theorem grows (rules : List Rule) (avoid : Nat) (es start out : List Nat)
    (ok : replay rules avoid start es = some out) : start ⊆ out := by
  induction es generalizing start with
  | nil => simp [replay] at ok; subst out; exact fun _ h => h
  | cons e es ih =>
    simp only [replay] at ok
    split at ok
    · exact List.Subset.trans (List.subset_cons_self ..) (ih _ ok)
    · contradiction

private theorem stays (rules : List Rule) (avoid : Nat) (known es start out : List Nat)
    (fixed : closed rules avoid known = true) (included : start ⊆ known)
    (ok : replay rules avoid start es = some out) : out ⊆ known := by
  induction es generalizing start with
  | nil => simp [replay] at ok; subst out; exact included
  | cons e es ih =>
    simp only [replay] at ok
    split at ok
    next h =>
      simp only [Bool.and_eq_true, bne_iff_ne, enabled, List.any_eq_true,
        beq_iff_eq, List.all_eq_true, List.contains_iff_mem] at h
      obtain ⟨⟨ne,_⟩, r, hr, eq, deps⟩ := h
      have cover := List.all_eq_true.mp fixed r hr
      have allDeps : r.needs.all known.contains := List.all_eq_true.mpr (fun n hn =>
        List.contains_iff_mem.mpr (included (deps n hn)))
      have mem : e ∈ known := by simpa [eq, ne, allDeps] using cover
      exact ih _ (List.cons_subset.mpr ⟨mem,included⟩) ok
    next => contradiction

/-- Positive answers have an actual schedule witnessing them; negative
    answers exclude every permissible schedule, including unrelated wakes.
    An incomplete witness produces no negative certificate. -/
theorem without_exact (rules : List Rule) (avoid : Nat) (initial witness known : List Nat)
    (valid : certify rules avoid initial witness = some known) (x : Nat) :
    x ∈ known ↔ ∃ events out, replay rules avoid initial events = some out ∧ x ∈ out := by
  unfold certify at valid
  split at valid
  · contradiction
  · cases run : replay rules avoid initial witness with
    | none => simp [run] at valid
    | some output =>
      by_cases fixed : closed rules avoid output = true
      · simp [run,fixed] at valid
        subst known
        exact ⟨fun h => ⟨witness,output,run,h⟩,
          fun ⟨es,out,ok,h⟩ => stays rules avoid output es initial out fixed (grows rules avoid witness initial output run) ok h⟩
      · simp [run,fixed] at valid

theorem excludes_all_rivals (rules : List Rule) (avoid : Nat) (initial witness known rivals : List Nat)
    (valid : certify rules avoid initial witness = some known)
    (clear : ∀ x ∈ rivals, x ∉ known) (events out : List Nat)
    (run : replay rules avoid initial events = some out) : ∀ x ∈ rivals, x ∉ out := by
  intro x member reached
  exact clear x member ((without_exact rules avoid initial witness known valid x).2 ⟨events,out,run,reached⟩)

/- 0 A's KV read, 1 A commits, 2 actor receives the receipt, 3 B's KV read,
   4 independent tool reply, 5 optional independent timeout. -/
def ordered : List Rule := [⟨0,[]⟩,⟨1,[0]⟩,⟨2,[1]⟩,⟨3,[2,4]⟩,⟨4,[]⟩]
def fallback := ordered ++ [⟨5,[]⟩,⟨3,[5]⟩]

theorem ordered_first : (∃ es out, replay ordered 3 [] es = some out ∧ 0 ∈ out) ∧
    ¬ ∃ es out, replay ordered 0 [] es = some out ∧ 3 ∈ out := by
  constructor
  · exact ⟨[0],[0],by decide,by decide⟩
  · rw [← without_exact ordered 0 [] [4] [4] (by decide)]
    decide

#guard certify fallback 0 [] [4] == none
#guard replay fallback 0 [] [4,5,3] == some [3,5,4]
#guard replay fallback 3 [] [0] == some [0]

/-- Token-level extension of the document-order edit. Taking tag='H'
    recovers the earlier text fixture; another tag changes token 17. -/
private def common := List.replicate 16 'H'.toNat
private def stem (tag : Nat) := common ++ (tag :: (List.replicate 31 'H'.toNat ++
  "R004|R:".toList.map Char.toNat))
private def input (tag changedToken : Nat) := stem tag ++ (changedToken :: "END".toList.map Char.toNat)

theorem history_cuts (a b : Nat) (different : a ≠ b) :
    (input a 49).length = 59 ∧ GraphKvSlotEdit.lcp (input a 48) (input a 49) = 55 ∧
    GraphKvSlotEdit.lcp (input a 48) (input b 49) = 16 := by
  refine ⟨by simp [input,stem,common], ?_, ?_⟩
  · rw [input,input,SharedOrgDocumentOrder.lcp_after_anchor]
    simp [GraphKvSlotEdit.lcp,stem,common]
  · simp only [input,stem,List.append_assoc,List.cons_append]
    rw [SharedOrgDocumentOrder.lcp_after_anchor]
    simp [GraphKvSlotEdit.lcp,different,common]

/-- Two common pages guaranteed to both views. Five private pages compete.
    The last private page has seven useful rows; totals include one 59-token
    request, with exactly 55 common-to-donor tokens on its chosen lineage. -/
def cursorRows (privatePages : Nat) := 59 - min 55 (16 + 8 * privatePages)
def tokenRows (privateSlots : Nat) := 59 - min 55 (16 + privateSlots)

private def pagePath (peer : Nat) := [0,1] ++ (List.range 5).map (fun j => 2+5*peer+j)

theorem best_simultaneous_prefix :
    (∃ pool : List Nat, pool.length ≤ 7 ∧
      AgentTopologyRetention.protects pool [pagePath 0,pagePath 1] 4) ∧
    ¬ ∃ pool : List Nat, pool.length ≤ 7 ∧
      AgentTopologyRetention.protects pool [pagePath 0,pagePath 1] 5 :=
  AgentTopologyRetention.tight _ 4 7 (by decide) (by decide)

theorem page_minimax (a b : Nat) (budget : a+b ≤ 5) :
    27 ≤ max (cursorRows a) (cursorRows b) := by unfold cursorRows; omega
theorem slot_minimax (a b : Nat) (budget : a+b ≤ 40) :
    23 ≤ max (tokenRows a) (tokenRows b) := by unfold tokenRows; omega

#guard (cursorRows 3,cursorRows 2) == (19,27) && tokenRows 20 == 23
#guard (cursorRows 5,cursorRows 0) == (4,43) && (tokenRows 39,tokenRows 1) == (4,42)
#guard SharedOrgDocumentOrder.UpstreamLookup.lookup (.vllmUnitary 8) 59 55 55 true == some 48
#guard SharedOrgDocumentOrder.UpstreamLookup.lookup (.sglangRadix 1) 59 55 55 true == some 55

/-- A forecast with favorable weight p and alternative weight q. For p≥q,
    the first four pages on the favored lineage save eight rows apiece.
    Moving the fifth from its peer saves seven there and costs eight here. -/
def loss (p q a b : Nat) := p * cursorRows a + q * cursorRows b
def favor (p q : Nat) := if p=q then 3 else if 8*q < 7*p then 5 else 4

theorem optimal_forecast (p q a b : Nat) (more : q ≤ p) (budget : a+b ≤ 5) :
    loss p q (favor p q) (5 - favor p q) ≤ loss p q a b := by
  have fill : cursorRows (5-a) ≤ cursorRows b := by unfold cursorRows; omega
  apply Nat.le_trans _ (Nat.add_le_add_left (Nat.mul_le_mul_left q fill) (p*cursorRows a))
  have casesA : a=0 ∨ a=1 ∨ a=2 ∨ a=3 ∨ a=4 ∨ a=5 := by omega
  rcases casesA with h | h | h | h | h | h <;> subst a <;>
    by_cases equal : p=q <;> by_cases last : 8*q < 7*p <;>
    simp [favor,equal,last,loss,cursorRows] <;> omega

/-- Both branches resume once before replenishment. No cold prefill or
    restored/private cross-branch KV is silently added between reads. -/
theorem both_once (a b : Nat) (full : a+b = 5) :
    cursorRows a + cursorRows b = if a=0 ∨ b=0 then 47 else 46 := by
  unfold cursorRows; split <;> omega

/-- Give the competing cache the strongest granularity in this cut: forty
    independent private token slots after the common sixteen. Each candidate
    is a distinct causal suffix, regardless of its number of subscribers. -/
private theorem four_each (xs : List Nat) (h : ∀ x ∈ xs, 4 ≤ x) : 4*xs.length ≤ xs.sum := by
  induction xs with
  | nil => simp
  | cons x xs ih =>
    have head := h x (by simp)
    have tail := ih (fun t ht => h t (List.mem_cons_of_mem x ht))
    simp only [List.sum_cons, List.length_cons, Nat.mul_succ]; omega

theorem worst_tenfold_iff (d : Nat) :
    (∀ xs : List Nat, xs.length = d → xs.sum ≤ 40 → ∃ x ∈ xs, 40 ≤ tokenRows x) ↔ 11 ≤ d := by
  constructor
  · intro all
    apply Classical.byContradiction
    intro small
    have alloc : (List.replicate d 4).sum ≤ 40 := by simp; omega
    obtain ⟨x,hx,low⟩ := all (List.replicate d 4) (by simp) alloc
    have eq : x=4 := List.eq_of_mem_replicate hx
    simp [eq,tokenRows] at low
  · intro large xs size budget
    apply Classical.byContradiction
    intro no
    have each : ∀ x ∈ xs, 4 ≤ x := by
      intro x hx
      have notLow : ¬40 ≤ tokenRows x := fun low => no ⟨x,hx,low⟩
      unfold tokenRows at notLow; omega
    have cost := four_each xs each
    omega

private theorem aggregate (xs : List Nat) :
    43*xs.length ≤ (xs.map tokenRows).sum + xs.sum := by
  induction xs with
  | nil => simp
  | cons x xs ih =>
    have one : 43 ≤ tokenRows x + x := by unfold tokenRows; omega
    simp only [List.length_cons, List.map_cons, List.sum_cons, Nat.mul_succ]; omega

/-- Even a rival allowed to drop shared rows and reuse arbitrary holes can
    move its budget back to the shared root without increasing any family's
    row loss. Trim at most the missing common count from each private suffix. -/
private theorem trimmed_sum (xs : List Nat) (k : Nat) :
    (xs.map (fun x => x-k)).sum ≤ xs.sum-k := by
  induction xs with
  | nil => simp
  | cons x xs ih => simp only [List.map_cons,List.sum_cons]; omega

theorem normalize_budget (shared : Nat) (xs : List Nat) (rootBound : shared ≤ 16)
    (budget : shared + xs.sum ≤ 56) : (xs.map (fun x => x-(16-shared))).sum ≤ 40 := by
  have h := trimmed_sum xs (16-shared); omega

theorem normalize_rows (shared privateSlots : Nat) (rootBound : shared ≤ 16) :
    tokenRows (privateSlots-(16-shared)) ≤ 59-(shared + min 39 privateSlots) := by
  unfold tokenRows; omega

/-- The expected-cost bound uses an independently uniform next lineage.
    A feasible allocation attains the lower bound, even for odd d. -/
theorem uniform_optimum (d : Nat) (many : 2 ≤ d) :
    (∀ xs : List Nat, xs.length = d → xs.sum ≤ 40 → 43*d - 40 ≤ (xs.map tokenRows).sum) ∧
    (∃ xs : List Nat, xs.length = d ∧ xs.sum = 40 ∧ (xs.map tokenRows).sum = 43*d - 40) := by
  constructor
  · intro xs size budget
    have h := aggregate xs; omega
  · refine ⟨20::20::List.replicate (d-2) 0, ?_, ?_, ?_⟩
    · simp; omega
    · simp
    · simp [tokenRows]; omega

theorem uniform_tenfold_iff (d : Nat) (many : 2 ≤ d) :
    (∀ xs : List Nat, xs.length = d → xs.sum ≤ 40 → 40*d ≤ (xs.map tokenRows).sum) ↔ 14 ≤ d := by
  obtain ⟨bound, xs, size, full, exactCost⟩ := uniform_optimum d many
  constructor
  · intro all
    have h := all xs size (by omega); omega
  · intro large ys count budget
    have h := bound ys count budget; omega

/-- Remove producers of all frontier reads. A legal schedule that has not
    read any of them can still be replayed in the restricted rulebook. -/
def withhold (rules : List Rule) (frontier : List Nat) :=
  rules.filter (fun r => !frontier.contains r.head)

private theorem enabled_before_frontier (rules : List Rule) (frontier done : List Nat)
    (e : Nat) (outside : e ∉ frontier) :
    enabled (withhold rules frontier) done e = enabled rules done e := by
  apply Bool.eq_iff_iff.mpr
  simp only [enabled, List.any_eq_true, Bool.and_eq_true, beq_iff_eq, withhold,
    List.mem_filter, Bool.not_eq_true']
  constructor
  · rintro ⟨r, ⟨member, _⟩, rest⟩
    exact ⟨r, member, rest⟩
  · rintro ⟨r, member, eq, deps⟩
    exact ⟨r, ⟨member, by simpa [eq] using outside⟩, eq, deps⟩

private theorem replay_before_frontier (rs : List Rule) (f : List Nat) (marker : Nat)
    (es start : List Nat) (before : ∀ e ∈ es, e ∉ f) :
    replay (withhold rs f) marker start es = replay rs marker start es := by
  induction es generalizing start with
  | nil => rfl
  | cons e es ih =>
    simp only [replay, enabled_before_frontier rs f start e (before e (by simp))]
    split
    · exact ih _ (fun x hx => before x (List.mem_cons_of_mem e hx))
    · rfl

/-- All external candidate reads are impossible until at least one frontier
    read. The marker is an unused event ID in the original rulebook. As in
    without_exact, the owner must supply the complete active rulebook. -/
theorem frontier_blocks_others (rs : List Rule) (f outsiders : List Nat) (marker : Nat)
    (initial witness known : List Nat)
    (valid : certify (withhold rs f) marker initial witness = some known)
    (clear : ∀ x ∈ outsiders, x ∉ known)
    (es out : List Nat) (before : ∀ e ∈ es, e ∉ f)
    (legal : replay rs marker initial es = some out) : ∀ x ∈ outsiders, x ∉ out :=
  excludes_all_rivals (withhold rs f) marker initial witness known outsiders valid clear es out
    ((replay_before_frontier rs f marker es initial before).trans legal)

/-- Fourteen peers. Any outsider can read after either live member commits
    its release. A timeout on an outsider breaks the proposed frontier. -/
private def pairRules : List Rule :=
  [⟨0,[]⟩, ⟨1,[]⟩, ⟨14,[0]⟩, ⟨14,[1]⟩] ++
  (List.range 12).map (fun i => ⟨i+2,[14]⟩)

theorem pair_frontier (es out : List Nat) (before : ∀ e ∈ es, e ∉ [0,1])
    (legal : replay pairRules 15 [] es = some out) :
    ∀ x ∈ (List.range 12).map (·+2), x ∉ out :=
  frontier_blocks_others pairRules [0,1] _ 15 [] [] [] (by decide)
    (by simp) es out before legal

#guard replay pairRules 15 [] [0] == some [0] && replay pairRules 15 [] [1] == some [1]
#guard certify (withhold (pairRules ++ [⟨2,[]⟩]) [0,1]) 15 [] [] == none
#guard replay (pairRules ++ [⟨2,[]⟩]) 15 [] [2] == some [2]

/-- Two rulebooks produce the very same completed event history. Only the
    second permits B to precede A. The marker 6 is reserved in both. -/
theorem completed_order_cannot_certify :
    replay ordered 6 [] [4,0,1,2,3] = replay fallback 6 [] [4,0,1,2,3] ∧
    replay ordered 6 [] [4,0,1,2,3] = some [3,2,1,0,4] ∧
    (¬ ∃ es out, replay ordered 0 [] es = some out ∧ 3 ∈ out) ∧
    (∃ es out, replay fallback 0 [] es = some out ∧ 3 ∈ out) :=
  ⟨by decide, by decide, ordered_first.2, [5,3], [3,5], by decide, by decide⟩

/-- For any certified frontier of r >= 2 uniformly likely families, even
    token-grain allocation cannot beat the five whole pages of this witness
    in mean work. Other splits can tie it and improve worst-family service. -/
theorem frontier_mean_optimum (r : Nat) (two : 2 ≤ r) :
    ∃ pages : List Nat, pages.length = r ∧ pages.sum = 5 ∧
      (pages.map cursorRows).sum = 43*r-40 ∧
      ∀ slots : List Nat, slots.length = r → slots.sum ≤ 40 →
        (pages.map cursorRows).sum ≤ (slots.map tokenRows).sum := by
  let pages := 3 :: 2 :: List.replicate (r-2) 0
  have cost : (pages.map cursorRows).sum = 43*r-40 := by simp [pages,cursorRows]; omega
  refine ⟨pages, ?_, ?_, cost, ?_⟩
  · simp [pages]; omega
  · simp [pages]
  · rw [cost]; exact (uniform_optimum r two).1

/-- Expected totals use 14 equiprobable rotations of donor labels.
    Within the certified pair the two first reads have equal weight.
    This entire five-page placement is feasible on both paths. -/
theorem coverage_costs :
    14 * cursorRows 5 = 56 ∧
    7 * (cursorRows 3 + cursorRows 2) = 322 ∧
    5 * cursorRows 1 + 9 * cursorRows 0 = 562 ∧ 14 * cursorRows 0 = 602 ∧
    ∀ a b : Nat, a+b ≤ 5 → 46 ≤ cursorRows a + cursorRows b := by
  refine ⟨by decide, by decide, by decide, by decide, ?_⟩
  intro a b h; unfold cursorRows; omega

def weightedRows (single pair hedge missed : Nat) :=
  56*single + 322*pair + 562*hedge + 602*missed

/-- Compare sums of new target rows across cuts. An ordinary row paid by
    both arms has weight 14. Each cut has one next read. -/
theorem workload_tenfold (single pair hedge missed sharedRows : Nat) :
    let n := single + pair + hedge + missed
    10*(weightedRows single pair hedge missed + 14*sharedRows) ≤ 562*n + 14*sharedRows ↔
      1330*pair + 2530*hedge + 2730*missed + 63*sharedRows ≤ n := by
  dsimp [weightedRows]; omega

/-- Missing owner receipts can be completed in any of the four modeled
    ways. The endpoints are attained by assigning every missing cut to
    singleton success or adverse miss respectively. -/
theorem censored_bounds (s p h m u x y z w : Nat) (census : x+y+z+w=u) :
    weightedRows (s+u) p h m ≤ weightedRows (s+x) (p+y) (h+z) (m+w) ∧
    weightedRows (s+x) (p+y) (h+z) (m+w) ≤ weightedRows s p h (m+u) := by
  unfold weightedRows; omega

/-- Both endpoints have legal count completions. A complete cut census
    permits separate necessary and sufficient tests for possible vs certain
    tenfold total row reduction, even when receipts are missing. -/
theorem censored_tenfold (s p h m u c : Nat) :
    let n := s+p+h+m+u
    let passes := fun x y z w => 10*(weightedRows (s+x) (p+y) (h+z) (m+w) + 14*c) ≤ 562*n+14*c
    ((∃ x y z w, x+y+z+w=u ∧ passes x y z w) ↔ 1330*p+2530*h+2730*m+63*c ≤ n) ∧
    ((∀ x y z w, x+y+z+w=u → passes x y z w) ↔ 1330*p+2530*h+2730*(m+u)+63*c ≤ n) := by
  dsimp [weightedRows]
  constructor
  · constructor
    · rintro ⟨x,y,z,w,hu,hp⟩; omega
    · intro ok; exact ⟨u,0,0,0,by omega,by omega⟩
  · constructor
    · intro all; have worst := all 0 0 0 u (by omega); omega
    · intro ok x y z w hu; omega

#guard weightedRows (2530-1) 0 1 0 * 10 == 562*2530
#guard weightedRows (2529-1) 0 1 0 * 10 > 562*2529

end Kontinuum.ContinuationRetentionChoice
