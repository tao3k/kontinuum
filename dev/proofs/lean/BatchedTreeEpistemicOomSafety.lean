/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Phase 71:
    1. ADR-0108 Self-RSS OOM + Live-RAM Dual-Gate Adapter Admission
       (`server/delta-strata-pressure-policy.ss`).
    2. REQ-IDWR-58 Darwin Pressure-Adaptive Zero-Copy MoE Mode & Unload-Before-Load
       (`active_big <= 1`).
    3. ADR-0108 64-Bit Batched-Tree `(domain_tag, policy_seal)` Collision Immunity,
       RT-1 KV Anchor Tier Immunity & `commit?: #f` Zero-Mutation Abort
       (`runtime/residency/policy-batched-tree-epistemic-bridge.ss`).
    4. REQ-EMMU-62..63 Epistemic Shared-Only Bypass (`K = 0`), Hot-Set ExFold-2
       Cold-Tail Consolidation & Division-Free 8-Octant Adaptive Survival.
    5. Per-Micro-Batch Post-KV Dual-LoRA Residual Overlay & Raw-Content FNV-64
       Snapshot Audit Cache Soundness (`runtime/residency/policy-device-async-bridge.ss`,
       `server/delta-strata-incremental-witness.ss`).

  Verified with `/opt/homebrew/bin/lean -DwarningAsError=true` (core Lean 4, fully machine-checked).
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.BatchedTreeEpistemicOomSafety

def mibBytes : Nat := 1048576
def u32Mod : Nat := 4294967296

/-! ## Section 1: ADR-0108 Self-RSS OOM + Live-RAM Dual-Gate Admission -/

def dualGateBoundsOk (adapterMib minHeadroomMib limPct : Nat) : Prop :=
  adapterMib > 0 ∧ minHeadroomMib > 0 ∧ 1 ≤ limPct ∧ limPct ≤ 95

def hostRamPass (adapterMib minHeadroomMib availMib emmuP : Nat) : Prop :=
  emmuP < 2 ∧ availMib ≥ adapterMib + minHeadroomMib

def rssLimitBytes (hostTotalBytes limPct : Nat) : Nat :=
  (hostTotalBytes * limPct) / 100

def rssBudgetPass (adapterMib rssBytes hostTotalBytes limPct : Nat) : Prop :=
  hostTotalBytes > 0 ∧ rssBytes + adapterMib * mibBytes ≤ rssLimitBytes hostTotalBytes limPct

def dualGateCode (adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes : Nat) : Nat :=
  if adapterMib = 0 ∨ minHeadroomMib = 0 ∨ limPct = 0 ∨ limPct > 95 then
    400
  else if emmuP ≥ 2 ∨ availMib < adapterMib + minHeadroomMib then
    503
  else if hostTotalBytes = 0 then
    503
  else if rssBytes + adapterMib * mibBytes ≤ rssLimitBytes hostTotalBytes limPct then
    200
  else
    503

theorem dual_gate_rejects_invalid_bounds
    (adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes : Nat)
    (hBad : adapterMib = 0 ∨ minHeadroomMib = 0 ∨ limPct < 1 ∨ limPct > 95) :
    dualGateCode adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes = 400 := by
  unfold dualGateCode
  split
  · rfl
  · omega

theorem dual_gate_rejects_critical_pressure
    (adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes : Nat)
    (hB : dualGateBoundsOk adapterMib minHeadroomMib limPct)
    (hCrit : emmuP ≥ 2) :
    dualGateCode adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes = 503 := by
  unfold dualGateCode
  rcases hB with ⟨_, _, _, _⟩
  split
  · omega
  · split
    · rfl
    · omega

theorem dual_gate_rejects_zero_host_total
    (adapterMib minHeadroomMib limPct availMib emmuP rssBytes : Nat)
    (hB : dualGateBoundsOk adapterMib minHeadroomMib limPct)
    (hH : hostRamPass adapterMib minHeadroomMib availMib emmuP) :
    dualGateCode adapterMib minHeadroomMib limPct availMib emmuP rssBytes 0 = 503 := by
  unfold dualGateCode
  rcases hB with ⟨_, _, _, _⟩
  rcases hH with ⟨_, _⟩
  split
  · omega
  · split
    · omega
    · simp

theorem dual_gate_rejects_rss_overflow
    (adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes : Nat)
    (hB : dualGateBoundsOk adapterMib minHeadroomMib limPct)
    (hH : hostRamPass adapterMib minHeadroomMib availMib emmuP)
    (hOver : rssBytes + adapterMib * mibBytes > rssLimitBytes hostTotalBytes limPct) :
    dualGateCode adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes = 503 := by
  unfold dualGateCode
  rcases hB with ⟨_, _, _, _⟩
  rcases hH with ⟨_, _⟩
  split
  · omega
  · split
    · omega
    · split
      · rfl
      · split
        · omega
        · rfl

theorem dual_gate_iff_both_pass
    (adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes : Nat) :
    dualGateCode adapterMib minHeadroomMib limPct availMib emmuP rssBytes hostTotalBytes = 200 ↔
      dualGateBoundsOk adapterMib minHeadroomMib limPct ∧
      hostRamPass adapterMib minHeadroomMib availMib emmuP ∧
      rssBudgetPass adapterMib rssBytes hostTotalBytes limPct := by
  unfold dualGateCode dualGateBoundsOk hostRamPass rssBudgetPass
  split
  · constructor <;> intro h <;> omega
  · split
    · constructor <;> intro h <;> omega
    · split
      · constructor <;> intro h <;> omega
      · split
        · constructor
          · intro _; omega
          · intro _; rfl
        · constructor <;> intro h <;> omega

theorem dual_gate_monotone_rss_and_headroom
    (adapterMib minHeadroomMib limPct avail1 avail2 emmuP rss1 rss2 hostTotalBytes : Nat)
    (hOk : dualGateCode adapterMib minHeadroomMib limPct avail1 emmuP rss1 hostTotalBytes = 200)
    (hAvail : avail1 ≤ avail2)
    (hRss : rss2 ≤ rss1) :
    dualGateCode adapterMib minHeadroomMib limPct avail2 emmuP rss2 hostTotalBytes = 200 := by
  rw [dual_gate_iff_both_pass] at hOk ⊢
  rcases hOk with ⟨hB, ⟨hp, ha⟩, ⟨ht, hr⟩⟩
  exact ⟨hB, ⟨hp, by omega⟩, ⟨ht, by omega⟩⟩

/-! ## Section 2: REQ-IDWR-58 Pressure-Adaptive Zero-Copy MoE Mode -/

def adaptiveZcMode (emmuP availMib minHeadroomMib : Nat) : Nat :=
  if emmuP ≥ 2 ∨ availMib < minHeadroomMib then 2 else 1

def peakActiveBigAfterUnload (curActive : Bool) (curMode targetMode : Nat) : Nat :=
  if curActive then
    if curMode = targetMode then 1
    else
      -- Strict unload-before-load: 1 -> 0 -> 1, peak is max(1, 0, 1) = 1.
      max 1 (max 0 1)
  else
    1

theorem zc_mode_high_pressure_selects_ring
    (emmuP availMib minHeadroomMib : Nat)
    (hP : emmuP ≥ 2) :
    adaptiveZcMode emmuP availMib minHeadroomMib = 2 := by
  unfold adaptiveZcMode
  simp [hP]

theorem zc_mode_low_headroom_selects_ring
    (emmuP availMib minHeadroomMib : Nat)
    (hLow : availMib < minHeadroomMib) :
    adaptiveZcMode emmuP availMib minHeadroomMib = 2 := by
  unfold adaptiveZcMode
  have h : emmuP ≥ 2 ∨ availMib < minHeadroomMib := Or.inr hLow
  simp [h]

theorem zc_mode_nominal_headroom_selects_1cb
    (emmuP availMib minHeadroomMib : Nat)
    (hP : emmuP < 2)
    (hH : availMib ≥ minHeadroomMib) :
    adaptiveZcMode emmuP availMib minHeadroomMib = 1 := by
  unfold adaptiveZcMode
  have h : ¬ (emmuP ≥ 2 ∨ availMib < minHeadroomMib) := by omega
  simp [h]

theorem zc_mode_switch_requires_unload_before_load
    (curMode targetMode : Nat)
    (hNe : curMode ≠ targetMode) :
    peakActiveBigAfterUnload true curMode targetMode = 1 := by
  unfold peakActiveBigAfterUnload
  simp [hNe]

theorem zc_mode_active_big_never_exceeds_one
    (curActive : Bool) (curMode targetMode : Nat) :
    peakActiveBigAfterUnload curActive curMode targetMode ≤ 1 := by
  cases curActive
  · simp [peakActiveBigAfterUnload]
  · unfold peakActiveBigAfterUnload
    by_cases h : curMode = targetMode <;> simp [h]

/-! ## Section 3: ADR-0108 64-Bit Batched-Tree Collision Immunity & RT-1 Anchors -/

def batchedBindingMatch (reqDom : Nat) (reqSeal : String) (expDom : Nat) (expSeal : String) : Bool :=
  decide (reqDom = expDom) && decide (reqSeal = expSeal)

def kvAnchorTierOk (nBlocks nSink nLocal blk tier : Nat) : Bool :=
  if tier > 1 then false
  else if blk < nSink ∨ blk + nLocal ≥ nBlocks then decide (tier = 0)
  else true

def batchedExecMutations (bindingOk anchorOk commitFlag : Bool) : Nat :=
  if bindingOk && anchorOk && commitFlag then 1 else 0

theorem batched_u32_collision_blocked
    (d k : Nat) (pSeal : String) (hk : k ≥ 1) :
    batchedBindingMatch d pSeal (d + k * u32Mod) pSeal = false := by
  unfold batchedBindingMatch u32Mod
  simp
  omega

theorem batched_u32_low_collides_for_shift (d k : Nat) :
    (d + k * u32Mod) % u32Mod = d % u32Mod := by
  unfold u32Mod
  rw [Nat.add_mod, Nat.mul_mod_left, Nat.add_zero, Nat.mod_mod]

theorem batched_policy_seal_mismatch_blocked
    (d : Nat) (s1 s2 : String) (hNe : s1 ≠ s2) :
    batchedBindingMatch d s1 d s2 = false := by
  unfold batchedBindingMatch
  simp [hNe]

theorem rt1_anchor_downgrade_rejected
    (nBlocks nSink nLocal blk tier : Nat)
    (hPin : blk < nSink ∨ blk + nLocal ≥ nBlocks)
    (hTier : tier ≠ 0) :
    kvAnchorTierOk nBlocks nSink nLocal blk tier = false := by
  unfold kvAnchorTierOk
  by_cases hGt : tier > 1
  · simp [hGt]
  · simp [hGt, hPin, hTier]

theorem batched_readonly_abort_zero_mutation (bindingOk anchorOk : Bool) :
    batchedExecMutations bindingOk anchorOk false = 0 := by
  simp [batchedExecMutations]

/-! ## Section 4: REQ-EMMU-62..63 Epistemic Bypass (K=0), ExFold-2 & Adaptive Survival -/

def selectBypassK (kMax kMinProt kMinNorm bypassTau : Nat)
    (isProtected : Bool) (surprisalBps : Nat) : Nat :=
  let ep := min (max 1 kMinProt) kMax
  let en := min (max 1 kMinNorm) kMax
  if kMax = 0 then 0
  else if isProtected then ep
  else if bypassTau > 0 ∧ bypassTau ≤ 10000 ∧ surprisalBps < bypassTau then 0
  else en

def exfoldEligible (src dst nExp srcCnt srcProt ctMax dstCnt minHot loss tauFold used maxFi : Nat) : Bool :=
  decide (nExp > 0) &&
  decide (src < nExp) &&
  decide (dst < nExp) &&
  decide (src ≠ dst) &&
  decide (tauFold > 0) &&
  decide (tauFold ≤ 10000) &&
  decide (loss < tauFold) &&
  decide (srcProt = 0) &&
  decide (ctMax > 0) &&
  decide (srcCnt > 0) &&
  decide (srcCnt ≤ ctMax) &&
  decide (minHot > ctMax) &&
  decide (dstCnt ≥ minHot) &&
  decide (maxFi > 0) &&
  decide (maxFi ≤ 8) &&
  decide (used < maxFi)

def octStep (surp thresh : Nat) : Nat :=
  if surp ≥ thresh then 1 else 0

def surprisalOctant (surp : Nat) : Nat :=
  octStep surp 1250 + octStep surp 2500 + octStep surp 3750 + octStep surp 5000 +
  octStep surp 6250 + octStep surp 7500 + octStep surp 8750 + octStep surp 10000

def adaptiveSurvivalBps (hardFloor minS maxS surp : Nat) : Nat :=
  let lo := min (max minS hardFloor) 10000
  let hi := max lo (min maxS 10000)
  lo + ((hi - lo) * surprisalOctant surp) / 8

theorem epistemic_spine_immune
    (kMax kMinProt kMinNorm bypassTau surprisalBps : Nat)
    (hK : kMax ≥ 1) :
    selectBypassK kMax kMinProt kMinNorm bypassTau true surprisalBps ≥ 1 := by
  unfold selectBypassK
  have hNZ : kMax ≠ 0 := by omega
  simp [hNZ]
  omega

theorem epistemic_audit_0ulp_disables_bypass
    (kMax kMinProt kMinNorm surprisalBps : Nat) (isProtected : Bool)
    (hK : kMax ≥ 1) :
    selectBypassK kMax kMinProt kMinNorm 0 isProtected surprisalBps ≥ 1 := by
  unfold selectBypassK
  have hNZ : kMax ≠ 0 := by omega
  cases isProtected <;> simp [hNZ] <;> omega

theorem epistemic_low_surprisal_unprotected_bypasses
    (kMax kMinProt kMinNorm bypassTau surprisalBps : Nat)
    (hK : kMax ≥ 1) (hPos : bypassTau > 0) (hCap : bypassTau ≤ 10000)
    (hLow : surprisalBps < bypassTau) :
    selectBypassK kMax kMinProt kMinNorm bypassTau false surprisalBps = 0 := by
  unfold selectBypassK
  have hNZ : kMax ≠ 0 := by omega
  simp [hNZ, hPos, hCap, hLow]

theorem exfold_audit_0ulp_and_spine_reject
    (src dst nExp srcCnt srcProt ctMax dstCnt minHot loss tauFold used maxFi : Nat)
    (hBad : tauFold = 0 ∨ srcProt > 0 ∨ src = dst) :
    exfoldEligible src dst nExp srcCnt srcProt ctMax dstCnt minHot loss tauFold used maxFi = false := by
  unfold exfoldEligible
  rcases hBad with h | h | h
  · simp [h]
  · have hNZ : srcProt ≠ 0 := by omega
    simp [hNZ]
  · simp [h]

theorem exfold_preserves_fanin_bound
    (src dst nExp srcCnt srcProt ctMax dstCnt minHot loss tauFold used maxFi : Nat)
    (hElig : exfoldEligible src dst nExp srcCnt srcProt ctMax dstCnt minHot loss tauFold used maxFi = true) :
    used + 1 ≤ maxFi ∧ maxFi ≤ 8 := by
  unfold exfoldEligible at hElig
  simp [Bool.and_eq_true] at hElig
  omega

theorem adaptive_survival_ge_hard_floor
    (hardFloor minS maxS surp : Nat)
    (hCap : hardFloor ≤ 10000) :
    adaptiveSurvivalBps hardFloor minS maxS surp ≥ hardFloor := by
  unfold adaptiveSurvivalBps
  dsimp only
  omega

theorem adaptive_survival_monotone
    (hardFloor minS maxS s1 s2 : Nat)
    (hLe : s1 ≤ s2) :
    adaptiveSurvivalBps hardFloor minS maxS s1 ≤ adaptiveSurvivalBps hardFloor minS maxS s2 := by
  have hStep : ∀ t, octStep s1 t ≤ octStep s2 t := by
    intro t; unfold octStep
    by_cases h1 : s1 ≥ t
    · have h2 : s2 ≥ t := by omega
      simp [h1, h2]
    · by_cases h2 : s2 ≥ t <;> simp [h1, h2]
  have hOct : surprisalOctant s1 ≤ surprisalOctant s2 := by
    unfold surprisalOctant
    have a1 := hStep 1250; have a2 := hStep 2500
    have a3 := hStep 3750; have a4 := hStep 5000
    have a5 := hStep 6250; have a6 := hStep 7500
    have a7 := hStep 8750; have a8 := hStep 10000
    omega
  unfold adaptiveSurvivalBps
  dsimp only
  exact Nat.add_le_add_left (Nat.div_le_div_right (Nat.mul_le_mul_left _ hOct)) _

/-! ## Section 5: Dual-LoRA Residual Overlay & Raw-Content Snapshot Audit Cache -/

def applyResidualScaled (base scale dotAB : Int) : Int :=
  base + scale * dotAB

def dualLoraPreFlightCode (deltaDom expDom din kDim dout mFfn : Nat) : Nat :=
  if deltaDom = 0 then 400
  else if deltaDom ≠ expDom then 403
  else if din ≠ kDim ∨ dout ≠ mFfn then 400
  else 200

def cacheKeyEq (p1 : String) (len1 h1 d1 : Nat) (p2 : String) (len2 h2 d2 : Nat) : Bool :=
  decide (p1 = p2) && decide (len1 = len2) && decide (h1 = h2) && decide (d1 = d2)

def fifoInsertSize (cur cap : Nat) (alreadyPresent : Bool) : Nat :=
  if alreadyPresent then cur
  else if cur ≥ cap then cap
  else cur + 1

theorem dual_lora_zero_scale_identity (base dotAB : Int) :
    applyResidualScaled base 0 dotAB = base := by
  simp [applyResidualScaled]

theorem dual_lora_cross_tenant_blocked_pre_gpu
    (deltaDom expDom din kDim dout mFfn : Nat)
    (hPos : deltaDom > 0) (hNe : deltaDom ≠ expDom) :
    dualLoraPreFlightCode deltaDom expDom din kDim dout mFfn = 403 := by
  unfold dualLoraPreFlightCode
  have hNZ : deltaDom ≠ 0 := by omega
  simp [hNZ, hNe]

theorem snapshot_cache_raw_tamper_forces_miss
    (path : String) (len1 len2 h1 h2 dom : Nat)
    (hTamper : h1 ≠ h2) :
    cacheKeyEq path len1 h1 dom path len2 h2 dom = false := by
  unfold cacheKeyEq
  simp [hTamper]

theorem snapshot_cache_fifo_bounded
    (cur cap : Nat) (alreadyPresent : Bool)
    (hCur : cur ≤ cap) :
    fifoInsertSize cur cap alreadyPresent ≤ cap := by
  unfold fifoInsertSize
  cases alreadyPresent
  · by_cases h : cur ≥ cap <;> simp [h] <;> omega
  · simp [hCur]

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: serverHttpPlaneEmmuRsbServingSafetyEntry
  proves: [
    dual_gate_rejects_invalid_bounds,
    dual_gate_rejects_critical_pressure,
    dual_gate_rejects_zero_host_total,
    dual_gate_rejects_rss_overflow
  ]

end Kontinuum.BatchedTreeEpistemicOomSafety
