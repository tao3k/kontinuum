-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PrefillService.WindowLedger

namespace Kontinuum.PrefillService
open LeanPoo.Functional.ComponentPublication
open LeanPoo.Functional.Transformation

namespace ResourceAdmission

/-- Admitted unit shape, valid for partial KV-only and final A logits (pad
    the upper bound to the more expensive mode). All costs run through B delivery. -/
inductive Path where
  | mixed (kernel : ResourceContract)
  | sequential (prefill decode : ResourceContract)

def Path.ticks (p : Path) (size : Nat) : Nat :=
  match p with
  | .mixed k => k.cost.apply size
  | .sequential a b => (a.compose b).cost.apply size

theorem Path.monotone (p : Path) {x y : Nat} (h : x ≤ y) : p.ticks x ≤ p.ticks y := by
  cases p <;> apply affine_monotone _ h

structure Lane where
  width : Nat
  aStart : Nat
  bStart : Nat
  inputs : Nat
  arena : Nat
  otherMax : Nat   -- occupied outside the two base mappings
  cowMax : Nat     -- additional old or replacement pages at peak
  sizeMax : Nat
  queueMax : Nat   -- elapsed/queued overhead at a fresh B admission
  bOnlyMax : Nat   -- includes a page opening, publication and delivery
  edgeExtra : Nat  -- additional cost for the reserved B write opening a page
  deadline : Nat
  path : Path

structure Reading where
  other : Nat
  cow : Nat
  size : Nat
  queued : Nat
  legal : Bool     -- current target/shape, writable roots, slots and live receipts

def pages (n width : Nat) := (n+width-1)/width
def need (p : Lane) (other cow writtenB : Nat) :=
  other + cow + pages (p.aStart+p.inputs) p.width + pages (p.bStart+writtenB+1) p.width
def boundary (p : Lane) (writtenB : Nat) := (p.bStart+writtenB) % p.width = 0
instance (p : Lane) (b : Nat) : Decidable (boundary p b) := inferInstanceAs (Decidable (_ = _))

def ready (p : Lane) (r : Reading) (b : Nat) (fresh : Bool) : Prop :=
  fresh = true ∧ r.legal = true ∧ need p r.other r.cow b ≤ p.arena ∧
    r.queued + p.path.ticks r.size + (if boundary p b then p.edgeExtra else 0) ≤ p.deadline
instance (p : Lane) (r : Reading) (b : Nat) (f : Bool) : Decidable (ready p r b f) := by
  unfold ready; infer_instance

def quote (p : Lane) (r : Reading) (b : Nat) (fresh : Bool) : Offer :=
  if ready p r b fresh then
    match p.path with
    | .mixed _ => ⟨1,none⟩
    | .sequential a dec => ⟨0,some ⟨a,dec,r.size,p.deadline-r.queued-(if boundary p b then p.edgeExtra else 0)⟩⟩
  else ⟨0,none⟩

theorem quote_ok (p : Lane) (r : Reading) (b left : Nat) (f : Bool)
    (h : ready p r b f) (hl : 0 < left) : opportunity left (quote p r b f) := by
  have cost := h.2.2.2
  cases hp : p.path with
  | mixed kernel => simp [quote,h,hp,opportunity]; omega
  | sequential a dec =>
    simp only [hp,Path.ticks] at cost
    right
    simp only [quote,h,↓reduceIte,hp,soloOK,Option.any,Fits]
    exact decide_eq_true (by omega)

structure Round where
  ledger : Ledger
  fresh : Bool
  deriving DecidableEq

def Round.step (s : Round) (p : Lane) (d : Nat) (r : Reading) : Round :=
  let o := quote p r s.ledger.bServed s.fresh
  let z := (commit d s.ledger s.ledger o true).head
  ⟨z,decide (s.ledger.bServed < z.bServed)⟩

def startRound (p : Lane) : Ledger := ⟨0,p.inputs,0,0⟩
def run (p : Lane) (d : Nat) (read : Nat → Reading) : Nat → Round
  | 0 => ⟨startRound p,true⟩
  | n+1 => (run p d read n).step p d (read n)

variable (p : Lane) (d : Nat) (read : Nat → Reading)
local notation "R" => run p d read
def issued (n : Nat) := quote p (read n) (R n).ledger.bServed (R n).fresh
theorem agrees (n : Nat) :
    state d (startRound p) (issued p d read) n = (R n).ledger := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [state,ih,run,Round.step,issued]

theorem servesB (s : Ledger) (o : Offer) (noSolo : o.solo = none) :
    (advance d s o).bServed = s.bServed+1 := by
  simp only [advance,choose]
  split
  · rfl
  split
  · cases o.mixed <;> rfl
  simp [soloOK,noSolo,applyGrant]

theorem b_le_round (n : Nat) : (R n).ledger.bServed ≤ n := by
  induction n with
  | zero => exact Nat.zero_le _
  | succ n ih =>
    simp only [run,Round.step,commit,install,ite_true,and_self,advance] at *
    generalize choose d _ _ = g
    cases g with
    | withB k => cases k <;> simp [applyGrant] <;> omega
    | onlyA => simp [applyGrant]; omega

theorem miss_servesB (n : Nat)
    (h : ¬ ready p (read n) (R n).ledger.bServed (R n).fresh) :
    (R (n+1)).fresh = true ∧ (R (n+1)).ledger.bServed = (R n).ledger.bServed+1 := by
  have hb := servesB d (R n).ledger (quote p (read n) (R n).ledger.bServed (R n).fresh)
    (by simp [quote,h])
  simp only [run,Round.step,commit,install]
  change decide (_ < (advance ..).bServed) = true ∧ (advance ..).bServed = _
  simp [hb]

/-- Enforced horizon envelopes, not a predicate about future offers. A static
    service or metadata bound must cover every reachable suffix and B position. -/
structure Envelope (p : Lane) (read : Nat → Reading) (horizon : Nat) : Prop where
  geometry : 2 ≤ p.width
  reserve : need p p.otherMax p.cowMax horizon ≤ p.arena
  singleton : p.queueMax+p.bOnlyMax ≤ p.deadline
  ordinary : p.queueMax+p.path.ticks p.sizeMax ≤ p.deadline
  readings : ∀ n, n < horizon → (read n).other ≤ p.otherMax ∧ (read n).cow ≤ p.cowMax ∧
    (read n).size ≤ p.sizeMax ∧ (read n).queued ≤ p.queueMax ∧ (read n).legal = true

theorem room {horizon n : Nat} (h : Envelope p read horizon) (hn : n < horizon) :
    need p (read n).other (read n).cow (R n).ledger.bServed ≤ p.arena := by
  obtain ⟨ho,hc,_,_,_⟩ := h.readings n hn
  have hb := b_le_round p d read n
  have hp : pages (p.bStart+(R n).ledger.bServed+1) p.width ≤ pages (p.bStart+horizon+1) p.width :=
    Nat.div_le_div_right (by omega)
  have hr := h.reserve
  unfold need at *
  omega

theorem cheap {horizon n : Nat} (h : Envelope p read horizon) (hn : n < horizon)
    (fresh : (R n).fresh = true) (cost : p.queueMax + p.path.ticks p.sizeMax +
      (if boundary p (R n).ledger.bServed then p.edgeExtra else 0) ≤ p.deadline) :
    ready p (read n) (R n).ledger.bServed (R n).fresh := by
  obtain ⟨_,_,hs,hq,hl⟩ := h.readings n hn
  have ht := p.path.monotone hs
  exact ⟨fresh,hl,room p d read h hn,by omega⟩

/-- Physical interpretation of a sequential quote. The backend supplies the
    cost/size upper bounds. The reserved B command consumes A's intermediate
    size and the remaining budget of the same inter-token interval. -/
theorem sequentialDelivery (a b : ResourceContract) (r : Reading) (writes : Nat)
    (kind : p.path = .sequential a b) (admitted : ready p r writes true)
    (actualA actualB afterSize queue edge : Nat)
    (aBound : actualA ≤ a.cost.apply r.size) (outBound : afterSize ≤ a.size.apply r.size)
    (bBound : actualB ≤ b.cost.apply afterSize) (ahead : queue ≤ r.queued)
    (opening : edge ≤ if boundary p writes then p.edgeExtra else 0) :
    queue+actualA+actualB+edge ≤ p.deadline := by
  have hc := admitted.2.2.2
  rw [kind] at hc
  simp only [Path.ticks,resource_compose_cost] at hc
  have hm := affine_monotone b.cost outBound
  omega

theorem singletonBudget {horizon n : Nat} (h : Envelope p read horizon) (hn : n < horizon)
    (actual : Nat) (hc : actual ≤ p.bOnlyMax) : (read n).queued+actual ≤ p.deadline := by
  have hq := (h.readings n hn).2.2.2.1
  have hb := h.singleton
  omega

theorem afterEdge (b : Nat) (hw : 2 ≤ p.width) (hit : boundary p b) :
    ¬ boundary p (b+1) := by
  unfold boundary at *
  rw [← Nat.add_assoc,Nat.add_mod,hit]
  simp [Nat.mod_eq_of_lt (show 1 < p.width by omega)]

def edgeWindow (p : Lane) : Nat :=
  if p.queueMax+p.path.ticks p.sizeMax+p.edgeExtra ≤ p.deadline then 1 else 2

def repayment (p : Path) : Nat := match p with | .mixed _ => 0 | .sequential .. => 1
def window (p : Lane) := edgeWindow p + repayment p.path

theorem mixed_fresh (n : Nat) (hm : repayment p.path = 0) : (R n).fresh = true := by
  cases n with
  | zero => rfl
  | succ n =>
    have noSolo : (issued p d read n).solo = none := by
      unfold issued quote
      split
      · cases hp : p.path <;> simp_all [repayment]
      · rfl
    have hb := servesB d (R n).ledger (issued p d read n) noSolo
    change decide (_ < (commit d _ _ (issued p d read n) true).head.bServed) = true
    simp [commit,install,hb]

theorem freshWindow {horizon : Nat} (h : Envelope p read horizon) (t : Nat)
    (ht : t+edgeWindow p ≤ horizon) (fresh : (R t).fresh = true) :
    ∃ j, j < edgeWindow p ∧ ready p (read (t+j)) (R (t+j)).ledger.bServed (R (t+j)).fresh := by
  by_cases allFit : p.queueMax+p.path.ticks p.sizeMax+p.edgeExtra ≤ p.deadline
  · simp only [edgeWindow,allFit,↓reduceIte] at ht ⊢
    refine ⟨0,by decide,?_⟩
    exact cheap p d read h (by omega) fresh (by split <;> omega)
  · simp only [edgeWindow,allFit,↓reduceIte] at ht ⊢
    by_cases hit : boundary p (R t).ledger.bServed
    · by_cases now : ready p (read t) (R t).ledger.bServed (R t).fresh
      · exact ⟨0,by decide,now⟩
      obtain ⟨renew,inc⟩ := miss_servesB p d read t now
      have off : ¬ boundary p (R (t+1)).ledger.bServed := inc ▸ afterEdge p _ h.geometry hit
      exact ⟨1,by decide,cheap p d read h (by omega) renew (by simpa [off] using h.ordinary)⟩
    · exact ⟨0,by decide,cheap p d read h (by omega) fresh (by simpa [hit] using h.ordinary)⟩

/-- A failed B-only opportunity changes the page phase and renews the next
    deadline. After standalone A, first repay B under the previous reservation. -/
theorem derivedWindow {horizon : Nat} (h : Envelope p read horizon) (t : Nat)
    (ht : t+window p ≤ horizon) :
    ∃ j, j < window p ∧ ready p (read (t+j)) (R (t+j)).ledger.bServed (R (t+j)).fresh := by
  unfold window at ht ⊢
  by_cases fresh : (R t).fresh = true
  · obtain ⟨j,hj,hr⟩ := freshWindow p d read h t (by omega) fresh
    exact ⟨j,by omega,hr⟩
  · have pay : repayment p.path ≠ 0 := fun hz => fresh (mixed_fresh p d read t hz)
    have renew := (miss_servesB p d read t (fun r => fresh r.1)).1
    obtain ⟨j,hj,hr⟩ := freshWindow p d read h (t+1) (by omega) renew
    exact ⟨1+j,by omega,by simpa only [Nat.add_assoc] using hr⟩

/-- The caller supplies physical bounds through a computable horizon. There
    is no assumption of recurring offers, before or after that horizon. -/
theorem completionFromResources
    (h : Envelope p read (p.inputs*(d+window p))) :
    ∃ v, v ≤ p.inputs*(d+window p) ∧ (R v).ledger.remaining = 0 := by
  have cover (t : Nat) (ht : t+window p ≤ p.inputs*(d+window p)) := derivedWindow p d read h t ht
  obtain ⟨v,_,hv,hd⟩ := finishWithin d (startRound p) (issued p d read)
    (window p) (p.inputs*(d+window p)) (by
      intro t ht
      obtain ⟨j,hj,hr⟩ := cover t ht
      refine ⟨j,hj,?_⟩
      rw [agrees]
      by_cases hz : (R (t+j)).ledger.remaining = 0
      · exact Or.inl hz
      · exact Or.inr (quote_ok _ _ _ _ _ hr (by omega))) 0 (by simp [state,startRound])
  exact ⟨v,hv,agrees p d read v ▸ hd⟩

/-- Resource inversion. Every observed round can fail for a different reason.
    For this one-path profile the B stream then performs no A work. -/
theorem excluded (failed : ∀ n b, (read n).legal = false ∨
    need p (read n).other (read n).cow b > p.arena ∨
    p.deadline < (read n).queued+p.path.ticks (read n).size) (n : Nat) :
    (R n).ledger.remaining = p.inputs ∧ (R n).ledger.bServed = n := by
  have dry : issued p d read = fun _ => ⟨0,none⟩ := by
    funext t
    have off : ¬ ready p (read t) (R t).ledger.bServed (R t).fresh := by
      intro hr
      rcases failed t (R t).ledger.bServed with bad|bad|bad
      · exact Bool.noConfusion (bad.symm.trans hr.2.1)
      · exact (Nat.not_lt_of_ge hr.2.2.1) bad
      · have hc := hr.2.2.2; omega
    simp [issued,quote,off]
  rw [← agrees, dry]
  simpa [startRound] using no_opportunities d (startRound p) n

section Example
-- Illustrative ticks and pages, independent of hardware measurements.
def fixedCost (ticks : Nat) : ResourceContract := ⟨⟨1,0⟩,⟨0,ticks⟩⟩
def toy : Lane :=
  ⟨8,12,21,3,10,2,1,1,1,6,2,10,.mixed (fixedCost 8)⟩
def sample (_ : Nat) : Reading := ⟨2,1,1,1,true⟩
def separate : Lane := { toy with path := .sequential (fixedCost 3) (fixedCost 5) }
def offerReady (p : Lane) (t : Nat) : Bool :=
  let s := run p 2 sample t
  decide (ready p (sample t) s.ledger.bServed s.fresh)

example : window toy = 2 ∧ need toy 2 1 12 = 10 ∧
    window { toy with deadline := 11 } = 1 ∧
    window separate = 3 := by decide

-- After A alone at t=2, repay B at position 23 and open B's new page
-- at position 24. This reachable suffix of the trace needs the third round.
example : offerReady separate 2 = true ∧ offerReady separate 3 = false ∧
    offerReady separate 4 = false ∧ offerReady separate 5 = true ∧
    (run separate 2 sample 3).ledger.remaining = 2 := by decide

example : (run toy 2 sample 3).ledger.remaining = 0 ∧ (run toy 2 sample 3).ledger.bServed = 3 ∧
    (run { toy with bStart := 23 } 2 sample 4).ledger.remaining = 0 ∧
    (run { toy with bStart := 23 } 2 sample 2).ledger.remaining = 2 ∧
    (run { toy with arena := 9 } 2 sample 3).ledger.remaining = 0 := by decide

theorem threeInputsFinish : ∃ n, n ≤ 12 ∧ (run toy 2 sample n).ledger.remaining = 0 := by
  apply completionFromResources toy 2 sample
  exact ⟨by decide,by decide,by decide,by decide,fun _ _ => by dsimp only [sample]; decide⟩

-- Even ordinary cost is too high for the certificate; B alone costs at most 7.
example (n : Nat) : let tight := { toy with deadline := 7 }
    (run tight 2 sample n).ledger.remaining = 3 ∧ (run tight 2 sample n).ledger.bServed = n := by
  apply excluded
  intro _ _
  exact Or.inr (Or.inr (by change 7 < 1+8; decide))
end Example


end ResourceAdmission
end Kontinuum.PrefillService
