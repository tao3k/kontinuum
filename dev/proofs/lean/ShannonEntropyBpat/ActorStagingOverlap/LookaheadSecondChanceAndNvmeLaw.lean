-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 3/3 of `ActorStagingAndDelimitedContinuationOverlapLaw`:
--   10. Evidence-Gated Quiescent Cross-Layer Async `F_NOCACHE` Pre-Staging (`CE-11`)
--   11. Shannon Second-Chance (LFU-Credit) Tier-2 Ring Replacement Law (`CE-12`)
--   12. Decoupled GPU-Overlapped Non-Blocking `li -> li+1` Co-Router Async Staging (`CE-13`)
--   13. 1-MiB NVMe-Aligned Direct `F_NOCACHE` Stripe Law (`SMH-9a`) & Axiom Audit

import ShannonEntropyBpat.ActorStagingOverlap.ContinuationProofObjectAndNmBridge

namespace Kontinuum.ShannonEntropyBpat.ActorStagingAndDelimitedContinuationOverlapLaw

-- ============================================================================
-- 10. Evidence-Gated Quiescent Cross-Layer Async `F_NOCACHE` Pre-Staging
-- ============================================================================

/-- Pure admissibility predicate for bundling Co-Router-predicted `(nextLi, eid)`
    cold experts into layer `li`'s quiescent async `F_NOCACHE` miss-resume wave:
    requires Direct `F_NOCACHE` (`0 B` page-cache bloat), not already in Tier-1/Tier-2,
    strictly forward layer `li < nextLi < nLayers`, bounded base miss burst, bounded
    lookahead cap, and Evidence frequency `obsFreq >= minObsFreq`. -/
def lookaheadPrestageAdmissible
    (directNocache inT1 inT2 : Bool)
    (li nextLi nLayers missN maxBaseMiss laIssued laCap obsFreq minObsFreq : Nat) : Bool :=
  directNocache &&
  !inT1 &&
  !inT2 &&
  decide (li < nextLi) &&
  decide (nextLi < nLayers) &&
  decide (1 ≤ missN) &&
  decide (missN ≤ maxBaseMiss) &&
  decide (laIssued < laCap) &&
  decide (minObsFreq ≤ obsFreq)

/-- Belady forward-distance & 3-domain QSBR slot safety for speculative lookahead:
    slot `s` must NOT be pinned by the current layer's misses/hits, must satisfy
    `slotGpuEp <= completedGpuEp`, AND must be either empty (`slotLayer < 0`) or
    belong to an already-passed layer (`slotLayer < curLayer`), guaranteeing ZERO
    clobbering of any Tier-2 slot needed by layers `curLayer .. nLayers - 1`. -/
def lookaheadRingSlotSafe
    (pinnedInCall : Bool)
    (slotGpuEp completedGpuEp : Nat)
    (slotLayer : Int)
    (curLayer : Nat) : Bool :=
  !pinnedInCall &&
  decide (slotGpuEp ≤ completedGpuEp) &&
  decide (slotLayer < (curLayer : Int))

/-- Belady non-clobber theorem: any admitted lookahead Tier-2 victim slot strictly
    precedes every current or upcoming layer `u >= curLayer` in the active wave. -/
theorem lookahead_prestage_never_evicts_current_or_future_wave_layer
    (pinned : Bool) (slotEp compEp curLayer upcomingLayer : Nat) (slotLayer : Int)
    (hSafe : lookaheadRingSlotSafe pinned slotEp compEp slotLayer curLayer = true)
    (hUp : curLayer ≤ upcomingLayer) :
    pinned = false ∧
    slotEp ≤ compEp ∧
    slotLayer ≠ (upcomingLayer : Int) := by
  unfold lookaheadRingSlotSafe at hSafe
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hSafe
  rcases hSafe with ⟨⟨hPin, hEp⟩, hLt⟩
  refine ⟨hPin, hEp, ?_⟩
  omega

/-- Evidence & Direct `F_NOCACHE` discipline: rejects page-cache-polluting non-direct
    reads, already-resident Tier-1/Tier-2 experts, and low-evidence transitions
    (`obsFreq < minObsFreq`). -/
theorem lookahead_prestage_requires_direct_nocache_and_evidence
    (li nextLi nLayers missN maxBaseMiss laIssued laCap obsFreq minObsFreq : Nat)
    (hLowEv : obsFreq < minObsFreq) :
    lookaheadPrestageAdmissible false false false li nextLi nLayers missN maxBaseMiss laIssued laCap obsFreq minObsFreq = false ∧
    lookaheadPrestageAdmissible true true false li nextLi nLayers missN maxBaseMiss laIssued laCap minObsFreq minObsFreq = false ∧
    lookaheadPrestageAdmissible true false true li nextLi nLayers missN maxBaseMiss laIssued laCap minObsFreq minObsFreq = false ∧
    lookaheadPrestageAdmissible true false false li nextLi nLayers missN maxBaseMiss laIssued laCap obsFreq minObsFreq = false := by
  unfold lookaheadPrestageAdmissible
  have hNotLe : ¬ (minObsFreq ≤ obsFreq) := by omega
  simp [hNotLe]

/-- Adversarial Counterexample 11: Evicting a Tier-2 slot belonging to the current
    or a future layer (`slotLayer >= curLayer`) violates `lookaheadRingSlotSafe`. -/
theorem counterexample_blind_lookahead_clobbers_upcoming_layer
    (slotEp compEp curLayer futureOffset : Nat) :
    lookaheadRingSlotSafe false slotEp compEp ((curLayer + futureOffset : Nat) : Int) curLayer = false := by
  unfold lookaheadRingSlotSafe
  simp only [Bool.not_false, Bool.true_and, Bool.and_eq_false_iff, decide_eq_false_iff_not]
  right
  omega

/-- Net wave latency reduction when quiescent batched lookahead eliminates a GPU CB
    halt (`cbHaltCost > laExtraIoCost`), with `0` pinned SMP carriers. -/
theorem lookahead_prestage_cb_break_elimination_net_savings
    (baseWaveUs cbHaltUs laExtraIoUs inflightStripes hostProcs : Nat)
    (hSave : laExtraIoUs < cbHaltUs) :
    baseWaveUs + laExtraIoUs < baseWaveUs + cbHaltUs ∧
    pinnedSmpCarriers inflightStripes hostProcs true = 0 := by
  exact ⟨by omega, rfl⟩

-- ============================================================================
-- 11. Shannon Second-Chance (LFU-Credit) Tier-2 Ring Replacement Law
-- ============================================================================

def stagingRingMaxCredits : Nat := 3

def stagingRingCreditInc (credits maxCredits : Nat) : Nat :=
  min maxCredits (credits + 1)

def stagingRingCreditDecay (credits : Nat) : Nat :=
  credits - 1

inductive SecondChanceAction where
  | skip
  | evict
  | decay
  deriving DecidableEq, Repr

/-- Single-pass bounded second-chance victim classifier on a Tier-2 ring slot:
    - `.skip`: pinned in current call or GPU epoch still in flight (QSBR WAR guard)
    - `.evict`: QSBR-safe unpinned slot with `credits = 0` (1-off cold candidate)
    - `.decay`: QSBR-safe unpinned warm slot (`credits >= 1`), decrements credit and survives! -/
def stagingRingSecondChanceAction
    (pinnedInCall : Bool) (slotGpuEp completedGpuEp credits : Nat) : SecondChanceAction :=
  if pinnedInCall || !(decide (slotGpuEp ≤ completedGpuEp)) then
    .skip
  else if credits == 0 then
    .evict
  else
    .decay

/-- Credit-guarded lookahead slot safety: speculative `li -> li+1` lookahead
    NEVER evicts a warm Tier-2 slot carrying `credits >= 1`. -/
def lookaheadRingSlotCreditSafe
    (pinnedInCall : Bool) (slotGpuEp completedGpuEp : Nat)
    (slotLayer : Int) (curLayer credits : Nat) : Bool :=
  lookaheadRingSlotSafe pinnedInCall slotGpuEp completedGpuEp slotLayer curLayer &&
  decide (credits == 0)

theorem second_chance_preserves_qsbr_and_pin_safety
    (pinned : Bool) (slotEp compEp credits : Nat)
    (hAct : stagingRingSecondChanceAction pinned slotEp compEp credits ≠ .skip) :
    pinned = false ∧ slotEp ≤ compEp := by
  unfold stagingRingSecondChanceAction at hAct
  cases pinned with
  | true =>
    simp at hAct
  | false =>
    by_cases hLe : slotEp ≤ compEp
    · exact ⟨rfl, hLe⟩
    · simp [hLe] at hAct

theorem second_chance_protects_credited_warm_slot_over_cold_miss
    (slotEp compEp credits : Nat)
    (hEp : slotEp ≤ compEp) (hWarm : credits ≥ 1) :
    stagingRingSecondChanceAction false slotEp compEp credits = .decay ∧
    stagingRingSecondChanceAction false slotEp compEp 0 = .evict ∧
    stagingRingCreditDecay credits < credits := by
  unfold stagingRingSecondChanceAction stagingRingCreditDecay
  have hNe0 : (credits == 0) = false := by
    cases credits with
    | zero => omega
    | succ _ => rfl
  simp [hEp, hNe0]
  omega

theorem second_chance_credit_bounded
    (credits maxCredits : Nat) :
    stagingRingCreditInc credits maxCredits ≤ maxCredits := by
  unfold stagingRingCreditInc
  exact Nat.min_le_left _ _

theorem lookahead_credit_safe_never_evicts_warm_tier2_slot
    (pinned : Bool) (slotEp compEp curLayer credits : Nat) (slotLayer : Int)
    (hSafe : lookaheadRingSlotCreditSafe pinned slotEp compEp slotLayer curLayer credits = true) :
    lookaheadRingSlotSafe pinned slotEp compEp slotLayer curLayer = true ∧
    credits = 0 := by
  unfold lookaheadRingSlotCreditSafe at hSafe
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hSafe
  exact hSafe

/-- Adversarial Counterexample 12: A blind FIFO circular clock immediately evicts
    a `credits = 3` warm Tier-2 workhorse slot on any 1-off cold miss; Shannon
    second-chance decays it (`3 -> 2`) and skips to a `credits = 0` cold slot instead,
    while credit-safe lookahead rejects the warm slot outright. -/
theorem counterexample_blind_clock_clobbers_warm_tier2_slot :
    stagingRingSecondChanceAction false 10 10 3 = .decay ∧
    stagingRingCreditDecay 3 = 2 ∧
    stagingRingSecondChanceAction false 10 10 0 = .evict ∧
    lookaheadRingSlotCreditSafe false 10 10 2 5 3 = false ∧
    lookaheadRingSlotCreditSafe false 10 10 2 5 0 = true := by
  decide

-- ============================================================================
-- 12. Decoupled GPU-Overlapped Non-Blocking `li -> li+1` Co-Router Async Staging
-- ============================================================================

/-- Slot admission for Tier-2 second-chance eviction when a slot may carry an
    in-flight background `F_NOCACHE` lookahead DMA (`inflight = true`). -/
def stagingRingSecondChanceActionWithInflight
    (pinnedInCall inflight : Bool) (slotGpuEp completedGpuEp credits : Nat) : SecondChanceAction :=
  stagingRingSecondChanceAction (pinnedInCall || inflight) slotGpuEp completedGpuEp credits

/-- Slot admission for launching background `li -> li+1` lookahead DMA:
    strictly excludes both pinned slots and already-in-flight DMA slots. -/
def lookaheadRingSlotAsyncSafe
    (pinnedInCall inflight : Bool) (slotGpuEp completedGpuEp : Nat)
    (slotLayer : Int) (curLayer credits : Nat) : Bool :=
  (!inflight) && lookaheadRingSlotCreditSafe pinnedInCall slotGpuEp completedGpuEp slotLayer curLayer credits

/-- GPU `e2addr` publication gate for background lookahead slots:
    a background lookahead slot may be bound into GPU `e2addr` strictly AFTER all
    async `F_NOCACHE` stripes complete (`dmaDone = true`) and `inflight = false` (`0` torn reads!). -/
def asyncLookaheadGpuBindSafe (dmaDone inflight : Bool) : Bool :=
  dmaDone && (!inflight)

/-- Critical-path NVMe bytes blocking the stopped GPU before resuming `Plan(li)`. -/
def bundledLookaheadCriticalPathBytes (missN laN expertBytes : Nat) : Nat :=
  (missN + laN) * expertBytes

def decoupledLookaheadCriticalPathBytes (missN _laN expertBytes : Nat) : Nat :=
  missN * expertBytes

theorem inflight_slot_never_evicted_or_clobbered
    (pinned : Bool) (slotEp compEp curLayer credits : Nat) (slotLayer : Int) :
    stagingRingSecondChanceActionWithInflight pinned true slotEp compEp credits = .skip ∧
    lookaheadRingSlotAsyncSafe pinned true slotEp compEp slotLayer curLayer credits = false := by
  unfold stagingRingSecondChanceActionWithInflight stagingRingSecondChanceAction
    lookaheadRingSlotAsyncSafe
  simp

theorem inflight_slot_never_torn_read_by_gpu
    (dmaDone inflight : Bool)
    (hRisk : dmaDone = false ∨ inflight = true) :
    asyncLookaheadGpuBindSafe dmaDone inflight = false := by
  unfold asyncLookaheadGpuBindSafe
  rcases hRisk with hd | hi
  · simp [hd]
  · simp [hi]

theorem decoupled_lookahead_strictly_cuts_gpu_idle_bytes
    (missN laN expertBytes : Nat) (hLa : laN >= 1) (hBytes : expertBytes > 0) :
    decoupledLookaheadCriticalPathBytes missN laN expertBytes <
      bundledLookaheadCriticalPathBytes missN laN expertBytes ∧
    bundledLookaheadCriticalPathBytes missN laN expertBytes -
      decoupledLookaheadCriticalPathBytes missN laN expertBytes = laN * expertBytes := by
  unfold decoupledLookaheadCriticalPathBytes bundledLookaheadCriticalPathBytes
  have hDist : (missN + laN) * expertBytes = missN * expertBytes + laN * expertBytes :=
    Nat.add_mul missN laN expertBytes
  have hPos : laN * expertBytes > 0 := Nat.mul_pos (by omega) hBytes
  omega

/-- Adversarial Counterexample 13: Bundling `laN = 2` speculative `li + 1` experts
    into the same synchronous `await` as a `missN = 1` layer-`li` miss forces the
    stopped GPU to wait for `6,144 KiB` (`3x` the required `2,048 KiB`); decoupling
    `laN` into non-blocking background slots cuts GPU-stalled NVMe bytes `3x` with
    zero torn reads and zero eviction races. -/
theorem counterexample_bundled_lookahead_triples_gpu_stall_bytes :
    decoupledLookaheadCriticalPathBytes 1 2 2048 = 2048 ∧
    bundledLookaheadCriticalPathBytes 1 2 2048 = 6144 ∧
    asyncLookaheadGpuBindSafe false false = false ∧
    asyncLookaheadGpuBindSafe true true = false ∧
    asyncLookaheadGpuBindSafe true false = true := by
  decide

-- ============================================================================
-- 13. 1-MiB NVMe-Aligned Direct `F_NOCACHE` Stripe Law (`SMH-9a`)
-- ============================================================================

/-- `SMH-9a`: A `1 MiB` (`1,048,576 B`) Direct `F_NOCACHE` NVMe stripe unifies every
    sub-MiB expert tensor (including `576 KiB` Q4_K `gate`/`up` AND `840 KiB` Q6_K
    `down` on 35B MoE) into strictly `1` aligned `pread` per tensor (`3` vs `4` syscalls),
    eliminating the split `640 KiB + 200 KiB` unaligned tail read on Q6_K `down`. -/
def nvme1MibStripeBytes : Nat := 1048576

theorem nvme_1mib_stripe_unifies_sub_mib_q6k_down_tensor
    (tensorBytes : Nat) (hPos : tensorBytes > 0) (hLe : tensorBytes ≤ nvme1MibStripeBytes) :
    stripeCount tensorBytes nvme1MibStripeBytes = 1 := by
  unfold stripeCount nvme1MibStripeBytes at *
  have h0 : (tensorBytes == 0 || (1048576 == 0)) = false := by
    cases tensorBytes with
    | zero => omega
    | succ _ => rfl
  simp only [h0, Bool.false_eq_true, ↓reduceIte]
  have hDiv : (tensorBytes + 1048576 - 1) / 1048576 = 1 := by omega
  rw [hDiv]
  rfl

theorem counterexample_640k_splits_q6k_down_while_1mib_is_single_shot :
    stripeCount 589824 655360 = 1 ∧
    stripeCount 860160 655360 = 2 ∧
    stripeCount 589824 nvme1MibStripeBytes = 1 ∧
    stripeCount 860160 nvme1MibStripeBytes = 1 := by
  decide

#print axioms counterexample_1to1_core_cap_narrows_nm_actor_protocol
#print axioms nonblocking_bridge_zero_smp_carrier_pinning
#print axioms stripe_spans_pairwise_disjoint_and_bounded
#print axioms wake_pipe_release_before_notify_zero_lost_wakeup
#print axioms unified_nm_subsystems_zero_pinned_carriers
#print axioms nvme_640k_stripe_cover_q4k_and_q6k
#print axioms lookahead_prestage_never_evicts_current_or_future_wave_layer
#print axioms lookahead_prestage_requires_direct_nocache_and_evidence
#print axioms counterexample_blind_lookahead_clobbers_upcoming_layer
#print axioms lookahead_prestage_cb_break_elimination_net_savings
#print axioms second_chance_preserves_qsbr_and_pin_safety
#print axioms second_chance_protects_credited_warm_slot_over_cold_miss
#print axioms second_chance_credit_bounded
#print axioms lookahead_credit_safe_never_evicts_warm_tier2_slot
#print axioms counterexample_blind_clock_clobbers_warm_tier2_slot
#print axioms inflight_slot_never_evicted_or_clobbered
#print axioms inflight_slot_never_torn_read_by_gpu
#print axioms decoupled_lookahead_strictly_cuts_gpu_idle_bytes
#print axioms counterexample_bundled_lookahead_triples_gpu_stall_bytes
#print axioms nvme_1mib_stripe_unifies_sub_mib_q6k_down_tensor
#print axioms counterexample_640k_splits_q6k_down_while_1mib_is_single_shot

end Kontinuum.ShannonEntropyBpat.ActorStagingAndDelimitedContinuationOverlapLaw
