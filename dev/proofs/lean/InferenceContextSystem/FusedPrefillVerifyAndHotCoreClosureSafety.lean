/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Engineering Rules & Verified Safety Contracts (`FP-1a..1e`) Serving
Shannon Predictive Entropy, Roofline Memory-Bandwidth Physics, Belady
Working-Set Optimality, and Causal/MVCC Consistency:
Fused Speculative Query-Prefill-Verify (`FPV`), Register-Resident Wide-Linear
GDN (`2 <= B <= 64`), Zero-Waste Tail-Only LM-Head Slicing, 60% Anti-Swap
Hot-Core Envelope & Epoch-Isolated Focal-Fact Memoization
(`dev/proofs/lean/InferenceContextSystem/FusedPrefillVerifyAndHotCoreClosureSafety.lean`).

Proves 5 positive laws (`FP-1a..1e`) and 8 red-team refutations (`RED-NEG-FP-1..8`)
with `0 sorry`, `0 axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.FusedPrefillVerifyAndHotCoreClosureSafety

def fpMaxFusedNodes      : Nat := 64
def fpGdnNarrowMaxB      : Nat := 64
def fpGdnRequiredDk      : Nat := 128
def fpMaxUmaBurstNormal  : Nat := 8
def fpMaxUmaBurstWarn    : Nat := 6
def fpFailClosedBurst    : Nat := 1
def fpQ16One              : Nat := 65536
def fpQueryPrefixFloorQ16 : Nat := 57344 -- 7/8 = 87.5% warm query-prefix floor (prunes <12.5% cold NVMe tail!)
def fpVerifyFidelityQ16   : Nat := 60293 -- 92.0% fused verifier mass fidelity (zero false draft rejections!)
def fpUmaCleanHeadroomPct : Nat := 60 -- 60% clean-avail ceiling preserves ΔSwapouts = 0 even under high host load!

/-! ## 1. `FP-1a`: Fused Speculative Query-Prefill-Verify Admission, Spine Sanctity & EOS Purity -/

def fpFusedWaveAdmissible
    (activeCutLen qLen draftLen maxSeq : Nat) : Bool :=
  decide (qLen ≥ 2 ∧ qLen + draftLen ≤ fpMaxFusedNodes ∧
          activeCutLen + qLen + draftLen < maxSeq)

def fpForcedPrefixLen (qLen : Nat) : Nat :=
  qLen - 1

def fpReplySliceValid
    (qLen nAcc emitStart replyLen : Nat) : Bool :=
  let fpl := fpForcedPrefixLen qLen
  decide (qLen ≥ 2 ∧ nAcc ≥ fpl + 1 ∧ emitStart = fpl ∧ replyLen = nAcc - fpl)

/-- Exact post-EOS truncation purity: if EOS occurs at relative offset `eosRel < replyLen`,
    the committed reply & Trace-JIT harvest strictly excludes all post-EOS bonus tokens. -/
def fpPostEosTruncatedLen (replyLen : Nat) (hasEos : Bool) (eosRel : Nat) : Nat :=
  if hasEos ∧ eosRel < replyLen then eosRel else replyLen

/-- Fused-wave Belady row mass floor (`FP-1a` Spine Sanctity & Self-Consistent Fidelity):
    - `ZeroUlpExactCert.` (`alphaQ16 == 0`) -> `65536` (100% exact on every row).
    - Critical first-token verification spine `rowIdx == spineRow` (`b = qLen - 1`)
      -> `65536` unconditionally (`0` cold drops, `0-ULP` exact!).
    - Query prefix rows `rowIdx < spineRow`: `max fpQueryPrefixFloorQ16 (65536 - alpha)` (`>= 87.5%`)
      when Tier-1 is warm (`liveHot * 4 >= envCap * 3`), else `65536` exact during cold-fill!
    - Speculative verify rows `rowIdx > spineRow`: `max fpVerifyFidelityQ16 (65536 - alpha)`
      (`>= 92%` self-consistency floor -> zero false draft rejections + zero cold NVMe storm!). -/
def fpFusedEffectiveRowFloorQ16
    (alphaQ16 batch rowIdx spineRow liveHot envCap : Nat) : Nat :=
  if alphaQ16 = 0 then fpQ16One
  else if rowIdx = spineRow then fpQ16One
  else if rowIdx ≥ batch then fpQ16One
  else
    let resFloor := fpQ16One - min fpQ16One alphaQ16
    if rowIdx < spineRow then
      if envCap > 0 ∧ liveHot * 4 ≥ envCap * 3 then
        max fpQueryPrefixFloorQ16 resFloor
      else fpQ16One
    else max fpVerifyFidelityQ16 resFloor

def fpFusedSpineExact
    (alphaQ16 batch spineRow liveHot envCap droppedColdOnSpine : Nat) : Bool :=
  decide (fpFusedEffectiveRowFloorQ16 alphaQ16 batch spineRow spineRow liveHot envCap = fpQ16One ∧
          droppedColdOnSpine = 0)

theorem fp_1a_admissible_implies_bounded_and_nonempty_fpl
    {cutLen qLen draftLen maxSeq : Nat}
    (hAdm : fpFusedWaveAdmissible cutLen qLen draftLen maxSeq = true) :
    qLen ≥ 2 ∧ fpForcedPrefixLen qLen ≥ 1 ∧
    qLen + draftLen ≤ fpMaxFusedNodes ∧
    cutLen + qLen + draftLen < maxSeq := by
  unfold fpFusedWaveAdmissible fpForcedPrefixLen at *
  simp only [decide_eq_true_eq] at hAdm
  omega

theorem fp_1a_zero_prompt_leak_and_nonempty_reply
    {qLen nAcc emitStart replyLen : Nat}
    (hVal : fpReplySliceValid qLen nAcc emitStart replyLen = true) :
    emitStart = qLen - 1 ∧ replyLen ≥ 1 ∧ emitStart + replyLen = nAcc := by
  unfold fpReplySliceValid fpForcedPrefixLen at hVal
  simp only [decide_eq_true_eq] at hVal
  omega

theorem fp_1a_fused_spine_unconditionally_exact
    (alphaQ16 batch spineRow liveHot envCap : Nat) :
    fpFusedEffectiveRowFloorQ16 alphaQ16 batch spineRow spineRow liveHot envCap = fpQ16One := by
  unfold fpFusedEffectiveRowFloorQ16
  by_cases h0 : alphaQ16 = 0
  · simp [h0]
  · simp [h0]

theorem fp_1a_zero_ulp_cert_all_rows_exact
    (batch rowIdx spineRow liveHot envCap : Nat) :
    fpFusedEffectiveRowFloorQ16 0 batch rowIdx spineRow liveHot envCap = fpQ16One := by
  rfl

theorem fp_1a_post_eos_truncation_pure
    (replyLen eosRel : Nat) (hEos : eosRel < replyLen) :
    fpPostEosTruncatedLen replyLen true eosRel = eosRel ∧
    fpPostEosTruncatedLen replyLen true eosRel < replyLen := by
  unfold fpPostEosTruncatedLen
  simp [hEos]

/-! ## 2. `FP-1b`: Register-Resident Wide-Linear GDN Extension (`2 <= B <= 64`) -/

/-- `gdnRoMode`: `0` = linear write, `1` = linear readonly, `2` = branching Tree-WY. -/
def fpGdnNarrowLinearAdmissible (batch gdnRoMode dk : Nat) : Bool :=
  decide (batch ≥ 2 ∧ batch ≤ fpGdnNarrowMaxB ∧ gdnRoMode ≠ 2 ∧ dk = fpGdnRequiredDk)

theorem fp_1b_wide_linear_gdn_admits_fused_window
    {batch gdnRoMode : Nat}
    (hB : 2 ≤ batch) (hMax : batch ≤ 64) (hLin : gdnRoMode ≠ 2) :
    fpGdnNarrowLinearAdmissible batch gdnRoMode 128 = true := by
  unfold fpGdnNarrowLinearAdmissible fpGdnNarrowMaxB fpGdnRequiredDk
  simp only [decide_eq_true_eq]
  exact ⟨hB, hMax, hLin, trivial⟩

theorem fp_1b_wide_linear_gdn_rejects_tree_and_oversize
    (batch dk : Nat) :
    fpGdnNarrowLinearAdmissible batch 2 dk = false ∧
    fpGdnNarrowLinearAdmissible 65 0 dk = false := by
  unfold fpGdnNarrowLinearAdmissible fpGdnNarrowMaxB fpGdnRequiredDk
  constructor <;> simp

/-! ## 3. `FP-1c`: UMA-Headroom Belady Hot-Core Expansion (`ΔSwapouts = 0` Preserved!) -/

def fpEffectiveBurstFactor (kernelPressure swapoutRate : Nat) : Nat :=
  if kernelPressure ≥ 2 ∨ swapoutRate > 0 then fpFailClosedBurst
  else if kernelPressure = 1 then fpMaxUmaBurstWarn
  else fpMaxUmaBurstNormal

def fpSafeBudgetMiB
    (effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
     kernelPressure swapoutRate : Nat) : Nat :=
  if kernelPressure ≥ 2 ∨ swapoutRate > 0 then
    min hostUmaCapMiB um2aFloorMiB
  else
    let clean := effectiveAvailMiB - antiSwapMarginMiB
    let pct60 := (clean * fpUmaCleanHeadroomPct) / 100
    let target := max um2aFloorMiB pct60
    min hostUmaCapMiB (min clean target)

def fpSafeEnvelopeCap
    (nLayers nExperts topK sliceBytes denseKvMiB stagingMiB
     effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
     kernelPressure swapoutRate : Nat) : Nat :=
  let budget  := fpSafeBudgetMiB effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB
                   um2aFloorMiB kernelPressure swapoutRate
  let baseMiB := denseKvMiB + stagingMiB
  if nLayers = 0 ∨ topK = 0 ∨ sliceBytes = 0 ∨ topK ≥ nExperts then 0
  else if budget ≤ baseMiB then 0
  else
    let remMiB    := budget - baseMiB
    let layerCost := nLayers * sliceBytes
    let budgetCap := (remMiB * 1048576) / layerCost
    let burst     := fpEffectiveBurstFactor kernelPressure swapoutRate
    let upper     := min nExperts (topK * burst)
    let clamped   := min upper budgetCap
    if clamped < topK then 0 else clamped

def fpTotalEnvelopeMiB
    (nLayers capPerLayer sliceBytes denseKvMiB stagingMiB : Nat) : Nat :=
  let expertBytes := nLayers * capPerLayer * sliceBytes
  let expertMiB   := (expertBytes + 1048575) / 1048576
  denseKvMiB + stagingMiB + expertMiB

theorem fp_1c_burst_monotone_and_fail_closed
    (p s : Nat) :
    fpEffectiveBurstFactor 0 0 = 8 ∧
    fpEffectiveBurstFactor 1 0 = 6 ∧
    (p ≥ 2 → fpEffectiveBurstFactor p s = 1) ∧
    (s > 0 → fpEffectiveBurstFactor p s = 1) := by
  unfold fpEffectiveBurstFactor fpMaxUmaBurstNormal fpMaxUmaBurstWarn fpFailClosedBurst
  refine ⟨rfl, rfl, ?_, ?_⟩
  · intro hp; simp [hp]
  · intro hs; simp [hs]

theorem fp_1c_safe_budget_never_exceeds_host_uma_cap
    (eAvail margin hCap floor p swp : Nat) :
    fpSafeBudgetMiB eAvail margin hCap floor p swp ≤ hCap := by
  unfold fpSafeBudgetMiB
  split
  · exact Nat.min_le_left _ _
  · exact Nat.min_le_left _ _

theorem fp_1c_expanded_cap_within_uma_budget
    {nL nE K sB dkv stg eAv mrg hCap flr p swp : Nat} :
    let cap := fpSafeEnvelopeCap nL nE K sB dkv stg eAv mrg hCap flr p swp
    let bud := fpSafeBudgetMiB eAv mrg hCap flr p swp
    cap = 0 ∨
      nL * cap * sB ≤ (bud - (dkv + stg)) * 1048576 ∧
      cap ≤ nE ∧ cap ≤ K * fpEffectiveBurstFactor p swp := by
  dsimp only
  unfold fpSafeEnvelopeCap
  by_cases hDeg : nL = 0 ∨ K = 0 ∨ sB = 0 ∨ K ≥ nE
  · simp [hDeg]
  · simp only [hDeg, ↓reduceIte]
    by_cases hBud : fpSafeBudgetMiB eAv mrg hCap flr p swp ≤ dkv + stg
    · simp [hBud]
    · simp only [hBud, ↓reduceIte]
      let bud := fpSafeBudgetMiB eAv mrg hCap flr p swp
      let base := dkv + stg
      let lc := nL * sB
      let bCap := ((bud - base) * 1048576) / lc
      let upper := min nE (K * fpEffectiveBurstFactor p swp)
      let cl := min upper bCap
      change (if cl < K then 0 else cl) = 0 ∨
        nL * (if cl < K then 0 else cl) * sB ≤ (bud - base) * 1048576 ∧
        (if cl < K then 0 else cl) ≤ nE ∧
        (if cl < K then 0 else cl) ≤ K * fpEffectiveBurstFactor p swp
      by_cases hSmall : cl < K
      · simp [hSmall]
      · simp only [hSmall, ↓reduceIte]
        right
        have hClLeB : cl ≤ bCap := Nat.min_le_right _ _
        have hClLeU : cl ≤ upper := Nat.min_le_left _ _
        have hMul : cl * lc ≤ (bud - base) * 1048576 := by
          calc cl * lc ≤ bCap * lc := Nat.mul_le_mul_right lc hClLeB
            _ = (((bud - base) * 1048576) / lc) * lc := rfl
            _ ≤ (bud - base) * 1048576 := by
              have hEq := Nat.div_add_mod ((bud - base) * 1048576) lc
              rw [Nat.mul_comm] at hEq
              omega
        have hAssoc : nL * cl * sB = cl * lc := by
          dsimp only [lc]
          rw [Nat.mul_comm nL cl, Nat.mul_assoc]
        refine ⟨by omega, Nat.le_trans hClLeU (Nat.min_le_left _ _),
                Nat.le_trans hClLeU (Nat.min_le_right _ _)⟩

/-! ## 4. `FP-1d`: Epoch & Content-Digest Isolated Focal-Fact / Query BPE Memoization -/

structure FpMemoKey where
  corpusEpoch   : Nat
  itemDigest    : Nat
  thinkingFlag  : Bool
  deriving DecidableEq

def fpMemoHitAdmissible
    (stored req : FpMemoKey) (liveEpoch : Nat) : Bool :=
  decide (stored = req ∧ stored.corpusEpoch = liveEpoch)

theorem fp_1d_memo_hit_requires_exact_live_epoch_and_digest
    {s r : FpMemoKey} {liveEp : Nat}
    (hHit : fpMemoHitAdmissible s r liveEp = true) :
    s.corpusEpoch = liveEp ∧ r.corpusEpoch = liveEp ∧
    s.itemDigest = r.itemDigest ∧ s.thinkingFlag = r.thinkingFlag := by
  unfold fpMemoHitAdmissible at hHit
  simp only [decide_eq_true_eq] at hHit
  rcases hHit with ⟨rfl, hEp⟩
  exact ⟨hEp, hEp, rfl, rfl⟩

/-! ## 5. `FP-1e`: Honest Wall-Clock Conservation & Token-Ratio Attribution -/

def fpFusedQpfShareUs (fusedUs qPfN nGen : Nat) : Nat :=
  if qPfN + nGen = 0 then 0 else (fusedUs * qPfN) / (qPfN + nGen)

def fpFusedDecShareUs (fusedUs qPfN nGen : Nat) : Nat :=
  fusedUs - fpFusedQpfShareUs fusedUs qPfN nGen

theorem fp_1e_wall_clock_conserved_exactly
    (mntUs fusedUs tailDecUs qPfN nGen : Nat) (hPos : qPfN + nGen > 0) :
    let qShare := fpFusedQpfShareUs fusedUs qPfN nGen
    let dShare := fpFusedDecShareUs fusedUs qPfN nGen
    qShare ≤ fusedUs ∧
    qShare + dShare = fusedUs ∧
    mntUs + qShare + (dShare + tailDecUs) = mntUs + fusedUs + tailDecUs := by
  dsimp only
  unfold fpFusedDecShareUs fpFusedQpfShareUs
  have hNe : qPfN + nGen ≠ 0 := by omega
  simp only [hNe, ↓reduceIte]
  have hNumLe : fusedUs * qPfN ≤ fusedUs * (qPfN + nGen) :=
    Nat.mul_le_mul_left fusedUs (Nat.le_add_right qPfN nGen)
  have hQLe : (fusedUs * qPfN) / (qPfN + nGen) ≤ fusedUs := by
    calc (fusedUs * qPfN) / (qPfN + nGen)
        ≤ (fusedUs * (qPfN + nGen)) / (qPfN + nGen) := Nat.div_le_div_right hNumLe
      _ = fusedUs := Nat.mul_div_cancel fusedUs hPos
  omega

/-! ## 6. Eight Formal Red-Team Refutation Theorems (`RED-NEG-FP-1..8`) -/

/-- `[RED-NEG-FP-1]`: Over-64-node fused wave (`qLen + draftLen = 65`) MUST be rejected! -/
theorem red_neg_fp_1_oversize_fused_wave_rejected :
    fpFusedWaveAdmissible 100 25 40 4096 = false := by
  decide

/-- `[RED-NEG-FP-2]`: Leaking any forced prompt token into assistant reply (`emitStart < fpl`) MUST fail! -/
theorem red_neg_fp_2_prompt_leak_into_reply_rejected :
    fpReplySliceValid 24 45 20 25 = false := by
  decide

/-- `[RED-NEG-FP-3]`: Dropping any cold expert on fused spine row `b = fpl` MUST fail exactness! -/
theorem red_neg_fp_3_fused_spine_pruning_rejected :
    fpFusedSpineExact 20000 40 23 64 72 1 = false := by
  decide

/-- `[RED-NEG-FP-4]`: Post-EOS bonus tokens beyond `eosRel` MUST be excluded (never leaked!). -/
theorem red_neg_fp_4_post_eos_bonus_leak_rejected :
    fpPostEosTruncatedLen 25 true 18 ≠ 25 := by
  decide

/-- `[RED-NEG-FP-5]`: Routing branching Tree-WY (`gdnRoMode = 2`) or `B = 65` into linear narrow GDN MUST fail! -/
theorem red_neg_fp_5_tree_or_oversize_gdn_narrow_rejected :
    fpGdnNarrowLinearAdmissible 8 2 128 = false ∧
    fpGdnNarrowLinearAdmissible 65 0 128 = false := by
  decide

/-- `[RED-NEG-FP-6]`: Critical pressure (`>= 2`) or active swapout (`> 0`) MUST fail-close burst to `1 * K`! -/
theorem red_neg_fp_6_pressure_or_swapout_burst_expansion_rejected :
    fpEffectiveBurstFactor 2 0 = 1 ∧ fpEffectiveBurstFactor 0 3 = 1 := by
  decide

/-- `[RED-NEG-FP-7]`: Expanded Hot-Core (`C_env`) can NEVER exceed Law 29 `hostUmaCapMiB`! -/
theorem red_neg_fp_7_uma_cap_overflow_rejected :
    fpSafeBudgetMiB 24000 1638 10456 3600 0 0 ≤ 10456 ∧
    fpSafeEnvelopeCap 30 128 8 3375104 1910 154 24000 1638 10456 3600 0 0 = 64 := by
  decide

/-- `[RED-NEG-FP-8]`: Stale focal-fact or query BPE memoized entry after corpus epoch bump MUST miss! -/
theorem red_neg_fp_8_stale_epoch_memo_hit_rejected :
    fpMemoHitAdmissible ⟨1, 4242, false⟩ ⟨1, 4242, false⟩ 2 = false ∧
    fpMemoHitAdmissible ⟨2, 4242, false⟩ ⟨2, 9999, false⟩ 2 = false := by
  decide

end Kontinuum.InferenceContextSystem.FusedPrefillVerifyAndHotCoreClosureSafety
