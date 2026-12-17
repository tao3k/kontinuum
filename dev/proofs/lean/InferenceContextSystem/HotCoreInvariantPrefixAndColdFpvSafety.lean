/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety & Determinism Proof for Engineering Rules & POO Policies (`ND-5a..5e`)
Serving Authoritative Scientific Laws (Causal Self-Attention Prefix Invariance,
Hardware Memory-Bandwidth Physics, Shannon Predictive Entropy & Formal Soundness):
  - `ND-5a`: Hot-Core-Invariant Causal Top-Mass Prefix Co-Routing
  - `ND-5b`: Spine-Adjacent Suffix Exactness Shielding (`W_adj = 4`)
  - `ND-5c`: Causal Prefix-Only Deterministic Layer-Union Compaction
  - `ND-5d`: Defeat-Fenced Grounded Candidate Cold-Tail Drafter Pre-Seeding
  - `ND-5e`: Speculative Verify-Row Exact Parity for Pass-1/Pass-2 Trace-JIT Closure
  (`dev/proofs/lean/InferenceContextSystem/HotCoreInvariantPrefixAndColdFpvSafety.lean`).

Proves 12 positive theorems + 8 constructive adversarial refutations (`RED-NEG-ND5-1..8`)
with `0 sorry` and `0 axiom` under `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.HotCoreInvariantPrefixAndColdFpv

def ND5_Q16_ONE : Nat := 65536
def ND5_TIGHT_PREFIX_FLOOR_Q16 : Nat := 49152
def ND5_QUERY_PREFIX_FLOOR_Q16 : Nat := 61440
def ND5_VERIFY_FIDELITY_FLOOR_Q16 : Nat := 63488
def ND5_PREFIX_UNION_HARD_FLOOR_Q16 : Nat := 52431
def ND5_TIGHT_ENV_CAP_THRESHOLD : Nat := 48
def ND5_SPINE_ADJ_WINDOW : Nat := 4
def ND5_MAX_COLD_SEED_CANDIDATES : Nat := 4

/-! ## 1. `ND-5b`: Spine & Spine-Adjacent Suffix Exactness Shielding -/

def nd5RowIsSpineShielded (rowIdx primarySpine batch adjWindow : Nat) : Bool :=
  (rowIdx < batch) && (rowIdx <= primarySpine) && (primarySpine <= rowIdx + adjWindow)

/-! ## 2. `ND-5a` & `ND-5e`: Pool-Independent, Warmup-Independent Causal Row Floor -/

def nd5ResMassFloorQ16 (alphaQ16 : Nat) : Nat :=
  let clamped := Nat.min ND5_Q16_ONE alphaQ16
  let raw := ND5_Q16_ONE - clamped
  if raw < ND5_PREFIX_UNION_HARD_FLOOR_Q16 then ND5_PREFIX_UNION_HARD_FLOOR_Q16 else raw

/-- Structurally accepts NO Hot-Core pool handle and NO `liveHotSlots` parameter. -/
def nd5CausalRowFloorQ16
    (alphaQ16 batch rowIdx primarySpine envCap adjWindow : Nat)
    (verifyExact : Bool) : Nat :=
  if alphaQ16 == 0 then ND5_Q16_ONE
  else if rowIdx >= batch then ND5_Q16_ONE
  else if nd5RowIsSpineShielded rowIdx primarySpine batch adjWindow then ND5_Q16_ONE
  else
    let resFloor := ND5_Q16_ONE - Nat.min ND5_Q16_ONE alphaQ16
    let hrFloor := nd5ResMassFloorQ16 alphaQ16
    if rowIdx <= primarySpine then
      if (envCap > 0) && (envCap < ND5_TIGHT_ENV_CAP_THRESHOLD) then
        Nat.max ND5_TIGHT_PREFIX_FLOOR_Q16 hrFloor
      else
        Nat.max ND5_QUERY_PREFIX_FLOOR_Q16 resFloor
    else if verifyExact then
      ND5_Q16_ONE
    else
      Nat.max ND5_VERIFY_FIDELITY_FLOOR_Q16 resFloor

def nd5CausalRowKMin
    (alphaQ16 topK envCap rowIdx primarySpine batch adjWindow : Nat)
    (verifyExact : Bool) : Nat :=
  if topK == 0 then 0
  else if alphaQ16 == 0 then topK
  else if nd5RowIsSpineShielded rowIdx primarySpine batch adjWindow then topK
  else if rowIdx > primarySpine then
    if verifyExact then topK else Nat.min topK 4
  else if (envCap > 0) && (envCap < ND5_TIGHT_ENV_CAP_THRESHOLD) then
    Nat.min topK 2
  else
    Nat.min topK 4

/-! ## 3. `ND-5c`: Causal Prefix-Only Deterministic Layer-Union Compaction -/

def nd5PrefixUnionCap (envCap stageCap : Nat) : Nat :=
  if (envCap == 0) || (envCap >= ND5_TIGHT_ENV_CAP_THRESHOLD) || (stageCap == 0) then 0
  else Nat.min stageCap (envCap + stageCap / 4)

def nd5PrefixUnionFitAdmissible
    (fused : Bool)
    (alphaQ16 envCap stageCap uniquePrefix protectedPrefix : Nat) : Bool :=
  let pcap := nd5PrefixUnionCap envCap stageCap
  fused && (alphaQ16 > 0) && (pcap > 0) &&
  (uniquePrefix > pcap) && (uniquePrefix > protectedPrefix)

def nd5PrefixUnionShedCount
    (fused : Bool)
    (alphaQ16 envCap stageCap uniquePrefix protectedPrefix sheddableAvail : Nat) : Nat :=
  let pcap := nd5PrefixUnionCap envCap stageCap
  if nd5PrefixUnionFitAdmissible fused alphaQ16 envCap stageCap uniquePrefix protectedPrefix then
    Nat.min (uniquePrefix - pcap) sheddableAvail
  else
    0

def nd5PrefixUnionRowAllowed
    (alphaQ16 : Nat)
    (isSpineShielded isVerifyRow isTop1 : Bool)
    (remMassQ16 : Nat) : Bool :=
  (alphaQ16 > 0) && (!isSpineShielded) && (!isVerifyRow) && (!isTop1) &&
  (remMassQ16 >= ND5_PREFIX_UNION_HARD_FLOOR_Q16)

/-! ## 4. `ND-5d`: Defeat-Fenced Grounded Candidate Cold-Tail Drafter Pre-Seeding -/

def nd5ColdDrafterSeedAdmissible
    (warmHit : Bool)
    (staleInCut : Nat)
    (enableThinking hasPle tenantMatch allClausesAdmissible : Bool)
    (candCount : Nat)
    (tailRestored : Bool) : Bool :=
  (!warmHit) && (staleInCut == 0) && (!enableThinking) && (!hasPle) &&
  tenantMatch && allClausesAdmissible &&
  (candCount >= 1) && (candCount <= ND5_MAX_COLD_SEED_CANDIDATES) && tailRestored

def nd5WarmClosureWaves (extraTailWaves : Nat) : Nat :=
  1 + extraTailWaves

def nd4DriftedWarmWaves (extraTailWaves driftFallbackWaves : Nat) : Nat :=
  1 + extraTailWaves + driftFallbackWaves

/-! ## 5. Twelve Positive Formal Theorems (`ND-5a..5e`) -/

theorem nd5_zero_ulp_cert_exact_all_rows
    (batch rowIdx primarySpine envCap topK adjWindow : Nat) (verifyExact : Bool) :
    nd5CausalRowFloorQ16 0 batch rowIdx primarySpine envCap adjWindow verifyExact = ND5_Q16_ONE ∧
    nd5CausalRowKMin 0 topK envCap rowIdx primarySpine batch adjWindow verifyExact = topK := by
  unfold nd5CausalRowFloorQ16 nd5CausalRowKMin
  cases topK <;> simp

theorem nd5_spine_row_always_exact
    (alphaQ16 batch primarySpine envCap topK adjWindow : Nat)
    (verifyExact : Bool) (hIn : primarySpine < batch) :
    nd5CausalRowFloorQ16 alphaQ16 batch primarySpine primarySpine envCap adjWindow verifyExact = ND5_Q16_ONE ∧
    nd5CausalRowKMin alphaQ16 topK envCap primarySpine primarySpine batch adjWindow verifyExact = topK := by
  have hSh : nd5RowIsSpineShielded primarySpine primarySpine batch adjWindow = true := by
    unfold nd5RowIsSpineShielded; simp; omega
  unfold nd5CausalRowFloorQ16 nd5CausalRowKMin
  constructor
  · by_cases hA : alphaQ16 = 0
    · simp [hA]
    · have hGe : ¬ (primarySpine >= batch) := by omega
      simp [hA, hGe, hSh]
  · by_cases hK : topK = 0
    · simp [hK]
    · by_cases hA : alphaQ16 = 0
      · simp [hK, hA]
      · simp [hK, hA, hSh]

theorem nd5_spine_adj_window_exact
    (alphaQ16 batch rowIdx primarySpine envCap topK adjWindow : Nat)
    (verifyExact : Bool)
    (hIn : rowIdx < batch) (hLe : rowIdx ≤ primarySpine) (hWin : primarySpine ≤ rowIdx + adjWindow) :
    nd5CausalRowFloorQ16 alphaQ16 batch rowIdx primarySpine envCap adjWindow verifyExact = ND5_Q16_ONE ∧
    nd5CausalRowKMin alphaQ16 topK envCap rowIdx primarySpine batch adjWindow verifyExact = topK := by
  have hSh : nd5RowIsSpineShielded rowIdx primarySpine batch adjWindow = true := by
    unfold nd5RowIsSpineShielded; simp; omega
  unfold nd5CausalRowFloorQ16 nd5CausalRowKMin
  constructor
  · by_cases hA : alphaQ16 = 0
    · simp [hA]
    · have hGe : ¬ (rowIdx >= batch) := by omega
      simp [hA, hGe, hSh]
  · by_cases hK : topK = 0
    · simp [hK]
    · by_cases hA : alphaQ16 = 0
      · simp [hK, hA]
      · simp [hK, hA, hSh]

theorem nd5_verify_row_exact_parity
    (alphaQ16 batch rowIdx primarySpine envCap topK adjWindow : Nat)
    (hGt : rowIdx > primarySpine) :
    nd5CausalRowFloorQ16 alphaQ16 batch rowIdx primarySpine envCap adjWindow true = ND5_Q16_ONE ∧
    nd5CausalRowKMin alphaQ16 topK envCap rowIdx primarySpine batch adjWindow true = topK := by
  have hNotSh : nd5RowIsSpineShielded rowIdx primarySpine batch adjWindow = false := by
    unfold nd5RowIsSpineShielded; simp; omega
  unfold nd5CausalRowFloorQ16 nd5CausalRowKMin
  constructor
  · by_cases hA : alphaQ16 = 0
    · simp [hA]
    · by_cases hGe : rowIdx >= batch
      · simp [hA, hGe]
      · have hNotLe : ¬ (rowIdx <= primarySpine) := by omega
        simp [hA, hGe, hNotSh, hNotLe]
  · by_cases hK : topK = 0
    · simp [hK]
    · by_cases hA : alphaQ16 = 0
      · simp [hK, hA]
      · simp [hK, hA, hNotSh, hGt]

theorem nd5_tight_prefix_row_meets_certified_floor
    (alphaQ16 batch rowIdx primarySpine envCap adjWindow : Nat) (verifyExact : Bool) :
    ND5_PREFIX_UNION_HARD_FLOOR_Q16 ≤
      nd5CausalRowFloorQ16 alphaQ16 batch rowIdx primarySpine envCap adjWindow verifyExact ∧
    nd5CausalRowFloorQ16 alphaQ16 batch rowIdx primarySpine envCap adjWindow verifyExact ≤ ND5_Q16_ONE := by
  unfold nd5CausalRowFloorQ16 nd5ResMassFloorQ16
  unfold ND5_Q16_ONE ND5_TIGHT_PREFIX_FLOOR_Q16 ND5_QUERY_PREFIX_FLOOR_Q16
    ND5_VERIFY_FIDELITY_FLOOR_Q16 ND5_PREFIX_UNION_HARD_FLOOR_Q16 ND5_TIGHT_ENV_CAP_THRESHOLD
  simp only [Nat.max_def, Nat.min_def]
  repeat' split
  all_goals omega

/-- Causal Prefix Invariance Theorem (`ND-5a`):
    For any two executions with different future verify-row batch lengths `batch1, batch2 > primarySpine`
    (e.g., Pass 1 Cold-FPV vs Pass 2 Warm-FPV vs 0-draft fallback) and arbitrary Hot-Core states,
    the prefix row floor on every `rowIdx <= primarySpine` is BIT-FOR-BIT IDENTICAL! -/
theorem nd5_causal_prefix_pool_and_suffix_invariant
    (alphaQ16 batch1 batch2 rowIdx primarySpine envCap adjWindow : Nat)
    (verifyExact : Bool)
    (hLe : rowIdx ≤ primarySpine)
    (hB1 : primarySpine < batch1)
    (hB2 : primarySpine < batch2) :
    nd5CausalRowFloorQ16 alphaQ16 batch1 rowIdx primarySpine envCap adjWindow verifyExact =
    nd5CausalRowFloorQ16 alphaQ16 batch2 rowIdx primarySpine envCap adjWindow verifyExact := by
  have hIn1 : rowIdx < batch1 := by omega
  have hIn2 : rowIdx < batch2 := by omega
  have hGe1 : ¬ (rowIdx >= batch1) := by omega
  have hGe2 : ¬ (rowIdx >= batch2) := by omega
  have hShEq : nd5RowIsSpineShielded rowIdx primarySpine batch1 adjWindow =
               nd5RowIsSpineShielded rowIdx primarySpine batch2 adjWindow := by
    unfold nd5RowIsSpineShielded
    simp [hIn1, hIn2]
  unfold nd5CausalRowFloorQ16
  simp [hGe1, hGe2, hShEq]

theorem nd5_prefix_union_cap_bounded_by_stage_cap
    (envCap stageCap : Nat) :
    nd5PrefixUnionCap envCap stageCap ≤ stageCap := by
  unfold nd5PrefixUnionCap
  split
  · omega
  · simp only [Nat.min_def]; split <;> omega

theorem nd5_prefix_union_fit_preserves_zero_ulp
    (fused : Bool) (envCap stageCap uniquePrefix protectedPrefix sheddableAvail : Nat) :
    nd5PrefixUnionFitAdmissible fused 0 envCap stageCap uniquePrefix protectedPrefix = false ∧
    nd5PrefixUnionShedCount fused 0 envCap stageCap uniquePrefix protectedPrefix sheddableAvail = 0 := by
  unfold nd5PrefixUnionShedCount nd5PrefixUnionFitAdmissible
  simp

theorem nd5_prefix_union_fit_monotone_reduces_prefix_unique
    (fused : Bool) (alphaQ16 envCap stageCap uniquePrefix protectedPrefix sheddableAvail : Nat)
    (hAdm : nd5PrefixUnionFitAdmissible fused alphaQ16 envCap stageCap uniquePrefix protectedPrefix = true)
    (hAvail : sheddableAvail > 0) :
    let shed := nd5PrefixUnionShedCount fused alphaQ16 envCap stageCap uniquePrefix protectedPrefix sheddableAvail
    uniquePrefix - shed < uniquePrefix ∧
    nd5PrefixUnionCap envCap stageCap ≤ uniquePrefix - shed := by
  dsimp only
  unfold nd5PrefixUnionShedCount
  rw [hAdm]; simp only [↓reduceIte, Nat.min_def]
  unfold nd5PrefixUnionFitAdmissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨_, _⟩, _⟩, hGt⟩, _⟩
  split <;> omega

theorem nd5_prefix_union_row_guard_sound
    (alphaQ16 : Nat) (isSpineShielded isVerifyRow isTop1 : Bool) (remMassQ16 : Nat)
    (hOk : nd5PrefixUnionRowAllowed alphaQ16 isSpineShielded isVerifyRow isTop1 remMassQ16 = true) :
    alphaQ16 > 0 ∧ isSpineShielded = false ∧ isVerifyRow = false ∧ isTop1 = false ∧
    remMassQ16 ≥ ND5_PREFIX_UNION_HARD_FLOOR_Q16 := by
  unfold nd5PrefixUnionRowAllowed at hOk
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hOk
  rcases hOk with ⟨⟨⟨⟨hA, hS⟩, hV⟩, hT⟩, hR⟩
  exact ⟨hA, hS, hV, hT, hR⟩

theorem nd5_cold_drafter_seed_sound
    (warmHit : Bool) (staleInCut : Nat)
    (enableThinking hasPle tenantMatch allClausesAdmissible : Bool)
    (candCount : Nat) (tailRestored : Bool)
    (hAdm : nd5ColdDrafterSeedAdmissible warmHit staleInCut enableThinking hasPle
              tenantMatch allClausesAdmissible candCount tailRestored = true) :
    warmHit = false ∧ staleInCut = 0 ∧ enableThinking = false ∧ hasPle = false ∧
    tenantMatch = true ∧ allClausesAdmissible = true ∧
    1 ≤ candCount ∧ candCount ≤ ND5_MAX_COLD_SEED_CANDIDATES ∧ tailRestored = true := by
  unfold nd5ColdDrafterSeedAdmissible at hAdm
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨⟨hW, hSt⟩, hTh⟩, hPl⟩, hTn⟩, hCl⟩, hC1⟩, hC2⟩, hTr⟩
  exact ⟨hW, hSt, hTh, hPl, hTn, hCl, hC1, hC2, hTr⟩

theorem nd5_warm_trace_jit_exact_closure_dominates_drift
    (extraTailWaves driftFallbackWaves : Nat) (hDrift : driftFallbackWaves ≥ 1) :
    nd5WarmClosureWaves extraTailWaves < nd4DriftedWarmWaves extraTailWaves driftFallbackWaves := by
  unfold nd5WarmClosureWaves nd4DriftedWarmWaves
  omega

/-! ## 6. Eight Constructive Adversarial Refutations (`RED-NEG-ND5-1..8`) -/

theorem red_neg_nd5_1_zero_ulp_prefix_prune
    (batch rowIdx primarySpine envCap adjWindow remMassQ16 : Nat)
    (verifyExact isSpineShielded isVerifyRow isTop1 : Bool) :
    nd5CausalRowFloorQ16 0 batch rowIdx primarySpine envCap adjWindow verifyExact = ND5_Q16_ONE ∧
    nd5PrefixUnionRowAllowed 0 isSpineShielded isVerifyRow isTop1 remMassQ16 = false := by
  unfold nd5CausalRowFloorQ16 nd5PrefixUnionRowAllowed
  simp

theorem red_neg_nd5_2_spine_adj_window_drop
    (alphaQ16 batch primarySpine envCap remMassQ16 : Nat)
    (verifyExact isVerifyRow isTop1 : Bool)
    (hSp : 2 ≤ primarySpine) (hB : primarySpine < batch) :
    nd5RowIsSpineShielded (primarySpine - 2) primarySpine batch ND5_SPINE_ADJ_WINDOW = true ∧
    nd5CausalRowFloorQ16 alphaQ16 batch (primarySpine - 2) primarySpine envCap ND5_SPINE_ADJ_WINDOW verifyExact = ND5_Q16_ONE ∧
    nd5PrefixUnionRowAllowed alphaQ16 true isVerifyRow isTop1 remMassQ16 = false := by
  have hSh : nd5RowIsSpineShielded (primarySpine - 2) primarySpine batch ND5_SPINE_ADJ_WINDOW = true := by
    unfold nd5RowIsSpineShielded ND5_SPINE_ADJ_WINDOW; simp; omega
  have hFl := (nd5_spine_adj_window_exact alphaQ16 batch (primarySpine - 2) primarySpine envCap 8
                ND5_SPINE_ADJ_WINDOW verifyExact (by omega) (by omega)
                (by unfold ND5_SPINE_ADJ_WINDOW; omega)).1
  refine ⟨hSh, hFl, ?_⟩
  unfold nd5PrefixUnionRowAllowed; simp

theorem red_neg_nd5_3_verify_row_drift_prune
    (alphaQ16 batch rowIdx primarySpine envCap remMassQ16 : Nat)
    (isSpineShielded isTop1 : Bool) (hGt : rowIdx > primarySpine) :
    nd5CausalRowFloorQ16 alphaQ16 batch rowIdx primarySpine envCap ND5_SPINE_ADJ_WINDOW true = ND5_Q16_ONE ∧
    nd5PrefixUnionRowAllowed alphaQ16 isSpineShielded true isTop1 remMassQ16 = false := by
  refine ⟨(nd5_verify_row_exact_parity alphaQ16 batch rowIdx primarySpine envCap 8 ND5_SPINE_ADJ_WINDOW hGt).1, ?_⟩
  unfold nd5PrefixUnionRowAllowed; simp

theorem red_neg_nd5_4_batch_suffix_cannot_perturb_prefix
    (alphaQ16 rowIdx primarySpine envCap adjWindow : Nat) (verifyExact : Bool)
    (hLe : rowIdx ≤ primarySpine) :
    nd5CausalRowFloorQ16 alphaQ16 (primarySpine + 30) rowIdx primarySpine envCap adjWindow verifyExact =
    nd5CausalRowFloorQ16 alphaQ16 (primarySpine + 1) rowIdx primarySpine envCap adjWindow verifyExact := by
  exact nd5_causal_prefix_pool_and_suffix_invariant alphaQ16 (primarySpine + 30) (primarySpine + 1)
    rowIdx primarySpine envCap adjWindow verifyExact hLe (by omega) (by omega)

theorem red_neg_nd5_5_prefix_union_under_hard_floor
    (alphaQ16 remMassQ16 : Nat) (isSpineShielded isVerifyRow isTop1 : Bool)
    (hLow : remMassQ16 < ND5_PREFIX_UNION_HARD_FLOOR_Q16) :
    nd5PrefixUnionRowAllowed alphaQ16 isSpineShielded isVerifyRow isTop1 remMassQ16 = false := by
  unfold ND5_PREFIX_UNION_HARD_FLOOR_Q16 at hLow
  unfold nd5PrefixUnionRowAllowed ND5_PREFIX_UNION_HARD_FLOOR_Q16
  have hF : (decide (52431 ≤ remMassQ16)) = false := by simp; omega
  simp [hF]

theorem red_neg_nd5_6_stale_cut_cold_drafter_seed
    (warmHit enableThinking hasPle tenantMatch allClausesAdmissible tailRestored : Bool)
    (candCount : Nat) :
    nd5ColdDrafterSeedAdmissible warmHit 1 enableThinking hasPle tenantMatch
      allClausesAdmissible candCount tailRestored = false := by
  unfold nd5ColdDrafterSeedAdmissible; simp

theorem red_neg_nd5_7_cross_tenant_or_unrestored_tail_seed
    (warmHit enableThinking hasPle allClausesAdmissible : Bool)
    (staleInCut candCount : Nat) :
    nd5ColdDrafterSeedAdmissible warmHit staleInCut enableThinking hasPle false
      allClausesAdmissible candCount true = false ∧
    nd5ColdDrafterSeedAdmissible warmHit staleInCut enableThinking hasPle true
      allClausesAdmissible candCount false = false := by
  unfold nd5ColdDrafterSeedAdmissible; simp

theorem red_neg_nd5_8_thinking_or_ple_cold_drafter_seed
    (warmHit tenantMatch allClausesAdmissible tailRestored : Bool)
    (staleInCut candCount : Nat) :
    nd5ColdDrafterSeedAdmissible warmHit staleInCut true false tenantMatch
      allClausesAdmissible candCount tailRestored = false ∧
    nd5ColdDrafterSeedAdmissible warmHit staleInCut false true tenantMatch
      allClausesAdmissible candCount tailRestored = false := by
  unfold nd5ColdDrafterSeedAdmissible; simp

end Kontinuum.InferenceContextSystem.HotCoreInvariantPrefixAndColdFpv
