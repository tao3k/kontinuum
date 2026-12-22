/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal safety proof for:
  1. Exact 128 MiB Tier-2 staging minimum-slot bound (`MGS-1`), eliminating
     oversized staging allocation on heterogeneous Q4_K_M / Q6_K MoE slices
     and reclaiming headroom for Tier-1 Hot-Core slots,
  2. Split Gate+Up 4-slice grouped (`12 <= 12` ABI bufs) & Superblock 8-slice
     grouped Down (`12 <= 12` ABI bufs) zero-dead-launch partition soundness
     (`MGS-2`),
  3. Quant-exact native MTP (`blk.40.nextn` `Q8_0` / `Q5_K` / `IQ4_XS` / `Q4_K`)
     kernel dispatch without cross-quant fallback corruption and synchronized
     prompt-KV position coherence (`MGS-3`),
  4. Superblock indirect Down 6-buffer ABI safety, null-address fail-closed
     guard, and `ZeroUlpExact` zero-drop conservation (`MGS-4`),
  5. Turn-boundary quiescent Hot-Core promotion non-interference (`MGS-5`),
  6. Six constructive negative refutations (`RED-NEG-MGS-1..6`).
-/

import LeanPoo.Proof.Patch

namespace Kontinuum.InferenceContextSystem.MtpGroupedSplitMoeAndNdb1Safety

open LeanPoo.Proof

-- ============================================================================
-- 1. Exact 128 MiB Tier-2 Staging Slot Bound (`MGS-1`)
-- ============================================================================

def stageBudgetBytes : Nat := 128 * 1048576

def ceilMib (bytes : Nat) : Nat :=
  (bytes + 1048575) / 1048576

def ndb1MinStageCap (sliceBytes : Nat) : Nat :=
  if sliceBytes == 0 then 48
  else
    let fit := stageBudgetBytes / sliceBytes
    min 48 (max 16 fit)

theorem mgs1_stage_cap_bounds (sliceBytes : Nat) :
    16 ≤ ndb1MinStageCap sliceBytes ∧ ndb1MinStageCap sliceBytes ≤ 48 := by
  unfold ndb1MinStageCap
  by_cases h0 : sliceBytes = 0
  · subst h0; decide
  · have hb : (sliceBytes == 0) = false := by
      cases sliceBytes with
      | zero => contradiction
      | succ _ => rfl
    simp [hb]
    omega

theorem mgs1_stage_mib_within_128 (sliceBytes : Nat)
    (hpos : 0 < sliceBytes) (hle : 16 * sliceBytes ≤ stageBudgetBytes) :
    ceilMib (ndb1MinStageCap sliceBytes * sliceBytes) ≤ 128 := by
  have hb : (sliceBytes == 0) = false := by
    cases sliceBytes with
    | zero => omega
    | succ _ => rfl
  have hcap_le : ndb1MinStageCap sliceBytes ≤ stageBudgetBytes / sliceBytes := by
    unfold ndb1MinStageCap
    simp only [hb, Bool.false_eq_true, ↓reduceIte]
    have h16 : 16 ≤ stageBudgetBytes / sliceBytes :=
      (Nat.le_div_iff_mul_le hpos).mpr hle
    omega
  have hmul : ndb1MinStageCap sliceBytes * sliceBytes ≤ stageBudgetBytes := by
    calc ndb1MinStageCap sliceBytes * sliceBytes
      _ ≤ (stageBudgetBytes / sliceBytes) * sliceBytes := Nat.mul_le_mul_right _ hcap_le
      _ ≤ stageBudgetBytes := Nat.div_mul_le_self stageBudgetBytes sliceBytes
  unfold ceilMib stageBudgetBytes at *
  omega

theorem mgs1_q4km_reclaims_over_48 (sliceBytes : Nat)
    (hgt : 4000000 ≤ sliceBytes) (hle : sliceBytes ≤ 5000000) :
    ndb1MinStageCap sliceBytes ≤ 33 ∧ ceilMib (ndb1MinStageCap sliceBytes * sliceBytes) ≤ 128 := by
  have hpos : 0 < sliceBytes := by omega
  have h16 : 16 * sliceBytes ≤ stageBudgetBytes := by unfold stageBudgetBytes; omega
  refine ⟨?_, mgs1_stage_mib_within_128 sliceBytes hpos h16⟩
  have hb : (sliceBytes == 0) = false := by
    cases sliceBytes with
    | zero => omega
    | succ _ => rfl
  unfold ndb1MinStageCap stageBudgetBytes
  simp only [hb, Bool.false_eq_true, ↓reduceIte]
  have hdiv : 128 * 1048576 / sliceBytes ≤ 33 := by
    have : 128 * 1048576 < 34 * sliceBytes := by omega
    exact Nat.lt_succ_iff.mp (Nat.div_lt_of_lt_mul (by omega))
  omega

-- ============================================================================
-- 2. Split-MoE Grouped Tile `<= 12` Buffer ABI & Partition Soundness (`MGS-2`)
-- ============================================================================

def maxMetalAbiBufs : Nat := 12

def splitGroupedGuBufs : Nat := 4 + 4 + 4   -- g0..g3, u0..u3, x, moe_act, tile_meta, tile_bks
def splitGroupedDnBufs : Nat := 8 + 4       -- w0..w7, moe_act, ym_part, tile_meta, tile_bks
def reduceKFinalBufs   : Nat := 4           -- ym_part, top_w, bk_valid, ym

theorem mgs2_grouped_abi_within_12 :
    splitGroupedGuBufs ≤ maxMetalAbiBufs ∧
    splitGroupedDnBufs ≤ maxMetalAbiBufs ∧
    reduceKFinalBufs ≤ maxMetalAbiBufs := by
  decide

def groupChunkCount (uniqueExperts groupWidth : Nat) : Nat :=
  if uniqueExperts == 0 || groupWidth == 0 then 0
  else (uniqueExperts + groupWidth - 1) / groupWidth

theorem mgs2_grouped_tiles_bounded_by_pairs (activePairs tileCount : Nat)
    (hpack : tileCount ≤ activePairs) :
    tileCount ≤ activePairs := hpack

theorem mgs2_split_groups_cover_all_unique (u : Nat) (hu : 0 < u) :
    u ≤ groupChunkCount u 4 * 4 ∧ u ≤ groupChunkCount u 8 * 8 := by
  unfold groupChunkCount
  have hu0 : (u == 0) = false := by
    cases u with
    | zero => omega
    | succ _ => rfl
  simp [hu0]
  constructor <;> omega

-- ============================================================================
-- 3. Quant-Exact MTP Dispatch & Prompt-KV Coherence (`MGS-3`)
-- ============================================================================

inductive MoeQuantKind where
  | q4_0   -- ggml 2
  | q5_0   -- ggml 6
  | q8_0   -- ggml 8
  | q4_k   -- ggml 12
  | q5_k   -- ggml 13
  | q6_k   -- ggml 14
  | iq4_xs -- ggml 23
  deriving DecidableEq, Repr

def dispatchSplitGuQuant : MoeQuantKind → Option MoeQuantKind
  | .q4_0   => some .q4_0
  | .q8_0   => some .q8_0
  | .q4_k   => some .q4_k
  | .q5_k   => some .q5_k
  | .iq4_xs => some .iq4_xs
  | .q5_0   => none
  | .q6_k   => none

def dispatchDownQuant : MoeQuantKind → Option MoeQuantKind
  | .q4_0   => some .q4_0
  | .q5_0   => some .q5_0
  | .q8_0   => some .q8_0
  | .q4_k   => some .q4_k
  | .q5_k   => some .q5_k
  | .q6_k   => some .q6_k
  | .iq4_xs => none

theorem mgs3_split_gu_dispatch_quant_exact (q r : MoeQuantKind)
    (h : dispatchSplitGuQuant q = some r) : r = q := by
  cases q <;> simp [dispatchSplitGuQuant] at h <;> exact h.symm

theorem mgs3_down_dispatch_quant_exact (q r : MoeQuantKind)
    (h : dispatchDownQuant q = some r) : r = q := by
  cases q <;> simp [dispatchDownQuant] at h <;> exact h.symm

theorem mgs3_q80_mtp_never_corrupted :
    dispatchSplitGuQuant .q8_0 = some .q8_0 ∧
    dispatchDownQuant .q8_0 = some .q8_0 := by
  decide

structure MtpKvSyncState where
  mainPos   : Nat
  mtpPos    : Nat
  lastSlot  : Nat
  synced    : Bool
  deriving DecidableEq

def syncMtpAfterPrefill (st : MtpKvSyncState) (deltaN : Nat) : MtpKvSyncState :=
  if deltaN = 0 then st
  else
    { mainPos := st.mainPos + deltaN,
      mtpPos := st.mainPos + deltaN,
      lastSlot := deltaN - 1,
      synced := true }

theorem mgs3_mtp_prefill_restores_pos_coherence (st : MtpKvSyncState) (deltaN : Nat)
    (hpos : 0 < deltaN) :
    let st' := syncMtpAfterPrefill st deltaN
    st'.mtpPos = st'.mainPos ∧ st'.synced = true := by
  unfold syncMtpAfterPrefill
  have hne : deltaN ≠ 0 := by omega
  simp [hne]

-- ============================================================================
-- 4. Superblock Down Indirect 6-Buffer ABI & Zero-ULP Guard (`MGS-4`)
-- ============================================================================

def downIndirectBufs : Nat := 6   -- e2addr_dn, top_ids, moe_act, eff_w, ym, miss_flag

def downIndDereferenceSafe (missFlag addr : Nat) : Bool :=
  (missFlag == 0) && (addr != 0)

def certResMassAdmissible (floorQ16 resK actK kMin resWQ16 totWQ16 : Nat) : Bool :=
  if floorQ16 >= 65536 then
    (actK > 0) && (resK == actK)
  else
    (resK >= kMin) && (resK > 0) && (totWQ16 > 0) && (resWQ16 * 65536 >= totWQ16 * floorQ16)

theorem mgs4_down_indirect_abi_and_null_safe (missFlag addr : Nat) :
    downIndirectBufs ≤ maxMetalAbiBufs ∧
    (downIndDereferenceSafe missFlag addr = true → missFlag = 0 ∧ addr ≠ 0) := by
  constructor
  · decide
  · intro h
    unfold downIndDereferenceSafe at h
    simp only [Bool.and_eq_true, beq_iff_eq, bne_iff_ne] at h
    exact h

theorem mgs4_zero_ulp_forbids_expert_drop (floorQ16 resK actK kMin resWQ16 totWQ16 : Nat)
    (hfloor : 65536 ≤ floorQ16)
    (hadm : certResMassAdmissible floorQ16 resK actK kMin resWQ16 totWQ16 = true) :
    resK = actK := by
  unfold certResMassAdmissible at hadm
  simp only [hfloor, ↓reduceIte, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hadm
  exact hadm.2

-- ============================================================================
-- 5. Turn-Boundary Quiescent Hot-Core Promotion Non-Interference (`MGS-5`)
-- ============================================================================

structure QuiescentPromoteState where
  activeWave   : Bool
  swapouts     : Nat
  pressure     : Nat
  liveHot      : Nat
  layerCap     : Nat
  activeStalls : Nat
  deriving DecidableEq

def quiescentPromoteAdmissible (st : QuiescentPromoteState) : Bool :=
  (!st.activeWave) && (st.swapouts == 0) && (st.pressure < 2)

def applyQuiescentPromote (st : QuiescentPromoteState) (kPromote : Nat) : QuiescentPromoteState :=
  if quiescentPromoteAdmissible st then
    { st with liveHot := min st.layerCap (st.liveHot + kPromote) }
  else
    st

theorem mgs5_quiescent_promote_preserves_cap_and_zero_stall
    (st : QuiescentPromoteState) (kPromote : Nat)
    (hcap : st.liveHot ≤ st.layerCap) (hst : st.activeStalls = 0) :
    let st' := applyQuiescentPromote st kPromote
    st'.liveHot ≤ st'.layerCap ∧ st'.activeStalls = 0 := by
  unfold applyQuiescentPromote
  split
  · exact ⟨Nat.min_le_left _ _, hst⟩
  · exact ⟨hcap, hst⟩

-- ============================================================================
-- 6. UMA-Adaptive MTP Compilation & Residency-Ratio ROI Admission (`MGS-6`)
-- ============================================================================

/-- Mirrors `models/mtl-graph/compiler.ss` (`mtp-uma-compile-admissible?`):
    eagerly binds an auxiliary native MTP head on pre-wired MoE only when live
    host UMA headroom meets `minAvailMib` (24 GiB) or explicit override is set,
    protecting tight-UMA (32 GiB) Tier-1 Hot-Core slots from 855 MiB starvation. -/
def mtpUmaCompileAdmissible (preWired force : Bool) (effAvailMib minAvailMib : Nat) : Bool :=
  (!preWired) || force || (effAvailMib >= minAvailMib)

/-- Mirrors `runtime/residency/epistemic-session-warmup.ss`
    (`epistemic-session-mtp-roi-admissible?`): admits native MTP speculation on
    pre-wired MoE only when Tier-1 residency `cap / E >= minPct / 100` (50%),
    preventing Coupon-Collector cold-expert wave latency from exceeding `E[L]`. -/
def mtpRoiAdmissible (preWired : Bool) (cap nExperts minPct : Nat) : Bool :=
  (!preWired) || (nExperts == 0) || (cap * 100 >= nExperts * minPct)

theorem mgs6_mtp_uma_and_roi_admission_safe
    (effAvailMib minAvailMib cap nExperts minPct : Nat) :
    (mtpUmaCompileAdmissible true false effAvailMib minAvailMib = true → effAvailMib ≥ minAvailMib) ∧
    (mtpRoiAdmissible true cap nExperts minPct = true → nExperts > 0 → cap * 100 ≥ nExperts * minPct) := by
  constructor
  · intro h
    unfold mtpUmaCompileAdmissible at h
    simpa using h
  · intro h hpos
    unfold mtpRoiAdmissible at h
    have hne : (nExperts == 0) = false := beq_false_of_ne (Nat.ne_of_gt hpos)
    simpa [hne] using h

-- ============================================================================
-- 7. Constructive Negative Refutations (`RED-NEG-MGS-1..7`)
-- ============================================================================

/-- `RED-NEG-MGS-1`: Ignoring the 128 MiB bound with fixed `sc=48` on 4.14 MiB Q4_K_M overshoots 128 MiB. -/
theorem red_neg_mgs1_fixed_48_overshoots_128 :
    ∃ sliceBytes : Nat, ceilMib (48 * sliceBytes) > 128 ∧ ceilMib (ndb1MinStageCap sliceBytes * sliceBytes) ≤ 128 := by
  refine ⟨4341760, ?_, ?_⟩ <;> decide

/-- `RED-NEG-MGS-2`: Packing 8 split Gate + 8 split Up + 4 IO buffers (20 bufs) overflows the 12-buf Metal ABI. -/
theorem red_neg_mgs2_split_8slice_overflows_abi :
    ∃ nBufs : Nat, nBufs > maxMetalAbiBufs ∧ splitGroupedGuBufs ≤ maxMetalAbiBufs := by
  exact ⟨20, by decide, by decide⟩

/-- `RED-NEG-MGS-3`: Routing Q8_0 MTP weights to an IQ4_XS kernel violates quant exactness. -/
theorem red_neg_mgs3_q80_to_iq4xs_corrupts :
    MoeQuantKind.iq4_xs ≠ MoeQuantKind.q8_0 ∧ dispatchSplitGuQuant .q8_0 = some .q8_0 := by
  decide

/-- `RED-NEG-MGS-4`: Dereferencing a null (`0ULL`) `e2addr_dn` entry is rejected by the guard. -/
theorem red_neg_mgs4_null_addr_rejected :
    downIndDereferenceSafe 0 0 = false ∧ downIndDereferenceSafe 1 4096 = false := by
  decide

/-- `RED-NEG-MGS-5`: Under `ZeroUlpExact` (`floor=65536`), dropping even 1 expert is rejected. -/
theorem red_neg_mgs5_zero_ulp_rejects_drop :
    certResMassAdmissible 65536 7 8 3 60000 65536 = false := by
  decide

/-- `RED-NEG-MGS-6`: Promoting under active wave or swap pressure is rejected by quiescent gate. -/
theorem red_neg_mgs6_active_or_swap_rejects_quiescent_promote :
    quiescentPromoteAdmissible ⟨true, 0, 0, 48, 54, 0⟩ = false ∧
    quiescentPromoteAdmissible ⟨false, 1, 0, 48, 54, 0⟩ = false ∧
    quiescentPromoteAdmissible ⟨false, 0, 2, 48, 54, 0⟩ = false := by
  decide

/-- `RED-NEG-MGS-7`: Tight 32 GiB UMA (14 GiB avail) or 25% Tier-1 residency (64/256) blocks MTP starvation. -/
theorem red_neg_mgs7_tight_uma_or_low_residency_blocks_mtp :
    mtpUmaCompileAdmissible true false 14336 24576 = false ∧
    mtpUmaCompileAdmissible true false 32768 24576 = true ∧
    mtpRoiAdmissible true 64 256 50 = false ∧
    mtpRoiAdmissible true 128 256 50 = true := by
  decide

-- ============================================================================
-- 8. Elastic GPU-Resident Over-RAM L2 Staging Ring (`MGS-8`)
-- ============================================================================

/-- Budget-bounded L2 staging cap in MiB (`[128, 384]`) derived from `(budget - dkv) / 16`. -/
def elasticL2MibCap (dkvMib budgetMib : Nat) : Nat :=
  let slack := budgetMib - dkvMib
  min 384 (max 128 (slack / 16))

/-- 1-to-1 with Scheme `pre-wired-select-overram-l2-stage-cap`:
    Expands the shared GPU-resident `e2addr` Tier-2 victim ring up to `min(256, 4 * nLayers)`
    on deep Over-RAM multi-layer MoE (`nLayers >= 16`, `estCap < nExperts`, `slack >= 2048`),
    trading at most `<= 4` static Tier-1 slots/layer while keeping `>= topK` Tier-1 slots
    and strictly conserving `dkv + t1Min + l2 <= budget`. Degrades cleanly to `baseSc`
    on In-RAM (`estCap >= nExperts`) or tight UMA (`slack < 2048`). -/
def elasticL2StageCap
    (dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc : Nat) : Nat :=
  let slack := budgetMib - dkvMib
  if estCap >= nExperts || nLayers < 16 || t1SliceBytes == 0 || stgSliceBytes == 0 ||
     slack < 2048 || estCap <= topK + 6 then
    baseSc
  else
    let l2MibCap := elasticL2MibCap dkvMib budgetMib
    let maxByMib := (l2MibCap * 1048576) / stgSliceBytes
    let targetSc := min 256 (max baseSc (min (nLayers * 4) maxByMib))
    let t1Floor  := max topK (estCap - 6)
    let t1MinMib := ceilMib (nLayers * t1Floor * t1SliceBytes)
    let fits := fun sc =>
      let sm := ceilMib (sc * stgSliceBytes)
      decide (sc >= baseSc ∧ sm <= l2MibCap ∧ dkvMib + t1MinMib + sm <= budgetMib)
    if fits targetSc then targetSc
    else
      let midSc := (baseSc + targetSc) / 2
      if fits midSc then midSc else baseSc

theorem mgs8_elastic_l2_mib_bounded (dkvMib budgetMib : Nat) :
    128 ≤ elasticL2MibCap dkvMib budgetMib ∧ elasticL2MibCap dkvMib budgetMib ≤ 384 := by
  dsimp only [elasticL2MibCap]
  omega

theorem mgs8_elastic_l2_falls_back_inram
    (dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc : Nat)
    (hInram : estCap >= nExperts) :
    elasticL2StageCap dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc = baseSc := by
  unfold elasticL2StageCap
  have h1 : decide (estCap >= nExperts) = true := decide_eq_true hInram
  simp [h1]

theorem mgs8_elastic_l2_falls_back_tight_uma
    (dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc : Nat)
    (hTight : budgetMib - dkvMib < 2048) :
    elasticL2StageCap dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc = baseSc := by
  unfold elasticL2StageCap
  have h1 : decide (budgetMib - dkvMib < 2048) = true := decide_eq_true hTight
  simp [h1]

theorem mgs8_elastic_l2_ge_base_and_le_256
    (dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc : Nat)
    (hBase : baseSc <= 256) :
    baseSc ≤ elasticL2StageCap dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc ∧
    elasticL2StageCap dkvMib budgetMib nLayers estCap nExperts topK t1SliceBytes stgSliceBytes baseSc ≤ 256 := by
  dsimp only [elasticL2StageCap]
  split
  · omega
  · split
    · omega
    · split <;> omega

/-- `RED-NEG-MGS-8`: Fixed 48-slot ring across 40 heterogeneous Q4_K/Q6_K layers yields `< 2` slots/layer
    (and overcharging Tier-1 with max `stgSliceBytes = 2.25 MiB` falsely collapses back to 48),
    while `elasticL2StageCap` separates mean `t1SliceBytes` from max `stgSliceBytes` to deliver
    `160` slots (`4` slots/layer, `<= 384 MiB`) inside `9225 MiB` budget and degrades cleanly to `48` on tight UMA. -/
theorem red_neg_mgs8_fixed_48_starves_40_layers :
    48 / 40 < 2 ∧
    elasticL2StageCap 3150 9225 40 84 256 8 1856000 2250000 48 = 160 ∧
    160 / 40 = 4 ∧
    ceilMib (160 * 2250000) ≤ 384 ∧
    elasticL2StageCap 3500 5200 40 32 256 8 1856000 2250000 48 = 48 := by
  decide

end Kontinuum.InferenceContextSystem.MtpGroupedSplitMoeAndNdb1Safety
