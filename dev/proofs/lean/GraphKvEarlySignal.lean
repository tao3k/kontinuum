-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.GraphKvEarlySignal

/-- The encoder sees only the source's early observation. The receiver
    supplies its own side information when it chooses a physical action. -/
def CanCoordinate {W E S A : Type} (M : Type) (live : W → Prop)
    (early : W → E) (side : W → S) (fits : W → A → Prop) :=
  ∃ (send : E → M) (read : M → S → A),
    ∀ w, live w → fits w (read (send (early w)) (side w))

/-- One table row is one possible message. Every world with a given early
    observation must use the same row, including aborts with that observation.
    Thus the minimum alphabet is the smallest such cover by response rows. -/
theorem menu_iff {W E S A M : Type} (live : W → Prop)
    (early : W → E) (side : W → S) (fits : W → A → Prop) :
    CanCoordinate M live early side fits ↔
    ∃ rows : M → S → A, ∀ e, ∃ m, ∀ w, live w → early w = e → fits w (rows m (side w)) := by
  constructor
  · rintro ⟨send, rows, good⟩
    exact ⟨rows, fun e => ⟨send e, fun w hw he => he ▸ good w hw⟩⟩
  · rintro ⟨rows, cover⟩
    classical
    exact ⟨fun e => (cover e).choose, rows, fun w hw => (cover (early w)).choose_spec w hw rfl⟩

/-- Two worlds indistinguishable at both endpoints admit exactly the same
    decision. No increase in the size of a message can supply a missing fact. -/
theorem impossible_from_view {W E S A : Type} (live : W → Prop) (early : W → E)
    (side : W → S) (fits : W → A → Prop) (u v : W) (hu : live u) (hv : live v)
    (he : early u = early v) (hs : side u = side v) (conflict : ¬ ∃ a, fits u a ∧ fits v a)
    (M : Type) : ¬ CanCoordinate M live early side fits := by
  rintro ⟨send, read, ok⟩
  exact conflict ⟨_, ok u hu, by simpa [he,hs] using ok v hv⟩

/-- Each realizable producer observation has one or two guaranteed legal first
    reads. Encode a forced singleton twice. Disjoint edges need distinct rows. -/
abbrev Edge (P : Type) := P × P
def endpoint {P : Type} (e : Edge P) (p : P) := p = e.1 ∨ p = e.2
def covers {P : Type} (menu : List P) (e : Edge P) := e.1 ∈ menu ∨ e.2 ∈ menu

theorem matching_certificate {P : Type} [DecidableEq P]
    (edges matching : List (Edge P)) (menu : List P) (included : matching ⊆ edges)
    (disjoint : matching.Pairwise (fun e f => ∀ p, endpoint e p → ¬ endpoint f p))
    (validMenu : ∀ e ∈ edges, covers menu e) :
    matching.length ≤ menu.length := by
  let pick (e : Edge P) := if e.1 ∈ menu then e.1 else e.2
  have member (e : Edge P) : endpoint e (pick e) := by
    unfold pick endpoint
    split <;> simp
  have distinct : (matching.map pick).Nodup := by
    change (matching.map pick).Pairwise (· ≠ ·)
    apply List.pairwise_map.mpr
    apply disjoint.imp
    intro e f h
    change pick e ≠ pick f
    intro eq
    exact h (pick e) (member e) (by rw [eq]; exact member f)
  have subset : matching.map pick ⊆ menu := by
    intro p hp
    obtain ⟨e,he,rfl⟩ := List.mem_map.mp hp
    exact if h : e.1 ∈ menu then by simp [pick,h]
      else by simpa [pick,h] using (validMenu e (included he)).resolve_left h
  simpa using distinct.length_le_of_subset subset

def ends {P : Type} (matching : List (Edge P)) := matching.flatMap (fun e => [e.1, e.2])

/-- A maximal disjoint matching touches every edge. Its endpoints form an
    admissible menu within one fixed-width payload bit of any feasible menu. -/
theorem matching_bit_bound {P : Type} [DecidableEq P] (edges matching : List (Edge P))
    (menu : List P) (bits : Nat) (fitsBits : menu.length ≤ 2^bits)
    (included : matching ⊆ edges)
    (disjoint : matching.Pairwise (fun e f => ∀ p, endpoint e p → ¬ endpoint f p))
    (maximal : ∀ e ∈ edges, ∃ f ∈ matching, ∃ p, endpoint e p ∧ endpoint f p)
    (validMenu : ∀ e ∈ edges, covers menu e) :
    (∀ e ∈ edges, covers (ends matching) e) ∧ (ends matching).length ≤ 2^(bits+1) := by
  constructor
  · intro e he
    obtain ⟨f,hf,p,hep,hfp⟩ := maximal e he
    have hp : p ∈ ends matching := List.mem_flatMap.mpr ⟨f,hf,by simpa [endpoint] using hfp⟩
    rcases hep with h | h
    · exact Or.inl (h ▸ hp)
    · exact Or.inr (h ▸ hp)
  · have len (xs : List (Edge P)) : (ends xs).length = 2 * xs.length := by
      induction xs with
      | nil => rfl
      | cons e xs ih => simpa [ends, Nat.mul_add] using ih
    have lower := matching_certificate edges matching menu included disjoint validMenu
    rw [len, Nat.pow_succ]
    omega

abbrev Mask := Fin 8
abbrev World := Fin 4
def demand (w : World) : Mask := if w=0 then 3 else if w=1 then 5 else if w=2 then 6 else 0
def pages (m : Nat) : Nat := (m%2) + ((m/2)%2) + ((m/4)%2)
def hits (d e : Mask) := pages (d.val &&& e.val)
def wasted (d e : Mask) := pages e.val - hits d e

/-- Two physical slots. All early reads have completed at reveal, so wrong
    pages can be evicted before an outstanding mandatory page is loaded. -/
def valid (before late waste : Nat) (d e : Mask) : Bool := decide (
  pages e.val ≤ before ∧ pages e.val ≤ 2 ∧ pages d.val ≤ 2 ∧
  pages d.val - hits d e ≤ late ∧ wasted d e ≤ waste)

abbrev activeFit (w : Fin 3) (e : Mask) := valid 2 1 0 (demand w.castSucc) e = true

/-- Every pair of futures can share an early action. The three together cannot. -/
theorem higher_order_conflict :
    (∀ u v : Fin 3, ∃ e, activeFit u e ∧ activeFit v e) ∧
    ¬ (∃ e, ∀ w : Fin 3, activeFit w e) := by decide

/-- The sealed early category (BC versus AB/AC) and one post-tag early slot
    are enough. The tag cannot tell AB and AC apart. -/
def groupBit (w : World) : Bool := decide (w=2)
def bitAction (b : Bool) : Mask := if b then 2 else 1

/-- The plan projection is fixed when the command is issued. Its later return
    chooses the second page in the ordinary mode, or may cancel either mode. -/
def dispatchFuture (mode later cancel : Bool) : World :=
  if cancel then 3 else if mode then 2 else if later then 1 else 0

theorem dispatch_source :
    (∀ mode later, valid 1 1 0 (demand (dispatchFuture mode later false))
      (bitAction mode) = true) ∧
    (∀ mode later cancel, valid 1 1 1 (demand (dispatchFuture mode later cancel))
      (bitAction mode) = true) ∧
    demand (dispatchFuture false false false) ≠ demand (dispatchFuture false true false) := by decide
theorem one_bit :
    (∀ w : Fin 3, valid 1 1 0 (demand w.castSucc) (bitAction (groupBit w.castSucc)) = true) ∧
    groupBit 0 = groupBit 1 ∧ demand 0 ≠ demand 1 ∧
    (¬ ∃ e, ∀ w : Fin 3, activeFit w e) := by decide

def route (w : World) : Fin 3 := if w=3 then 2 else if groupBit w then 1 else 0
def routeAction (m : Fin 3) : Mask := if m=2 then 0 else if m=1 then 2 else 1
theorem skip_needs_three :
    (∀ w, valid 1 1 0 (demand w) (routeAction (route w)) = true) ∧
    ¬ ∃ e f : Mask, ∀ w, valid 2 1 0 (demand w) e = true ∨ valid 2 1 0 (demand w) f = true := by decide

theorem unresolved_abort (M : Type) :
    ¬ CanCoordinate M (fun _ : World => True) groupBit (fun _ => ())
      (fun w e => valid 2 1 0 (demand w) e = true) := by
  exact impossible_from_view _ _ _ _ 0 3 trivial trivial (by decide) rfl (by decide) M

theorem local_receipt_bit :
    (∀ w : World, valid 1 1 0 (demand w) (if w=3 then 0 else bitAction (groupBit w)) = true) ∧
    ¬ (∃ e, ∀ w : Fin 3, valid 2 1 0 (demand w.castSucc) e = true) := by decide

/-- When a later cancellation can waste one completed read, the route alone
    suffices even before cancellation resolves. A fixed pair would waste two. -/
theorem unknown_abort_one_waste :
    (∀ w, valid 1 1 1 (demand w) (bitAction (groupBit w)) = true) ∧
    ¬ (∃ e, ∀ w, valid 2 1 1 (demand w) e = true) := by decide

/-- One published class can coordinate arbitrarily many individually feasible
    readers. Their pages may have different addresses. Joint I/O service and
    destination capacity must already have been reserved for them. -/
theorem shared_class {I : Type} (future : I → Fin 3) (published : Bool)
    (same : ∀ i, groupBit (future i).castSucc = published) :
    ∀ i, valid 1 1 0 (demand (future i).castSucc) (bitAction published) = true := by
  intro i
  rw [← same i]
  exact one_bit.1 (future i)

/-- Under the early view, the receiver must allow both completions of the
    low class. With one early slot, its legal actions identify its class. -/
def classFits (b : Bool) (e : Mask) := ∀ w : Fin 3, groupBit w.castSucc = b →
    valid 1 1 0 (demand w.castSucc) e = true

theorem read_class (b : Bool) (e : Mask) (h : classFits b e) : decide (e ≠ 1) = b := by
  revert h
  revert e b
  unfold classFits
  decide

/-- Independent route classes need distinct messages for every joint vector
    when the receivers have no private class information. -/
theorem independent_classes {I M : Type} (send : (I → Bool) → M) (read : M → I → Mask)
    (ok : ∀ v i, classFits (v i) (read (send v) i)) :
    ∀ u v, send u = send v → u = v := by
  intro u v eq
  funext i
  rw [← read_class _ _ (ok u i), ← read_class _ _ (ok v i), eq]

/-- With one allowed wasted page, every robust unhinted action is a pair.
    The best fixed pair avoids waste exactly when it equals the real demand. -/
theorem blind_actions : ∀ e : Mask, (∀ w : Fin 3, valid 2 1 1 (demand w.castSucc) e = true) ↔
    e=3 ∨ e=5 ∨ e=6 := by decide

theorem boundary_controls :
    (∀ w : Fin 3, ∀ e, valid 0 1 0 (demand w.castSucc) e = false) ∧
    (∀ w, valid 0 2 0 (demand w) 0 = true) := by decide

/-- One lane, an atomic reveal, pins disjoint from the two destinations,
    and all early transfers fenced by reveal. Durations include visibility.
    Both the post-tag release time and the external deadline are absolute. -/
def fitsWindow (ready reveal due io pinned capacity : Nat) (d e : Mask) : Prop :=
  0 < io ∧ ready ≤ reveal ∧ ready + pages e.val * io ≤ reveal ∧
  reveal + (pages d.val - hits d e) * io ≤ due ∧
  pinned + max (pages e.val) (pages d.val) ≤ capacity

theorem time_and_pins :
    (∀ w : Fin 3, fitsWindow 1 2 3 1 0 2 (demand w.castSucc) (bitAction (groupBit w.castSucc))) ∧
    ¬ fitsWindow 2 2 3 1 0 2 (demand 0) 1 ∧
    ¬ fitsWindow 1 2 3 1 1 2 (demand 0) 1 ∧
    fitsWindow 1 2 3 1 1 3 (demand 0) 1 := by
  unfold fitsWindow
  decide

def blindBill (n matchCount base pageFee : Nat) :=
  base*n + pageFee*(2*n + (n-matchCount))
def tagBill (n base pageFee setup fee : Nat) := base*n + pageFee*(2*n) + setup + fee*n

theorem buy_threshold (n matchCount base pageFee setup fee : Nat) :
    tagBill n base pageFee setup fee < blindBill n matchCount base pageFee ↔
    setup + fee*n < pageFee*(n-matchCount) := by
  simp only [tagBill, blindBill, Nat.mul_add]
  omega

theorem accounts :
    blindBill 12 6 5 8 = 300 ∧ blindBill 12 4 5 8 = 316 ∧ blindBill 12 2 5 8 = 332 ∧
    tagBill 12 5 8 6 3 = 294 ∧ tagBill 12 5 8 0 1 = 264 ∧
    blindBill 12 10 5 8 = 268 ∧ tagBill 12 5 8 6 4 = 306 := by decide

/-- At cuts 0,1,2 with consumption at 3, a blind pair occupies 1+2+2
    destination slots over the three intervals. A just-in-time tag needs
    0+1+2. Each completed transfer still costs pageFee in both schedules. -/
theorem rent_threshold (n matched base pageFee setup fee rent : Nat) :
    tagBill n base pageFee setup fee + rent*(3*n) <
      blindBill n matched base pageFee + rent*(5*n) ↔
    setup + fee*n < pageFee*(n-matched) + 2*(rent*n) := by
  simp only [tagBill, blindBill, Nat.mul_add]
  rw [Nat.mul_left_comm rent 3 n, Nat.mul_left_comm rent 5 n]
  omega

/-- Once bound to one immutable source cut, a publication can have multiple
    subscribers. Validation and delivery at each reader still cost money. -/
theorem fanout_threshold (readers publish localFee receiveFee : Nat)
    (h : receiveFee ≤ localFee) :
    publish + receiveFee * readers < localFee * readers ↔
    publish < (localFee - receiveFee) * readers := by
  have eq := Nat.sub_add_cancel h
  have costs := congrArg (fun fee => fee * readers) eq
  simp only [Nat.add_mul] at costs
  omega

def weightedWaste (e : Mask) : Nat :=
  6 * wasted (demand 0) e + 4 * wasted (demand 1) e + 2 * wasted (demand 2) e

/-- Give the blind reader the distribution conditional on its history.
    For weights 6:4:2 no history-dependent choice at this cut can reduce
    expected wasted reads below 6/12. A mixture has the same lower bound. -/
theorem blind_conditional_bound :
    (∀ e, (∀ w : Fin 3, valid 2 1 1 (demand w.castSucc) e = true) →
        6 ≤ weightedWaste e) ∧ weightedWaste 3 = 6 := by decide

#print axioms menu_iff
#print axioms impossible_from_view
#print axioms matching_certificate
#print axioms matching_bit_bound
#print axioms higher_order_conflict
#print axioms one_bit
#print axioms dispatch_source
#print axioms skip_needs_three
#print axioms unresolved_abort
#print axioms local_receipt_bit
#print axioms unknown_abort_one_waste
#print axioms shared_class
#print axioms independent_classes
#print axioms blind_actions
#print axioms boundary_controls
#print axioms time_and_pins
#print axioms buy_threshold
#print axioms accounts
#print axioms rent_threshold
#print axioms fanout_threshold
#print axioms blind_conditional_bound
end Kontinuum.GraphKvEarlySignal
