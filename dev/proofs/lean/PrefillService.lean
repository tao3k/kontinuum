-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Functional.TransformationResources

namespace Kontinuum.PrefillService
open LeanPoo.Functional.ComponentPublication
open LeanPoo.Functional.Transformation

/-- A checked singleton prefill of one input followed by the reserved B decode.
    The available slack is net of existing queue work. Costs include delivery. -/
structure SoloWindow where
  prefill : ResourceContract
  decode : ResourceContract
  size : Nat
  slack : Nat

def Fits (w : SoloWindow) : Prop := (w.prefill.compose w.decode).cost.apply w.size ≤ w.slack
instance (w : SoloWindow) : Decidable (Fits w) := inferInstanceAs (Decidable (_ ≤ _))

theorem fits_iff (w : SoloWindow) : Fits w ↔
    w.prefill.cost.apply w.size + w.decode.cost.apply (w.prefill.size.apply w.size) ≤ w.slack := by
  simp [Fits, resource_compose_cost]

structure Offer where
  mixed : Nat  -- largest currently admitted, timely A chunk alongside B, or zero
  solo : Option SoloWindow  -- present only for a current legal, writable A singleton

def soloOK (o : Offer) : Bool := o.solo.any (fun w => decide (Fits w))
def opportunity (remaining : Nat) (o : Offer) : Prop :=
  (0 < o.mixed ∧ o.mixed ≤ remaining) ∨ soloOK o = true

structure Ledger where
  epoch : Nat
  remaining : Nat
  skipped : Nat
  bServed : Nat
  deriving DecidableEq, Repr

inductive Grant where
  | withB (a : Nat)
  | onlyA
  deriving DecidableEq

def choose (d : Nat) (s : Ledger) (o : Offer) : Grant :=
  if s.remaining = 0 then .withB 0
  else if 0 < o.mixed ∧ o.mixed ≤ s.remaining then .withB o.mixed
  else if d ≤ s.skipped ∧ soloOK o = true then .onlyA else .withB 0

def applyGrant (d : Nat) (s : Ledger) : Grant → Ledger
  | .withB 0 => ⟨s.epoch+1, s.remaining, if s.remaining = 0 then 0 else min d (s.skipped+1), s.bServed+1⟩
  | .withB (k+1) => ⟨s.epoch+1, s.remaining-(k+1), 0, s.bServed+1⟩
  | .onlyA => ⟨s.epoch+1, s.remaining-1, 0, s.bServed⟩

def advance (d : Nat) (s : Ledger) (o : Offer) := applyGrant d s (choose d s o)

/-- The command ledger advances once on successful retirement. Only accepted
    rounds enter the service clock. Duplicate or refused receipts do not age A. -/
def commit (d : Nat) (expected current : Ledger) (o : Offer) (ok : Bool) :=
  install expected current (advance d expected o) ok

theorem stale_round (d : Nat) (old cur : Ledger) (o : Offer) (ok : Bool) (h : cur ≠ old) :
    commit d old cur o ok = ⟨cur,false⟩ := stale _ _ _ _ h
theorem refused_round (d : Nat) (old cur : Ledger) (o : Offer) :
    commit d old cur o false = ⟨cur,false⟩ := refused _ _ _

theorem epoch_advance (d : Nat) (s : Ledger) (o : Offer) :
    (advance d s o).epoch = s.epoch + 1 := by
  unfold advance
  cases choose d s o with
  | withB k => cases k <;> rfl
  | onlyA => rfl

theorem duplicate_round (d : Nat) (s : Ledger) (o : Offer) :
    commit d s (commit d s s o true).head o true = ⟨advance d s o,false⟩ := by
  apply competing
  intro eq
  have h := epoch_advance d s o
  rw [eq] at h
  omega

variable (d : Nat) (start : Ledger) (offers : Nat → Offer)

def state : Nat → Ledger
  | 0 => start
  | n+1 => let s := state n; (commit d s s (offers n) true).head

local notation "S" => state d start offers

theorem next (n : Nat) : S (n+1) = advance d (S n) (offers n) := by
  simp [state,commit,install]

/-- Even an infinite B stream can leave all three A inputs pending. -/
theorem no_opportunities (n : Nat) :
    let s := state d start (fun _ => ⟨0,none⟩) n
    s.remaining = start.remaining ∧ s.bServed = start.bServed + n := by
  induction n with
  | zero => simp [state]
  | succ n ih =>
    dsimp only at ih ⊢
    rw [next]
    simp [advance, choose, soloOK, applyGrant, ih.1, ih.2, Nat.add_assoc]

private theorem facts (d : Nat) (s : Ledger) (o : Offer) :
    let z := advance d s o
    z.remaining ≤ s.remaining ∧ s.bServed ≤ z.bServed ∧
    (s.bServed = z.bServed → z.skipped = 0) ∧
    (0 < s.remaining → z.remaining = s.remaining →
      z.skipped = min d (s.skipped+1) ∧ (d ≤ s.skipped → ¬ opportunity s.remaining o)) := by
  simp only [advance,choose]
  split
  · simp_all [applyGrant]
  split
  · cases h : o.mixed with
    | zero => omega
    | succ k => simp [applyGrant]; omega
  split <;> simp_all [applyGrant,opportunity] <;> omega

private theorem freshB (d : Nat) (s : Ledger) (o : Offer) (hd : 0 < d) (h : s.skipped = 0) :
    s.bServed < (advance d s o).bServed := by
  simp only [advance,choose]
  split
  · simp [applyGrant]
  split
  · cases o.mixed <;> simp [applyGrant]
  simp [h, Nat.not_le.mpr hd, applyGrant]

/-- Every two successful service rounds contain a B token, from every offset. -/
theorem recurringB (hd : 0 < d) (t n : Nat) :
    (S t).bServed + n ≤ (S (t+2*n)).bServed := by
  induction n with
  | zero => simp
  | succ n ih =>
    let i := t + 2*n
    have h₁ := facts d (S i) (offers i)
    have h₂ := facts d (S (i+1)) (offers (i+1))
    rw [← next] at h₁ h₂
    have hstep : (S i).bServed < (S (i+1+1)).bServed := by
      by_cases h : (S i).bServed = (S (i+1)).bServed
      · have hf := freshB d (S (i+1)) (offers (i+1)) hd (h₁.2.2.1 h)
        rw [← next] at hf
        omega
      · omega
    change (S t).bServed + n ≤ (S i).bServed at ih
    rw [show t + 2*(n+1) = i+1+1 by dsimp [i]; omega]
    omega

private theorem stall (t k : Nat) (h : 0 < (S t).remaining) :
    (S (t+k)).remaining ≤ (S t).remaining ∧
    ((S (t+k)).remaining = (S t).remaining → min d k ≤ (S (t+k)).skipped) := by
  induction k with
  | zero => simp
  | succ k ih =>
    have hs := facts d (S (t+k)) (offers (t+k))
    rw [← next] at hs
    rw [show t + (k+1) = t+k+1 by omega]
    constructor
    · exact Nat.le_trans hs.1 ih.1
    · intro eq
      have same : (S (t+k)).remaining = (S t).remaining := by omega
      have age := ih.2 same
      have stepAge := (hs.2.2.2 (by omega) (by omega)).1
      omega

private theorem dropAtOffer (t k : Nat) (h : 0 < (S t).remaining)
    (due : d ≤ k) (ho : (S (t+k)).remaining = 0 ∨ opportunity (S (t+k)).remaining (offers (t+k))) :
    (S (t+k+1)).remaining < (S t).remaining := by
  have wait := stall d start offers t k h
  have hs := facts d (S (t+k)) (offers (t+k))
  rw [← next] at hs
  apply Nat.lt_of_not_ge
  intro hn
  have eq : (S (t+k)).remaining = (S t).remaining := by omega
  have age := wait.2 eq
  rcases ho with hz | ho
  · omega
  exact (hs.2.2.2 (by omega) (by omega)).2 (by omega) ho

/-- An opportunity is a feasible *offer*, before scheduling. It may arrive
    arbitrarily late. Age stays saturated across B-only rounds. -/
theorem eventuallyA (recurs : ∀ t, ∃ u, t ≤ u ∧ ((S u).remaining = 0 ∨ opportunity (S u).remaining (offers u))) (t : Nat) :
    ∃ v, t ≤ v ∧ (S v).remaining = 0 := by
  generalize hr : (S t).remaining = left
  induction left using Nat.strongRecOn generalizing t with
  | ind left ih =>
    by_cases done : left = 0
    · exact ⟨t, Nat.le_refl _, by omega⟩
    obtain ⟨u,hu,ho⟩ := recurs (t+d)
    obtain ⟨k,rfl⟩ := Nat.exists_eq_add_of_le (show t ≤ u by omega)
    have less := dropAtOffer d start offers t k (by omega) (by omega) ho
    obtain ⟨v,hv,hz⟩ := ih _ (hr ▸ less) (t+k+1) rfl
    exact ⟨v,by omega,hz⟩

/-- With an offer in each W-round window, N remaining inputs finish within
    N*(D+W) successful rounds. This is a dispatch bound, not wall time. -/
theorem boundedA (w : Nat)
    (supply : ∀ t, ∃ j, j < w ∧ ((S (t+j)).remaining = 0 ∨ opportunity (S (t+j)).remaining (offers (t+j)))) (t : Nat) :
    ∃ v, t ≤ v ∧ v ≤ t + (S t).remaining * (d+w) ∧ (S v).remaining = 0 := by
  generalize hr : (S t).remaining = left
  induction left using Nat.strongRecOn generalizing t with
  | ind left ih =>
    by_cases done : left = 0
    · exact ⟨t, Nat.le_refl _, by omega, by omega⟩
    obtain ⟨j,hj,ho⟩ := supply (t+d)
    simp only [Nat.add_assoc] at ho
    have less := dropAtOffer d start offers t (d+j) (by omega) (by omega) ho
    let u := t+(d+j)+1
    have hl : (S u).remaining + 1 ≤ left := by dsimp [u]; omega
    obtain ⟨v,hu,hv,hz⟩ := ih (S u).remaining (by omega) u rfl
    have hb := Nat.mul_le_mul_right (d+w) hl
    rw [Nat.add_mul, Nat.one_mul] at hb
    have ut : t ≤ u := by dsimp [u]; omega
    have uw : u ≤ t + (d+w) := by dsimp [u]; omega
    exact ⟨v, by omega, by omega, hz⟩

/-- Finite-horizon version: the allocator need only reserve through completion
    of this suffix, even if B's complete stream would outgrow the arena. -/
private theorem finishWithin (w horizon : Nat)
    (supply : ∀ u, u+w ≤ horizon → ∃ j, j < w ∧
      ((S (u+j)).remaining = 0 ∨ opportunity (S (u+j)).remaining (offers (u+j)))) (t : Nat)
    (headroom : t + (S t).remaining * (d+w) ≤ horizon) :
    ∃ v, t ≤ v ∧ v ≤ horizon ∧ (S v).remaining = 0 := by
  generalize hr : (S t).remaining = left at headroom ⊢
  induction left using Nat.strongRecOn generalizing t with
  | ind left ih =>
    by_cases done : left = 0
    · exact ⟨t, by omega, by omega, by omega⟩
    have hunit := Nat.mul_le_mul_right (d+w) (show 1 ≤ left by omega)
    rw [Nat.one_mul] at hunit
    obtain ⟨j,hj,ho⟩ := supply (t+d) (by omega)
    simp only [Nat.add_assoc] at ho
    have less := dropAtOffer d start offers t (d+j) (by omega) (by omega) ho
    let u := t+(d+j)+1
    have hl : (S u).remaining + 1 ≤ left := by dsimp [u]; omega
    have hb := Nat.mul_le_mul_right (d+w) hl
    rw [Nat.add_mul, Nat.one_mul] at hb
    have uw : u ≤ t+(d+w) := by dsimp [u]; omega
    have ut : t ≤ u := by dsimp [u]; omega
    obtain ⟨v,hv,hend,hz⟩ := ih (S u).remaining (by omega) u rfl (by omega)
    exact ⟨v,by omega,hend,hz⟩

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

private theorem quote_ok (p : Lane) (r : Reading) (b left : Nat) (f : Bool)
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
private theorem agrees (n : Nat) :
    state d (startRound p) (issued p d read) n = (R n).ledger := by
  induction n with
  | zero => rfl
  | succ n ih => simp only [state,ih,run,Round.step,issued]

private theorem servesB (s : Ledger) (o : Offer) (noSolo : o.solo = none) :
    (advance d s o).bServed = s.bServed+1 := by
  simp only [advance,choose]
  split
  · rfl
  split
  · cases o.mixed <;> rfl
  simp [soloOK,noSolo,applyGrant]

private theorem b_le_round (n : Nat) : (R n).ledger.bServed ≤ n := by
  induction n with
  | zero => exact Nat.zero_le _
  | succ n ih =>
    simp only [run,Round.step,commit,install,ite_true,and_self,advance] at *
    generalize choose d _ _ = g
    cases g with
    | withB k => cases k <;> simp [applyGrant] <;> omega
    | onlyA => simp [applyGrant]; omega

private theorem miss_servesB (n : Nat)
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

private theorem room {horizon n : Nat} (h : Envelope p read horizon) (hn : n < horizon) :
    need p (read n).other (read n).cow (R n).ledger.bServed ≤ p.arena := by
  obtain ⟨ho,hc,_,_,_⟩ := h.readings n hn
  have hb := b_le_round p d read n
  have hp : pages (p.bStart+(R n).ledger.bServed+1) p.width ≤ pages (p.bStart+horizon+1) p.width :=
    Nat.div_le_div_right (by omega)
  have hr := h.reserve
  unfold need at *
  omega

private theorem cheap {horizon n : Nat} (h : Envelope p read horizon) (hn : n < horizon)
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

private theorem afterEdge (b : Nat) (hw : 2 ≤ p.width) (hit : boundary p b) :
    ¬ boundary p (b+1) := by
  unfold boundary at *
  rw [← Nat.add_assoc,Nat.add_mod,hit]
  simp [Nat.mod_eq_of_lt (show 1 < p.width by omega)]

def edgeWindow (p : Lane) : Nat :=
  if p.queueMax+p.path.ticks p.sizeMax+p.edgeExtra ≤ p.deadline then 1 else 2

def repayment (p : Path) : Nat := match p with | .mixed _ => 0 | .sequential .. => 1
def window (p : Lane) := edgeWindow p + repayment p.path

private theorem mixed_fresh (n : Nat) (hm : repayment p.path = 0) : (R n).fresh = true := by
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

private theorem freshWindow {horizon : Nat} (h : Envelope p read horizon) (t : Nat)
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
private def fixedCost (ticks : Nat) : ResourceContract := ⟨⟨1,0⟩,⟨0,ticks⟩⟩
private def toy : Lane :=
  ⟨8,12,21,3,10,2,1,1,1,6,2,10,.mixed (fixedCost 8)⟩
private def sample (_ : Nat) : Reading := ⟨2,1,1,1,true⟩
private def separate : Lane := { toy with path := .sequential (fixedCost 3) (fixedCost 5) }
private def offerReady (p : Lane) (t : Nat) : Bool :=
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

namespace CursorReserve

/-- The registry selects one of these paths at suffix admission. -/
inductive Family where
  | mixed | sequential
  deriving DecidableEq

def profile (f : Family) (capacity : Nat) (bStart : Nat := 21) (inputs : Nat := 3) : Lane :=
  { toy with arena := capacity, bStart := bStart, inputs := inputs, path := match f with
    | .mixed => toy.path
    | .sequential => separate.path }

def rounds : Family → Nat | .mixed => 3 | .sequential => 9

/-- Use the earlier ten-page example to locate the last live or owed B write.
    The universal proof below checks that the smaller result funds every step
    for every permitted reading and that a smaller arena can fail. -/
def reference (f : Family) := run (profile f toy.arena) 2 sample

def minimum (f : Family) : Nat :=
  let p := profile f toy.arena
  let beforeLast := reference f (rounds f - 1)
  need p p.otherMax p.cowMax beforeLast.ledger.bServed

theorem lastGrant (f : Family) :
    (∀ i : Fin (rounds f), 0 < (reference f i).ledger.remaining) ∧
    (reference f (rounds f)).ledger.remaining = 0 ∧
    toy.bStart + (reference f (rounds f - 1)).ledger.bServed =
      (match f with | .mixed => 23 | .sequential => 27) ∧
    (reference f (rounds f)).fresh = (match f with | .mixed => true | .sequential => false) := by
  cases f <;> decide

theorem cursorMinima : minimum .mixed = 8 ∧ minimum .sequential = 9 := by decide

def InBounds (r : Reading) : Prop :=
  r.other ≤ 2 ∧ r.cow ≤ 1 ∧ r.size ≤ 1 ∧ r.queued ≤ 1 ∧ r.legal = true

/-- Check each live B write, including the promised B after a last A-only
    grant. A last mixed grant already includes its B. Capacity after the
    suffix and its outstanding reservation is outside this certificate. -/
def FundedFinish (p : Lane) (read : Nat → Reading) : Prop :=
  ∃ n, (run p 2 read n).ledger.remaining = 0 ∧ ∀ i < n,
    need p (read i).other (read i).cow (run p 2 read i).ledger.bServed ≤ p.arena

def Guarantees (f : Family) (capacity : Nat) : Prop :=
  ∀ read, (∀ i < rounds f, InBounds (read i)) → FundedFinish (profile f capacity) read

/-- At each reachable ledger the full set of allowed readings agrees on the
    retirement. The sequential opening can have two different quotes. -/
private theorem transitionTable (f : Family) :
    ∀ (i : Fin (rounds f)) (o : Fin 3) (c sz q : Fin 2),
    let r : Reading := ⟨o,c,sz,q,true⟩
    let p := profile f (minimum f)
    let s := reference f i
    need p r.other r.cow s.ledger.bServed ≤ minimum f ∧
      s.step p 2 r = reference f (i.val+1) := by
  cases f <;> decide

private theorem fundedStep (f : Family) (cap : Nat) (large : minimum f ≤ cap)
    (s : Round) (r : Reading)
    (fits : need (profile f (minimum f)) r.other r.cow s.ledger.bServed ≤ minimum f) :
    s.step (profile f cap) 2 r = s.step (profile f (minimum f)) 2 r := by
  have fitsCap := Nat.le_trans fits large
  have eqReady : ready (profile f cap) r s.ledger.bServed s.fresh ↔
      ready (profile f (minimum f)) r s.ledger.bServed s.fresh := by
    constructor
    · rintro ⟨hf,hl,_,ht⟩; exact ⟨hf,hl,fits,ht⟩
    · rintro ⟨hf,hl,_,ht⟩; exact ⟨hf,hl,fitsCap,ht⟩
  simp only [Round.step,quote,eqReady]
  rfl

private theorem transition (f : Family) {cap i : Nat} (large : minimum f ≤ cap)
    (hi : i < rounds f) (r : Reading) (hr : InBounds r) :
    let p := profile f cap
    let s := reference f i
    need p r.other r.cow s.ledger.bServed ≤ cap ∧ s.step p 2 r = reference f (i+1) := by
  obtain ⟨o,c,sz,q,l⟩ := r
  obtain ⟨ho,hc,hs,hq,rfl⟩ := hr
  dsimp only at ho hc hs hq
  obtain ⟨fits,step⟩ := transitionTable f ⟨i,hi⟩ ⟨o,by omega⟩ ⟨c,by omega⟩
    ⟨sz,by omega⟩ ⟨q,by omega⟩
  exact ⟨Nat.le_trans fits large,(fundedStep f cap large _ _ fits).trans step⟩

theorem followsCursor (f : Family) {cap : Nat} (large : minimum f ≤ cap)
    (read : Nat → Reading) (n : Nat) (hn : n ≤ rounds f)
    (valid : ∀ i < n, InBounds (read i)) :
    run (profile f cap) 2 read n = reference f n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    change (run _ 2 read n).step _ 2 (read n) = _
    rw [ih (by omega) (fun i hi => valid i (by omega))]
    exact (transition f large (by omega) _ (valid n (by omega))).2

private theorem enough (f : Family) {cap : Nat} (large : minimum f ≤ cap) :
    Guarantees f cap := by
  intro read valid
  have same (i : Nat) (hi : i ≤ rounds f) :=
    followsCursor f large read i hi (fun t ht => valid t (by omega))
  refine ⟨rounds f,?_,?_⟩
  · rw [same _ (Nat.le_refl _)]
    exact (lastGrant f).2.1
  · intro i hi
    rw [same i (by omega)]
    exact (transition f large hi _ (valid i hi)).1

private theorem maximumLoad (i : Nat) : InBounds (sample i) := by
  dsimp [InBounds,sample]; decide

private theorem entryFloor (f : Family) {cap : Nat}
    (finish : FundedFinish (profile f cap) sample) : 8 ≤ cap := by
  obtain ⟨n,done,paid⟩ := finish
  cases n with
  | zero => contradiction
  | succ n =>
    have initial := paid 0 (Nat.zero_lt_succ _)
    simpa [need,profile,run,startRound,sample,toy,pages] using initial

/-- With eight occupied pages, the sequential prefix has two A inputs left
    when B first needs position 24. No funded continuation can cross it. -/
private theorem sequentialEightFails : ¬ FundedFinish (profile .sequential 8) sample := by
  intro ⟨n,done,paid⟩
  by_cases h : n < 5
  · have pending : ∀ i : Fin 5, (run (profile .sequential 8) 2 sample i).ledger.remaining ≠ 0 := by decide
    exact pending ⟨n,h⟩ done
  · have atOpening := paid 4 (by omega)
    change 9 ≤ 8 at atOpening
    omega

/-- Executable lower-bound witness. All four preceding commands fit, and
    position 24 is the next actual B write with two A inputs still pending. -/
theorem sequentialOpening :
    let p := profile .sequential 8
    let s := run p 2 sample 4
    (∀ i : Fin 4, need p 2 1 (run p 2 sample i).ledger.bServed ≤ 8) ∧
    s.ledger.remaining = 2 ∧ p.bStart + s.ledger.bServed = 24 ∧
    boundary p s.ledger.bServed ∧ need p 2 1 s.ledger.bServed = 9 := by decide

theorem guarantee_iff (f : Family) (cap : Nat) : Guarantees f cap ↔ minimum f ≤ cap := by
  refine ⟨?_,enough f⟩
  intro certified
  have finish := certified sample (fun i _ => maximumLoad i)
  have floor := entryFloor f finish
  cases f with
  | mixed => exact floor
  | sequential =>
    change 9 ≤ cap
    by_cases h : cap = 8
    · subst cap; exact False.elim (sequentialEightFails finish)
    · omega

theorem eitherPath_iff (cap : Nat) : (∀ f, Guarantees f cap) ↔ 9 ≤ cap := by
  constructor
  · intro both; exact (guarantee_iff .sequential cap).mp (both .sequential)
  · intro h f
    apply (guarantee_iff f cap).mpr
    cases f <;> simp only [cursorMinima.1,cursorMinima.2] <;> omega

/-- With no queue at an opening, three mixed grants write three B positions.
    Three standalone A grants each follow two B services and the last owes B. -/
def span : Family → Nat | .mixed => 3 | .sequential => 7

def minimumAt (f : Family) (bStart : Nat) := 5 + pages (bStart + span f) 8

def guaranteesAt (f : Family) (bStart cap : Nat) : Prop :=
  ∀ read, (∀ i < rounds f + 1, InBounds (read i)) → FundedFinish (profile f cap bStart) read

private def initial : Round := ⟨⟨0,3,0,0⟩,true⟩

/-- Project a funded dispatch onto its page offset. Use the actual quote,
    chooser and retirement at the same size and queue, with enough space for
    this one command. The induction below discharges that space obligation. -/
private def offsetStep (f : Family) (offset : Nat) (s : Round) (size queued : Nat) :=
  let cap := need (profile f 0 offset) 0 0 s.ledger.bServed
  s.step (profile f cap offset) 2 ⟨0,0,size,queued,true⟩

private theorem projectStep (f : Family) (bStart cap : Nat) (s : Round) (r : Reading)
    (live : r.legal = true)
    (fits : need (profile f cap bStart) r.other r.cow s.ledger.bServed ≤ cap) :
    s.step (profile f cap bStart) 2 r = offsetStep f (bStart % 8) s r.size r.queued := by
  let offset := bStart % 8
  let refCap := need (profile f 0 offset) 0 0 s.ledger.bServed
  let ref := profile f refCap offset
  let clean : Reading := ⟨0,0,r.size,r.queued,true⟩
  have phase : boundary (profile f cap bStart) s.ledger.bServed ↔ boundary ref s.ledger.bServed := by
    change (bStart + _) % 8 = 0 ↔ (bStart % 8 + _) % 8 = 0
    rw [Nat.mod_add_mod]
  have ok : ready (profile f cap bStart) r s.ledger.bServed s.fresh ↔
      ready ref clean s.ledger.bServed s.fresh := by
    unfold ready
    simp only [phase]
    constructor
    · rintro ⟨fresh,_,_,time⟩; exact ⟨fresh,rfl,Nat.le_refl _,time⟩
    · rintro ⟨fresh,_,_,time⟩; exact ⟨fresh,live,fits,time⟩
  change s.step _ 2 r = s.step ref 2 clean
  simp only [Round.step,quote,ok,phase]
  rfl

private def successors (f : Family) (offset : Nat) (s : Round) : List Round :=
  [offsetStep f offset s 0 0, offsetStep f offset s 0 1,
   offsetStep f offset s 1 0, offsetStep f offset s 1 1].eraseDups

private theorem successorMem (f : Family) (offset : Nat) (s : Round)
    (r : Reading) (valid : InBounds r) :
    offsetStep f offset s r.size r.queued ∈ successors f offset s := by
  obtain ⟨_,_,hs,hq,_⟩ := valid
  rcases (show r.size = 0 ∨ r.size = 1 by omega) with hs|hs <;>
    rcases (show r.queued = 0 ∨ r.queued = 1 by omega) with hq|hq <;>
    simp [successors,List.mem_eraseDups,hs,hq]

/-- Check the peak before every grant. Terminate as soon as A finishes.
    At each new round both queue values are available again. -/
private def covered (f : Family) (offset : Nat) : Nat → Round → Bool
  | 0, s => decide (s.ledger.remaining = 0)
  | k+1, s => decide (s.ledger.remaining = 0) ||
      (decide (5 + pages (offset+s.ledger.bServed+1) 8 ≤ minimumAt f offset) &&
       (successors f offset s).all (covered f offset k))

private theorem allOffsetsCovered (f : Family) :
    ∀ o : Fin 8, covered f o (rounds f + 1) initial = true := by
  cases f <;> decide

private theorem profileNeed (f : Family) (cap bStart other cow b : Nat) :
    need (profile f cap bStart) other cow b = other+cow+2+pages (bStart+b+1) 8 := by
  simp [need,profile,toy,pages]

private theorem liftRoom (f : Family) (bStart cap b : Nat) (r : Reading) (valid : InBounds r)
    (large : minimumAt f bStart ≤ cap)
    (room : 5 + pages (bStart % 8 + b + 1) 8 ≤ minimumAt f (bStart % 8)) :
    need (profile f cap bStart) r.other r.cow b ≤ cap := by
  obtain ⟨ho,hc,_,_,_⟩ := valid
  rw [profileNeed]
  simp only [minimumAt,pages] at room large ⊢
  omega

private theorem coveredFinishes (f : Family) (bStart cap : Nat) (large : minimumAt f bStart ≤ cap)
    (read : Nat → Reading) (valid : ∀ i < rounds f + 1, InBounds (read i)) (fuel t : Nat)
    (ht : t + fuel ≤ rounds f + 1)
    (cover : covered f (bStart % 8) fuel (run (profile f cap bStart) 2 read t) = true) :
    ∃ n, t ≤ n ∧ n ≤ t+fuel ∧ (run (profile f cap bStart) 2 read n).ledger.remaining = 0 ∧
      ∀ i, t ≤ i → i < n → need (profile f cap bStart) (read i).other (read i).cow
        (run (profile f cap bStart) 2 read i).ledger.bServed ≤ cap := by
  induction fuel generalizing t with
  | zero =>
    exact ⟨t,by omega,by omega,of_decide_eq_true cover,by intros; omega⟩
  | succ fuel ih =>
    simp only [covered,Bool.or_eq_true,Bool.and_eq_true,decide_eq_true_eq,List.all_eq_true] at cover
    rcases cover with done | ⟨room,children⟩
    · exact ⟨t,by omega,by omega,done,by intros; omega⟩
    · have vr := valid t (by omega)
      have paid := liftRoom f bStart cap _ _ vr large room
      have next := children _ (successorMem f (bStart % 8) _ _ vr)
      rw [← projectStep f bStart cap _ _ vr.2.2.2.2 paid] at next
      obtain ⟨n,hn,limit,done,fees⟩ := ih (t+1) (by omega) next
      refine ⟨n,by omega,by omega,done,?_⟩
      intro i first last
      by_cases now : i = t
      · subst i; exact paid
      · exact fees i (by omega) last

private def zeroQueue (f : Family) (offset : Nat) : Nat → Round
  | 0 => initial
  | n+1 => offsetStep f offset (zeroQueue f offset n) 1 0

private theorem witnessPrefix (f : Family) :
    ∀ o : Fin 8, (∀ i : Fin (rounds f), (zeroQueue f o i).ledger.remaining ≠ 0) ∧
      (zeroQueue f o (rounds f)).ledger.remaining = 0 ∧
      (zeroQueue f o (rounds f - 1)).ledger.bServed + 1 = span f := by
  cases f <;> decide

private def peakLoad (_ : Nat) : Reading := ⟨2,1,1,0,true⟩

private theorem witnessFloor (f : Family) (bStart cap : Nat)
    (finish : FundedFinish (profile f cap bStart) peakLoad) : minimumAt f bStart ≤ cap := by
  obtain ⟨n,done,paid⟩ := finish
  let o : Fin 8 := ⟨bStart % 8,Nat.mod_lt _ (by decide)⟩
  have same (i : Nat) (hi : i ≤ n) :
      run (profile f cap bStart) 2 peakLoad i = zeroQueue f o i := by
    induction i with
    | zero => rfl
    | succ i ih =>
      change (run _ 2 peakLoad i).step _ 2 (peakLoad i) = _
      rw [projectStep f bStart cap _ _ rfl (paid i (by omega)),ih (by omega)]
      rfl
  obtain ⟨pending,_,writes⟩ := witnessPrefix f o
  have last : rounds f - 1 < n := by
    have enoughRounds : rounds f ≤ n := by
      apply Nat.le_of_not_lt
      intro h
      exact pending ⟨n,by omega⟩ (same n (by omega) ▸ done)
    have pos : 0 < rounds f := by cases f <;> decide
    omega
  have charge := paid (rounds f - 1) last
  rw [same _ (by omega)] at charge
  rw [profileNeed, Nat.add_assoc bStart, writes] at charge
  exact charge

/-- Exact total arena for every starting cursor and independently changing
    in-envelope readings. One zero-queue, peak-occupancy trace proves necessity. -/
theorem guaranteeAt_iff (f : Family) (bStart cap : Nat) :
    guaranteesAt f bStart cap ↔ minimumAt f bStart ≤ cap := by
  constructor
  · intro h; exact witnessFloor f bStart cap (h peakLoad (fun _ _ => by dsimp [InBounds,peakLoad]; decide))
  · intro large read valid
    obtain ⟨n,_,_,done,fees⟩ := coveredFinishes f bStart cap large read valid (rounds f + 1) 0 (by omega)
      (allOffsetsCovered f ⟨bStart % 8,Nat.mod_lt _ (by decide)⟩)
    exact ⟨n,done,fun i hi => fees i (Nat.zero_le _) hi⟩

/-- The base page number translates the total one-for-one. The next page is
    required at offsets 6–7 for mixed and 2–7 for sequential service. -/
theorem minimumByOffset (f : Family) (bStart : Nat) :
    minimumAt f bStart = bStart / 8 + 6 +
      (if bStart % 8 ≥ (match f with | .mixed => 6 | .sequential => 2) then 1 else 0) := by
  cases f <;> simp only [minimumAt,span,pages] <;> split <;> omega

theorem cursor23Opening :
    let p := profile .mixed 9 23
    let free := run p 2 peakLoad
    let busy := run p 2 sample
    (free 2).ledger.remaining = 1 ∧ (free 3).ledger.remaining = 0 ∧
    (busy 2).ledger.remaining = 2 ∧ (busy 3).ledger.remaining = 1 ∧
    (busy 4).ledger.remaining = 0 ∧
    (free 3).ledger.bServed = 3 ∧ (busy 4).ledger.bServed = 4 ∧
    let solo := run (profile .sequential 9 23) 2 sample 9
    solo.ledger.remaining = 0 ∧ solo.fresh = false ∧ 23 + solo.ledger.bServed = 29 := by decide

namespace Suffix

/-- Last possible grant position. At a busy opening the next position is
    ordinary. After a grant the next eligible position is one or two ahead. -/
def late (x : Nat) := if x % 8 = 0 then x+1 else x
def stride : Family → Nat | .mixed => 1 | .sequential => 2
def last (f : Family) : Nat → Nat → Nat
  | 0, candidate => late candidate
  | k+1, candidate => last f k (late candidate + stride f)

def unpaidSkips (f : Family) (skipped : Nat) : Nat :=
  match f with | .mixed => 0 | .sequential => 2-skipped

/-- k counts the inputs after the first. The final sequential reservation
    includes B at the last grant position, even before B consumes it. -/
def minimumPages (f : Family) (b k : Nat) :=
  3 + pages (12+(k+1)) 8 + pages (last f k (b+unpaidSkips f 0)+1) 8

private theorem late_ge (x : Nat) : x ≤ late x := by simp [late]; split <;> omega
private theorem late_mono {x y : Nat} (h : x ≤ y) : late x ≤ late y := by
  by_cases eq : x = y
  · simp [eq]
  · unfold late; split <;> split <;> omega

private theorem last_ge (f : Family) (k x : Nat) : x ≤ last f k x := by
  induction k generalizing x with
  | zero => exact late_ge x
  | succ k ih => exact Nat.le_trans (by have := late_ge x; omega) (ih (late x + stride f))

private theorem last_mono (f : Family) (k : Nat) {x y : Nat} (h : x ≤ y) :
    last f k x ≤ last f k y := by
  induction k generalizing x y with
  | zero => exact late_mono h
  | succ k ih => exact ih (Nat.add_le_add_right (late_mono h) _)

private theorem last_delay (f : Family) (k x : Nat) (edge : x % 8 = 0) :
    last f k (x+1) = last f k x := by
  have off : (x+1) % 8 ≠ 0 := by omega
  cases k <;> simp [last,late,off,edge]

private def pos (b : Nat) (s : Round) := b + s.ledger.bServed
private def frontier (f : Family) (b : Nat) (s : Round) :=
  match s.ledger.remaining with
  | 0 => match f with | .mixed => pos b s - 1 | .sequential => pos b s
  | k+1 => last f k (pos b s + unpaidSkips f s.ledger.skipped)

private def coherent (f : Family) (s : Round) : Prop :=
  s.fresh = true ∨ (f = .sequential ∧ s.ledger.skipped = 0)

private def bOnly (s : Round) : Round :=
  ⟨⟨s.ledger.epoch+1,s.ledger.remaining,min 2 (s.ledger.skipped+1),s.ledger.bServed+1⟩,true⟩
private def grant (f : Family) (s : Round) : Round :=
  ⟨⟨s.ledger.epoch+1,s.ledger.remaining-1,0,
    s.ledger.bServed + (match f with | .mixed => 1 | .sequential => 0)⟩,
    match f with | .mixed => true | .sequential => false⟩

private theorem dispatch (f : Family) (cap b n : Nat) (s : Round) (r : Reading)
    (pending : s.ledger.remaining ≠ 0) (coh : coherent f s) (valid : InBounds r)
    (paid : need (profile f cap b n) r.other r.cow s.ledger.bServed ≤ cap) :
    s.step (profile f cap b n) 2 r =
      (if unpaidSkips f s.ledger.skipped = 0 ∧ (pos b s % 8 ≠ 0 ∨ r.queued = 0)
        then grant f s else bOnly s) := by
  let p := profile f cap b n
  let z := pos b s
  have ticks : p.path.ticks r.size = 8 := by
    cases f <;> simp [p,profile,toy,separate,Path.ticks,fixedCost,ResourceContract.compose,AffineBound.apply]
  have on : ready p r s.ledger.bServed s.fresh ↔
      s.fresh = true ∧ (z % 8 ≠ 0 ∨ r.queued = 0) := by
    unfold ready
    rw [ticks]
    change (_ ∧ _ ∧ _ ∧ r.queued+8+(if z % 8 = 0 then 2 else 0) ≤ 10) ↔ _
    have hq := valid.2.2.2.1
    have fits : need p r.other r.cow s.ledger.bServed ≤ p.arena := paid
    simp only [valid.2.2.2.2,fits,true_and]
    split <;> simp_all <;> omega
  change s.step p 2 r = _
  by_cases hr : ready p r s.ledger.bServed s.fresh
  · obtain ⟨_,timely⟩ := on.mp hr
    have safe := (quote_ok p r s.ledger.bServed s.ledger.remaining s.fresh hr (by omega))
    cases f with
    | mixed =>
      have unit : (quote p r s.ledger.bServed s.fresh).mixed = 1 := by
        simp only [quote,hr,↓reduceIte]; rfl
      change pos b s % 8 ≠ 0 ∨ r.queued = 0 at timely
      simp [Round.step,commit,install,advance,choose,unit,pending,grant,applyGrant,
        unpaidSkips,show 1 ≤ s.ledger.remaining by omega,timely]
    | sequential =>
      have noMixed : (quote p r s.ledger.bServed s.fresh).mixed = 0 := by simp only [quote,hr,↓reduceIte]; rfl
      have solo : soloOK (quote p r s.ledger.bServed s.fresh) = true := by simpa [opportunity,noMixed] using safe
      change pos b s % 8 ≠ 0 ∨ r.queued = 0 at timely
      have due : 2 - s.ledger.skipped = 0 ↔ 2 ≤ s.ledger.skipped := by omega
      by_cases age : 2 ≤ s.ledger.skipped <;>
        simp [Round.step,commit,install,advance,choose,noMixed,solo,pending,age,unpaidSkips,
          due,timely,applyGrant,grant,bOnly]
  · have off : ¬ (unpaidSkips f s.ledger.skipped = 0 ∧ (z % 8 ≠ 0 ∨ r.queued = 0)) := by
      rintro ⟨due,timely⟩
      apply hr
      apply on.mpr
      refine ⟨?_,timely⟩
      rcases coh with fresh | ⟨rfl,age⟩
      · exact fresh
      · simp [unpaidSkips,age] at due
    change ¬ (unpaidSkips f s.ledger.skipped = 0 ∧ (pos b s % 8 ≠ 0 ∨ r.queued = 0)) at off
    simp [Round.step,commit,install,advance,choose,quote,hr,pending,soloOK,off,applyGrant,bOnly]

private theorem current_le (f : Family) (b : Nat) (s : Round) (pending : s.ledger.remaining ≠ 0) :
    pos b s ≤ frontier f b s := by
  cases h : s.ledger.remaining with
  | zero => contradiction
  | succ k =>
    simp only [frontier,h]
    exact Nat.le_trans (Nat.le_add_right ..) (last_ge ..)

private theorem moveGrant (f : Family) (b : Nat) (s : Round)
    (pending : s.ledger.remaining ≠ 0) (due : unpaidSkips f s.ledger.skipped = 0) :
    frontier f b (grant f s) ≤ frontier f b s ∧
    (pos b s % 8 ≠ 0 → frontier f b (grant f s) = frontier f b s) ∧
    ((grant f s).ledger.remaining = 0 → frontier f b (grant f s) = pos b s) := by
  cases h : s.ledger.remaining with
  | zero => contradiction
  | succ k =>
    cases k with
    | zero =>
      have finalPos : frontier f b (grant f s) = pos b s := by
        cases f <;> simp [frontier,grant,h,pos]
      have old : frontier f b s = late (pos b s) := by simp [frontier,h,due,last]
      rw [finalPos,old]
      exact ⟨late_ge _,fun off => by simp [late,off],fun _ => rfl⟩
    | succ k =>
      have next : frontier f b (grant f s) = last f k (pos b s + stride f) := by
        cases f <;> simp [frontier,grant,h,pos,stride,unpaidSkips,Nat.add_assoc]
      rw [next]
      simp only [frontier,h,due,Nat.add_zero,last]
      exact ⟨last_mono f k (Nat.add_le_add_right (late_ge _) _),
        fun off => by simp [late,off],by simp [grant,h]⟩

private theorem moveB (f : Family) (b : Nat) (s : Round) (pending : s.ledger.remaining ≠ 0)
    (miss : unpaidSkips f s.ledger.skipped ≠ 0 ∨ pos b s % 8 = 0) :
    frontier f b (bOnly s) = frontier f b s := by
  cases h : s.ledger.remaining with
  | zero => contradiction
  | succ k =>
    have hb : (bOnly s).ledger.remaining = k+1 := h
    simp only [frontier,hb,h]
    by_cases due : unpaidSkips f s.ledger.skipped = 0
    · have edge := miss.resolve_left (by simpa using due)
      have due' : unpaidSkips f (bOnly s).ledger.skipped = 0 := by
        cases f <;> simp [unpaidSkips,bOnly] at * <;> omega
      simp only [due,due',Nat.add_zero]
      have next : pos b (bOnly s) = pos b s + 1 := by simp [pos,bOnly,Nat.add_assoc]
      rw [next,last_delay f k _ edge]
    · congr 1
      cases f <;> simp [unpaidSkips,pos,bOnly] at * <;> omega

private def credits (f : Family) (remaining : Nat) : Nat :=
  match f with | .mixed => 1 | .sequential => remaining

private structure Movement (f : Family) (b q : Nat) (s next : Round) : Prop where
  valid : coherent f next
  bound : frontier f b next ≤ frontier f b s
  tight : q = 1 → frontier f b next = frontier f b s
  finalPos : next.ledger.remaining = 0 → frontier f b next = pos b s
  clock : credits f next.ledger.remaining + pos b s + 1 = credits f s.ledger.remaining + pos b next

private theorem movement (f : Family) (cap b n : Nat) (s : Round) (r : Reading)
    (pending : s.ledger.remaining ≠ 0) (coh : coherent f s) (valid : InBounds r)
    (paid : need (profile f cap b n) r.other r.cow s.ledger.bServed ≤ cap) :
    Movement f b r.queued s (s.step (profile f cap b n) 2 r) := by
  rw [dispatch f cap b n s r pending coh valid paid]
  split
  · rename_i yes
    obtain ⟨bound,tight,finish⟩ := moveGrant f b s pending yes.1
    refine ⟨?_,bound,fun busy => tight (yes.2.resolve_right (by omega)),finish,?_⟩
    · cases f <;> simp [coherent,grant]
    · cases f <;> simp [credits,grant,pos] <;> omega
  · rename_i no
    have miss : unpaidSkips f s.ledger.skipped ≠ 0 ∨ pos b s % 8 = 0 := by
      by_cases due : unpaidSkips f s.ledger.skipped = 0
      · right; apply Decidable.byContradiction; intro off; exact no ⟨due,Or.inl off⟩
      · exact Or.inl due
    have same := moveB f b s pending miss
    exact ⟨Or.inl rfl,Nat.le_of_eq same,fun _ => same,fun h => False.elim (pending h),
      by simp [bOnly,pos,Nat.add_assoc]⟩

def total (f : Family) (b : Nat) : Nat → Nat
  | 0 => 0
  | k+1 => minimumPages f b k

/-- Worst successful retirement count through the final A grant. -/
def horizon (f : Family) (b : Nat) : Nat → Nat
  | 0 => 0
  | k+1 => last f k (b+unpaidSkips f 0) + credits f (k+1) - b

def GuaranteesAll (f : Family) (b n cap : Nat) : Prop :=
  ∀ read, (∀ t < horizon f b n, InBounds (read t)) → FundedFinish (profile f cap b n) read

private theorem funded (f : Family) (cap b k : Nat) (large : minimumPages f b k ≤ cap)
    (r : Reading) (vr : InBounds r) (s : Round)
    (fits : pos b s ≤ last f k (b+unpaidSkips f 0)) :
    need (profile f cap b (k+1)) r.other r.cow s.ledger.bServed ≤ cap := by
  obtain ⟨ho,hc,_,_,_⟩ := vr
  change r.other+r.cow+pages (12+(k+1)) 8+pages (pos b s+1) 8 ≤ cap
  unfold minimumPages at large
  have hp : pages (pos b s+1) 8 ≤ pages (last f k (b+unpaidSkips f 0)+1) 8 :=
    Nat.div_le_div_right (by omega)
  omega

theorem completesBy (f : Family) (b k cap : Nat) (large : minimumPages f b k ≤ cap)
    (read : Nat → Reading) (valid : ∀ t < horizon f b (k+1), InBounds (read t)) :
    ∃ t, t ≤ horizon f b (k+1) ∧ (run (profile f cap b (k+1)) 2 read t).ledger.remaining = 0 ∧
      ∀ i < t, (run (profile f cap b (k+1)) 2 read i).ledger.remaining ≠ 0 ∧
      need (profile f cap b (k+1)) (read i).other (read i).cow
        (run (profile f cap b (k+1)) 2 read i).ledger.bServed ≤ cap := by
  let p := profile f cap b (k+1)
  let trace := run p 2 read
  let goal := last f k (b+unpaidSkips f 0)
  have walk (fuel t : Nat) (budget : t+fuel ≤ horizon f b (k+1))
      (rank : goal+credits f (trace t).ledger.remaining - pos b (trace t) ≤ fuel)
      (coh : coherent f (trace t)) (bound : frontier f b (trace t) ≤ goal)
      (paid : ∀ i < t, (trace i).ledger.remaining ≠ 0 ∧
        need p (read i).other (read i).cow (trace i).ledger.bServed ≤ cap) :
      ∃ u, u ≤ horizon f b (k+1) ∧ (trace u).ledger.remaining = 0 ∧ ∀ i < u,
        (trace i).ledger.remaining ≠ 0 ∧ need p (read i).other (read i).cow (trace i).ledger.bServed ≤ cap := by
    induction fuel generalizing t with
    | zero =>
      by_cases done : (trace t).ledger.remaining = 0
      · exact ⟨t,by omega,done,paid⟩
      · have atPos := Nat.le_trans (current_le f b _ done) bound
        have positive : 0 < credits f (trace t).ledger.remaining := by cases f <;> simp [credits] <;> omega
        omega
    | succ fuel ih =>
      by_cases done : (trace t).ledger.remaining = 0
      · exact ⟨t,by omega,done,paid⟩
      have atPos := Nat.le_trans (current_le f b _ done) bound
      have vr := valid t (by omega)
      have room := funded f cap b k large _ vr _ atPos
      have step : Movement f b (read t).queued (trace t) (trace (t+1)) := movement f cap b _ _ _ done coh vr room
      apply ih (t+1) (by omega) (by have := step.clock; omega) step.valid (Nat.le_trans step.bound bound)
      intro i hi
      by_cases now : i = t
      · subst i; exact ⟨done,room⟩
      · exact paid i (by omega)
  exact walk (horizon f b (k+1)) 0 (by simp) (by simp [horizon,trace,p,run,startRound,profile,toy,pos,goal])
    (Or.inl rfl) (by simp [frontier,trace,p,run,startRound,profile,toy,pos,goal]) (by intros; omega)

private theorem necessary (f : Family) (b k cap : Nat)
    (finish : FundedFinish (profile f cap b (k+1)) sample) : minimumPages f b k ≤ cap := by
  let p := profile f cap b (k+1)
  let trace := run p 2 sample
  let goal := last f k (b+unpaidSkips f 0)
  obtain ⟨n,done,paid⟩ := finish
  have follow (i : Nat) (hi : i ≤ n) : minimumPages f b k ≤ cap ∨
      (coherent f (trace i) ∧ frontier f b (trace i) = goal ∧ (trace i).ledger.remaining ≠ 0) := by
    induction i with
    | zero =>
      exact Or.inr ⟨Or.inl rfl,by simp [frontier,trace,p,run,startRound,profile,toy,pos,goal],Nat.succ_ne_zero _⟩
    | succ i ih =>
      obtain result | ⟨coh,eq,pending⟩ := ih (by omega)
      · exact Or.inl result
      have room := paid i (by omega)
      have step : Movement f b 1 (trace i) (trace (i+1)) :=
        movement f cap b _ _ (sample i) pending coh (maximumLoad _) room
      have next := (step.tight rfl).trans eq
      by_cases finalA : (trace (i+1)).ledger.remaining = 0
      · have atLast := (step.finalPos finalA).symm.trans next
        change 3+pages (12+(k+1)) 8+pages (pos b (trace i)+1) 8 ≤ cap at room
        rw [atLast] at room
        exact Or.inl room
      · exact Or.inr ⟨step.valid,next,finalA⟩
  exact (follow n (Nat.le_refl _)).resolve_right (fun h => h.2.2 done)

/-- Exact reservation over every legal schedule, at every length and phase.
    For an empty suffix there is no command or owed B in this admission. -/
theorem capacity_iff (f : Family) (b n cap : Nat) : GuaranteesAll f b n cap ↔ total f b n ≤ cap := by
  cases n with
  | zero => exact ⟨fun _ => Nat.zero_le _,fun _ _ _ => ⟨0,rfl,by intros; omega⟩⟩
  | succ k =>
    refine ⟨fun h => necessary f b k cap (h sample (fun t _ => maximumLoad t)),?_⟩
    intro large read valid
    obtain ⟨t,_,done,paid⟩ := completesBy f b k cap large read valid
    exact ⟨t,done,fun i hi => (paid i hi).2⟩

/-- Count ordinary positions strictly before x, then invert their rank. -/
def ordinaryBefore (x : Nat) := x - (x+7)/8
def ordinaryAt (rank : Nat) := rank + rank/7 + 1

theorem mixedLast (k x : Nat) :
    last .mixed k x = ordinaryAt (ordinaryBefore x + k) := by
  induction k generalizing x with
  | zero =>
    simp only [last,Nat.add_zero,ordinaryBefore,ordinaryAt,late]
    split <;> omega
  | succ k ih =>
    have next : ordinaryBefore (late x+1) = ordinaryBefore x+1 := by
      unfold ordinaryBefore late; split <;> omega
    simp only [last,stride,ih,next]
    congr 1; omega

/-- A missed eligible even position shifts every later sequential candidate
    to odd. Before that shift the k+1 candidates are x,x+2,...,x+2k. -/
def sequentialDelay (k x : Nat) :=
  if x%2 = 0 ∧ (x+7)/8 ≤ (x+2*k)/8 then 1 else 0

theorem sequentialLast (k x : Nat) :
    last .sequential k x = x+2*k+sequentialDelay k x := by
  induction k generalizing x with
  | zero =>
    simp only [last,late,sequentialDelay,Nat.mul_zero,Nat.add_zero]
    split <;> split <;> omega
  | succ k ih =>
    simp only [last,stride,ih,late,sequentialDelay]
    split <;> split <;> split <;> omega

theorem sequentialPages (b k : Nat) :
    minimumPages .sequential b k =
    3 + pages (12+(k+1)) 8 + pages (b+2*(k+1)+1) 8 := by
  simp only [minimumPages,unpaidSkips,Nat.sub_zero,sequentialLast,sequentialDelay,pages]
  split <;> omega

def mixedDelay (b n : Nat) := (n - (8-b%8)%8 + 6)/7

theorem mixedPages (b k : Nat) :
    minimumPages .mixed b k = 3 + pages (12+(k+1)) 8 +
      pages (b+(k+1)+mixedDelay b (k+1)) 8 := by
  simp only [minimumPages,unpaidSkips,Nat.add_zero,mixedLast,ordinaryAt,ordinaryBefore,mixedDelay]
  congr 2 <;> omega

theorem roundsByPath (b k : Nat) :
    horizon .mixed b (k+1) = k+1+mixedDelay b (k+1) ∧
    horizon .sequential b (k+1) = 3*(k+1)+sequentialDelay k (b+2) := by
  simp only [horizon,unpaidSkips,Nat.sub_zero,Nat.add_zero,credits,mixedLast,sequentialLast,
    ordinaryAt,ordinaryBefore,mixedDelay]
  constructor <;> omega

/-- The legal maximum-occupancy, one-tick queue realizes the last possible
    retirement at any funded capacity. -/
theorem busyAttainsHorizon (f : Family) (b k cap : Nat) (large : minimumPages f b k ≤ cap) :
    let trace := run (profile f cap b (k+1)) 2 sample
    (trace (horizon f b (k+1))).ledger.remaining = 0 ∧
    ∀ i < horizon f b (k+1), (trace i).ledger.remaining ≠ 0 := by
  let trace := run (profile f cap b (k+1)) 2 sample
  let goal := last f k (b+unpaidSkips f 0)
  obtain ⟨t,_,done,paid⟩ := completesBy f b k cap large sample (fun i _ => maximumLoad i)
  have follow (i : Nat) (hi : i ≤ t) : coherent f (trace i) ∧ frontier f b (trace i) = goal ∧
      i + credits f (trace i).ledger.remaining + b = credits f (k+1) + pos b (trace i) := by
    induction i with
    | zero => exact ⟨Or.inl rfl,by simp [frontier,trace,run,startRound,profile,toy,pos,goal],
        by simp [trace,run,startRound,profile,toy,pos]⟩
    | succ i ih =>
      obtain ⟨coh,eq,time⟩ := ih (by omega)
      obtain ⟨pending,room⟩ := paid i (by omega)
      have step : Movement f b 1 (trace i) (trace (i+1)) :=
        movement f cap b _ _ (sample i) pending coh (maximumLoad _) room
      exact ⟨step.valid,(step.tight rfl).trans eq,by have := step.clock; omega⟩
  obtain ⟨_,eq,time⟩ := follow t (Nat.le_refl _)
  change (trace t).ledger.remaining = 0 at done
  have positive : t ≠ 0 := by intro zero; subst t; exact Nat.succ_ne_zero k done
  have finishTime : t = horizon f b (k+1) := by
    change t = goal + credits f (k+1) - b
    cases f <;> simp only [frontier,done,credits] at eq time ⊢ <;> omega
  exact ⟨finishTime ▸ done,fun i hi => (paid i (by omega)).1⟩

theorem threeInputSpecialization (f : Family) (b : Nat) : total f b 3 = minimumAt f b := by
  cases f with
  | mixed =>
    rw [total,mixedPages]
    simp only [minimumAt,span,mixedDelay,pages]
    omega
  | sequential =>
    rw [total,sequentialPages]
    simp only [minimumAt,span,pages]

set_option maxRecDepth 8192 in
theorem tenAcrossOpenings :
    let mixed := profile .mixed 11 22 10
    let solo := profile .sequential 12 22 10
    let m := run mixed 2 sample
    let s := run solo 2 sample
    total .mixed 22 10 = 11 ∧ total .sequential 22 10 = 12 ∧
    pages 12 8 = 2 ∧ pages 22 8 = 3 ∧
    (m 2).ledger.remaining = 8 ∧ (m 3).ledger.remaining = 8 ∧
    (m 10).ledger.remaining = 1 ∧ (m 11).ledger.remaining = 1 ∧ (m 12).ledger.remaining = 0 ∧
    (run mixed 2 peakLoad 10).ledger.remaining = 0 ∧
    (run solo 2 peakLoad 30).ledger.remaining = 0 ∧
    (s 30).ledger.remaining = 1 ∧ (s 31).ledger.remaining = 0 ∧
    22+(s 31).ledger.bServed = 43 ∧ (s 31).fresh = false := by decide

namespace PlanAdmission

/-- Interned values at the compiler/runtime handoff. Dispatch identifies the
    backend, operator, weight and activation dtypes, determinism and ABI revision. -/
structure Key where
  executable : Nat
  family : Nat
  selectionFacts : Nat
  dispatch : Nat
  layout : Nat
  path : Family
  deriving DecidableEq

structure Evidence where
  issuedFor : Key
  denseWidthEight : Bool
  unitServiceQualified : Bool  -- partial/final outputs, fixed quotes, deadline and bounded retirement
  maxALength : Nat
  maxBPosition : Nat          -- inclusive, including the B owed after standalone A

def Applies (e : Evidence) (key : Key) (b k : Nat) : Prop :=
  e.issuedFor = key ∧ e.denseWidthEight = true ∧ e.unitServiceQualified = true ∧
  12+(k+1) ≤ e.maxALength ∧ last key.path k (b + unpaidSkips key.path 0) ≤ e.maxBPosition

instance (e : Evidence) (key : Key) (b k : Nat) : Decidable (Applies e key b k) := by
  unfold Applies; infer_instance

/-- Positive suffix admission, after the runtime has validated its live
    grants and occupancy envelope. Returning none leaves the owner to reselect. -/
def admit (e : Evidence) (key : Key) (b k cap : Nat) : Option Nat :=
  if Applies e key b k ∧ minimumPages key.path b k ≤ cap then some (horizon key.path b (k+1)) else none

theorem admits_iff (e : Evidence) (key : Key) (b k cap time : Nat) :
    admit e key b k cap = some time ↔ Applies e key b k ∧
      GuaranteesAll key.path b (k+1) cap ∧ time = horizon key.path b (k+1) := by
  rw [capacity_iff]
  simp only [admit,total]
  split <;> simp_all [eq_comm]
  intro applicable fits
  have short := ‹Applies e key b k → cap < minimumPages key.path b k› applicable
  omega

theorem stale (e : Evidence) (key : Key) (b k cap : Nat) (changed : e.issuedFor ≠ key) :
    admit e key b k cap = none := by simp [admit,Applies,changed]

private def fixtureKey : Key := ⟨11,12,13,14,15,.mixed⟩
private def fixture : Evidence := ⟨fixtureKey,true,true,22,33⟩

theorem planBoundary :
    admit fixture fixtureKey 22 9 11 = some 12 ∧
    admit fixture fixtureKey 22 9 10 = none ∧
    admit fixture {fixtureKey with dispatch := 16} 22 9 20 = none ∧
    admit fixture {fixtureKey with executable := 16} 22 9 20 = none ∧
    admit fixture {fixtureKey with layout := 16} 22 9 20 = none ∧
    admit fixture {fixtureKey with path := .sequential} 22 9 20 = none ∧
    admit {fixture with denseWidthEight := false} fixtureKey 22 9 20 = none ∧
    admit {fixture with unitServiceQualified := false} fixtureKey 22 9 20 = none ∧
    admit {fixture with maxBPosition := 32} fixtureKey 22 9 20 = none ∧
    admit {fixture with maxALength := 21} fixtureKey 22 9 20 = none ∧
    let next := {fixtureKey with dispatch := 16, path := .sequential}
    admit {fixture with issuedFor := next, maxBPosition := 42} next 22 9 12 = none ∧
    admit {fixture with issuedFor := next, maxBPosition := 43} next 22 9 12 = some 31 := by decide

end PlanAdmission
end Suffix
end CursorReserve

end ResourceAdmission
end Kontinuum.PrefillService

#print axioms Kontinuum.PrefillService.duplicate_round
#print axioms Kontinuum.PrefillService.no_opportunities
#print axioms Kontinuum.PrefillService.recurringB
#print axioms Kontinuum.PrefillService.eventuallyA
#print axioms Kontinuum.PrefillService.boundedA
#print axioms Kontinuum.PrefillService.ResourceAdmission.derivedWindow
#print axioms Kontinuum.PrefillService.ResourceAdmission.completionFromResources
#print axioms Kontinuum.PrefillService.ResourceAdmission.excluded
#print axioms Kontinuum.PrefillService.ResourceAdmission.threeInputsFinish
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.guarantee_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.eitherPath_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.guaranteeAt_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.Suffix.capacity_iff
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.Suffix.busyAttainsHorizon
#print axioms Kontinuum.PrefillService.ResourceAdmission.CursorReserve.Suffix.PlanAdmission.admits_iff
