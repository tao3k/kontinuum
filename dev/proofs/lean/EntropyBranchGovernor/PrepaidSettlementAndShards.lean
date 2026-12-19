-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-- Prepaid Verifiers, Settlement & Shard Leases
import EntropyBranchGovernor.RoutedCampaignAndOffers

namespace Kontinuum.EntropyBranchGovernor

/-- A fixed verifier fragment over the offer's immutable authorized budget.
A choice covers both legal successors. Unknown work can still succeed. -/
inductive PaidVerifier where
  | terminal (hit : Bool)
  | unknown
  | requiresCap (floor : Nat) (next : PaidVerifier)
  | choice (left right : PaidVerifier)
  deriving DecidableEq

def paidMayHit (cap : Nat) : PaidVerifier → Bool
  | .terminal hit => hit
  | .unknown => true
  | .requiresCap floor next => decide (floor ≤ cap) && paidMayHit cap next
  | .choice left right => paidMayHit cap left || paidMayHit cap right

def paidRun (cap : Nat) (hidden : Bool) : PaidVerifier → List Bool → Bool
  | .terminal hit, _ => hit
  | .unknown, _ => hidden
  | .requiresCap floor next, bits => decide (floor ≤ cap) && paidRun cap hidden next bits
  | .choice left _, true :: rest => paidRun cap hidden left rest
  | .choice _ right, [] => paidRun cap hidden right []
  | .choice _ right, false :: rest => paidRun cap hidden right rest

theorem prepaid_possible (cap : Nat) (p : PaidVerifier) :
    paidMayHit cap p = true ↔ ∃ tape hidden, paidRun cap hidden p tape = true := by
  induction p with
  | terminal hit => cases hit <;> simp [paidMayHit,paidRun]
  | unknown => simp [paidMayHit,paidRun]
  | requiresCap floor next ih =>
    by_cases h : floor ≤ cap <;> simp [paidMayHit,paidRun,h,ih]
  | choice l r il ir =>
    simp only [paidMayHit,Bool.or_eq_true,il,ir]
    constructor
    · rintro (⟨t,b,h⟩ | ⟨t,b,h⟩)
      · exact ⟨true::t,b,h⟩
      · exact ⟨false::t,b,h⟩
    · rintro ⟨t,b,h⟩
      cases t with
      | nil => exact Or.inr ⟨[],b,h⟩
      | cons bit rest =>
        cases bit with
        | false => exact Or.inr ⟨rest,b,h⟩
        | true => exact Or.inl ⟨rest,b,h⟩

theorem prepaid_forced_failure (cap : Nat) (p : PaidVerifier) :
    paidMayHit cap p = false ↔ ∀ tape hidden, paidRun cap hidden p tape = false := by
  have h := prepaid_possible cap p
  constructor
  · intro no t b
    cases hit : paidRun cap b p t with
    | false => rfl
    | true => have yes := h.mpr ⟨t,b,hit⟩; simp_all
  · intro all
    cases yes : paidMayHit cap p with
    | false => rfl
    | true => obtain ⟨t,b,hit⟩ := h.mp yes; simp_all

/-- Both completions have the very same paid cap, chosen checkpoint and
committed authorization. Even knowing the *entire* guard program cannot
remove an unobserved bypass. Its branch selection need not be logged. -/
theorem prepaid_same_archive :
    let p := PaidVerifier.choice (.requiresCap 4 .unknown) (.terminal true)
    paidRun 3 true p [true] = false ∧ paidRun 3 true p [false] = true ∧
    paidMayHit 3 p = true ∧
    paidMayHit 3 (.choice (.requiresCap 6 .unknown) (.requiresCap 4 (.requiresCap 7 .unknown))) = false ∧
    paidMayHit 3 (.requiresCap 5 .unknown) = false ∧
    paidMayHit 5 (.choice (.requiresCap 6 .unknown) (.requiresCap 4 (.requiresCap 7 .unknown))) = false ∧
    paidMayHit 5 (.requiresCap 5 .unknown) = true := by decide

/-- Sound certificates over a visible projection must be valid in *all*
its compatible completions. This applies even to a richer chosen trace. -/
theorem prepaid_no_credit (visible : W → V) (claim : V → I → Bool) (hit : W → I → Bool)
    (sound : ∀ w i, claim (visible w) i = true → hit w i = false)
    (good actual : W) (same : visible good = visible actual) (all : ∀ i, hit good i = true) :
    ∀ i, claim (visible actual) i = false := by
  intro i
  cases c : claim (visible actual) i with
  | false => rfl
  | true =>
    have f := sound good i (same ▸ c)
    simp [all] at f

/-- Count on a canonical inventory of distinct (campaign,offer) identities
for one fixed comparator. Duplicate reads cannot change existential support. -/
theorem prepaid_duplicate (rows : List R) (r : R) (ok : R → Bool) (mem : r ∈ rows) :
    (r::rows).any ok = rows.any ok := by
  cases h : ok r with
  | false => simp [h]
  | true =>
    have a : rows.any ok = true := List.any_eq_true.mpr ⟨r,mem,h⟩
    simp [h,a]

theorem prepaid_credit_bound [DecidableEq I] (deliveries : List I) (cert failures : I → Bool)
    (sound : ∀ i, cert i = true → failures i = true) :
    deliveries.eraseDups.countP cert ≤ deliveries.eraseDups.countP failures := by
  suffices count : ∀ ids : List I, ids.countP cert ≤ ids.countP failures from count _
  intro ids
  induction ids with
  | nil => simp
  | cons i is ih =>
    have row := sound i
    cases c : cert i <;> cases f : failures i <;> simp_all <;> omega

/-- Local fees for a prepaid, retrievable snapshot. Six per pair inspection
includes two source reads, two membership updates, and two validations.
The final reader checks twenty distinct source summaries and closes once. -/
def prepaidReader (tries : Nat) := 6+6*tries
def prepaidReconcile (sources : Nat) := 3*sources+1

theorem prepaid_reader_capacity (tries : Nat) :
    (950+prepaidReader tries > 950) ∧ (946+prepaidReader tries > 950) ∧
    (830+prepaidReader tries ≤ 950 ↔ tries ≤ 19) ∧
    (830+prepaidReader tries+prepaidReconcile 20+1 ≤ 950 ↔ tries ≤ 8) := by
  unfold prepaidReader prepaidReconcile
  omega

theorem prepaid_reader_ledger :
    19*3+4 = 61 ∧ 950+946+830 = 2726 ∧
    830+prepaidReader 3 = 854 ∧ 830+prepaidReader 4+prepaidReconcile 20 = 921 ∧
    54520+20*6+61*6+prepaidReconcile 20 = 55067 ∧
    19*(950+946+854)+(950+946+921) = 55067 ∧
    19*19+8 = 369 ∧ 116*20 = 2320 ∧
    116*20-(19*19+8) ≥ 61 := by decide

theorem prepaid_payback (k l : Nat) :
    1000*max (1820-k) (1820-l) < 220*8000 ↔ 61 ≤ min k l := by
  rw [offer_study_residual]
  omega

theorem prepaid_border (n : Nat) :
    (1000*1759 < 220*n ↔ 7996 ≤ n) ∧
    (1000*1820 < 220*n ↔ 8273 ≤ n) ∧
    220*8000 = 1000*1760 ∧ 220*8000+1000*60 = 1000*1820 := by omega

/-- An online posting accumulates distinct slot identities from admitted immutable
settlements. Its membership can be checked without knowing a candidate location. -/
def settledPosts (eligible : R → Bool) (slot : R → I) (rows : List R) (i : I)
    [DecidableEq I] : Bool :=
  rows.any (fun r => eligible r && decide (slot r = i))

theorem settlement_post_exact [DecidableEq I] (eligible : R → Bool) (slot : R → I)
    (rows : List R) (i : I) :
    settledPosts eligible slot rows i = true ↔ ∃ r ∈ rows, eligible r = true ∧ slot r = i := by
  simp [settledPosts]

theorem settlement_post_update [DecidableEq I] (eligible : R → Bool) (slot : R → I)
    (r : R) (rows : List R) (i : I) :
    settledPosts eligible slot (rows ++ [r]) i =
      (settledPosts eligible slot rows i || (eligible r && decide (slot r = i))) := by
  simp [settledPosts]

/-- One range bucket suffices for the two frozen policy programs in the example.
Eligibility is a candidate filter. The final test uses the original comparator. -/
def settlementKeep := PaidVerifier.choice (.requiresCap 6 .unknown) (.requiresCap 4 (.requiresCap 7 .unknown))
def settlementLater := PaidVerifier.requiresCap 5 .unknown

theorem settlement_guard_index (cap : Nat) (p : PaidVerifier)
    (fixed : p = settlementKeep ∨ p = settlementLater) :
    (cap < 6 ∧ paidMayHit cap p = false) ↔ ∀ tape hidden, paidRun cap hidden p tape = false := by
  rw [← prepaid_forced_failure]
  constructor
  · exact And.right
  · intro no
    refine ⟨?_,no⟩
    rcases fixed with rfl | rfl <;>
      simp [settlementKeep,settlementLater,paidMayHit] at no <;> omega

/-- On an adaptive scanner's all-miss transcript, making only unqueried
slots eligible leaves its entire sequence of observations unchanged. -/
inductive OfferScan (I : Type) where
  | stop
  | probe (i : I) (onHit onMiss : OfferScan I)

def scanOffers (marked : I → Bool) : OfferScan I → List (I × Bool)
  | .stop => []
  | .probe i yes no => (i,marked i) :: (if marked i then scanOffers marked yes else scanOffers marked no)

theorem settlement_blind_transcript (p : OfferScan I) (marked : I → Bool)
    (miss : ∀ i, (i,false) ∈ scanOffers (fun _ => false) p → marked i = false) :
    scanOffers marked p = scanOffers (fun _ => false) p := by
  induction p with
  | stop => rfl
  | probe i yes no _ ih =>
    have here := miss i (by simp [scanOffers])
    have rest := ih (fun j h => miss j (by simp [scanOffers,h]))
    simp [scanOffers,here,rest]

theorem settlement_blind_floor (total checked qualifying seen unseen : Nat)
    (partition : qualifying = seen + unseen) (outside : unseen ≤ total - checked) :
    qualifying - (total - checked) ≤ seen := by omega

theorem settlement_blind_frontier (qualifying : Nat) :
    (61 ≤ qualifying - (1500-369) ↔ 1192 ≤ qualifying) ∧
    (61 ≤ qualifying - (2320-369) ↔ 2012 ≤ qualifying) := by omega

/-- All producer quote components are hundredths of one original resource unit.
875 units outside settlement include service, assignment and every prior reserve. -/
def settlementProducer (setup perSlot sealFee retention exceptions : Nat) :=
  87500 + setup + 75*perSlot + sealFee + retention + exceptions

theorem settlement_source_frontier (setup perSlot sealFee retention exceptions : Nat) :
    settlementProducer setup perSlot sealFee retention exceptions ≤ 95000 ↔
      setup + 75*perSlot + sealFee + retention + exceptions ≤ 7500 := by
  unfold settlementProducer
  omega

theorem settlement_source_quotes (exceptions : Nat) :
    settlementProducer 100 (100+100+100) 100 100 0 = 110300 ∧
    (settlementProducer 100 (60+12+12+12) 100 100 exceptions ≤ 95000 ↔ exceptions = 0) := by
  unfold settlementProducer
  omega

theorem settlement_reserved_prefix (n : Nat) (within : n ≤ 75) :
    100 + 96*n + 96*(75-n) + 200 = 7500 := by omega

theorem settlement_reader_frontier (attempts : Nat) :
    (830+6+2+7*attempts ≤ 950 ↔ attempts ≤ 16) ∧
    (830+6+2+7*attempts+61 ≤ 950 ↔ attempts ≤ 7) := by omega

theorem settlement_comparison :
    20*75-369 = 1131 ∧ 20*116-369 = 1951 ∧
    54520+20*6+369*6+61 = 56915 ∧
    0+3*4+15*3+4 = 61 ∧
    838+3*866+15*859+927+20*(950+946) = 55168 ∧
    54520+20*(6+2)+61*7+61 = 55168 := by decide

/-- The indivisible original 75 units still settle the 75 chosen outcomes.
Only a fulfilled obligation with matching scope, result and lifetime is covered.
Use canonical work identities, so duplicates never create a second discount. -/
def summaryExtra [DecidableEq O] (needs : List O) (covered : O → Bool) (fee : O → Nat) :=
  (needs.eraseDups.map (fun o => if covered o then 0 else fee o)).sum

theorem summary_original_budget [DecidableEq O] (needs : List O) (covered : O → Bool) (fee : O → Nat)
    (positive : ∀ o, 0 < fee o) :
    875 + 75 + summaryExtra needs covered fee ≤ 950 ↔ ∀ o ∈ needs.eraseDups, covered o = true := by
  have zero : 875 + 75 + summaryExtra needs covered fee ≤ 950 ↔ summaryExtra needs covered fee = 0 := by omega
  rw [zero,summaryExtra,List.sum_eq_zero_iff_forall_eq_nat]
  simp only [List.mem_map,forall_exists_index,and_imp,forall_apply_eq_imp_iff₂]
  constructor
  · intro h o mem
    specialize h o mem
    cases hc : covered o <;> simp_all [Nat.ne_of_gt (positive o)]
  · intro h o mem
    simp [h o mem]

/-- On the original, atomic first-admission transition, one membership
decision suffices for both counters when their inputs are immutable. -/
theorem summary_shared_freshness [DecidableEq I] (seen : List I) (i : I) (reject : I → Bool) :
    (if i ∈ seen then seen else i::seen).countP reject =
      seen.countP reject + (if i ∈ seen then 0 else (reject i).toNat) := by
  by_cases h : i ∈ seen <;> cases v : reject i <;> simp [h,v]

structure CapPlanes where
  b0 : BitVec 64
  b1 : BitVec 64
  b2 : BitVec 64
  b3 : BitVec 64

def planeCap (s : CapPlanes) (i : Nat) :=
  (s.b0.getLsbD i).toNat + 2*(s.b1.getLsbD i).toNat +
  4*(s.b2.getLsbD i).toNat + 8*(s.b3.getLsbD i).toNat

def keepMask (m : BitVec 64) (s : CapPlanes) := m &&& ~~~(s.b3 ||| (s.b2 &&& s.b1))
def deferMask (m : BitVec 64) (s : CapPlanes) := keepMask m s &&& ~~~(s.b2 &&& s.b0)

theorem summary_word_verdict (s : CapPlanes) (m : BitVec 64) (i : Nat) (small : i < 64) :
    (keepMask m s).getLsbD i = (m.getLsbD i && !paidMayHit (planeCap s i) settlementKeep) ∧
    (deferMask m s).getLsbD i = (m.getLsbD i && !paidMayHit (planeCap s i) settlementLater) := by
  simp only [deferMask,keepMask,BitVec.getLsbD_and,BitVec.getLsbD_or,BitVec.getLsbD_not,
    decide_eq_true small,Bool.true_and,planeCap]
  cases m.getLsbD i <;> cases s.b0.getLsbD i <;> cases s.b1.getLsbD i <;>
    cases s.b2.getLsbD i <;> cases s.b3.getLsbD i <;> decide

/-- Population count as its specification. One charged operation per fixed
64-bit mask only under the reader tariff; no complexity hypothesis in the proof. -/
def wordCount (word : BitVec 64) := (List.range 64).countP word.getLsbD

theorem summary_count_exact (s : CapPlanes) (m : BitVec 64) :
    wordCount (keepMask m s) = (List.range 64).countP (fun i => m.getLsbD i && !paidMayHit (planeCap s i) settlementKeep) ∧
    wordCount (deferMask m s) = (List.range 64).countP (fun i => m.getLsbD i && !paidMayHit (planeCap s i) settlementLater) := by
  constructor
  · apply List.countP_congr
    intro i h
    rw [(summary_word_verdict s m i (List.mem_range.mp h)).1]
  · apply List.countP_congr
    intro i h
    rw [(summary_word_verdict s m i (List.mem_range.mp h)).2]

theorem summary_slot_bijection (i : Nat) :
    (i < 75 ↔ i/64 < 2 ∧ i%64 < (if i/64 = 0 then 64 else 11)) ∧
    i/64 * 64 + i%64 = i := by
  constructor
  · split <;> omega
  · omega

theorem summary_reader_limit (groupFee : Nat) :
    (830+9+2*groupFee+61 ≤ 950 ↔ groupFee ≤ 25) ∧
    (830+9+2*groupFee ≤ 950 ↔ groupFee ≤ 55) := by omega

theorem summary_joint_warrant (visible : W → V) (counts : W → Nat × Nat) (v : V) :
    (∃ grant : V → Bool, grant v = true ∧
      ∀ w, grant (visible w) = true → 61 ≤ (counts w).1 ∧ 61 ≤ (counts w).2) ↔
    ∀ w, visible w = v → 61 ≤ (counts w).1 ∧ 61 ≤ (counts w).2 := by
  classical
  constructor
  · rintro ⟨grant,yes,safe⟩ w h
    exact safe w (h ▸ yes)
  · intro safe
    exact ⟨fun u => decide (u = v),by simp,fun w h => safe w (of_decide_eq_true h)⟩

theorem summary_concentrated_ledger :
    4+1+4+1+4+11 = 25 ∧ 830+9+2*25 = 889 ∧ 889+61 = 950 ∧
    20*(950+946)+19*889+950 = 55761 ∧
    8000*220 - 1000*(1820-61) = 1000 ∧
    8000*220 = 1000*(1820-60) ∧ 1000*(1820-0) - 8000*220 = 60000 := by decide

/-- Offline evidence check. The archived API reply and the two journal lists
are compared by value; no service or model is started. -/
def scalarHttpEvidence (input : String) : Except String Unit := do
  let doc ← Lean.Json.parse input
  let v1 ← doc.getObjVal? "revision_1"
  let v2 ← doc.getObjVal? "revision_2"
  let plan ← v1.getObjValAs? String "plan_id"
  let w1 ← doc.getObjValAs? (Array Lean.Json) "writes_before_update"
  let w2 ← doc.getObjValAs? (Array Lean.Json) "writes_after_update"
  unless w1 == w2 && w1.size == 3 && (← v2.getObjValAs? String "plan_id") == plan do
    throw "unexpected plan or write journal"
  let mut ids : List String := []
  for (v,rev) in [(v1,1),(v2,2)] do
    unless (← v.getObjValAs? Nat "revision") == rev && (← v.getObjValAs? Nat "tool_calls") == 3 do
      throw "unexpected revision or tool-call count"
    let rows ← v.getObjVal? "clauses"
    unless (← rows.getObj?).size == 3 do throw "unexpected clause inventory"
    for (key,cap) in [("A",300),("B",200),("C",200)] do
      let row ← rows.getObjVal? key
      let r ← row.getObjVal? "receipt"
      let wid ← r.getObjValAs? String "write_id"
      let args ← r.getObjVal? "arguments"
      unless (← r.getObj?).size == 6 && (← row.getObjValAs? String "id") == key && (← row.getObjValAs? Nat "budget") == cap &&
          (← r.getObjValAs? String "request_id") == key && (← r.getObjValAs? String "session_id") == plan &&
          (← r.getObjValAs? String "tool") == "record-budget-authorization" &&
          (← r.getObjValAs? Nat "committed_ms") > 0 && w1.contains r &&
          args == Lean.Json.mkObj [("clause", Lean.toJson key),("budget", Lean.toJson cap)] do
        throw "unbound clause authorization"
      ids := wid :: ids
  unless ids.eraseDups.length == 3 do throw "unexpected number of distinct writes"

/-- An unseen independent scalar can always be completed as a non-exclusion.
This bounds even an adaptive reader at its realized transcript: all of its
visited scalar values are held fixed, including repeated queries. -/
theorem scalar_receipt_query_floor [DecidableEq I] (panel inspected : List I)
    (unique : panel.Nodup) (value : I → Bool) (guaranteed : Nat)
    (sound : ∀ completion : I → Bool, (∀ i ∈ inspected, completion i = value i) →
      guaranteed ≤ panel.countP completion) : guaranteed ≤ inspected.length := by
  let lower := fun i => decide (i ∈ inspected) && value i
  have bound := sound lower (fun i hi => by simp [lower,hi])
  rw [List.countP_eq_length_filter] at bound
  apply Nat.le_trans bound
  apply (List.filter_sublist.nodup unique).length_le_of_subset
  intro i hi
  have h := (List.mem_filter.mp hi).2
  by_cases present : i ∈ inspected
  · exact present
  · simp [lower,present] at h

/-- For any order with 60 exclusions in its 74 distinct observations, the
last independent slot can change whether the second comparator reaches 61. -/
theorem scalar_last_pivot [DecidableEq I] (seen : List I) (last : I) (observed : I → Bool)
    (fresh : last ∉ seen) (lengthSeen : seen.length = 74) (hits : seen.countP observed = 60) :
    ∃ lo hi : I → Bool, (∀ i ∈ seen, lo i = hi i) ∧
      (seen ++ [last]).length = 75 ∧
      (seen ++ [last]).countP lo = 60 ∧ (seen ++ [last]).countP hi = 61 := by
  let f (b : Bool) (i : I) := if i = last then b else observed i
  have agreement (b : Bool) (i : I) (mem : i ∈ seen) : f b i = observed i := by
    have ne : i ≠ last := fun e => fresh (e ▸ mem)
    simp [f,ne]
  have tally (b : Bool) : seen.countP (f b) = 60 := by
    rw [← hits]
    exact List.countP_congr (fun i h => by rw [agreement b i h])
  refine ⟨f false,f true,fun i h => (agreement false i h).trans (agreement true i h).symm,?_,?_,?_⟩
  · simp [lengthSeen]
  · rw [List.countP_append,tally false]
    simp [f]
  · rw [List.countP_append,tally true]
    simp [f]

/-- A live plan and the write journal have independent destruction events.
A separately retained, scoped copy may still be visible after either. -/
structure ScalarCustody where
  plan : Bool
  journal : Bool
  copyHeld : Bool
  deriving DecidableEq
inductive ScalarEvent where
  | revise | disconnect | resetFacts | closePlan | loseOwner | clearWrites | restart
def scalarAfter (s : ScalarCustody) : ScalarEvent → ScalarCustody
  | .revise | .disconnect | .resetFacts => s
  | .closePlan | .loseOwner => {s with plan := false}
  | .clearWrites => {s with journal := false}
  | .restart => {s with plan := false, journal := false}

theorem scalar_custody_boundary (held : Bool) :
    let s : ScalarCustody := ⟨true,true,held⟩
    scalarAfter s .revise = s ∧ scalarAfter s .resetFacts = s ∧ scalarAfter s .disconnect = s ∧
    scalarAfter s .clearWrites = ⟨true,false,held⟩ ∧ scalarAfter s .closePlan = ⟨false,true,held⟩ ∧
    scalarAfter (scalarAfter s .closePlan) .clearWrites = scalarAfter s .restart ∧
    scalarAfter s .restart = ⟨false,false,held⟩ := by simp [scalarAfter]

/-- p is the price for all uncovered source obligations at this horizon.
Positive capture, a shared lease or per-row extensions all bill this source. -/
theorem scalar_separate_ledgers (p attempts overhead : Nat) :
    (950 + p ≤ 950 ∧ 830 + prepaidReader attempts + 61 + overhead ≤ 950) ↔
      p = 0 ∧ 6*attempts+overhead ≤ 53 := by unfold prepaidReader; omega

theorem scalar_pin_units (shared unit missing : Nat) (cost : 0 < unit) :
    950 + shared + unit*missing ≤ 950 ↔ shared = 0 ∧ missing = 0 := by
  constructor
  · intro fits
    have zero : unit*missing = 0 := by omega
    exact ⟨by omega,(Nat.mul_eq_zero.mp zero).resolve_left (Nat.ne_of_gt cost)⟩
  · rintro ⟨rfl,rfl⟩
    simp

theorem scalar_concentrated_min (attempts : Nat) (enough : 61 ≤ attempts) :
    1263 ≤ 830 + prepaidReader attempts + 61 ∧
    952 ≤ 830 + attempts + 61 := by unfold prepaidReader; omega

theorem scalar_frontiers (attempts : Nat) :
    (830 + prepaidReader attempts + 61 ≤ 950 ↔ attempts ≤ 8) ∧
    (830 + prepaidReader attempts ≤ 950 ↔ attempts ≤ 19) ∧
    (1000*(1820-8) > 220*8000) := by unfold prepaidReader; omega

theorem scalar_audit_prices :
    prepaidReader 61 = 372 ∧ 830 + 372 + 61 = 1263 ∧ 1263-950 = 313 ∧
    830 + prepaidReader 75 + 61 = 1347 ∧ 1347-950 = 397 ∧
    830 + prepaidReader 8 + 61 = 945 ∧ 830 + prepaidReader 19 = 950 ∧
    830 + prepaidReader 61 = 1202 ∧ 950+61 = 1011 ∧ 950+75 = 1025 ∧
    20*(950+946)+19*(830+prepaidReader 0)+945 = 54749 ∧
    20*(950+946)+19*(830+prepaidReader 0)+1263 = 55067 ∧
    1000*(1820-8) - 220*8000 = 52000 := by decide

/-- A prospective grant identifies the enrolled source role. The publication
resolves that role to its concrete root after randomization. -/
structure ShardLease where
  reader : Nat
  roleKey : Nat
  registered : Nat
  ownClose : Nat
  spendThrough : Nat
  readThrough : Nat
  reserved : Nat

def shardOwner (slot : Nat) := 10 + slot % 8

def shardRead (g : ShardLease) (reader role slot arrival now debit : Nat) : Prop :=
  reader = g.reader ∧ role = g.roleKey ∧ slot < 75 ∧ reader = shardOwner slot ∧
  g.registered < g.ownClose ∧ g.registered < arrival ∧ arrival ≤ now ∧
  now ≤ g.spendThrough ∧ now ≤ g.readThrough ∧ debit ≤ g.reserved

theorem shard_authority (g : ShardLease) (r k i arrival t fee : Nat)
    (h : shardRead g r k i arrival t fee) :
    r = g.reader ∧ r = shardOwner i ∧ k = g.roleKey ∧ g.registered < arrival ∧
    arrival ≤ t ∧ t ≤ g.spendThrough ∧ t ≤ g.readThrough ∧ fee ≤ g.reserved := by
  rcases h with ⟨hr,hk,_,ho,_,ha,ht,hs,hv,hf⟩
  exact ⟨hr,ho,hk,ha,ht,hs,hv,hf⟩

theorem shard_closed (g : ShardLease) (r k i arrival t fee : Nat)
    (h : g.spendThrough < t ∨ g.readThrough < t ∨ arrival ≤ g.registered ∨
         g.ownClose ≤ g.registered ∨ t < arrival ∨ g.reserved < fee) :
    ¬ shardRead g r k i arrival t fee := by
  intro ok
  unfold shardRead at ok
  omega

theorem shard_spend (base hold fee : Nat) (admit : base + hold ≤ 950)
    (available : fee ≤ hold) :
    (base + fee) + (hold - fee) = base + hold ∧ base + fee ≤ 950 := by omega

/-- An authenticated reader may report only a verdict established for its assigned
slot. The reducer counts membership once in each original comparator column. -/
theorem shard_merge_exact (own : I → R) (proved : R → I → Prop) (fails : I → Prop)
    (sound : ∀ r i, proved r i → r = own i ∧ fails i)
    (complete : ∀ i, fails i → proved (own i) i) (i : I) :
    ((∃ r, proved r i) ↔ fails i) ∧
    (∀ r s, proved r i → proved s i → r = s) := by
  constructor
  · exact ⟨fun ⟨r,h⟩ => (sound r i h).2, fun h => ⟨own i, complete i h⟩⟩
  · exact fun r s hr hs => (sound r i hr).1.trans (sound s i hs).1.symm

/-- Reduce authenticated verifier output over the enrolled slot domain once.
This law applies separately to each original policy and to any receipt values. -/
def shardFlag (owner : I → Nat) (verdict : I → Bool) (delivered : List Nat) (i : I) :=
  delivered.contains (owner i) && verdict i

theorem shard_delivery_count (panel : List I) (owner : I → Nat) (verdict : I → Bool)
    (delivered : List Nat) (covers : ∀ i ∈ panel, owner i ∈ delivered) :
    panel.countP (shardFlag owner verdict delivered) = panel.countP verdict := by
  induction panel with
  | nil => simp
  | cons i xs ih =>
    have here := covers i (by simp)
    have rest : ∀ x ∈ xs, owner x ∈ delivered := fun x hx => covers x (by simp [hx])
    simp [List.countP_cons, shardFlag, here] at *
    exact ih rest

theorem shard_replay_flag (owner : I → Nat) (verdict : I → Bool) (delivered : List Nat)
    (r : Nat) (seen : r ∈ delivered) (i : I) :
    shardFlag owner verdict (r :: delivered) i = shardFlag owner verdict delivered i := by
  by_cases h : r = owner i
  · subst r
    simp [shardFlag, seen]
  · simp [shardFlag, Ne.symm h]

def shardSlots (b : Nat) := (List.range 75).filter (fun i => shardOwner i == b)

def shardInvoice (b : Nat) :=
  let ticks := 40 - (2*b+1)
  836 + (if b = 8 then 3 + ticks + 75
    else if b = 9 then 3 + ticks + 8 + 75
    else if 10 ≤ b ∧ b < 18 then 9 + ticks + 8*(shardSlots b).length
    else if b = 19 then 61 + 2 + 6*8 else 0)

theorem shard_per_book :
    ((List.range 8).map (fun j => (shardSlots (10+j)).length)) = [10,10,10,9,9,9,9,9] ∧
    (List.range 20).map shardInvoice =
      [836,836,836,836,836,836,836,836,937,943,944,942,940,930,928,926,924,922,836,947] ∧
    (List.range 20).all (fun b => decide (shardInvoice b ≤ 950)) = true ∧
    20*(950+946) + ((List.range 20).map shardInvoice).sum = 55727 := by decide

theorem shard_sensitivity (sourceExtra finalExtra : Nat) :
    ((950 + sourceExtra ≤ 950 ∧ shardInvoice 19 + finalExtra ≤ 950) ↔
      sourceExtra = 0 ∧ finalExtra ≤ 3) := by
  change ((950 + sourceExtra ≤ 950 ∧ 947 + finalExtra ≤ 950) ↔ _)
  omega

theorem shard_repayment (k l : Nat) :
    (1000*max (1820-k) (1820-l) < 8000*220 ↔ 61 ≤ k ∧ 61 ≤ l) ∧
    (8000*220 = 1000*(1820-61)+1000 ∧ 8000*220 = 1000*(1820-60)) := by
  constructor
  · have h := prepaid_payback k l
    omega
  · decide


end Kontinuum.EntropyBranchGovernor
