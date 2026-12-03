-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import OrderedPoolRetirement

namespace Kontinuum.PoolRetirementBatch
open ShardTicketPublication PoolIssuerRestart MetalReceiptCustody

/-- A frozen ready prefix in pool-enrolment order. Stop at the first row
    that cannot fit in this turn; concurrent tail arrivals are a later cut. -/
def choose (cost : α → Nat) (budget : Nat) : List α → List α
  | [] => []
  | x :: xs => if cost x ≤ budget then x :: choose cost (budget-cost x) xs else []

theorem prefix_shape (cost : α → Nat) (budget : Nat) (xs : List α) :
    xs.take (choose cost budget xs).length = choose cost budget xs := by
  induction xs generalizing budget with
  | nil => rfl
  | cons x xs ih => by_cases h : cost x ≤ budget <;> simp [choose,h,ih]

/-- Necessary and sufficient: on this cut no longer FIFO prefix fits the
    same additive certified budget. One cannot cherry-pick cheaper tails. -/
theorem maximal_prefix (cost : α → Nat) (budget k : Nat) (xs : List α) (existsRow : k ≤ xs.length) :
    k ≤ (choose cost budget xs).length ↔ ((xs.take k).map cost).sum ≤ budget := by
  induction xs generalizing budget k with
  | nil => simp_all [choose]
  | cons x xs ih =>
    cases k with
    | zero => simp
    | succ k =>
      have room : k ≤ xs.length := by simpa using existsRow
      by_cases h : cost x ≤ budget
      · simp [choose,h,ih _ _ room]
        omega
      · simp [choose,h]
        omega

theorem unit_width (budget : Nat) (rows : List α) :
    choose (fun _ => 1) budget rows = rows.take budget := by
  induction rows generalizing budget with
  | nil => simp [choose]
  | cons x xs ih => cases budget <;> simp [choose,ih]

/-- How far a watched rank (one-based at enrolment) remains from payment.
    An already sealed first winner can contribute a partial or zero prefix. -/
def remaining (rank : Nat) (widths : List Nat) := widths.foldl Nat.sub rank

theorem serviced_iff (rank : Nat) (widths : List Nat) :
    remaining rank widths = 0 ↔ rank ≤ widths.sum := by
  suffices remaining rank widths = rank - widths.sum by omega
  induction widths generalizing rank with
  | nil => simp [remaining]
  | cons w ws ih =>
    change remaining (rank-w) ws = _
    rw [ih]; simp [Nat.sub_sub]

theorem fixed_width (ahead width writes : Nat) :
    remaining (ahead+1) (List.replicate writes width) = 0 ↔ ahead+1 ≤ writes*width := by
  simp [serviced_iff,List.sum_replicate_nat]

/-- Charge only the rows actually sealed. A sibling queue can append work
    after the snapshot. Once #2 is enrolled, such arrivals cannot enter its
    earlier prefix. Track its one-based rank up to payment (rank zero). -/
theorem rank_after_prefix (cost : α → Nat) (budget : Nat) (older : List α)
    (target : α) (tail late : List α) :
    let due := older ++ target :: tail
    let selected := choose cost budget due
    (older.length+1 ≤ selected.length → target ∈ selected) ∧
    (selected.length ≤ older.length →
      (due ++ late).drop selected.length = older.drop selected.length ++ target :: (tail ++ late)) := by
  intro due selected
  have shape : due.take selected.length = selected := prefix_shape ..
  constructor
  · intro fits
    rw [←shape]
    apply List.mem_iff_getElem.mpr
    refine ⟨older.length,by simp [due]; omega,?_⟩
    simp [due,List.getElem_append_right]
  · intro stillDue
    simp [due,List.append_assoc,List.drop_append_of_le_length stillDue]

theorem stranded_head (cost : α → Nat) (budget : Nat) (head : α) (tail : List α) (tooLarge : budget < cost head) :
    choose cost budget (head :: tail) = [] := by simp [choose,Nat.not_le_of_gt tooLarge]

/-- A minimum-fill policy can strand the final burst for arbitrarily many
    properly scheduled turns if no further receipt arrives. -/
def waitForFill (threshold ready : Nat) : Nat → Nat
  | 0 => ready
  | n+1 => let debt := waitForFill threshold ready n
           if threshold ≤ debt then 0 else debt

theorem lone_tail_starves (n : Nat) : waitForFill 4 1 n = 1 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [waitForFill,ih]

def checkRow (idx : Index) (s : State) (r : Receipt) : Bool :=
  decide (query idx r.original = some r ∧ r.original.owner.pool = s.active.issuer.pool ∧
    r.original ∈ s.image.live ∧ r.original ∉ s.done)

def foldRows (idx : Index) (s : State) : List Receipt → Option State
  | [] => some s
  | r :: rs => if checkRow idx s r then foldRows idx (settled s r.original) rs else none

/-- Existing one-ticket terminal transitions, with a separate logical
    revision per row, serve as the independent serial specification. -/
def serial (idx : Index) (rev : Nat) (s : State) : List Receipt → Option State
  | [] => some s
  | r :: rs => if query idx r.original = some r then
      (change s rev (.terminal r.original (some r.original))).bind (fun next => serial idx (rev+1) next rs)
    else none

theorem same_ledger (idx : Index) (rev : Nat) (s : State) (rs : List Receipt) :
    foldRows idx s rs = serial idx rev s rs := by
  induction rs generalizing s rev with
  | nil => rfl
  | cons r rs ih =>
    by_cases receipt : query idx r.original = some r
    · by_cases fits : r.original.owner.pool = s.active.issuer.pool ∧ r.original ∈ s.image.live ∧ r.original ∉ s.done
      · have single := (historical_return_once s r.original rev fits.1 fits.2.1 fits.2.2).1
        simpa [foldRows,serial,checkRow,receipt,fits,single] using ih (rev+1) (settled s r.original)
      · by_cases old : r.original ∈ s.done
        · simp [foldRows,serial,checkRow,receipt,old,change]
        · have missing : ¬(r.original.owner.pool = s.active.issuer.pool ∧ r.original ∈ s.image.live) :=
            fun h => fits ⟨h.1,h.2,old⟩
          simp [foldRows,serial,checkRow,receipt,old,missing,change,prepareImage]
    · simp [foldRows,serial,checkRow,receipt]

def returned (r : Receipt) := r.original.pages.map (fun (p,g) => (p,g+1))

theorem custody (idx : Index) (s out : State) (rs : List Receipt) (initial : s.image.safe)
    (valid : foldRows idx s rs = some out) :
    out.image.safe ∧ out.image.available = s.image.available ++ rs.flatMap returned ∧
      out.image.slots = s.image.slots+rs.length ∧ out.done = (rs.map Receipt.original).reverse ++ s.done := by
  induction rs generalizing s with
  | nil =>
    simp [foldRows] at valid; subst out; simp [initial]
  | cons r rs ih =>
    simp only [foldRows] at valid
    split at valid
    next ok =>
      simp only [checkRow,decide_eq_true_eq] at ok
      have safe := retire_safe s.image r.original ok.2.2.1 initial
      obtain ⟨a,b,c,d⟩ := ih (settled s r.original) safe valid
      exact ⟨a,by simpa [settled,retire,returned,List.append_assoc] using b,
        by simpa [settled,retire,Nat.add_assoc,Nat.add_comm,Nat.add_left_comm] using c,
        by simpa [settled,List.append_assoc] using d⟩
    next => contradiction

/-- A staged child is invisible until the active pool actor publishes one
    stamped parent. The table of receipts is held through that decision. -/
def stage (d : Directory) (n : Node) (child : State) : Directory :=
  {d with nodes := d.nodes ++ [⟨some (stamp d),.running n.state.active,child⟩]}

/-- Called with a frozen, complete prefix of the imported live originals.
    A bad tail discards the private fold. No empty settlement is published. -/
def propose (d : Directory) (idx : Index) (eligible : List Receipt) (cost : Receipt → Nat)
    (budget : Nat) : Option (Directory × Nat) := do
  let n ← d.nodes[d.root.cdr]?
  let rows := choose cost budget eligible
  if rows.isEmpty then none else
    let child ← foldRows idx n.state rows
    some (stage d n child,d.nodes.length)

theorem proposal_uses_maximal_prefix (d : Directory) (idx : Index) (eligible : List Receipt)
    (cost : Receipt → Nat) (budget : Nat) (staged : Directory) (h : Nat)
    (offered : propose d idx eligible cost budget = some (staged,h)) :
    ∃ n child, d.nodes[d.root.cdr]? = some n ∧ (choose cost budget eligible).isEmpty = false ∧
      foldRows idx n.state (choose cost budget eligible) = some child ∧ staged = stage d n child ∧
      h = d.nodes.length ∧ (∀ k ≤ eligible.length,
        k ≤ (choose cost budget eligible).length ↔ ((eligible.take k).map cost).sum ≤ budget) := by
  cases parent : d.nodes[d.root.cdr]? with
  | none => simp [propose,parent] at offered
  | some n =>
    cases empty : (choose cost budget eligible).isEmpty with
    | true => simp [propose,parent,empty] at offered
    | false =>
      cases built : foldRows idx n.state (choose cost budget eligible) with
      | none => simp [propose,parent,empty,built] at offered
      | some child =>
        simp [propose,parent,empty,built] at offered
        exact ⟨n,child,rfl,rfl,built,offered.1.symm,offered.2.symm,fun k bound => maximal_prefix _ _ k _ bound⟩

theorem one_publication (d : Directory) (n : Node) (idx : Index) (rows : List Receipt) (child : State)
    (parent : d.nodes[d.root.cdr]? = some n) (checked : foldRows idx n.state rows = some child)
    (_nonempty : rows ≠ []) :
    let staged := stage d n child
    let win := perform staged (.running n.state.active) d.nodes.length
    read staged = some n.state ∧ win.2 = .installed (d.root.car+1,d.nodes.length) ∧
      read win.1 = some child ∧ serial idx (d.root.car+1) n.state rows = some child ∧
      (finish win.1 ⟨stamp d,d.nodes.length⟩).1 = win.1 := by
  let staged := stage d n child
  let node : Node := ⟨some (stamp d),.running n.state.active,child⟩
  have entry : staged.nodes[d.nodes.length]? = some node := by simp [staged,stage,node]
  have inBounds := (List.getElem?_eq_some_iff.mp parent).1
  have unchanged : read staged = some n.state := by simp [PoolIssuerRestart.read,staged,stage,List.getElem?_append_left inBounds,parent]
  have permit := authorized_child staged (.running n.state.active) _ n.state node unchanged entry rfl
    (by simp [authorized]) rfl
  have installedChild := installed staged _ node entry
  have retry := (same_parent_has_one_winner staged d.nodes.length d.nodes.length).2
  have winIs : perform (stage d n child) (.running n.state.active) d.nodes.length =
      finish staged ⟨stamp staged,d.nodes.length⟩ := by
    change perform staged _ _ = _
    simp only [perform,permit]
  dsimp only
  rw [winIs]
  have lost := congrArg (fun result : Directory × Reply => result.1) retry
  exact ⟨unchanged,installedChild.1,installedChild.2.2,(same_ledger ..).symm.trans checked,lost⟩

end Kontinuum.PoolRetirementBatch
