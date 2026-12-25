/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

ADR-0128 Formal Safety Proofs (Pure Core Lean 4, zero external dependencies).
All identifiers and theorem names are strictly zero-digit for POO namespace hygiene.
-/

namespace KontinuumHeadBankBudgetGovernance

def qkBlockElems : Nat := 256
def qkBlockBytes : Nat := 210
def bpsDenom : Nat := 10000
def scratchActFactor : Nat := 5
def scratchCandFactor : Nat := 12
def maxTenantDomain : Nat := 4294967295

def qkWeightBytes (vocab hidden : Nat) : Nat :=
  vocab * (hidden / qkBlockElems) * qkBlockBytes

def scratchBytes (maxReqs maxCands hidden : Nat) : Nat :=
  maxReqs * hidden * scratchActFactor + maxReqs * maxCands * scratchCandFactor

def handleTotalBytes (vocab hidden maxReqs maxCands : Nat) : Nat :=
  qkWeightBytes vocab hidden + scratchBytes maxReqs maxCands hidden

def effectiveByteBudget
    (staticCap umaAvail minReserve headroomBps : Nat)
    (probeOk : Bool)
    (fallbackCap : Nat) : Nat :=
  if !probeOk then
    min staticCap fallbackCap
  else if umaAvail <= minReserve then
    0
  else
    min staticCap (((umaAvail - minReserve) * headroomBps) / bpsDenom)

structure BudgetBankState where
  opened : Nat
  active : Nat
  opening : Nat
  idle : Nat
  closed : Nat
  evictions : Nat
  trimmed : Nat
  activeBytes : Nat
  openingBytes : Nat
  idleBytes : Nat
  effectiveBudget : Nat
  peakCommitted : Nat
  maxSlots : Nat
  draining : Bool
  deriving Repr, DecidableEq

def totalSlotsUsed (b : BudgetBankState) : Nat :=
  b.active + b.opening + b.idle

def totalCommittedBytes (b : BudgetBankState) : Nat :=
  b.activeBytes + b.openingBytes + b.idleBytes

def handlesConserved (b : BudgetBankState) : Prop :=
  b.opened = b.active + b.idle + b.closed

def slotsBounded (b : BudgetBankState) : Prop :=
  totalSlotsUsed b <= b.maxSlots

def bytesWithinBudget (b : BudgetBankState) : Prop :=
  totalCommittedBytes b <= b.effectiveBudget

def evictMultiIdle
    (b : BudgetBankState)
    (k : Nat)
    (freedBytes : Nat) : BudgetBankState :=
  { b with
    idle := b.idle - k
    closed := b.closed + k
    evictions := b.evictions + k
    idleBytes := b.idleBytes - freedBytes }

def reserveOpening
    (b : BudgetBankState)
    (needBytes : Nat) : BudgetBankState :=
  { b with
    opening := b.opening + 1
    openingBytes := b.openingBytes + needBytes
    peakCommitted := max b.peakCommitted (totalCommittedBytes b + needBytes) }

def commitOpenSuccess
    (b : BudgetBankState)
    (needBytes : Nat) : BudgetBankState :=
  { b with
    opened := b.opened + 1
    opening := b.opening - 1
    active := b.active + 1
    openingBytes := b.openingBytes - needBytes
    activeBytes := b.activeBytes + needBytes }

def commitOpenWhileDraining
    (b : BudgetBankState)
    (needBytes : Nat) : BudgetBankState :=
  { b with
    opened := b.opened + 1
    opening := b.opening - 1
    closed := b.closed + 1
    openingBytes := b.openingBytes - needBytes }

def abortOpenFailure
    (b : BudgetBankState)
    (needBytes : Nat) : BudgetBankState :=
  { b with
    opening := b.opening - 1
    openingBytes := b.openingBytes - needBytes }

def acquireIdleHit
    (b : BudgetBankState)
    (slotBytes : Nat) : BudgetBankState :=
  { b with
    idle := b.idle - 1
    active := b.active + 1
    idleBytes := b.idleBytes - slotBytes
    activeBytes := b.activeBytes + slotBytes }

def releaseActiveNormal
    (b : BudgetBankState)
    (slotBytes : Nat) : BudgetBankState :=
  { b with
    active := b.active - 1
    idle := b.idle + 1
    activeBytes := b.activeBytes - slotBytes
    idleBytes := b.idleBytes + slotBytes }

def releaseActiveDraining
    (b : BudgetBankState)
    (slotBytes : Nat) : BudgetBankState :=
  { b with
    active := b.active - 1
    closed := b.closed + 1
    activeBytes := b.activeBytes - slotBytes }

def trimIdleBatch
    (b : BudgetBankState)
    (k : Nat)
    (freedBytes : Nat) : BudgetBankState :=
  { b with
    idle := b.idle - k
    closed := b.closed + k
    trimmed := b.trimmed + k
    idleBytes := b.idleBytes - freedBytes }

def drainAllIdle (b : BudgetBankState) : BudgetBankState :=
  { b with
    draining := true
    idle := 0
    closed := b.closed + b.idle
    idleBytes := 0 }

def validTenantDomain (t : Nat) : Bool :=
  decide (1 <= t && t <= maxTenantDomain)

def exactLegacyPostCount : Nat := 12
def exactMeshPostCount : Nat := 2

def islandPostRouteAllowed (routeId : Nat) : Bool :=
  decide (1 <= routeId && routeId <= exactLegacyPostCount + exactMeshPostCount)

def modularityContractOk
    (rootSsFiles topBinFiles subpkgs digitFiles staleImports maxLoc : Nat) : Bool :=
  decide (rootSsFiles = 0 && topBinFiles = 0 && subpkgs >= 11
          && digitFiles = 0 && staleImports = 0 && maxLoc < 800)

-- =========================================================================
-- 30 Public Safety Theorems (zero private, zero digits in theorem names)
-- =========================================================================

theorem handle_bytes_ge_qk_weight (v h r c : Nat) :
    handleTotalBytes v h r c >= qkWeightBytes v h := by
  unfold handleTotalBytes
  omega

theorem handle_bytes_ge_scratch (v h r c : Nat) :
    handleTotalBytes v h r c >= scratchBytes r c h := by
  unfold handleTotalBytes
  omega

theorem handle_bytes_mono_vocab {vA vB : Nat} (h r c : Nat) (hle : vA <= vB) :
    handleTotalBytes vA h r c <= handleTotalBytes vB h r c := by
  unfold handleTotalBytes qkWeightBytes
  have hm : vA * (h / qkBlockElems) <= vB * (h / qkBlockElems) :=
    Nat.mul_le_mul_right _ hle
  have hm2 : vA * (h / qkBlockElems) * qkBlockBytes <= vB * (h / qkBlockElems) * qkBlockBytes :=
    Nat.mul_le_mul_right _ hm
  omega

theorem handle_bytes_mono_reqs (v h : Nat) {rA rB : Nat} (c : Nat) (hle : rA <= rB) :
    handleTotalBytes v h rA c <= handleTotalBytes v h rB c := by
  unfold handleTotalBytes scratchBytes
  have h1 : rA * h * scratchActFactor <= rB * h * scratchActFactor :=
    Nat.mul_le_mul_right _ (Nat.mul_le_mul_right _ hle)
  have h2 : rA * c * scratchCandFactor <= rB * c * scratchCandFactor :=
    Nat.mul_le_mul_right _ (Nat.mul_le_mul_right _ hle)
  omega

theorem handle_bytes_mono_cands (v h r : Nat) {cA cB : Nat} (hle : cA <= cB) :
    handleTotalBytes v h r cA <= handleTotalBytes v h r cB := by
  unfold handleTotalBytes scratchBytes
  have h1 : r * cA <= r * cB := Nat.mul_le_mul_left _ hle
  have h2 : r * cA * scratchCandFactor <= r * cB * scratchCandFactor :=
    Nat.mul_le_mul_right _ h1
  omega

theorem handle_bytes_positive_when_valid (v h r c : Nat) (hv : v >= 1) (hh : h >= qkBlockElems) :
    handleTotalBytes v h r c >= qkBlockBytes := by
  unfold handleTotalBytes qkWeightBytes
  have hd : h / qkBlockElems >= 1 := by
    unfold qkBlockElems at *
    omega
  have hm : v * (h / qkBlockElems) >= 1 := Nat.mul_pos hv hd
  have hm2 : v * (h / qkBlockElems) * qkBlockBytes >= 1 * qkBlockBytes :=
    Nat.mul_le_mul_right _ hm
  omega

theorem sample_small_vocab_exact :
    handleTotalBytes 32768 256 4 64 = 6889472 := by
  decide

theorem sample_large_vocab_exact :
    handleTotalBytes 65536 256 4 64 = 13770752 := by
  decide

theorem effective_budget_le_static
    (s u r bps : Nat) (ok : Bool) (fb : Nat) :
    effectiveByteBudget s u r bps ok fb <= s := by
  unfold effectiveByteBudget
  cases ok
  · simp [Nat.min_le_left]
  · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    split
    · exact Nat.zero_le s
    · exact Nat.min_le_left _ _

theorem effective_budget_probe_fail_le_fallback
    (s u r bps fb : Nat) :
    effectiveByteBudget s u r bps false fb <= fb := by
  unfold effectiveByteBudget
  simp [Nat.min_le_right]

theorem effective_budget_zero_below_reserve
    (s u r bps fb : Nat) (hle : u <= r) :
    effectiveByteBudget s u r bps true fb = 0 := by
  unfold effectiveByteBudget
  simp [hle]

theorem effective_budget_mono_uma
    (s : Nat) {uA uB : Nat} (r bps fb : Nat) (hle : uA <= uB) :
    effectiveByteBudget s uA r bps true fb <= effectiveByteBudget s uB r bps true fb := by
  unfold effectiveByteBudget
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
  split
  · exact Nat.zero_le _
  · split
    · omega
    · have hsub : uA - r <= uB - r := Nat.sub_le_sub_right hle r
      have hmul : (uA - r) * bps <= (uB - r) * bps := Nat.mul_le_mul_right bps hsub
      have hdiv : (uA - r) * bps / bpsDenom <= (uB - r) * bps / bpsDenom :=
        Nat.div_le_div_right hmul
      omega

theorem effective_budget_mono_static
    {sA sB : Nat} (u r bps : Nat) (ok : Bool) (fb : Nat) (hle : sA <= sB) :
    effectiveByteBudget sA u r bps ok fb <= effectiveByteBudget sB u r bps ok fb := by
  unfold effectiveByteBudget
  cases ok
  · simp only [Bool.not_false, ↓reduceIte]; omega
  · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    split
    · omega
    · omega

theorem evict_multi_preserves_conservation
    (b : BudgetBankState) (k freed : Nat)
    (hc : handlesConserved b) (hk : k <= b.idle) :
    handlesConserved (evictMultiIdle b k freed) := by
  unfold handlesConserved evictMultiIdle at *
  dsimp only
  omega

theorem evict_multi_reduces_committed_bytes
    (b : BudgetBankState) (k freed : Nat) (hf : freed <= b.idleBytes) :
    totalCommittedBytes (evictMultiIdle b k freed) = totalCommittedBytes b - freed := by
  unfold totalCommittedBytes evictMultiIdle
  dsimp only
  omega

theorem evict_multi_preserves_slots_bounded
    (b : BudgetBankState) (k freed : Nat) (hs : slotsBounded b) :
    slotsBounded (evictMultiIdle b k freed) := by
  unfold slotsBounded totalSlotsUsed evictMultiIdle at *
  dsimp only
  omega

theorem reserve_opening_preserves_conservation
    (b : BudgetBankState) (need : Nat) (hc : handlesConserved b) :
    handlesConserved (reserveOpening b need) := by
  unfold handlesConserved reserveOpening at *
  dsimp only
  omega

theorem reserve_opening_preserves_budget
    (b : BudgetBankState) (need : Nat)
    (hfit : totalCommittedBytes b + need <= b.effectiveBudget) :
    bytesWithinBudget (reserveOpening b need) := by
  unfold bytesWithinBudget totalCommittedBytes reserveOpening at *
  dsimp only
  omega

theorem reserve_opening_preserves_slots
    (b : BudgetBankState) (need : Nat)
    (hslot : totalSlotsUsed b + 1 <= b.maxSlots) :
    slotsBounded (reserveOpening b need) := by
  unfold slotsBounded totalSlotsUsed reserveOpening at *
  dsimp only
  omega

theorem commit_open_success_preserves_conservation
    (b : BudgetBankState) (need : Nat) (hc : handlesConserved b) :
    handlesConserved (commitOpenSuccess b need) := by
  unfold handlesConserved commitOpenSuccess at *
  dsimp only
  omega

theorem commit_open_success_preserves_bytes
    (b : BudgetBankState) (need : Nat) (hneed : need <= b.openingBytes) :
    totalCommittedBytes (commitOpenSuccess b need) = totalCommittedBytes b := by
  unfold totalCommittedBytes commitOpenSuccess
  dsimp only
  omega

theorem commit_open_draining_preserves_conservation
    (b : BudgetBankState) (need : Nat) (hc : handlesConserved b) :
    handlesConserved (commitOpenWhileDraining b need) := by
  unfold handlesConserved commitOpenWhileDraining at *
  dsimp only
  omega

theorem abort_open_failure_preserves_conservation
    (b : BudgetBankState) (need : Nat) (hc : handlesConserved b) :
    handlesConserved (abortOpenFailure b need) := by
  unfold handlesConserved abortOpenFailure at *
  dsimp only
  omega

theorem acquire_hit_preserves_conservation_and_bytes
    (b : BudgetBankState) (sb : Nat)
    (hc : handlesConserved b) (hi : 1 <= b.idle) (hsb : sb <= b.idleBytes) :
    handlesConserved (acquireIdleHit b sb)
      ∧ totalCommittedBytes (acquireIdleHit b sb) = totalCommittedBytes b := by
  unfold handlesConserved totalCommittedBytes acquireIdleHit at *
  dsimp only
  omega

theorem release_normal_preserves_conservation_and_bytes
    (b : BudgetBankState) (sb : Nat)
    (hc : handlesConserved b) (ha : 1 <= b.active) (hsb : sb <= b.activeBytes) :
    handlesConserved (releaseActiveNormal b sb)
      ∧ totalCommittedBytes (releaseActiveNormal b sb) = totalCommittedBytes b := by
  unfold handlesConserved totalCommittedBytes releaseActiveNormal at *
  dsimp only
  omega

theorem release_draining_preserves_conservation
    (b : BudgetBankState) (sb : Nat)
    (hc : handlesConserved b) (ha : 1 <= b.active) :
    handlesConserved (releaseActiveDraining b sb) := by
  unfold handlesConserved releaseActiveDraining at *
  dsimp only
  omega

theorem trim_idle_preserves_conservation_and_reduces_bytes
    (b : BudgetBankState) (k freed : Nat)
    (hc : handlesConserved b) (hk : k <= b.idle) (hf : freed <= b.idleBytes) :
    handlesConserved (trimIdleBatch b k freed)
      ∧ totalCommittedBytes (trimIdleBatch b k freed) = totalCommittedBytes b - freed := by
  unfold handlesConserved totalCommittedBytes trimIdleBatch at *
  dsimp only
  omega

theorem drain_all_idle_zeroes_idle_and_conserves
    (b : BudgetBankState) (hc : handlesConserved b) :
    handlesConserved (drainAllIdle b)
      ∧ (drainAllIdle b).idle = 0
      ∧ (drainAllIdle b).idleBytes = 0 := by
  unfold handlesConserved drainAllIdle at *
  dsimp only
  omega

theorem tenant_zero_and_overflow_rejected :
    validTenantDomain 0 = false
      ∧ validTenantDomain (maxTenantDomain + 1) = false
      ∧ validTenantDomain 1 = true
      ∧ validTenantDomain maxTenantDomain = true := by
  decide

theorem route_allowlist_and_modularity_bounds :
    islandPostRouteAllowed 0 = false
      ∧ islandPostRouteAllowed 14 = true
      ∧ islandPostRouteAllowed 15 = false
      ∧ modularityContractOk 0 0 11 0 0 797 = true
      ∧ modularityContractOk 1 0 11 0 0 797 = false
      ∧ modularityContractOk 0 1 11 0 0 797 = false
      ∧ modularityContractOk 4 0 11 0 0 797 = false
      ∧ modularityContractOk 0 0 11 1 0 797 = false
      ∧ modularityContractOk 0 0 11 0 0 800 = false := by
  decide

end KontinuumHeadBankBudgetGovernance
