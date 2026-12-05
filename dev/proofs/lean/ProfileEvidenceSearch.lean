-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.ProfileEvidenceSearch

/-- Each world supplies a joint service outcome for the sealed candidate menu.
    Allowed winners may overlap across worlds, including exact ties. -/
structure Game (W P : Type) where
  candidates : List Nat
  tests : List P
  wins : W → Nat → Bool
  readout : W → P → Nat
  price : P → Nat

inductive Policy (P : Type) where
  | stop (candidate : Nat)
  | ask (p : P) (next : Nat → Policy P)

def serves (g : Game W P) : Policy P → W → Nat → Prop
  | .stop a, w, _ => a ∈ g.candidates ∧ g.wins w a = true
  | .ask p k, w, b => p ∈ g.tests ∧ g.price p ≤ b ∧ serves g (k (g.readout w p)) w (b-g.price p)

def covers (g : Game W P) (t : Policy P) (ws : List W) (b : Nat) :=
  ∀ w ∈ ws, serves g t w b

def cell (g : Game W P) (ws : List W) (p : P) (r : Nat) :=
  ws.filter fun w => g.readout w p == r

private theorem mem_cell (g : Game W P) (ws : List W) (p : P) (r : Nat) (w : W) :
    w ∈ cell g ws p r ↔ w ∈ ws ∧ g.readout w p = r := by simp [cell]

def terminal (g : Game W P) (ws : List W) : Bool :=
  ws.isEmpty || g.candidates.any (fun a => ws.all (fun w => g.wins w a))

private theorem terminal_spec (g : Game W P) (ws : List W) (b : Nat) :
    terminal g ws = true ↔ ∃ a, covers g (.stop a) ws b := by
  cases ws with
  | nil => simp [terminal, covers]
  | cons w ws =>
    simp only [terminal, List.isEmpty_cons, Bool.false_or, List.any_eq_true, List.all_eq_true]
    constructor
    · intro ⟨a, ha, hall⟩
      exact ⟨a, fun x hx => ⟨ha, hall x hx⟩⟩
    · intro ⟨a, hall⟩
      exact ⟨a, (hall w List.mem_cons_self).1, fun x hx => (hall x hx).2⟩

/-- Fixed-cost, non-invasive probes on an immutable comparison. Use one
    representative per distinct readout when evaluating the recurrence. -/
def can (g : Game W P) : Nat → List W → Nat → Bool
  | 0, ws, _ => terminal g ws
  | fuel+1, ws, b => terminal g ws || g.tests.any fun p =>
      decide (g.price p ≤ b) && ws.all fun w =>
        can g fuel (cell g ws p (g.readout w p)) (b-g.price p)

private theorem can_sound (g : Game W P) (n : Nat) (ws : List W) (b : Nat)
    (ok : can g n ws b = true) : ∃ t, covers g t ws b := by
  classical
  induction n generalizing ws b with
  | zero =>
    obtain ⟨a, h⟩ := (terminal_spec g ws b).mp ok
    exact ⟨.stop a,h⟩
  | succ n ih =>
    simp only [can, Bool.or_eq_true, List.any_eq_true, Bool.and_eq_true, decide_eq_true_eq,
      List.all_eq_true] at ok
    rcases ok with leaf | ⟨p, hp, hb, branches⟩
    · obtain ⟨a,h⟩ := (terminal_spec g ws b).mp leaf
      exact ⟨.stop a,h⟩
    · have sub (r : Nat) : ∃ t, covers g t (cell g ws p r) (b-g.price p) := by
        by_cases existsRow : ∃ w ∈ ws, g.readout w p = r
        · obtain ⟨w, hw, rfl⟩ := existsRow
          exact ih _ _ (branches w hw)
        · exact ⟨.stop 0, fun w hw => False.elim (existsRow ⟨w, (mem_cell ..).mp hw⟩)⟩
      refine ⟨.ask p (fun r => (sub r).choose), fun w hw => ⟨hp, hb, ?_⟩⟩
      exact (sub _).choose_spec w ((mem_cell ..).mpr ⟨hw,rfl⟩)

private theorem can_complete (g : Game W P) (positive : ∀ p ∈ g.tests, 0 < g.price p)
    (fuel : Nat) (ws : List W) (b : Nat) (t : Policy P) (fits : b ≤ fuel)
    (ok : covers g t ws b) : can g fuel ws b = true := by
  cases ws with
  | nil => cases fuel <;> simp [can, terminal]
  | cons w rest =>
    generalize he : w :: rest = ws at *
    have member : w ∈ ws := he ▸ List.mem_cons_self
    clear he rest
    induction fuel generalizing ws b t w with
    | zero =>
      cases t with
      | stop a => exact (terminal_spec g ws b).mpr ⟨a,ok⟩
      | ask p k =>
        obtain ⟨hp, bound, _⟩ := ok w member
        have := positive p hp
        omega
    | succ n ih =>
      simp only [can, Bool.or_eq_true, List.any_eq_true, Bool.and_eq_true, decide_eq_true_eq,
        List.all_eq_true]
      cases t with
      | stop a => exact Or.inl ((terminal_spec g ws b).mpr ⟨a,ok⟩)
      | ask p k =>
        obtain ⟨allowed, bound, _⟩ := ok w member
        have := positive p allowed
        refine Or.inr ⟨p,allowed,bound,fun v hv => ?_⟩
        apply ih (w := v) (t := k (g.readout v p))
        · omega
        · intro u hu
          obtain ⟨hs, eq⟩ := (mem_cell ..).mp hu
          simpa [← eq] using (ok u hs).2.2
        · exact (mem_cell ..).mpr ⟨hv,rfl⟩

/-- Testing successive budgets yields the least attainable worst-case price;
    no policy may rely on deciding which world is true in advance. -/
theorem budget_exact (g : Game W P) (positive : ∀ p ∈ g.tests, 0 < g.price p)
    (ws : List W) (b : Nat) :
    can g b ws b = true ↔ ∃ t, covers g t ws b := by
  exact ⟨can_sound g b ws b, fun ⟨t,h⟩ => can_complete g positive b ws b t (Nat.le_refl b) h⟩

/-- What this policy actually paid for in one world. -/
def walk (readout : W → P → Nat) (w : W) : Policy P → List P × Nat
  | .stop a => ([],a)
  | .ask p k =>
    let (ps,a) := walk readout w (k (readout w p))
    (p :: ps,a)

theorem same_transcript (obs : W → P → Nat) (w v : W) (t : Policy P)
    (h : ∀ p ∈ (walk obs w t).1, obs w p = obs v p) :
    walk obs w t = walk obs v t := by
  induction t with
  | stop => rfl
  | ask p k ih =>
    have root := h p List.mem_cons_self
    simp only [walk, ← root]
    rw [ih (obs w p) (fun q hq => h q (List.mem_cons_of_mem p hq))]

private theorem served_trace (g : Game W P) (w : W) (t : Policy P) (b : Nat)
    (h : serves g t w b) : (walk g.readout w t).1 ⊆ g.tests ∧
    (walk g.readout w t).2 ∈ g.candidates ∧ g.wins w (walk g.readout w t).2 = true := by
  induction t generalizing b with
  | stop => exact ⟨by simp [walk],h⟩
  | ask p k ih =>
    obtain ⟨hp,_,tail⟩ := h
    obtain ⟨sub,ha,win⟩ := ih (g.readout w p) _ tail
    exact ⟨List.forall_mem_cons.mpr ⟨hp,sub⟩,ha,win⟩

/-- Even unlimited budget cannot separate worlds with identical authorised
    observations and no common safe optimum. This also covers overlapping ties. -/
theorem indistinguishable_class (g : Game W P) (ws : List W) (w : W) (hw : w ∈ ws)
    (same : ∀ v ∈ ws, ∀ p ∈ g.tests, g.readout w p = g.readout v p)
    (noWinner : ¬ ∃ a ∈ g.candidates, ∀ v ∈ ws, g.wins v a = true) (b : Nat) :
    ¬ ∃ t, covers g t ws b := by
  intro ⟨t,valid⟩
  obtain ⟨sub,ha,_⟩ := served_trace g w t b (valid w hw)
  apply noWinner
  refine ⟨_,ha,fun v hv => ?_⟩
  have eq := same_transcript g.readout w v t (fun p hp => same v hv p (sub hp))
  rw [eq]
  exact (served_trace g v t b (valid v hv)).2.2

inductive Probe (n : Nat) where
  | route
  | service (i : Fin n)
  deriving DecidableEq

structure Regime (n : Nat) where
  address : Fin n
  passed : Fin n → Bool

def observe (w : Regime n) : Probe n → Nat
  | .route => w.address.val
  | .service i => if w.passed i then 1 else 0

/-- Only the selected region has a contender with strictly positive net
    utility. Its qualified service result resolves the protected-stream gate. -/
def winner (w : Regime n) := if w.passed w.address then w.address.val+1 else 0

def routed : Policy (Probe n) :=
  .ask .route fun r => if h : r < n then
    .ask (.service ⟨r,h⟩) fun bit => .stop (if bit = 1 then r+1 else 0)
    else .stop 0

theorem routed_trace (w : Regime n) :
    walk observe w routed = ([.route, .service w.address],winner w) := by
  cases h : w.passed w.address <;> simp [routed, walk, observe, winner, w.address.isLt, h]

/-- A sufficient certificate from service bounds for deleting all other
    candidates in the selected cell. Net values already include the declared
    fee. Exact ties with the incumbent can be resolved in its favour. -/
theorem certified_pair (safe : Nat → Prop) (net : Nat → Int) (i : Nat) (bit : Bool)
    (baseSafe : safe 0) (baseValue : net 0 = 0)
    (offRoute : ∀ a, a ≠ 0 → a ≠ i → safe a → net a ≤ 0)
    (onPass : bit = true → safe i ∧ 0 < net i)
    (onFail : bit = false → safe i → net i ≤ 0) :
    let chosen := if bit then i else 0
    safe chosen ∧ ∀ a, safe a → net a ≤ net chosen := by
  cases bit with
  | false =>
    refine ⟨baseSafe, fun a ha => ?_⟩
    change net a ≤ net 0
    by_cases hz : a = 0
    · simp [hz]
    by_cases hi : a = i
    · subst a
      rw [baseValue]
      exact onFail rfl ha
    · rw [baseValue]
      exact offRoute a hz hi ha
  | true =>
    obtain ⟨hs,hp⟩ := onPass rfl
    refine ⟨hs, fun a ha => ?_⟩
    change net a ≤ net i
    by_cases hz : a = 0
    · simp [hz,baseValue,Int.le_of_lt hp]
    by_cases hi : a = i
    · simp [hi]
    · exact Int.le_trans (offRoute a hz hi ha) (Int.le_of_lt hp)

def hot (i : Fin n) : Regime n := ⟨i,fun _ => true⟩

private theorem must_read (obs : W → P → Nat) (target : W → Nat) (t : Policy P)
    (correct : ∀ u, (walk obs u t).2 = target u) (w v : W) (p : P)
    (different : target w ≠ target v)
    (others : ∀ q, q ≠ p → obs w q = obs v q) : p ∈ (walk obs w t).1 := by
  apply Classical.byContradiction
  intro absent
  have eq := same_transcript obs w v t (fun q hq =>
    others q (fun eq => absent (eq ▸ hq)))
  exact different (by rw [← correct w, ← correct v, eq])

theorem necessary_reads (t : Policy (Probe n)) (correct : ∀ w, (walk observe w t).2 = winner w)
    (i j : Fin n) (diff : i ≠ j) :
    Probe.route ∈ (walk observe (hot i) t).1 ∧
    Probe.service i ∈ (walk observe (hot i) t).1 := by
  constructor
  · apply must_read observe winner t correct (hot i) (hot j)
    · simp [winner, hot, show i.val ≠ j.val from fun e => diff (Fin.ext e)]
    · intro q h
      cases q <;> simp_all [hot,observe]
  · let flipped : Regime n := ⟨i,fun k => decide (k ≠ i)⟩
    apply must_read observe winner t correct (hot i) flipped
    · simp [hot, flipped, winner]
    · intro q h
      cases q with
      | route => rfl
      | service k =>
        have ki : k ≠ i := fun e => h (e ▸ rfl)
        simp [observe, hot, flipped, ki]

def charge (price : P → Nat) (qs : List P) := (qs.map price).sum

private theorem charge_subset (price : P → Nat) (needed paid : List P)
    (unique : needed.Nodup) (covered : needed ⊆ paid) :
    charge price needed ≤ charge price paid := by
  induction needed generalizing paid with
  | nil => simp [charge]
  | cons q qs ih =>
    obtain ⟨before,after,rfl⟩ := List.mem_iff_append.mp (covered List.mem_cons_self)
    have sub : qs ⊆ before ++ after := by
      intro k hk
      have seen := covered (List.mem_cons_of_mem q hk)
      have ne : k ≠ q := fun e => (List.nodup_cons.mp unique).1 (e ▸ hk)
      simpa [List.mem_append, ne] using seen
    have tail := ih _ (List.nodup_cons.mp unique).2 sub
    simp [charge] at tail ⊢
    omega

theorem adaptive_lower (t : Policy (Probe n)) (correct : ∀ w, (walk observe w t).2 = winner w)
    (price : Probe n → Nat) (i j : Fin n) (diff : i ≠ j) :
    price .route + price (.service i) ≤ charge price (walk observe (hot i) t).1 := by
  obtain ⟨hr,hs⟩ := necessary_reads t correct i j diff
  have sub : [Probe.route, Probe.service i] ⊆ (walk observe (hot i) t).1 := by
    intro p hp
    simp only [List.mem_cons, List.not_mem_nil, or_false] at hp
    rcases hp with rfl | rfl <;> assumption
  simpa [charge] using charge_subset price _ _ (by simp) sub

def allProbes (n : Nat) : List (Probe n) := .route :: (List.finRange n).map Probe.service

def Identifies (qs : List (Probe n)) :=
  ∀ w v : Regime n, (∀ p ∈ qs, observe w p = observe v p) → winner w = winner v

theorem all_identify : Identifies (allProbes n) := by
  intro w v eq
  have h : w.address = v.address := Fin.ext (eq .route List.mem_cons_self)
  have bit := eq (.service w.address)
    (List.mem_cons_of_mem _ (List.mem_map.mpr ⟨_,List.mem_finRange _,rfl⟩))
  cases ew : w.passed w.address <;> cases ev : v.passed v.address <;>
    simp_all [observe,winner]

theorem fixed_lower (qs : List (Probe n)) (ident : Identifies qs) (price : Probe n → Nat)
    (i j : Fin n) (diff : i ≠ j) : charge price (allProbes n) ≤ charge price qs := by
  have needed (w v : Regime n) (p : Probe n) (disagree : winner w ≠ winner v)
      (other : ∀ k, k ≠ p → observe w k = observe v k) : p ∈ qs := by
    apply Classical.byContradiction
    intro absent
    exact disagree (ident w v (fun k hk => other k (fun e => absent (e ▸ hk))))
  apply charge_subset
  · unfold allProbes
    apply List.nodup_cons.mpr
    constructor
    · simp
    · apply List.Pairwise.map (R := fun a b : Fin n => a ≠ b)
      · intro a b h e
        exact h (Probe.service.inj e)
      · exact List.nodup_finRange n
  · intro p _
    cases p with
    | route =>
      apply needed (hot i) (hot j)
      · simp [hot,winner,show i.val ≠ j.val from fun e => diff (Fin.ext e)]
      · intro k h
        cases k <;> simp_all [observe,hot]
    | service k =>
      let v : Regime n := ⟨k, fun a => decide (a ≠ k)⟩
      apply needed (hot k) v
      · simp [hot,v,winner]
      · intro q h
        cases q with
        | route => rfl
        | service a =>
          have ne : a ≠ k := fun e => h (e ▸ rfl)
          simp [observe,hot,v,ne]

private theorem maximum_member (f : α → Nat) (xs : List α) (seed : α) :
    ∃ best, f seed ≤ f best ∧ ∀ x ∈ xs, f x ≤ f best := by
  induction xs generalizing seed with
  | nil => exact ⟨seed,Nat.le_refl _,by simp⟩
  | cons x xs ih =>
    by_cases h : f seed ≤ f x
    · obtain ⟨b,hb,rest⟩ := ih x
      exact ⟨b,Nat.le_trans h hb,List.forall_mem_cons.mpr ⟨hb,rest⟩⟩
    · obtain ⟨b,hb,rest⟩ := ih seed
      exact ⟨b,hb,List.forall_mem_cons.mpr ⟨by omega,rest⟩⟩

/-- A fixed ordering can stop early and repeat probes. Some real path still
    consumes every distinct probe before it can issue a correct winner. -/
theorem fixed_order_lower (t : Policy (Probe n)) (order : List (Probe n))
    (correct : ∀ w, (walk observe w t).2 = winner w)
    (ordered : ∀ w, (walk observe w t).1 <+: order)
    (price : Probe n → Nat) (i j : Fin n) (diff : i ≠ j) :
    ∃ w, charge price (allProbes n) ≤ charge price (walk observe w t).1 := by
  obtain ⟨b,_,longest⟩ := maximum_member (fun k => (walk observe (hot k) t).1.length) (List.finRange n) i
  have reads (k : Fin n) := necessary_reads t correct k (if k = i then j else i)
    (by split <;> rename_i h <;> simp_all)
  have sub (k : Fin n) : (walk observe (hot k) t).1 ⊆ (walk observe (hot b) t).1 :=
    (List.prefix_of_prefix_length_le (ordered _) (ordered _) (longest k (List.mem_finRange k))).subset
  apply Exists.intro (hot b)
  apply fixed_lower _ _ price i j diff
  intro w v eq
  apply all_identify w v
  intro p _
  cases p with
  | route => exact eq _ (reads b).1
  | service k => exact eq _ (sub k (reads k).2)

/-- Actual extra evidence handling is charged once per design or once per use. -/
theorem acquisition_pays (setup uses route localFee extra m : Nat) :
    setup + uses * (route + localFee + extra) < uses * (route + m * localFee) ↔
      setup + uses * (localFee + extra) < uses * (m * localFee) := by
  simp only [Nat.mul_add]
  omega

end Kontinuum.ProfileEvidenceSearch
