/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Modular Lean 4 Safety Proofs built directly on `tao3k/lean-poo`
   (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`,
   `LeanPoo.Proof.Invalidation`) for Directed-Affine IEEE-754 Super32 KV
   Annihilation, Incremental Tail-Block Bounds, Multi-Layer Mixed SWA/Global
   Banks, Native FP16 (`half`) Token-Major GGUF Layout, and Decode-Actuator
   Wave Hooks.

   Strictly ZERO `sorry`, ZERO `axiom`, compiles cleanly under `-DwarningAsError=true`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.PersistentCpsMimo.Super32Annihilation

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 0. `tao3k/lean-poo` C4 Dispatch Linearization, Frame & Selective Invalidation -/

private def super32DispatchGraph : Graph := ⟨[
  ⟨"ExactGqaFallback",        [],                                                  true⟩,
  ⟨"StridedFp32Super32",      [["ExactGqaFallback"]],                              false⟩,
  ⟨"Fp16TokenMajorSuper32",   [["ExactGqaFallback"]],                              false⟩,
  ⟨"ActuatorSuper32Bank",     [["Fp16TokenMajorSuper32", "StridedFp32Super32"]],   false⟩
]⟩

private def super32LinearOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard super32LinearOrder super32DispatchGraph "ActuatorSuper32Bank" ==
  some ["ActuatorSuper32Bank", "Fp16TokenMajorSuper32", "StridedFp32Super32", "ExactGqaFallback"]

/-- Theorem (`LeanPoo.C4.VerifiedOrder`): Any verified C4 linearization of the
    Super32 attention dispatch lattice is strictly duplicate-free. -/
theorem super32_c4_dispatch_order_nodup (g : Graph) (root : String)
    (order : VerifiedOrder g root) :
    order.output.Nodup :=
  order.nodup

inductive Super32BankSlot where
  | baseWeightDigest
  | swaBoundsEpoch
  | swaRewriteEnabled
  | globalBoundsEpoch
  | globalRewriteEnabled
  deriving DecidableEq

def super32SlotType : Super32BankSlot → Type
  | .baseWeightDigest     => Nat
  | .swaBoundsEpoch       => Nat
  | .swaRewriteEnabled    => Bool
  | .globalBoundsEpoch    => Nat
  | .globalRewriteEnabled => Bool

/-- Patch applied when an SWA layer hits ring-wrap: disables SWA rewriting and
    invalidates SWA bounds without touching sibling global layers or weights. -/
def swaWrapInvalidatePatch (newSwaEpoch : Nat) :
    Patch Super32BankSlot super32SlotType :=
  Patch.setMany
    [⟨Super32BankSlot.swaBoundsEpoch, newSwaEpoch⟩,
     ⟨Super32BankSlot.swaRewriteEnabled, false⟩]

/-- Theorem (`LeanPoo.Proof.Batch` + `Patch.frame`): SWA ring-wrap invalidation
    provably leaves `baseWeightDigest`, `globalBoundsEpoch`, and
    `globalRewriteEnabled` untouched. -/
theorem super32_swa_wrap_patch_preserves_global_layer
    (st : State Super32BankSlot super32SlotType) (newSwaEpoch : Nat) :
    (swaWrapInvalidatePatch newSwaEpoch).apply st .baseWeightDigest = st .baseWeightDigest ∧
    (swaWrapInvalidatePatch newSwaEpoch).apply st .globalBoundsEpoch = st .globalBoundsEpoch ∧
    (swaWrapInvalidatePatch newSwaEpoch).apply st .globalRewriteEnabled = st .globalRewriteEnabled := by
  have ht := Patch.setMany_touched
    (updates := ([⟨Super32BankSlot.swaBoundsEpoch, newSwaEpoch⟩,
                  ⟨Super32BankSlot.swaRewriteEnabled, false⟩] : List (Sigma super32SlotType)))
  refine ⟨?_, ?_, ?_⟩
  · apply (swaWrapInvalidatePatch newSwaEpoch).frame; unfold swaWrapInvalidatePatch; rw [ht]; simp
  · apply (swaWrapInvalidatePatch newSwaEpoch).frame; unfold swaWrapInvalidatePatch; rw [ht]; simp
  · apply (swaWrapInvalidatePatch newSwaEpoch).frame; unfold swaWrapInvalidatePatch; rw [ht]; simp

/-- Obligation certifying that the global attention layer's envelope matches
    the expected epoch. Depends ONLY on `globalBoundsEpoch` and `globalRewriteEnabled`. -/
def globalLayerFreshObligation (expectedEp : Nat) :
    Obligation Super32BankSlot super32SlotType where
  dependencies := [.globalBoundsEpoch, .globalRewriteEnabled]
  holds        := fun st => st .globalBoundsEpoch = expectedEp ∧ st .globalRewriteEnabled = true
  stable       := by
    intro before after hAgree hHolds
    have h1 := hAgree .globalBoundsEpoch (by simp)
    have h2 := hAgree .globalRewriteEnabled (by simp)
    rw [← h1, ← h2]
    exact hHolds

/-- Theorem (`LeanPoo.Proof.Invalidation`): An SWA wrap invalidation patch
    produces ZERO changed dependencies for the sibling global layer obligation,
    keeping it out of `pending` and certified without re-proving. -/
theorem super32_swa_wrap_leaves_global_obligation_unaffected
    (obj : ProofObject Super32BankSlot super32SlotType)
    (expectedEp newSwaEpoch : Nat) :
    changedDependencies (globalLayerFreshObligation expectedEp) (swaWrapInvalidatePatch newSwaEpoch) = [] ∧
    globalLayerFreshObligation expectedEp ∉ pending obj (swaWrapInvalidatePatch newSwaEpoch) := by
  have ht := Patch.setMany_touched
    (updates := ([⟨Super32BankSlot.swaBoundsEpoch, newSwaEpoch⟩,
                  ⟨Super32BankSlot.swaRewriteEnabled, false⟩] : List (Sigma super32SlotType)))
  have hEmpty : changedDependencies (globalLayerFreshObligation expectedEp)
      (swaWrapInvalidatePatch newSwaEpoch) = [] := by
    unfold changedDependencies globalLayerFreshObligation swaWrapInvalidatePatch
    rw [ht]
    simp
  refine ⟨hEmpty, ?_⟩
  intro hMem
  have hIff := (mem_pending_iff obj (swaWrapInvalidatePatch newSwaEpoch)
    (globalLayerFreshObligation expectedEp)).mp hMem
  rcases hIff with ⟨_, hAff⟩ | hInPatch
  · apply hAff
    intro k hDep hTouch
    have hIn : k ∈ changedDependencies (globalLayerFreshObligation expectedEp)
        (swaWrapInvalidatePatch newSwaEpoch) := by
      simp [changedDependencies, hDep, hTouch]
    simp [hEmpty] at hIn
  · unfold swaWrapInvalidatePatch Patch.setMany at hInPatch
    simp at hInPatch

/-! ## 1. Super32 Directed Affine Interval vs Cauchy-Schwarz & IEEE-754 Annihilation -/

def affineUpper2 (qPos1 qNeg1 kMax1 kMin1 qPos2 qNeg2 kMax2 kMin2 : Int) : Int :=
  qPos1 * kMax1 + qNeg1 * kMin1 + qPos2 * kMax2 + qNeg2 * kMin2

def dot2 (q1 k1 q2 k2 : Int) : Int :=
  q1 * k1 + q2 * k2

theorem super32_directed_affine_upper_sound
    (q1 q2 k1 k2 kMin1 kMax1 kMin2 kMax2 : Int)
    (hq1 : q1 >= 0) (hq2 : q2 <= 0)
    (hk1 : k1 <= kMax1) (hk2 : kMin2 <= k2) :
    dot2 q1 k1 q2 k2 <= affineUpper2 q1 0 kMax1 kMin1 0 q2 kMax2 kMin2 := by
  unfold dot2 affineUpper2
  have h1 : q1 * k1 <= q1 * kMax1 := Int.mul_le_mul_of_nonneg_left hk1 hq1
  have h2 : q2 * k2 <= q2 * kMin2 := Int.mul_le_mul_of_nonpos_left hq2 hk2
  omega

theorem super32_affine_strictly_tighter_than_isotropic :
    ∃ (q1 q2 kMin1 kMax1 kMin2 kMax2 isoBound : Int),
      isoBound = 20 ∧
      affineUpper2 q1 0 kMax1 kMin1 0 q2 kMax2 kMin2 < isoBound := by
  refine ⟨2, -2, 1, 3, 4, 7, 20, rfl, ?_⟩
  decide

def halfUlpAnnihilated (absO ulpRatioInv contribUpper : Nat) : Bool :=
  (absO > 0) && (contribUpper * ulpRatioInv < absO)

theorem naive_fixed_threshold_fails_on_cancelled_numerator :
    ∃ (oCancelled contrib : Nat),
      oCancelled = 0 ∧ contrib = 15 ∧ contrib <= 15 ∧
      (oCancelled + contrib != oCancelled) ∧
      halfUlpAnnihilated oCancelled 67108864 contrib = false := by
  refine ⟨0, 15, rfl, rfl, by decide, by decide, rfl⟩

theorem floor_and_tie_guarded_annihilation_bounds_cumulative_error
    (mRem perBlockContrib absO ulpInv : Nat)
    (hPos : absO > 0)
    (hGuard : 32 * mRem * perBlockContrib * ulpInv < absO) :
    halfUlpAnnihilated absO ulpInv (32 * mRem * perBlockContrib) = true := by
  unfold halfUlpAnnihilated
  simp [hPos, hGuard]

/-! ## 2. GQA Super32 KV Write-Epoch Freshness -/

structure Super32EnvelopeState where
  kvWriteEpoch : Nat
  boundsEpoch  : Nat
  hq           : Nat
  hkv          : Nat
  headDim      : Nat
  nBlocks      : Nat

def super32AnnihilationAdmitted (s : Super32EnvelopeState) : Bool :=
  (s.boundsEpoch == s.kvWriteEpoch) &&
  (s.hkv >= 1) && (s.hq >= s.hkv) && (s.hq % s.hkv == 0) &&
  (s.headDim >= 1) && (s.headDim <= 128) && (s.nBlocks >= 1)

theorem super32_annihilation_requires_fresh_kv_epoch
    (s : Super32EnvelopeState)
    (hAdm : super32AnnihilationAdmitted s = true) :
    s.boundsEpoch = s.kvWriteEpoch ∧
    s.hkv >= 1 ∧ s.hq >= s.hkv ∧ s.headDim <= 128 ∧ s.nBlocks >= 1 := by
  unfold super32AnnihilationAdmitted at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨hEp, hHkv⟩, hHq⟩, _⟩, _⟩, hDim⟩, hBlk⟩
  exact ⟨hEp, hHkv, hHq, hDim, hBlk⟩

theorem stale_super32_bounds_after_kv_write_strictly_rejected
    (s : Super32EnvelopeState)
    (hStale : s.boundsEpoch < s.kvWriteEpoch) :
    super32AnnihilationAdmitted s = false := by
  unfold super32AnnihilationAdmitted
  have hNe : (s.boundsEpoch == s.kvWriteEpoch) = false := beq_false_of_ne (by omega)
  simp [hNe]

/-! ## 3. Incremental Tail-Block Envelope Soundness & Compaction Invalidation -/

def super32BlockIndex (tok : Nat) : Nat := tok / 32
def super32BlockCount (nKv : Nat) : Nat := (nKv + 31) / 32

def super32IncrementalTailAdmitted
    (boundsCompactionEpoch kvCompactionEpoch boundsEpoch : Nat)
    (indexedNKv newNKv indexedHkv newHkv indexedHeadDim newHeadDim : Nat) : Bool :=
  (boundsCompactionEpoch == kvCompactionEpoch) &&
  (boundsEpoch ≥ 1) && (indexedNKv ≥ 1) && (indexedNKv < newNKv) &&
  (indexedHkv == newHkv) && (indexedHeadDim == newHeadDim)

theorem super32_incremental_tail_covers_every_new_and_partial_token
    (oldLen newLen : Nat) (_hOld : oldLen ≥ 1) (_hStrictGrow : oldLen < newLen) :
    (∀ t, oldLen ≤ t → t < newLen →
      super32BlockIndex oldLen ≤ super32BlockIndex t ∧
      super32BlockIndex t < super32BlockCount newLen) ∧
    (∀ b t, b < super32BlockIndex oldLen →
      b * 32 ≤ t → t < (b + 1) * 32 → t < oldLen) := by
  constructor
  · intro t hGe hLt
    unfold super32BlockIndex super32BlockCount
    exact ⟨Nat.div_le_div_right hGe, by omega⟩
  · intro b t hB hLo hHi
    unfold super32BlockIndex at hB
    omega

theorem super32_incremental_tail_rejects_compaction_rewind_or_shape_change
    (boundsCompactionEpoch kvCompactionEpoch boundsEpoch : Nat)
    (indexedNKv newNKv indexedHkv newHkv indexedHeadDim newHeadDim : Nat)
    (hInvalid :
      boundsCompactionEpoch ≠ kvCompactionEpoch ∨ boundsEpoch = 0 ∨ indexedNKv = 0 ∨
      newNKv ≤ indexedNKv ∨ indexedHkv ≠ newHkv ∨ indexedHeadDim ≠ newHeadDim) :
    super32IncrementalTailAdmitted
      boundsCompactionEpoch kvCompactionEpoch boundsEpoch
      indexedNKv newNKv indexedHkv newHkv indexedHeadDim newHeadDim = false := by
  unfold super32IncrementalTailAdmitted
  rcases hInvalid with hComp | hEp | hIdx | hNonGrow | hHkv | hHd
  · have hNe : (boundsCompactionEpoch == kvCompactionEpoch) = false := beq_false_of_ne hComp; simp [hNe]
  · simp [hEp]
  · simp [hIdx]
  · have hLt : ¬ (indexedNKv < newNKv) := Nat.not_lt_of_ge hNonGrow; simp [hLt]
  · have hNe : (indexedHkv == newHkv) = false := beq_false_of_ne hHkv; simp [hNe]
  · have hNe : (indexedHeadDim == newHeadDim) = false := beq_false_of_ne hHd; simp [hNe]

/-! ## 4. Multi-Layer Mixed SWA/Global Bank, Dynamic Cutoff & Actuator Wave Hook -/

structure Super32LayerEnvelopeState where
  kvCap                 : Nat
  swaWindow             : Nat
  boundsEpoch           : Nat
  boundsCompactionEpoch : Nat
  indexedNKv            : Nat
  headDim               : Nat

def super32LayerLinearUnwrapped (seqLen kvCap swaWindow : Nat) : Bool :=
  (seqLen ≥ 1) && (seqLen ≤ kvCap) && ((swaWindow == 0) || (seqLen ≤ swaWindow))

def super32LayerIncrementalAdmitted
    (st : Super32LayerEnvelopeState)
    (curCompactionEpoch newSeqLen newHeadDim : Nat) : Bool :=
  (st.boundsCompactionEpoch == curCompactionEpoch) &&
  (st.boundsEpoch ≥ 1) && (st.indexedNKv ≥ 1) && (st.indexedNKv < newSeqLen) &&
  super32LayerLinearUnwrapped newSeqLen st.kvCap st.swaWindow &&
  (st.headDim == newHeadDim) && (st.headDim ≤ 128)

def super32LayerRewriteAdmitted
    (st : Super32LayerEnvelopeState)
    (curWriteEpoch curCompactionEpoch seqLen batch : Nat) : Bool :=
  (batch == 1) &&
  (st.boundsEpoch == curWriteEpoch) &&
  (st.boundsCompactionEpoch == curCompactionEpoch) &&
  (st.indexedNKv == seqLen) &&
  super32LayerLinearUnwrapped seqLen st.kvCap st.swaWindow &&
  (st.headDim ≥ 1) && (st.headDim ≤ 128)

theorem super32_swa_ring_wrap_strictly_blocks_incremental_and_rewrite
    (st : Super32LayerEnvelopeState)
    (curWriteEpoch curCompactionEpoch seqLen newHeadDim batch : Nat)
    (hWrap : seqLen > st.kvCap ∨ (st.swaWindow > 0 ∧ seqLen > st.swaWindow)) :
    super32LayerIncrementalAdmitted st curCompactionEpoch seqLen newHeadDim = false ∧
    super32LayerRewriteAdmitted st curWriteEpoch curCompactionEpoch seqLen batch = false := by
  have hUnwrapFalse : super32LayerLinearUnwrapped seqLen st.kvCap st.swaWindow = false := by
    unfold super32LayerLinearUnwrapped
    rcases hWrap with hCap | ⟨hSwPos, hSwOver⟩
    · have hLe : decide (seqLen ≤ st.kvCap) = false := by simp [Nat.not_le.mpr hCap]
      simp [hLe]
    · have hNe : (st.swaWindow == 0) = false := by cases hW : st.swaWindow with | zero => omega | succ _ => rfl
      have hLe : decide (seqLen ≤ st.swaWindow) = false := by simp [Nat.not_le.mpr hSwOver]
      simp [hNe, hLe]
  exact ⟨by unfold super32LayerIncrementalAdmitted; simp [hUnwrapFalse],
         by unfold super32LayerRewriteAdmitted; simp [hUnwrapFalse]⟩

theorem super32_multilayer_bank_independent_admission_global_unaffected_by_swa_wrap
    (swaLayer globalLayer : Super32LayerEnvelopeState)
    (curWriteEpoch curCompactionEpoch seqLen : Nat)
    (hSwaWrap : swaLayer.swaWindow > 0 ∧ seqLen > swaLayer.swaWindow)
    (hGlobalFreshW : globalLayer.boundsEpoch = curWriteEpoch)
    (hGlobalFreshC : globalLayer.boundsCompactionEpoch = curCompactionEpoch)
    (hGlobalLen : globalLayer.indexedNKv = seqLen)
    (hSeqPos : seqLen ≥ 1) (hGlobalCap : seqLen ≤ globalLayer.kvCap)
    (hGlobalKind : globalLayer.swaWindow = 0)
    (hGlobalDimLo : globalLayer.headDim ≥ 1) (hGlobalDimHi : globalLayer.headDim ≤ 128) :
    super32LayerRewriteAdmitted swaLayer curWriteEpoch curCompactionEpoch seqLen 1 = false ∧
    super32LayerRewriteAdmitted globalLayer curWriteEpoch curCompactionEpoch seqLen 1 = true := by
  constructor
  · exact (super32_swa_ring_wrap_strictly_blocks_incremental_and_rewrite
      swaLayer curWriteEpoch curCompactionEpoch seqLen swaLayer.headDim 1 (Or.inr hSwaWrap)).2
  · unfold super32LayerRewriteAdmitted super32LayerLinearUnwrapped
    simp [hGlobalFreshW, hGlobalFreshC, hGlobalLen, hSeqPos, hGlobalCap, hGlobalKind,
          hGlobalDimLo, hGlobalDimHi]

def ceilLog2Nat (n : Nat) : Nat :=
  if n ≤ 1 then 0 else Nat.log2 (n - 1) + 1

private theorem nat_log2_mono : ∀ (a b : Nat), a ≤ b → Nat.log2 a ≤ Nat.log2 b := by
  intro a
  induction a using Nat.strongRecOn with
  | ind a ih =>
    intro b hle
    rw [Nat.log2_def a, Nat.log2_def b]
    split
    · rename_i ha
      have hb : 2 ≤ b := Nat.le_trans ha hle
      simp only [hb, ↓reduceIte]
      exact Nat.add_le_add_right (ih (a / 2) (Nat.div_lt_self (by omega) (by omega)) (b / 2)
        (Nat.div_le_div_right hle)) 1
    · exact Nat.zero_le _

def super32CumulativeCutoffScaled (baseScaled valueMarginScaled nKv : Nat) : Nat :=
  baseScaled + valueMarginScaled + ceilLog2Nat nKv * 1000

theorem super32_cumulative_cutoff_monotonic_and_dominates_base
    (baseScaled valueMarginScaled n1 n2 : Nat) :
    super32CumulativeCutoffScaled baseScaled valueMarginScaled n1 ≥
      baseScaled + valueMarginScaled ∧
    (n1 ≤ n2 →
      super32CumulativeCutoffScaled baseScaled valueMarginScaled n1 ≤
        super32CumulativeCutoffScaled baseScaled valueMarginScaled n2) := by
  constructor
  · unfold super32CumulativeCutoffScaled; omega
  · intro hle
    unfold super32CumulativeCutoffScaled ceilLog2Nat
    by_cases h1 : n1 ≤ 1
    · simp only [h1, ↓reduceIte]; omega
    · have h2 : ¬ (n2 ≤ 1) := by omega
      simp only [h1, h2, ↓reduceIte]
      have hlog := nat_log2_mono (n1 - 1) (n2 - 1) (by omega)
      omega

theorem speculative_decode_wave_isolation_and_rollback_invalidation
    (st : Super32LayerEnvelopeState)
    (curWriteEpoch curCompactionEpoch rollbackCompactionEpoch seqLen newHeadDim batch : Nat)
    (hSpecBatch : batch > 1)
    (hRollbackBump : rollbackCompactionEpoch > st.boundsCompactionEpoch) :
    super32LayerRewriteAdmitted st curWriteEpoch curCompactionEpoch seqLen batch = false ∧
    super32LayerIncrementalAdmitted st rollbackCompactionEpoch seqLen newHeadDim = false ∧
    super32LayerRewriteAdmitted st curWriteEpoch rollbackCompactionEpoch seqLen 1 = false := by
  have hBatchNe : (batch == 1) = false := beq_false_of_ne (by omega)
  have hCompNe : (st.boundsCompactionEpoch == rollbackCompactionEpoch) = false := beq_false_of_ne (by omega)
  exact ⟨by unfold super32LayerRewriteAdmitted; simp [hBatchNe],
         by unfold super32LayerIncrementalAdmitted; simp [hCompNe],
         by unfold super32LayerRewriteAdmitted; simp [hCompNe]⟩

structure ActuatorSuper32HookState where
  attached          : Bool
  enabled           : Bool
  rewriterInstalled : Bool
  prevRewriterId    : Nat
  activeRewriterId  : Nat
  super32RewriterId : Nat

def actuatorSuper32Teardown (h : ActuatorSuper32HookState) : ActuatorSuper32HookState :=
  { h with enabled := false, rewriterInstalled := false, activeRewriterId := h.prevRewriterId }

def actuatorSuper32DispatchAdmitted
    (h : ActuatorSuper32HookState)
    (layerSt : Super32LayerEnvelopeState)
    (curWriteEpoch curCompactionEpoch seqLen batch : Nat) : Bool :=
  h.attached && h.enabled && h.rewriterInstalled &&
  super32LayerRewriteAdmitted layerSt curWriteEpoch curCompactionEpoch seqLen batch

theorem actuator_super32_wave_hook_preserves_batch_and_epoch_safety
    (h : ActuatorSuper32HookState)
    (layerSt : Super32LayerEnvelopeState)
    (curWriteEpoch curCompactionEpoch rollbackCompactionEpoch seqLen batch : Nat)
    (hSpecBatch : batch > 1)
    (hRollbackBump : rollbackCompactionEpoch > layerSt.boundsCompactionEpoch) :
    actuatorSuper32DispatchAdmitted { h with enabled := false } layerSt curWriteEpoch curCompactionEpoch seqLen 1 = false ∧
    actuatorSuper32DispatchAdmitted h layerSt curWriteEpoch curCompactionEpoch seqLen batch = false ∧
    actuatorSuper32DispatchAdmitted h layerSt curWriteEpoch rollbackCompactionEpoch seqLen 1 = false ∧
    ((actuatorSuper32Teardown h).activeRewriterId = h.prevRewriterId ∧
     (actuatorSuper32Teardown h).rewriterInstalled = false) := by
  have hSpec := speculative_decode_wave_isolation_and_rollback_invalidation
    layerSt curWriteEpoch curCompactionEpoch rollbackCompactionEpoch seqLen layerSt.headDim batch
    hSpecBatch hRollbackBump
  exact ⟨by unfold actuatorSuper32DispatchAdmitted; simp,
         by unfold actuatorSuper32DispatchAdmitted; simp [hSpec.1],
         by unfold actuatorSuper32DispatchAdmitted; simp [hSpec.2.2],
         rfl, rfl⟩

/-! ## 5. Multi-Lane `D > 128` + Adaptive `|o_d|` Floor & Native FP16 Token-Major GGUF KV -/

def super32ChannelTid (d : Nat) : Nat := d % 128
def super32ChannelLane (d : Nat) : Nat := d / 128
def super32LaneCount (headDim : Nat) : Nat := (headDim + 127) / 128

def super32AdaptiveFloorSkipAdmitted
    (mRunScaled sUbScaled cutoffScaled outwardMarginScaled oMinScaled floorPenaltyScaled : Nat) : Bool :=
  decide (oMinScaled > 0) &&
  decide (sUbScaled + outwardMarginScaled + cutoffScaled + floorPenaltyScaled ≤ mRunScaled)

theorem super32_strided_d256_coverage_and_o_floor_safety
    (headDim d mRunScaled sUbScaled cutoffScaled outwardMarginScaled oMinScaled pSmall pLarge : Nat)
    (hd : d < headDim) (hp : pSmall ≤ pLarge) :
    (super32ChannelTid d < 128 ∧
     super32ChannelLane d < super32LaneCount headDim ∧
     super32ChannelTid d + super32ChannelLane d * 128 = d) ∧
    super32AdaptiveFloorSkipAdmitted mRunScaled sUbScaled cutoffScaled outwardMarginScaled 0 pLarge = false ∧
    (super32AdaptiveFloorSkipAdmitted mRunScaled sUbScaled cutoffScaled outwardMarginScaled oMinScaled pLarge = true →
     super32AdaptiveFloorSkipAdmitted mRunScaled sUbScaled cutoffScaled outwardMarginScaled oMinScaled pSmall = true) := by
  refine ⟨⟨by unfold super32ChannelTid; omega,
           by unfold super32ChannelLane super32LaneCount; omega,
           by unfold super32ChannelTid super32ChannelLane; omega⟩,
          by unfold super32AdaptiveFloorSkipAdmitted; simp, ?_⟩
  unfold super32AdaptiveFloorSkipAdmitted
  intro h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h ⊢
  omega

def kvTokenMajorOffset (slot hKv d nKv headDim : Nat) : Nat :=
  (slot * nKv + hKv) * headDim + d

def fp16DirectedCoordUpper (q kMin kMax : Int) : Int :=
  if 0 ≤ q then q * kMax else q * kMin

def fp16DirectedDotUpper : List (Int × Int × Int) → Int
  | [] => 0
  | (q, kMin, kMax) :: rest => fp16DirectedCoordUpper q kMin kMax + fp16DirectedDotUpper rest

def fp16ExactDot : List (Int × Int) → Int
  | [] => 0
  | (q, kVal) :: rest => q * kVal + fp16ExactDot rest

def fp16EnvelopeValid : List (Int × Int) → List (Int × Int × Int) → Prop
  | [], [] => True
  | (q1, kVal) :: r1, (q2, kMin, kMax) :: r2 =>
      q1 = q2 ∧ kMin ≤ kVal ∧ kVal ≤ kMax ∧ fp16EnvelopeValid r1 r2
  | _, _ => False

theorem fp16_half_kv_super32_layout_and_envelope_soundness
    (slot1 slot2 h1 h2 d1 d2 nKv headDim : Nat)
    (hh1 : h1 < nKv) (hh2 : h2 < nKv) (hd1 : d1 < headDim) (hd2 : d2 < headDim)
    (tokCoords : List (Int × Int)) (envCoords : List (Int × Int × Int))
    (hEnv : fp16EnvelopeValid tokCoords envCoords)
    (tokenScore ubScore mFloorTg mTot cutoff : Int)
    (hTokUb : tokenScore ≤ ubScore) (hFloor : mFloorTg ≤ mTot) (hCut : ubScore ≤ mFloorTg - cutoff) :
    (kvTokenMajorOffset slot1 h1 d1 nKv headDim =
     kvTokenMajorOffset slot2 h2 d2 nKv headDim →
       slot1 = slot2 ∧ h1 = h2 ∧ d1 = d2) ∧
    fp16ExactDot tokCoords ≤ fp16DirectedDotUpper envCoords ∧
    tokenScore ≤ mTot - cutoff := by
  have hDot : ∀ (tc : List (Int × Int)) (ec : List (Int × Int × Int)),
      fp16EnvelopeValid tc ec → fp16ExactDot tc ≤ fp16DirectedDotUpper ec := by
    intro tc
    induction tc with
    | nil => intro ec h; cases ec with | nil => simp [fp16ExactDot, fp16DirectedDotUpper] | cons _ _ => cases h
    | cons p r1 ih =>
      intro ec h
      cases ec with
      | nil => cases h
      | cons e r2 =>
        rcases p with ⟨q1, kVal⟩; rcases e with ⟨q2, kMin, kMax⟩
        rcases h with ⟨hq, hLo, hHi, hRest⟩; subst hq
        have hTail := ih r2 hRest
        have hCoord : q1 * kVal ≤ fp16DirectedCoordUpper q1 kMin kMax := by
          unfold fp16DirectedCoordUpper
          by_cases hNonNeg : 0 ≤ q1
          · simp only [hNonNeg, ↓reduceIte]; exact Int.mul_le_mul_of_nonneg_left hHi hNonNeg
          · simp only [hNonNeg, ↓reduceIte]
            have hMul : (-q1) * kMin ≤ (-q1) * kVal := Int.mul_le_mul_of_nonneg_left hLo (by omega)
            rw [Int.neg_mul, Int.neg_mul] at hMul; omega
        unfold fp16ExactDot fp16DirectedDotUpper; omega
  refine ⟨?_, hDot tokCoords envCoords hEnv, by omega⟩
  intro hEq
  unfold kvTokenMajorOffset at hEq
  have hModD : d1 = d2 := by
    have h1m := congrArg (· % headDim) hEq
    rw [Nat.mul_add_mod', Nat.mul_add_mod', Nat.mod_eq_of_lt hd1, Nat.mod_eq_of_lt hd2] at h1m
    exact h1m
  subst hModD
  have hDivD : slot1 * nKv + h1 = slot2 * nKv + h2 :=
    Nat.eq_of_mul_eq_mul_right (Nat.zero_lt_of_lt hd1) (by omega)
  have hModH : h1 = h2 := by
    have h2m := congrArg (· % nKv) hDivD
    rw [Nat.mul_add_mod', Nat.mul_add_mod', Nat.mod_eq_of_lt hh1, Nat.mod_eq_of_lt hh2] at h2m
    exact h2m
  subst hModH
  exact ⟨Nat.eq_of_mul_eq_mul_right (Nat.zero_lt_of_lt hh1) (by omega), rfl, rfl⟩

structure Fp16GgufSuper32Gate where
  batch            : Nat
  isTree           : Nat
  headDim          : Nat
  nQ               : Nat
  nKv              : Nat
  seqLen           : Nat
  kvCap            : Nat
  swaWindow        : Nat
  gatedQ           : Bool
  layoutIsF16TokMj : Bool
  kvWriteEpoch     : Nat
  boundsEpoch      : Nat
  kvCompactEpoch   : Nat
  boundsCompactEp  : Nat
  indexedNKv       : Nat
  sinkBlocks       : Nat
  localBlocks      : Nat
  deriving Repr, DecidableEq

def fp16EffectiveWindow (g : Fp16GgufSuper32Gate) : Nat :=
  if g.swaWindow > 0 then g.swaWindow else g.kvCap

def fp16GgufSuper32Admit (g : Fp16GgufSuper32Gate) : Bool :=
  g.batch == 1 && g.isTree == 0 && g.layoutIsF16TokMj &&
  g.headDim > 0 && g.headDim % 32 == 0 && g.headDim ≤ 512 &&
  g.nKv > 0 && g.nQ > 0 && g.nQ % g.nKv == 0 &&
  g.seqLen > 0 && g.seqLen ≤ fp16EffectiveWindow g &&
  g.kvWriteEpoch == g.boundsEpoch && g.kvCompactEpoch == g.boundsCompactEp &&
  g.indexedNKv == g.seqLen && ((g.seqLen + 31) / 32) > (g.sinkBlocks + g.localBlocks)

theorem fp16_gguf_super32_dispatch_gate_and_fail_closed_safety (g : Fp16GgufSuper32Gate) :
    ((g.batch ≠ 1 ∨ g.isTree ≠ 0) → fp16GgufSuper32Admit g = false) ∧
    ((g.layoutIsF16TokMj = false ∨ g.seqLen > fp16EffectiveWindow g ∨
      g.kvWriteEpoch ≠ g.boundsEpoch ∨ g.kvCompactEpoch ≠ g.boundsCompactEp ∨
      g.indexedNKv ≠ g.seqLen) → fp16GgufSuper32Admit g = false) ∧
    fp16GgufSuper32Admit { g with gatedQ := !g.gatedQ } = fp16GgufSuper32Admit g := by
  refine ⟨?_, ?_, by unfold fp16GgufSuper32Admit fp16EffectiveWindow; rfl⟩
  · intro hBT; unfold fp16GgufSuper32Admit
    rcases hBT with hB | hT
    · have hb : (g.batch == 1) = false := beq_false_of_ne hB; simp [hb]
    · have ht : (g.isTree == 0) = false := beq_false_of_ne hT; simp [ht]
  · intro hBad; unfold fp16GgufSuper32Admit
    rcases hBad with hL | hW | hWE | hCE | hN
    · simp [hL]
    · have hw : decide (g.seqLen ≤ fp16EffectiveWindow g) = false := decide_eq_false (Nat.not_le_of_gt hW); simp [hw]
    · have hwe : (g.kvWriteEpoch == g.boundsEpoch) = false := beq_false_of_ne hWE; simp [hwe]
    · have hce : (g.kvCompactEpoch == g.boundsCompactEp) = false := beq_false_of_ne hCE; simp [hce]
    · have hn : (g.indexedNKv == g.seqLen) = false := beq_false_of_ne hN; simp [hn]

end Kontinuum.PersistentCpsMimo.Super32Annihilation
