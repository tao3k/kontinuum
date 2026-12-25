-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
-- Return Collection, Decision Tariffs & LeanPoo Invalidation
import EntropyBranchGovernor.PrepaidSettlementAndShards

namespace Kontinuum.EntropyBranchGovernor

/-- Each admitted arrival carries the immutable verifier object of the named
writer in this generation. An empty cell has no exclusion semantics. -/
def putReturn [DecidableEq I] (cells : I → Option V) (w : I) (v : V) (i : I) : Option V :=
  if i = w then (match cells i with | none => some v | some old => some old) else cells i

theorem return_first_wins [DecidableEq I] (cells : I → Option V) (w : I) (x y : V) :
    putReturn (putReturn cells w x) w y = putReturn cells w x := by
  funext i
  by_cases h : i = w
  · subst i; cases hcell : cells w <;> simp [putReturn,hcell]
  · simp [putReturn,h]

theorem return_distinct_commute [DecidableEq I] (cells : I → Option V)
    (a b : I) (x y : V) (distinct : a ≠ b) :
    putReturn (putReturn cells a x) b y = putReturn (putReturn cells b y) a x := by
  funext i
  by_cases ha : i = a
  · subst i; simp [putReturn,distinct]
  · by_cases hb : i = b
    · subst i; simp [putReturn,Ne.symm distinct]
    · simp [putReturn,ha,hb]

def committedReturns [DecidableEq I] (payload : I → V) : List I → I → Option V
  | [] => fun _ => none
  | w :: earlier => putReturn (committedReturns payload earlier) w (payload w)

theorem return_schedule [DecidableEq I] (payload : I → V) (order : List I) (i : I) :
    committedReturns payload order i = (if i ∈ order then some (payload i) else none) := by
  induction order with
  | nil => simp [committedReturns]
  | cons w xs ih =>
    change putReturn (committedReturns payload xs) w (payload w) i = _
    rw [putReturn, ih]
    by_cases h : i = w <;> by_cases m : i ∈ xs <;> simp_all

/-- The final report uses accepted reads. An untouched cell and one which
commits after the last read give the same evidence at decision time. -/
def readReturns [DecidableEq I] (cells : I → Option V) (order : List I) (i : I) : Option V :=
  if i ∈ order then cells i else none

theorem return_collection_exact [DecidableEq I] (payload : I → V) (writes pulls : List I) (i : I) :
    readReturns (committedReturns payload writes) pulls i = some (payload i) ↔ i ∈ writes ∧ i ∈ pulls := by
  simp only [readReturns, return_schedule]
  by_cases hw : i ∈ writes <;> by_cases hp : i ∈ pulls <;> simp [hw,hp]

theorem return_unseen [DecidableEq I] (cells : I → Option V) (w : I) (v : V)
    (pulls : List I) (missing : w ∉ pulls) :
    readReturns cells pulls = readReturns (putReturn cells w v) pulls := by
  funext i
  by_cases h : i = w
  · subst i; simp [readReturns,missing]
  · simp [readReturns,putReturn,h]

/-- A sequence of accepted reads may interleave with writes. Require each
observation to match the authorized payload at its own linearization point. -/
theorem return_observed_sound (payload : I → V) (cells : Nat → I → Option V)
    (seen : I → Prop) (deadline : Nat)
    (origin : ∀ i, seen i → ∃ t ≤ deadline, cells t i = some (payload i))
    (persistent : ∀ i t, t ≤ deadline → cells t i = some (payload i) →
      cells deadline i = some (payload i)) (roster : List I)
    (complete : ∀ i ∈ roster, seen i) :
    ∀ i ∈ roster, cells deadline i = some (payload i) := by
  intro i hi
  obtain ⟨t,ht,h⟩ := origin i (complete i hi)
  exact persistent i t ht h

/-- Even a query to the missing address cannot distinguish its possible
payloads when every such query precedes its installation. -/
def returnAt [DecidableEq I] (others : Nat → I → Option V) (w : I) (arrives : Nat)
    (value : V) (q : Nat × I) : Option V :=
  if q.2 = w then (if arrives ≤ q.1 then some value else none) else others q.1 q.2

theorem return_late_transcript [DecidableEq I] (others : Nat → I → Option V)
    (w : I) (arrives : Nat) (x y : V) (queries : List (Nat × I))
    (early : ∀ q ∈ queries, q.2 = w → q.1 < arrives) :
    queries.map (returnAt others w arrives x) = queries.map (returnAt others w arrives y) := by
  apply List.map_congr_left
  intro q hq
  by_cases hw : q.2 = w
  · simp [returnAt,hw,Nat.not_le_of_lt (early q hq hw)]
  · simp [returnAt,hw]

def returnWorkerBill (b retries : Nat) := shardInvoice b + 2 + 1 + 3*retries

theorem return_writer_budget :
    (List.range 8).map (fun j => returnWorkerBill (10+j) 1) =
      [950,948,946,936,934,932,930,928] ∧
    (List.range 8).map (fun j => (950-returnWorkerBill (10+j) 0)/3) =
      [1,1,2,5,6,7,7,8] ∧ returnWorkerBill 10 2 = 953 := by decide

/-- Successful lookup is already the first of six old reduction units.
The extra charges are one final roster comparison, empty reads, scheduled
repeat pulls, and local attempts on an already consumed address. -/
def returnFinalBill (emptyReads retries duplicates : Nat) :=
  shardInvoice 19 + 1 + emptyReads + retries + duplicates

theorem return_pull_budget (e r d : Nat) :
    (returnFinalBill e r d ≤ 950 ↔ e+r+d ≤ 2) ∧
    (returnFinalBill e e d ≤ 950 ↔ 2*e+d ≤ 2) := by
  change (947+1+e+r+d ≤ 950 ↔ _) ∧ (947+1+e+e+d ≤ 950 ↔ _)
  omega

theorem return_ingress_budget (resends copies : Nat) :
    (returnWorkerBill 10 resends + 2*copies ≤ 950 ↔ 3*resends + 2*copies ≤ 3) := by
  change (944+2+1+3*resends+2*copies ≤ 950 ↔ _)
  omega

theorem return_campaign_prices :
    55727+8*3+1 = 55752 ∧ 55752+3+2 = 55757 ∧
    returnFinalBill 0 0 0 = 948 ∧ returnFinalBill 1 1 0 = 950 ∧
    returnFinalBill 2 2 0 = 952 ∧
    8000*220 = 1000*(1820-61)+1000 ∧ 1000*(1820-54) = 8000*220+6000 := by decide

/-- Compiling the accepting paths of one immutable scalar guard language. An
empty path admits every natural-number cap. An absent cover must fail admission. -/
def pathPeak : List Nat → Nat := List.foldr max 0

def commonFloor (first : List Nat) : List (List Nat) → Nat
  | [] => pathPeak first
  | p :: ps => min (pathPeak p) (commonFloor first ps)

theorem decision_path_peak (c : Nat) (p : List Nat) :
    c < pathPeak p ↔ ∃ n ∈ p, c < n := by
  induction p with
  | nil => simp [pathPeak]
  | cons n ps ih =>
    change c < max n (pathPeak ps) ↔ _
    have step : c < max n (pathPeak ps) ↔ c < n ∨ c < pathPeak ps := by omega
    simp [step,ih]

theorem decision_compile_cover (c : Nat) (p : List Nat) (ps : List (List Nat)) :
    c < commonFloor p ps ↔ ∀ path ∈ p :: ps, ∃ n ∈ path, c < n := by
  induction ps with
  | nil => simp [commonFloor, decision_path_peak]
  | cons q qs ih =>
    have step : c < min (pathPeak q) (commonFloor p qs) ↔
        c < pathPeak q ∧ c < commonFloor p qs := by omega
    simp only [commonFloor,step,decision_path_peak,ih,List.forall_mem_cons]
    grind

/-- Each published credit uses the same authenticated, distinct input domain.
The implication is required on every admissible input in the frozen generation. -/
theorem decision_count_subset (ids : List I) (k l : I → Bool)
    (nested : ∀ i ∈ ids, l i = true → k i = true) : ids.countP l ≤ ids.countP k := by
  induction ids with
  | nil => simp
  | cons i xs ih =>
    have h := nested i (by simp)
    have t := ih (fun x hx => nested x (by simp [hx]))
    cases hl : l i <;> cases hk : k i <;> simp_all <;> omega

theorem decision_project_loss (debt k l : Nat) (nested : l ≤ k) :
    min k l = l ∧ max (debt-k) (debt-l) = debt-l := by omega

theorem decision_guard_example (c : Nat) :
    (c < commonFloor [5] [] → c < commonFloor [6] [[4,7]]) ∧
    (paidMayHit c settlementLater = false ↔ c < 5) ∧
    (paidMayHit c settlementKeep = false ↔ c < 6) := by
  simp [commonFloor,pathPeak,paidMayHit,settlementKeep,settlementLater] <;> omega

theorem decision_projection_limits :
    (min 61 60 = 60 ∧ (61:Nat) ≠ 60) ∧
    (min 60 61 < 61 ∧ 61 ≤ (61:Nat)) ∧
    max (1822-61 : Nat) (1820-60) ≠ 1820-60 := by decide

def decisionWorker (b width : Nat) := 836+9+(39-2*b)+6*width+3
def decisionCapacity (b : Nat) := (950-decisionWorker b 0-3)/6

theorem decision_capacity_limits :
    (List.range 9).map (fun i => decisionCapacity (10+i)) = [13,13,14,14,14,15,15,15,16] ∧
    decisionWorker 14 15 + 3 = 952 ∧ decisionWorker 18 16 + 3 = 950 := by decide

theorem decision_minimum_roster (ordinary fast work : Nat) (five : ordinary+fast ≤ 5)
    (distinctLate : fast ≤ 3) (limits : work ≤ 14*ordinary+15*fast) :
    work ≤ 73 ∧ 4*16 < 75 := by omega

def decisionInvoice (widths : List Nat) (first b : Nat) :=
  if b = 8 then 937+10
  else if b = 9 then 935+2*widths.length+1
  else if b = 19 then 900+6*widths.length
  else if first ≤ b ∧ b < first+widths.length then decisionWorker b widths[b-first]!
  else 836

def decisionTotal (widths : List Nat) (first : Nat) :=
  20*(950+946) + ((List.range 20).map (decisionInvoice widths first)).sum

theorem decision_campaign_tariff :
    decisionTotal [12,12,12,13,13,13] 12 = 55545 ∧
    decisionTotal [14,15,15,15,16] 14 = 55500 ∧
    [14,15,15,15,16].sum = (75:Nat) ∧ 75*(8-6) = 150 ∧
    55752-55500 = 252 ∧ 55752-54520 = 1232 ∧
    930+2*10 = 950 ∧ 930+2*11 = 952 ∧ 936+2*7 = 950 := by decide

/-- Normalize one authoritative default class plus its complete exception domain.
The common region keeps its multiplicity; no per-offer weight is invented. -/
theorem decision_class_histogram (ids : List I) (exception baseline actual : I → Bool)
    (classBit : Bool) (shared : ∀ i ∈ ids, exception i = false → baseline i = classBit)
    (closed : ∀ i ∈ ids, exception i = false → actual i = baseline i) :
    ids.countP actual =
      (if classBit then ids.countP (fun i => !(exception i)) else 0) +
      ids.countP (fun i => exception i && actual i) := by
  induction ids with
  | nil => simp
  | cons i xs ih =>
    have rest := ih (fun x hx => shared x (by simp [hx])) (fun x hx => closed x (by simp [hx]))
    have common : exception i = false → actual i = classBit := fun h =>
      (closed i (by simp) h).trans (shared i (by simp) h)
    cases he : exception i <;> cases hc : classBit <;> cases ha : actual i <;>
      simp_all <;> omega

/-- In the original shared-suffix constructor both arms call the identical
function on this slot's own immutable input. The function and inputs may vary
freely across models. An override may supply a genuinely different outcome. -/
def familyAlternate (run : X → Bool) (input : I → X) (override : I → Option Bool) (i : I) :=
  (override i).getD (run (input i))

theorem decision_shared_suffix (run : X → Bool) (input : I → X)
    (override : I → Option Bool) (ids : List I) :
    ids.countP (familyAlternate run input override) ≤
      ids.countP (fun i => run (input i)) + ids.countP (fun i => (override i).isSome) := by
  induction ids with
  | nil => simp
  | cons i xs ih =>
    cases h : override i with
    | none => cases hr : run (input i) <;> simp_all [familyAlternate] <;> omega
    | some v => cases v <;> cases hr : run (input i) <;> simp_all [familyAlternate] <;> omega

/-- One independent hidden offer can preserve a five-hit chosen score while
allowing a sixth comparator success. -/
theorem decision_hidden_offer (i : Fin 116) (unseen : 5 ≤ i.val) :
    let chosen := fun j : Fin 116 => decide (j.val < 5)
    let other := fun j : Fin 116 => chosen j || decide (j = i)
    (∀ j, j ≠ i → other j = chosen j) ∧ other i = true ∧ chosen i = false := by
  simp [Nat.not_lt_of_ge unseen]
  grind

theorem decision_family_price (setup exceptions : Nat) :
    (13+setup+3*exceptions < offerCharge 116 0 ↔ setup+3*exceptions < 348) ∧
    (40*(offerCharge 116 0-(13+setup+3*exceptions)) > 252 ↔ setup+3*exceptions ≤ 341) ∧
    (40*(offerCharge 116 0-(13+setup+3*4)) ≥ 10000 ↔ setup ≤ 86) := by
  unfold offerCharge
  omega

theorem decision_ablation :
    55752-75*2+10 = 55612 ∧ 55612-55500 = 112 ∧ 40*3*116 = 13920 ∧
    55500-40*(348-(86+3*4)) = 45500 ∧ 1820-61+1 = 1760 := by decide

#print axioms decision_path_peak
#print axioms decision_compile_cover
#print axioms decision_count_subset
#print axioms decision_project_loss
#print axioms decision_guard_example
#print axioms decision_projection_limits
#print axioms decision_capacity_limits
#print axioms decision_minimum_roster
#print axioms decision_campaign_tariff
#print axioms decision_shared_suffix
#print axioms decision_class_histogram
#print axioms decision_hidden_offer
#print axioms decision_family_price
#print axioms decision_ablation

#print axioms return_first_wins
#print axioms return_distinct_commute
#print axioms return_schedule
#print axioms return_collection_exact
#print axioms return_unseen
#print axioms return_late_transcript
#print axioms return_observed_sound
#print axioms return_writer_budget
#print axioms return_pull_budget
#print axioms return_ingress_budget
#print axioms return_campaign_prices

#print axioms shard_authority
#print axioms shard_closed
#print axioms shard_spend
#print axioms shard_delivery_count
#print axioms shard_replay_flag
#print axioms shard_merge_exact
#print axioms shard_per_book
#print axioms shard_sensitivity
#print axioms shard_repayment

#print axioms scalar_receipt_query_floor
#print axioms scalar_last_pivot
#print axioms scalar_custody_boundary
#print axioms scalar_separate_ledgers
#print axioms scalar_pin_units
#print axioms scalar_concentrated_min
#print axioms scalar_frontiers
#print axioms scalar_audit_prices
#print axioms summary_original_budget
#print axioms summary_shared_freshness
#print axioms summary_word_verdict
#print axioms summary_count_exact
#print axioms summary_slot_bijection
#print axioms summary_reader_limit
#print axioms summary_joint_warrant
#print axioms summary_concentrated_ledger
#print axioms settlement_post_exact
#print axioms settlement_post_update
#print axioms settlement_guard_index
#print axioms settlement_blind_transcript
#print axioms settlement_blind_floor
#print axioms settlement_blind_frontier
#print axioms settlement_source_frontier
#print axioms settlement_source_quotes
#print axioms settlement_reserved_prefix
#print axioms settlement_reader_frontier
#print axioms settlement_comparison
#print axioms prepaid_possible
#print axioms prepaid_forced_failure
#print axioms prepaid_same_archive
#print axioms prepaid_no_credit
#print axioms prepaid_duplicate
#print axioms prepaid_credit_bound
#print axioms prepaid_reader_capacity
#print axioms prepaid_reader_ledger
#print axioms prepaid_payback
#print axioms prepaid_border
#print axioms offer_archive_fold
#print axioms offer_study_residual
#print axioms offer_expiry_cost
#print axioms offer_pointwise_max
#print axioms offer_score_envelope
#print axioms offer_count_bound
#print axioms offer_counts_attained
#print axioms offer_archive_loss
#print axioms offer_direct_binding
#print axioms offer_budget_frontier
#print axioms offer_expiry_target
#print axioms offer_reuse_frontier
#print axioms offer_expiring_reservations
#print axioms commission_acquisition_loss
#print axioms commission_archive_reuse
#print axioms commission_randomized_pair
#print axioms commission_transport
#print axioms commission_missing
#print axioms commission_stopping
#print axioms commission_false_launch
#print axioms commission_selection_witness
#print axioms commission_paid_looks
#print axioms commission_budget
#print axioms joint_oracle_null
#print axioms joint_cover
#print axioms joint_rate_floor
#print axioms joint_fork_cell
#print axioms joint_direct_cell
#print axioms joint_risk_table
#print axioms joint_product_cap
#print axioms joint_direct_step
#print axioms joint_false_grant
#print axioms joint_first_frame
#print axioms joint_ledger
#print axioms joint_commission
#print axioms routed_capacity
#print axioms routed_short_loss
#print axioms routed_exact_cell
#print axioms routed_fill
#print axioms routed_adverse_completion
#print axioms routed_campaign_loss
#print axioms routed_opposite_worlds
#print axioms routed_rare_positions
#print axioms routed_first_cost
#print axioms routed_clean_bound
#print axioms routed_joint_risk
#print axioms routed_screen_risks
#print axioms routed_screen_rates
#print axioms routed_screen_margin

#print axioms audit_uniform_mass
#print axioms audit_exact_coverage
#print axioms audit_zero_mass
#print axioms audit_reference_bridge
#print axioms audit_short_cold
#print axioms audit_short_pivot
#print axioms audit_long_one_root
#print axioms audit_margin_transport
#print axioms audit_fixed_minima
#print axioms audit_two_looks
#print axioms audit_split_priority
#print axioms audit_purchase_frontier

#print axioms paired_error_balance
#print axioms bounded_ref_projection
#print axioms paired_receipt_rates
#print axioms paired_margin_parity
#print axioms disagreement_only_ambiguity
#print axioms paired_short_reversal
#print axioms paired_defer_floor
#print axioms paired_population_floor
#print axioms paired_panel_separation
#print axioms partial_factual_bounds
#print axioms partial_corners_attained
#print axioms unresolved_polarity_matters
#print axioms cell_error_control
#print axioms binomial_calibration_moment
#print axioms population_defer_floor
#print axioms partial_joint_coverage
#print axioms unread_order
#print axioms one_followup_read
#print axioms partial_keep_guarantee
#print axioms partial_first_reversal
#print axioms long_indistinguishable
#print axioms one_label_panel_ceiling

#print axioms chosen_factorization
#print axioms chosen_order_irrelevant
#print axioms noisy_query_minimum
#print axioms receipt_policy_bound
#print axioms receipt_policy_attains
#print axioms noisy_policy_scale
#print axioms noisy_value_scale
#print axioms noisy_first_fork
#print axioms likelihood_envelope
#print axioms weak_posterior_ceiling
#print axioms weak_history_cap
#print axioms adaptive_wait_envelope
#print axioms weak_wait_step
#print axioms weak_wait_leaf
#print axioms weak_first_action_bound
#print axioms weak_panel_strict_margin
#print axioms shadow_panel_cost

#print axioms external_tail_risk
#print axioms forecast_test_nulls
#print axioms external_family_coverage
#print axioms external_history_witness
#print axioms archive_capital_counts
#print axioms factual_forecast_side
#print axioms joined_counts_exact
#print axioms paired_window_margin
#print axioms qualified_window_purchase
#print axioms before_expiry_floor
#print axioms marginals_hide_purchase
#print axioms forecast_can_lose_before_read
#print axioms value_of_direct_receipt
#print axioms direct_receipt_reverses
#print axioms authorized_direct_dominates
#print axioms authorized_single_probe_dominates
#print axioms forecast_path_budget
#print axioms strict_reuse_cutoff
#print axioms no_reuse_gain
#print axioms deployment_within_cap
#print axioms fully_funded_visits
#print axioms direct_keep_capacity
#print axioms direct_frontier
#print axioms direct_defer_capacity
#print axioms campaign_funded_value
#print axioms no_unconditional_purchase
#print axioms first_paid_reuse
#print axioms constrained_reversal
#print axioms prior_floor
#print axioms reuse_sensitivity
#print axioms selected_history_ambiguous
#print axioms unpaired_overlap_unidentified
#print axioms streaming_band
#print axioms sealed_minimal
#print axioms pending_membership_necessary
#print axioms selected_tail_exact
#print axioms one_tail_risk
#print axioms simultaneous_95
#print axioms chosen_history_coverage
#print axioms chosen_discordance
#print axioms high_beats_low
#print axioms budget_after_history
#print axioms entropy_edges
#print axioms paid_within_cap
#print axioms strict_gain_iff
#print axioms overlap_threshold
#print axioms worth_iff
#print axioms conservative_admission
#print axioms admitted_improves
#print axioms identical_entropy_opposite_choice

open LeanPoo.Proof in
def governorEpochObligation (expCap expEpoch : Nat) :
    Obligation GovernorLedgerSlot governorLedgerSlotTy where
  dependencies := [.budgetCap, .receiptEpoch]
  holds := fun st => st .budgetCap = expCap ∧ st .receiptEpoch = expEpoch
  stable := by
    intro before after hAgree hHolds
    have h1 := hAgree .budgetCap (by simp)
    have h2 := hAgree .receiptEpoch (by simp)
    rw [← h1, ← h2]; exact hHolds

open LeanPoo.Proof in
theorem governor_epoch_invalidation_exact (expCap expEpoch nextRes nextEpoch : Nat) :
    changedDependencies (governorEpochObligation expCap expEpoch)
      (governorReservePatch nextRes) = [] ∧
    GovernorLedgerSlot.receiptEpoch ∈
      changedDependencies (governorEpochObligation expCap expEpoch)
        (Patch.setMany [⟨GovernorLedgerSlot.receiptEpoch, nextEpoch⟩]) := by
  have ht1 := Patch.setMany_touched
    (updates := ([⟨GovernorLedgerSlot.reservedWork, nextRes⟩] : List (Sigma governorLedgerSlotTy)))
  have ht2 := Patch.setMany_touched
    (updates := ([⟨GovernorLedgerSlot.receiptEpoch, nextEpoch⟩] : List (Sigma governorLedgerSlotTy)))
  constructor
  · unfold changedDependencies governorEpochObligation governorReservePatch; rw [ht1]; simp
  · unfold changedDependencies governorEpochObligation; rw [ht2]; simp

end Kontinuum.EntropyBranchGovernor
