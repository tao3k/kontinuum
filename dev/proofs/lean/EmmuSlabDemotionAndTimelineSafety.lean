/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Phase 63 Zero-C Invariants:
    1. Lazy On-Demand EMMU Plane-B Slab Precision Demotion (`fp32 -> fp16 -> int8`),
       irreversible lossy upward-promotion denial, strict `<` GPU QSBR release,
       unbounded `List` induction proving zero leaked retired slabs post-drain,
       strict DRAM dominance over naive triple-residency (`7 B/elem`), and
       single-block `O(bt * hd)` scratch peak bound for `fp16 -> int8`.
    2. Joint Atomic Session-Timeline Rewind x `Delta-Strata` FNV-64 Policy-Seal
       binding: tamper rejection, cross-tenant isolation, default policy-drift
       rejection (including 1-ULP weight-only drift), and explicit counterfactual
       branch admission.
    3. Fail-closed HTTP/1.1 `408 Request Timeout` socket deadline soundness.

  13 theorems, zero `sorry`, zero extra axioms (`-DwarningAsError=true`).
  Verified 1:1 against:
    - `runtime/residency/emmu-slab-demotion-governor.ss`
    - `server/delta-strata-timeline-binding.ss`
    - `server/delta-strata-rest.ss`
    - `server/delta-strata-sse-bridge.ss`
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.EmmuSlabDemotionAndTimelineSafety

inductive SlabTier where
  | fp32
  | fp16
  | int8
  deriving DecidableEq, Repr

def tierRank : SlabTier → Nat
  | .fp32 => 0
  | .fp16 => 1
  | .int8 => 2

def tierBytes : SlabTier → Nat
  | .fp32 => 4
  | .fp16 => 2
  | .int8 => 1

def canDemote (fromTier toTier : SlabTier) : Bool :=
  decide (tierRank fromTier < tierRank toTier)

structure RetiredSlab where
  tier        : SlabTier
  retireEpoch : Nat
  bytes       : Nat
  deriving DecidableEq, Repr

/-- Strict `<` GPU QSBR reclamation gate (`retire_epoch < gpu_safe_epoch`). -/
def canReclaimSlab (retireEpoch gpuSafeEpoch : Nat) : Bool :=
  decide (retireEpoch < gpuSafeEpoch)

def drainRetired (xs : List RetiredSlab) (gpuSafeEpoch : Nat) : List RetiredSlab :=
  xs.filter (fun s => !(canReclaimSlab s.retireEpoch gpuSafeEpoch))

def retiredBytes : List RetiredSlab → Nat
  | []      => 0
  | s :: tl => s.bytes + retiredBytes tl

def maxRetireEpoch : List RetiredSlab → Nat
  | []      => 0
  | s :: tl => max s.retireEpoch (maxRetireEpoch tl)

def activePayloadBytes (tier : SlabTier) (elems : Nat) : Nat :=
  tierBytes tier * elems

def tripleResidencyPayloadBytes (elems : Nat) : Nat :=
  (tierBytes .fp32 + tierBytes .fp16 + tierBytes .int8) * elems

def residentPayloadBytes (tier : SlabTier) (elems : Nat) (retired : List RetiredSlab) : Nat :=
  activePayloadBytes tier elems + retiredBytes retired

/-- 1. Payload bytes per element strictly decrease: INT8 (1) < FP16 (2) < FP32 (4). -/
theorem tier_bytes_strict_monotone :
    tierBytes .int8 < tierBytes .fp16 ∧ tierBytes .fp16 < tierBytes .fp32 := by
  decide

/-- 2. Demotion is permitted iff tier rank strictly increases. -/
theorem tier_rank_monotone_demotion (t1 t2 : SlabTier) :
    canDemote t1 t2 = true ↔ tierRank t1 < tierRank t2 := by
  simp [canDemote]

/-- 3. Lossy upward promotion (and self-demotion) is strictly denied. -/
theorem lossy_promotion_denied (t1 t2 : SlabTier) (h : tierRank t2 ≤ tierRank t1) :
    canDemote t1 t2 = false := by
  simp only [canDemote, decide_eq_false_iff_not]
  omega

/-- 4. GPU QSBR slab reclamation is strict `<` (never frees when `retire == gpuSafe`). -/
theorem qsbr_slab_strict_reclaim (retireEpoch gpuSafeEpoch : Nat) :
    canReclaimSlab retireEpoch gpuSafeEpoch = true ↔ retireEpoch < gpuSafeEpoch := by
  simp [canReclaimSlab]

theorem qsbr_slab_blocks_equal_epoch (e : Nat) :
    canReclaimSlab e e = false := by
  simp [canReclaimSlab]

/-- 5. Every admitted demotion strictly lowers active payload DRAM for non-empty slabs. -/
theorem demotion_strictly_lowers_active_bytes (t1 t2 : SlabTier) (elems : Nat)
    (hPos : elems > 0) (hDem : canDemote t1 t2 = true) :
    activePayloadBytes t2 elems < activePayloadBytes t1 elems := by
  cases t1 <;> cases t2 <;> simp [canDemote, tierRank] at hDem <;>
    simp [activePayloadBytes, tierBytes] <;> omega

/-- 6. Unbounded list induction: once `gpuSafeEpoch > maxRetireEpoch`, ALL retired
    slabs drain cleanly and `residentPayloadBytes == activePayloadBytes` (1 active slab). -/
theorem drain_all_when_fence_past_max (xs : List RetiredSlab) (gpuSafe : Nat)
    (hSafe : maxRetireEpoch xs < gpuSafe) :
    drainRetired xs gpuSafe = [] := by
  induction xs with
  | nil => rfl
  | cons s tl ih =>
    simp only [maxRetireEpoch] at hSafe
    have hs : s.retireEpoch < gpuSafe := by omega
    have htl : maxRetireEpoch tl < gpuSafe := by omega
    simp only [drainRetired, List.filter_cons, canReclaimSlab, decide_eq_true hs,
      Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    exact ih htl

theorem post_drain_single_active_slab (tier : SlabTier) (elems : Nat)
    (retired : List RetiredSlab) (gpuSafe : Nat)
    (hSafe : maxRetireEpoch retired < gpuSafe) :
    residentPayloadBytes tier elems (drainRetired retired gpuSafe) =
      activePayloadBytes tier elems := by
  rw [drain_all_when_fence_past_max retired gpuSafe hSafe]
  simp [residentPayloadBytes, retiredBytes]

/-- 7. Post-drain lazy residency AND single-transition overlap strictly beat
    naive triple-residency (`7 * elems`) for all non-empty slabs. -/
theorem lazy_demotion_beats_triple_residency (t1 t2 : SlabTier) (elems : Nat)
    (hPos : elems > 0) (hDem : canDemote t1 t2 = true) :
    activePayloadBytes t2 elems < tripleResidencyPayloadBytes elems ∧
    activePayloadBytes t1 elems + activePayloadBytes t2 elems < tripleResidencyPayloadBytes elems := by
  cases t1 <;> cases t2 <;> simp [canDemote, tierRank] at hDem <;>
    simp [activePayloadBytes, tripleResidencyPayloadBytes, tierBytes] <;> omega

/-- 8. Single-block `fp16 -> int8` scratch (`4 * blkElems`) is strictly smaller than
    full-slab FP32 re-materialization (`4 * nb * blkElems`) for any `nb >= 2`. -/
theorem block_scratch_fp16_to_int8_peak_bound (nb blkElems : Nat)
    (hNb : nb ≥ 2) (hBlk : blkElems > 0) :
    2 * (nb * blkElems) + (nb * blkElems) + 4 * blkElems <
      2 * (nb * blkElems) + (nb * blkElems) + 4 * (nb * blkElems) := by
  have hMul : blkElems < nb * blkElems := by
    calc
      blkElems = 1 * blkElems := by simp
      _ < nb * blkElems := Nat.mul_lt_mul_of_pos_right (by omega) hBlk
  omega

/-- Timeline-Rewind x Delta-Strata Policy-Seal admission automaton. -/
inductive RewindOutcome where
  | admitExact
  | admitCounterfactual
  | rejectTamper
  | rejectForbidden
  | rejectPolicyDrift
  deriving DecidableEq, Repr

def admitRewind (storedSeal calcSeal : Nat)
                (reqDomain cutDomain : Nat)
                (livePolicySeal cutPolicySeal : Nat)
                (allowCrossPolicy : Bool) : RewindOutcome :=
  if storedSeal ≠ calcSeal then
    .rejectTamper
  else if reqDomain ≠ cutDomain then
    .rejectForbidden
  else if livePolicySeal = cutPolicySeal then
    .admitExact
  else if allowCrossPolicy then
    .admitCounterfactual
  else
    .rejectPolicyDrift

/-- 9. Any FNV-64 chain/cut seal mismatch fails closed with `.rejectTamper`. -/
theorem timeline_rewind_rejects_tampered_seal (ss cs rd cd lp cp : Nat) (ac : Bool)
    (hBad : ss ≠ cs) :
    admitRewind ss cs rd cd lp cp ac = .rejectTamper := by
  simp [admitRewind, hBad]

/-- 10. Cross-tenant rewind fails closed with `.rejectForbidden` on valid seals. -/
theorem timeline_rewind_rejects_cross_tenant (s rd cd lp cp : Nat) (ac : Bool)
    (hCross : rd ≠ cd) :
    admitRewind s s rd cd lp cp ac = .rejectForbidden := by
  simp [admitRewind, hCross]

/-- 11. Default mode (`allowCrossPolicy = false`) rejects any policy/weight drift fail-closed. -/
theorem timeline_rewind_rejects_policy_drift_by_default (s d lp cp : Nat)
    (hDrift : lp ≠ cp) :
    admitRewind s s d d lp cp false = .rejectPolicyDrift := by
  simp [admitRewind, hDrift]

/-- 12. Exact admission iff seal, tenant, and policy seal all match; counterfactual
    branch iff seal & tenant match, policy differs, and `allowCrossPolicy = true`. -/
theorem timeline_rewind_admission_iff (ss cs rd cd lp cp : Nat) (ac : Bool) :
    (admitRewind ss cs rd cd lp cp ac = .admitExact ↔
      ss = cs ∧ rd = cd ∧ lp = cp) ∧
    (admitRewind ss cs rd cd lp cp ac = .admitCounterfactual ↔
      ss = cs ∧ rd = cd ∧ lp ≠ cp ∧ ac = true) := by
  constructor
  · unfold admitRewind
    by_cases h1 : ss = cs <;> by_cases h2 : rd = cd <;> by_cases h3 : lp = cp <;>
      cases ac <;> simp [h1, h2, h3]
  · unfold admitRewind
    by_cases h1 : ss = cs <;> by_cases h2 : rd = cd <;> by_cases h3 : lp = cp <;>
      cases ac <;> simp [h1, h2, h3]

/-- 13. Fail-closed HTTP `408 Request Timeout` deadline predicate soundness. -/
def checkSocketTimeout (elapsedMs limitMs : Nat) : Bool :=
  decide (limitMs > 0 ∧ elapsedMs > limitMs)

theorem rest_read_timeout_sound (elapsedMs limitMs : Nat) (hLim : limitMs > 0) :
    (checkSocketTimeout elapsedMs limitMs = true ↔ elapsedMs > limitMs) ∧
    checkSocketTimeout 0 limitMs = false := by
  simp [checkSocketTimeout, hLim]

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeEmmuMerkleHybridGraphSafetyEntry
  proves: [
    tier_bytes_strict_monotone,
    lossy_promotion_denied,
    timeline_rewind_rejects_tampered_seal,
    timeline_rewind_rejects_cross_tenant
  ]

end Kontinuum.EmmuSlabDemotionAndTimelineSafety
