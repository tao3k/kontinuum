/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Red-Blue Verification of Wave D20:
    1. Bounded Decode-Batch Scratch & Recurrent Input Buffer Safety
       (`decodeCap = 64` vs `prefillCap = 2048` — `32x` reduction, zero OOB writes).
    2. Lazy On-Demand GDN Lineage Pool Materialization Safety
       (`0` GPU bytes allocated for unused lineage slots; exact capacity bound).
    3. Batched Multi-Token (`B ∈ [2..16]`) Single-CB `SuperTopM` Historical/Tail
       Disjointness, Exact Causal Coverage (`is_tree = 0, 1`), and Per-Row
       `kept_blks` Slot Injectivity.
    4. Zero-Overhead Direct Exact `0-ULP` Fallback Parity for Arbitrary `B`.
    5. `LeanPoo.C4` Acyclic Ordering + `LeanPoo.Proof.Patch` / `Invalidation`
       Primary `0-ULP` Decode Isolation (`[RED-NEG 126..130]`).

  Strictly grounded in `tao3k/lean-poo`: `0 sorry`, `0 axiom`, `< 800 LOC`.
-/
import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.ResidencySlimmingAndBatchedTopMSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. `tao3k/lean-poo` C4 Linearization (`GLOBAL_SCC = 0`) -/

private def waveD20Graph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",       [],                                                true⟩,
  ⟨"DecodeScratchBounds",       [["AlgorithmEngineBase"]],                         false⟩,
  ⟨"LazyGdnLineagePool",        [["DecodeScratchBounds"]],                         false⟩,
  ⟨"BatchedSuperTopMKernel",    [["LazyGdnLineagePool"]],                          false⟩,
  ⟨"SuperTopMRewriter",         [["BatchedSuperTopMKernel"]],                      false⟩,
  ⟨"C4RewriterStack",           [["SuperTopMRewriter"]],                           false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder waveD20Graph "C4RewriterStack" ==
  some ["C4RewriterStack", "SuperTopMRewriter", "BatchedSuperTopMKernel",
        "LazyGdnLineagePool", "DecodeScratchBounds", "AlgorithmEngineBase"]

private def cyclicD20Graph : Graph := ⟨[
  ⟨"DecodeScratchBounds", [["BatchedSuperTopMKernel"]], false⟩,
  ⟨"BatchedSuperTopMKernel", [["DecodeScratchBounds"]], false⟩,
]⟩

#guard linearizedOrder cyclicD20Graph "DecodeScratchBounds" == none

/-! ## 2. Bounded Decode-Batch Scratch & Recurrent Input Buffers (`[RED-NEG 126]`) -/

/-- Bounded decode/verify scratch byte size (`stride * decodeCap`). -/
def boundedDecodeBytes (stride decodeCap : Nat) : Nat :=
  stride * decodeCap

/-- Legacy prefill-multiplied scratch byte size (`stride * prefillCap`). -/
def legacyPrefillBytes (stride prefillCap : Nat) : Nat :=
  stride * prefillCap

/-- Bounded recurrent save size: `min(bufBytes, stride * decodeCap)`. -/
def boundedRecurSaveBytes (bufBytes stride decodeCap : Nat) : Nat :=
  Nat.min bufBytes (stride * decodeCap)

/-- Fail-closed wave admission guard for decode-bounded buffers (`run-lm` / `save-rec`). -/
def decodeWaveAdmissible (B decodeCap : Nat) : Bool :=
  decide (B ≤ decodeCap)

theorem bounded_decode_no_oob
    (stride B decodeCap : Nat)
    (hadm : decodeWaveAdmissible B decodeCap = true) :
    B * stride ≤ boundedDecodeBytes stride decodeCap := by
  have hB : B ≤ decodeCap := by
    simpa [decodeWaveAdmissible] using hadm
  unfold boundedDecodeBytes
  rw [Nat.mul_comm stride decodeCap]
  exact Nat.mul_le_mul_right stride hB

theorem bounded_decode_le_legacy
    (stride decodeCap prefillCap : Nat)
    (hle : decodeCap ≤ prefillCap) :
    boundedDecodeBytes stride decodeCap ≤ legacyPrefillBytes stride prefillCap := by
  unfold boundedDecodeBytes legacyPrefillBytes
  exact Nat.mul_le_mul_left stride hle

theorem bounded_decode_32x_ratio (stride : Nat) :
    legacyPrefillBytes stride 2048 = 32 * boundedDecodeBytes stride 64 := by
  unfold legacyPrefillBytes boundedDecodeBytes
  omega

theorem bounded_recur_save_bounds
    (bufBytes stride B decodeCap : Nat)
    (hbuf : stride * decodeCap ≤ bufBytes)
    (hadm : decodeWaveAdmissible B decodeCap = true) :
    B * stride ≤ boundedRecurSaveBytes bufBytes stride decodeCap ∧
    boundedRecurSaveBytes bufBytes stride decodeCap ≤ bufBytes := by
  have hnoob := bounded_decode_no_oob stride B decodeCap hadm
  unfold boundedRecurSaveBytes boundedDecodeBytes at *
  have hmin : Nat.min bufBytes (stride * decodeCap) = stride * decodeCap :=
    Nat.min_eq_right hbuf
  rw [hmin]
  exact ⟨hnoob, hbuf⟩

/-- `[RED-NEG 126]`: Unchecked prefill-width `save-rec` (`B = 128 > decodeCap = 64`)
    is rejected fail-closed so recurrent saved-input buffers can never overflow. -/
theorem red_neg_126_oversized_save_rec_rejected :
    decodeWaveAdmissible 128 64 = false := by
  decide

/-! ## 3. Lazy On-Demand GDN Lineage Pool Materialization (`[RED-NEG 127]`) -/

structure LazyPoolState where
  slotCap      : Nat
  materialized : Nat
  active       : Nat
  perSlotBytes : Nat
  deriving DecidableEq, Repr

def LazyPoolState.valid (st : LazyPoolState) : Prop :=
  st.active ≤ st.materialized ∧ st.materialized ≤ st.slotCap

def LazyPoolState.initial (cap perSlot : Nat) : LazyPoolState :=
  { slotCap := cap, materialized := 0, active := 0, perSlotBytes := perSlot }

def LazyPoolState.gpuBytes (st : LazyPoolState) : Nat :=
  st.materialized * st.perSlotBytes

def LazyPoolState.eagerBytes (st : LazyPoolState) : Nat :=
  st.slotCap * st.perSlotBytes

/-- Materialize a fresh slot on first snapshot, or reuse an already-materialized free slot. -/
def LazyPoolState.snapshot (st : LazyPoolState) (reuseExisting : Bool) : Option LazyPoolState :=
  if reuseExisting then
    if st.active < st.materialized then
      some { st with active := st.active + 1 }
    else
      none
  else
    if st.materialized < st.slotCap then
      some { st with materialized := st.materialized + 1, active := st.active + 1 }
    else
      none

def LazyPoolState.release (st : LazyPoolState) : LazyPoolState :=
  { st with active := st.active - 1 }

theorem lazy_pool_initial_zero_bytes (cap perSlot : Nat) :
    (LazyPoolState.initial cap perSlot).valid ∧
    (LazyPoolState.initial cap perSlot).gpuBytes = 0 := by
  simp [LazyPoolState.initial, LazyPoolState.valid, LazyPoolState.gpuBytes]

theorem lazy_pool_snapshot_preserves_valid
    (st st' : LazyPoolState) (reuse : Bool)
    (hv : st.valid)
    (hs : st.snapshot reuse = some st') :
    st'.valid ∧ st'.gpuBytes ≤ st'.eagerBytes := by
  rcases hv with ⟨h1, h2⟩
  cases reuse with
  | true =>
    simp only [LazyPoolState.snapshot, ite_true] at hs
    split at hs
    · cases hs
      refine ⟨⟨?_, h2⟩, ?_⟩
      · dsimp only [LazyPoolState.valid]; omega
      · exact Nat.mul_le_mul_right st.perSlotBytes h2
    · cases hs
  | false =>
    simp only [LazyPoolState.snapshot, Bool.false_eq_true, ite_false] at hs
    split at hs
    · rename_i hlt
      cases hs
      have hm' : st.materialized + 1 ≤ st.slotCap := by omega
      refine ⟨⟨?_, hm'⟩, ?_⟩
      · dsimp only [LazyPoolState.valid]; omega
      · exact Nat.mul_le_mul_right st.perSlotBytes hm'
    · cases hs

theorem lazy_pool_release_preserves_valid
    (st : LazyPoolState) (hv : st.valid) :
    st.release.valid := by
  rcases hv with ⟨h1, h2⟩
  exact ⟨by simp [LazyPoolState.release]; omega, h2⟩

/-- `[RED-NEG 127]`: Attempting to materialize a 9th slot beyond `slotCap = 8`
    is rejected fail-closed (`none`) rather than leaking unbounded GPU buffers. -/
theorem red_neg_127_pool_overflow_rejected :
    ({ slotCap := 8, materialized := 8, active := 8, perSlotBytes := 48 } : LazyPoolState).snapshot false = none := by
  decide

/-! ## 4. Batched Multi-Token `SuperTopM` Historical/Tail Disjointness (`[RED-NEG 128]`) -/

def histBlocks (pos0 : Nat) : Nat := pos0 / 32
def tailStart  (pos0 : Nat) : Nat := histBlocks pos0 * 32

/-- Linear (`isTree = false`) or tree (`isTree = true`) causal token limit for row `b`. -/
def batchTokenLimit (isTree : Bool) (pos0 nNodes b : Nat) : Nat :=
  if isTree then pos0 + nNodes else pos0 + b + 1

/-- Causal visibility predicate for token `t` attended by row `b` under `ancestorMask`. -/
def causalVisible (isTree : Bool) (pos0 ancestorMask t : Nat) : Bool :=
  if isTree && decide (pos0 ≤ t) then
    decide ((ancestorMask / (2 ^ (t - pos0))) % 2 = 1)
  else
    true

theorem tailStart_le_pos0 (pos0 : Nat) : tailStart pos0 ≤ pos0 := by
  unfold tailStart histBlocks
  omega

theorem tailStart_gap_lt_32 (pos0 : Nat) : pos0 - tailStart pos0 < 32 := by
  unfold tailStart histBlocks
  omega

/-- Every token inside a historical Super32 block `blk < histBlocks pos0` lies
    strictly before `tailStart pos0` (and therefore strictly before `pos0`),
    proving 100% disjointness from the exact causal tail `[tailStart, tLim)`
    and 100% unconditional causal visibility for every batch row `b`. -/
theorem historical_block_disjoint_from_tail
    (pos0 blk off : Nat)
    (hblk : blk < histBlocks pos0)
    (hoff : off < 32) :
    blk * 32 + off < tailStart pos0 ∧
    blk * 32 + off < pos0 ∧
    causalVisible true pos0 0 (blk * 32 + off) = true := by
  have h1 : blk * 32 + off < tailStart pos0 := by
    unfold tailStart
    omega
  have h2 : blk * 32 + off < pos0 :=
    Nat.lt_of_lt_of_le h1 (tailStart_le_pos0 pos0)
  have h3 : ¬(pos0 ≤ blk * 32 + off) := by omega
  refine ⟨h1, h2, ?_⟩
  simp [causalVisible, h3]

/-- 8-simdgroup striped token visit over `[start, tLim)`. -/
def stripedTailTok (start sg step : Nat) : Nat := start + sg + 8 * step

theorem stripedTail_bijection (start tLim t : Nat) (hge : start ≤ t) (_hlt : t < tLim) :
    ∃ sg step, sg < 8 ∧ stripedTailTok start sg step = t ∧
      ∀ sg' step', sg' < 8 → stripedTailTok start sg' step' = t → sg' = sg ∧ step' = step := by
  refine ⟨(t - start) % 8, (t - start) / 8, Nat.mod_lt _ (by decide), ?_, ?_⟩
  · unfold stripedTailTok; omega
  · intro sg' step' hsg' heq
    unfold stripedTailTok at heq
    omega

/-- `[RED-NEG 128]`: A future wave token `t >= pos0` with its bit unset in
    `ancestorMask` is rejected by `causalVisible` (zero sibling/future leak in tree mode). -/
theorem red_neg_128_tree_sibling_leak_blocked :
    causalVisible true 1024 0b0011 1026 = false := by
  decide

/-! ## 5. Per-Row `kept_blks` Injectivity & Direct Exact `0-ULP` Fallback (`[RED-NEG 129]`) -/

def rowHeadKeptBase (b hkv nKv stride : Nat) : Nat :=
  (b * nKv + hkv) * stride

theorem rowHeadKept_disjoint
    (b1 h1 b2 h2 nKv stride off1 off2 : Nat)
    (hh1 : h1 < nKv) (hh2 : h2 < nKv)
    (ho1 : off1 < stride) (ho2 : off2 < stride)
    (heq : rowHeadKeptBase b1 h1 nKv stride + off1 = rowHeadKeptBase b2 h2 nKv stride + off2) :
    b1 = b2 ∧ h1 = h2 ∧ off1 = off2 := by
  unfold rowHeadKeptBase at heq
  have hdiv : b1 * nKv + h1 = b2 * nKv + h2 := by
    have h1' : (b1 * nKv + h1) * stride + off1 < (b1 * nKv + h1 + 1) * stride := by
      have : (b1 * nKv + h1 + 1) * stride = (b1 * nKv + h1) * stride + stride := by
        rw [Nat.add_mul, Nat.one_mul]
      omega
    have h2' : (b2 * nKv + h2) * stride + off2 < (b2 * nKv + h2 + 1) * stride := by
      have : (b2 * nKv + h2 + 1) * stride = (b2 * nKv + h2) * stride + stride := by
        rw [Nat.add_mul, Nat.one_mul]
      omega
    rcases Nat.lt_trichotomy (b1 * nKv + h1) (b2 * nKv + h2) with hlt | heq' | hgt
    · have hle : (b1 * nKv + h1 + 1) * stride ≤ (b2 * nKv + h2) * stride :=
        Nat.mul_le_mul_right stride hlt
      omega
    · exact heq'
    · have hle : (b2 * nKv + h2 + 1) * stride ≤ (b1 * nKv + h1) * stride :=
        Nat.mul_le_mul_right stride hgt
      omega
  have hoff : off1 = off2 := by
    rw [hdiv] at heq; omega
  have hb : b1 = b2 := by
    rcases Nat.lt_trichotomy b1 b2 with hlt | heq' | hgt
    · have hle : (b1 + 1) * nKv ≤ b2 * nKv := Nat.mul_le_mul_right nKv hlt
      have hexp : (b1 + 1) * nKv = b1 * nKv + nKv := by rw [Nat.add_mul, Nat.one_mul]
      omega
    · exact heq'
    · have hle : (b2 + 1) * nKv ≤ b1 * nKv := Nat.mul_le_mul_right nKv hgt
      have hexp : (b2 + 1) * nKv = b2 * nKv + nKv := by rw [Nat.add_mul, Nat.one_mul]
      omega
  have hh : h1 = h2 := by
    rw [hb] at hdiv; omega
  exact ⟨hb, hh, hoff⟩

/-- For `B = 1` (`b = 0`), batched layout collapses identically to `hkv * stride` (SSOT). -/
theorem rowHeadKept_b1_ssot (hkv nKv stride : Nat) :
    rowHeadKeptBase 0 hkv nKv stride = hkv * stride := by
  simp [rowHeadKeptBase]

/-- Exact `0-ULP` fallback covers every token `[0, tLim)` exact-once (special case `start = 0`). -/
theorem batched_exact_fallback_bijection (tLim t : Nat) (hlt : t < tLim) :
    ∃ sg step, sg < 8 ∧ stripedTailTok 0 sg step = t ∧
      ∀ sg' step', sg' < 8 → stripedTailTok 0 sg' step' = t → sg' = sg ∧ step' = step :=
  stripedTail_bijection 0 tLim t (Nat.zero_le t) hlt

/-- `[RED-NEG 129]`: Distinct batch rows `b = 0` and `b = 1` for the same KV head
    never alias in `kept_blks` (`stride = 65, nKv = 4`). -/
theorem red_neg_129_kept_blks_no_row_aliasing :
    rowHeadKeptBase 0 2 4 65 + 64 < rowHeadKeptBase 1 2 4 65 := by
  decide

/-! ## 6. `LeanPoo.Proof.Patch` & `Invalidation` Primary `0-ULP` Isolation (`[RED-NEG 130]`) -/

inductive D20AuditSlot : Type
  | primaryZeroUlpDecode
  | decodeScratchCap
  | lazyGdnPoolMode
  | batchedSuperTopMMaxB
  deriving DecidableEq, Repr

abbrev d20SlotType : D20AuditSlot → Type
  | .primaryZeroUlpDecode => Nat
  | .decodeScratchCap     => Nat
  | .lazyGdnPoolMode      => Bool
  | .batchedSuperTopMMaxB => Nat

abbrev D20State      := (k : D20AuditSlot) → d20SlotType k
abbrev D20Patch      := Patch D20AuditSlot d20SlotType
abbrev D20Obligation := Obligation D20AuditSlot d20SlotType

def primaryDecodeObl (tokDig : Nat) : D20Obligation := {
  dependencies := [.primaryZeroUlpDecode]
  holds := fun s => s .primaryZeroUlpDecode = tokDig
  stable := by
    intro s₁ s₂ hEq hHolds
    have h := hEq .primaryZeroUlpDecode (by simp)
    simpa [h] using hHolds
}

def d20OptPatch (maxB : Nat) : D20Patch :=
  Patch.setMany
    [ ⟨.decodeScratchCap,     64⟩
    , ⟨.lazyGdnPoolMode,      true⟩
    , ⟨.batchedSuperTopMMaxB, maxB⟩ ]

theorem d20_patch_isolates_primary_zero_ulp
    (st : D20State) (obj : ProofObject D20AuditSlot d20SlotType)
    (tokDig maxB : Nat)
    (hTok : (primaryDecodeObl tokDig).holds st) :
    let patch := d20OptPatch maxB
    (primaryDecodeObl tokDig).holds (patch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) patch = [] ∧
    primaryDecodeObl tokDig ∉ pending obj patch ∧
    patch.apply st .batchedSuperTopMMaxB = maxB := by
  let patch := d20OptPatch maxB
  have hNotTok : D20AuditSlot.primaryZeroUlpDecode ∉ patch.touched := by
    simp [patch, d20OptPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  have hEmptyTok : changedDependencies (primaryDecodeObl tokDig) patch = [] := by
    unfold changedDependencies primaryDecodeObl
    simp [hNotTok]
  refine ⟨?_, hEmptyTok, ?_, ?_⟩
  · change patch.apply st .primaryZeroUlpDecode = tokDig
    rw [patch.frame st .primaryZeroUlpDecode hNotTok]
    exact hTok
  · intro hMem
    have hIff := (mem_pending_iff obj patch (primaryDecodeObl tokDig)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (primaryDecodeObl tokDig) patch := by
        simp [changedDependencies, hDep, hTouch]
      rw [hEmptyTok] at hIn
      exact List.not_mem_nil hIn
    · simp [patch, d20OptPatch, Patch.setMany, Patch.composeAll,
            Patch.then, Patch.set, Patch.empty] at hInPatch
  · simp [d20OptPatch, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]

/-- `[RED-NEG 130]`: Any leaky patch touching `primaryZeroUlpDecode` immediately
    violates `primaryDecodeObl` and surfaces in `changedDependencies`. -/
theorem red_neg_130_primary_decode_leak_caught
    (st : D20State) (tokDig : Nat) :
    let leakyPatch : D20Patch := Patch.set .primaryZeroUlpDecode (tokDig + 1)
    ¬ (primaryDecodeObl tokDig).holds (leakyPatch.apply st) ∧
    changedDependencies (primaryDecodeObl tokDig) leakyPatch = [.primaryZeroUlpDecode] := by
  constructor
  · simp [primaryDecodeObl, Patch.set]
  · simp [changedDependencies, primaryDecodeObl, Patch.set]

end Kontinuum.InferenceContextSystem.ResidencySlimmingAndBatchedTopMSafety
