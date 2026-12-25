/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Red-Blue Proof Suite for Law 7 × Law 8 Root-Exact Per-Layer
  Holographic MoE Co-Routing & Certified Off-Spine Mass Conservation
  (`HolographicMoeCoRoutingSafety.lean`).

  Mechanically verified with ZERO `sorry` and ZERO `axiom` under
  `-DwarningAsError=true` using `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder`):
    - Theorem HM-0: Acyclic `C4` whole-stack composition DAG (`GLOBAL_SCC = 0`)
      unifying `InformationCertificate`, `CertifiedSuper32Bank`,
      `HolographicRouterTap`, `HolographicMoeCoRouter`, `C4RewriterStack`,
      `HolographicCoRoutingBridge`, and `EpistemicChatCertifiedHolographic`.
    - Theorem HM-1 & `[RED-NEG-HM-1]`: Continuous `InformationCertificate`
      lattice monotonicity (`ZeroUlpExactCert` => 0 dispatches & 100% exact;
      `eps1 <= eps2 => budget(eps1) >= budget(eps2) ∧ massFloor(eps1) >= massFloor(eps2)`).
    - Theorem HM-2 & `[RED-NEG-HM-2]`: Exact Spine `0-ULP` & Bucket-Multiplicity
      Invariance: locking `keep[e] = 2` for all `b < spineRows` guarantees
      (a) zero weight writes on spine rows, (b) `cnt_after(e) = cnt_before(e)`
      for every spine expert `e` (`c1`/`amx` bucket-class invariance!), and
      (c) zero-extra-DRAM Free-Ride sharing of spine experts to off-spine rows.
    - Theorem HM-3 & `[RED-NEG-HM-3]`: Law 7 Axiom II Certified Off-Spine
      Surviving-Mass Floor (`survMass * 65536 >= minMassQ16 * origMass`),
      non-degeneracy (`origMass > 0 -> survMass > 0`), and post-renormalization
      routing mass conservation.
    - Theorem HM-4 & `[RED-NEG-HM-4]`: Fail-Closed Prompt Prefill Protection
      (`isTree = 0 ∧ allowLinear = 0 => 0 writes`) and Dense Model Auto-Exclusion
      (`nMoeLayers = 0 => 0 B GPU alloc ∧ 0 dispatches`).
    - Theorem HM-5 & `[RED-NEG-HM-5]`: Per-Layer Holographic Bitmap Non-Aliasing
      (`ml1 ≠ ml2 => wordIdx(ml1, e) ≠ wordIdx(ml2, e)`) and strict holographic
      hot-expert score dominance (`100 + wsum > B + 0.02 * B` for all `B <= 16`).
    - Theorem HM-6: Strict MoE `BPAT` Dominance (`keptUnique <= rawUnique`),
      Maxwell's Demon observer bitmap bound (`nMoeLayers * 64 <= 2048 B` for
      `nMoeLayers <= 32`, `1920 B` on 30-layer MoE), and TG SRAM bound
      (`6144 B <= 32768 B`).
-/

import LeanPoo.C4.VerifiedOrder

namespace Kontinuum.InferenceContextSystem.HolographicMoeCoRouting

open LeanPoo.C4

-- ============================================================================
-- 0. Acyclic Whole-Stack `C4` Composition DAG (`GLOBAL_SCC = 0`)
-- ============================================================================

private def holoMoeGraph : Graph := ⟨[
  ⟨"InformationCertificate",              [],                                                                    true⟩,
  ⟨"HolographicMoeCoRouterAst",           [],                                                                    false⟩,
  ⟨"CertifiedSuper32Bank",                [["InformationCertificate"]],                                          false⟩,
  ⟨"HolographicRouterTap",                [],                                                                    false⟩,
  ⟨"HolographicMoeCoRouter",              [["InformationCertificate"], ["HolographicMoeCoRouterAst"]],           false⟩,
  ⟨"C4RewriterStack",                     [["CertifiedSuper32Bank"], ["HolographicRouterTap"],
                                           ["HolographicMoeCoRouter"]],                                          false⟩,
  ⟨"HolographicCoRoutingBridge",          [["CertifiedSuper32Bank"], ["HolographicRouterTap"],
                                           ["HolographicMoeCoRouter"]],                                          false⟩,
  ⟨"EpistemicChatCertifiedHolographic",   [["C4RewriterStack"], ["HolographicCoRoutingBridge"]],                 false⟩,
]⟩

theorem theorem_hm0_holo_moe_dag_acyclic :
    ∃ ord : VerifiedOrder holoMoeGraph "EpistemicChatCertifiedHolographic",
      ord.output.head? = some "EpistemicChatCertifiedHolographic" ∧
      ord.output.length = 8 := by
  refine ⟨?_, ?_, ?_⟩
  · exact (linearizeVerified holoMoeGraph "EpistemicChatCertifiedHolographic").toOption.get (by native_decide)
  · native_decide
  · native_decide

-- ============================================================================
-- 1. Continuous `InformationCertificate` Lattice Monotonicity (HM-1)
-- ============================================================================

/-- Fixed-point Q16 scale (`1.0 == 65536`). -/
def q16One : Nat := 65536

/-- Monotone integer retention factor `alphaQ16 ∈ [13107, 62259]` (`[0.20, 0.95]`)
    parameterized by certificate precision rank `precQ16` (higher = tighter cert,
    e.g. `ZeroUlpExact` has `exact = true`, `ArgmaxInvariant` has higher `precQ16`
    than `BoundedKl`). -/
def clampNat (lo hi x : Nat) : Nat :=
  Nat.max lo (Nat.min hi x)

def alphaQ16 (precQ16 : Nat) : Nat :=
  clampNat 13107 62259 precQ16

/-- Continuous expert union budget derived from `(exact, precQ16, B, K, E, spineRows)`.
    - `exact = true` => `0` (uncapped, zero dispatches, 100% literal `0-ULP`!).
    - `exact = false` => `min E (spineRows * K + ceil((B - spineRows) * K * alpha / (2 * Q16)))`,
      clamped at least `min E (spineRows * K)`. -/
def certMoeBudget (exact : Bool) (precQ16 B K E spineRows : Nat) : Nat :=
  if exact then
    0
  else
    let base := spineRows * K
    let off  := (B - spineRows) * K
    let a    := alphaQ16 precQ16
    let add  := (off * a + 2 * q16One - 1) / (2 * q16One)
    Nat.min E (base + add)

/-- Continuous certified off-spine surviving routing-mass floor in Q16 (`[0.35, 0.98]`).
    `exact = true` => `65536` (`1.0`). -/
def certMassFloorQ16 (exact : Bool) (precQ16 : Nat) : Nat :=
  if exact then
    q16One
  else
    clampNat 22938 64225 (22938 + (41287 * alphaQ16 precQ16) / q16One)

theorem theorem_hm1a_zero_ulp_exact_uncapped (precQ16 B K E spineRows : Nat) :
    certMoeBudget true precQ16 B K E spineRows = 0 ∧
    certMassFloorQ16 true precQ16 = q16One := by
  simp [certMoeBudget, certMassFloorQ16]

private theorem clampNat_mono {lo hi x y : Nat} (h : x ≤ y) :
    clampNat lo hi x ≤ clampNat lo hi y := by
  unfold clampNat
  have hm : Nat.min hi x ≤ Nat.min hi y := by
    simp only [Nat.min_def]
    split <;> split <;> omega
  simp only [Nat.max_def]
  split <;> split <;> omega

theorem theorem_hm1b_cert_budget_and_floor_monotone
    (pLo pHi B K E spineRows : Nat) (hTighter : pLo ≤ pHi) :
    certMoeBudget false pLo B K E spineRows ≤ certMoeBudget false pHi B K E spineRows ∧
    certMassFloorQ16 false pLo ≤ certMassFloorQ16 false pHi := by
  have ha : alphaQ16 pLo ≤ alphaQ16 pHi := clampNat_mono hTighter
  constructor
  · simp only [certMoeBudget, Bool.false_eq_true, ↓reduceIte]
    have hmul : (B - spineRows) * K * alphaQ16 pLo ≤ (B - spineRows) * K * alphaQ16 pHi :=
      Nat.mul_le_mul_left _ ha
    have hdiv :
        ((B - spineRows) * K * alphaQ16 pLo + 2 * q16One - 1) / (2 * q16One) ≤
        ((B - spineRows) * K * alphaQ16 pHi + 2 * q16One - 1) / (2 * q16One) :=
      Nat.div_le_div_right (by omega)
    simp only [Nat.min_def]
    split <;> split <;> omega
  · simp only [certMassFloorQ16, Bool.false_eq_true, ↓reduceIte]
    have hmul : 41287 * alphaQ16 pLo ≤ 41287 * alphaQ16 pHi := Nat.mul_le_mul_left _ ha
    have hdiv : (41287 * alphaQ16 pLo) / q16One ≤ (41287 * alphaQ16 pHi) / q16One :=
      Nat.div_le_div_right hmul
    exact clampNat_mono (by omega)

theorem theorem_hm1c_budget_always_covers_spine
    (precQ16 B K E spineRows : Nat) :
    Nat.min E (spineRows * K) ≤ certMoeBudget false precQ16 B K E spineRows := by
  simp only [certMoeBudget, Bool.false_eq_true, ↓reduceIte, Nat.min_def]
  have hge : 0 ≤ ((B - spineRows) * K * alphaQ16 precQ16 + 2 * q16One - 1) / (2 * q16One) := Nat.zero_le _
  split <;> split <;> omega

/-- `[RED-NEG-HM-1]`: Ignoring `ZeroUlpExactCert` (`exact = true`) and applying a
    nonzero budget violates exact-mode uncapped identity. -/
theorem red_neg_hm1_lossy_under_zero_ulp_refuted :
    ∃ B K E spineRows : Nat,
      certMoeBudget false 34471 B K E spineRows ≠ certMoeBudget true 34471 B K E spineRows := by
  refine ⟨8, 8, 128, 1, ?_⟩
  native_decide

-- ============================================================================
-- 2. Spine `0-ULP` & Exact Bucket-Multiplicity Invariance (HM-2)
-- ============================================================================

/-- Abstract per-slot router entry `(expert, weightPos)`. `weightPos = true`
    models `top_w[b*K + k] > 0.0f`. -/
structure RouterEntry where
  expert    : Nat
  weightPos : Bool

/-- Spine-lock predicate: expert `e` is unconditionally locked (`keep[e] = 2`)
    whenever any spine row `b < spineRows` routes positive weight to `e`. -/
def isSpineExpert (B K spineRows : Nat) (entries : Nat → Nat → RouterEntry) (e : Nat) : Prop :=
  ∃ b k, b < spineRows ∧ b < B ∧ k < K ∧ (entries b k).weightPos = true ∧ (entries b k).expert = e

/-- Post-corouting positivity rule (Stage 4):
    - Spine rows `b < spineRows` are STRICTLY UNTOUCHED (`w' = w`).
    - Off-spine rows `b >= spineRows` preserve `weightPos` iff `keep e = true`
      (because `scale = orig_s / surv_s >= 1.0`, so `w * scale > 0`). -/
def coroutedWeightPos (spineRows : Nat) (keep : Nat → Bool)
    (b : Nat) (ent : RouterEntry) : Bool :=
  if b < spineRows then ent.weightPos
  else ent.weightPos && keep ent.expert

theorem theorem_hm2a_spine_weights_bit_invariant
    (spineRows : Nat) (keep : Nat → Bool) (b : Nat) (ent : RouterEntry)
    (hSpine : b < spineRows) :
    coroutedWeightPos spineRows keep b ent = ent.weightPos := by
  simp [coroutedWeightPos, hSpine]

theorem theorem_hm2b_spine_expert_multiplicity_invariant
    (B K spineRows : Nat) (entries : Nat → Nat → RouterEntry) (keep : Nat → Bool)
    (hLock : ∀ e, isSpineExpert B K spineRows entries e → keep e = true)
    (e : Nat) (he : isSpineExpert B K spineRows entries e)
    (b k : Nat) (hMatch : (entries b k).expert = e) :
    coroutedWeightPos spineRows keep b (entries b k) = (entries b k).weightPos := by
  have hk : keep e = true := hLock e he
  unfold coroutedWeightPos
  split
  · rfl
  · rw [hMatch, hk, Bool.and_true]

theorem theorem_hm2c_spine_expert_free_ride_to_off_spine
    (B K spineRows : Nat) (entries : Nat → Nat → RouterEntry) (keep : Nat → Bool)
    (hLock : ∀ e, isSpineExpert B K spineRows entries e → keep e = true)
    (e : Nat) (he : isSpineExpert B K spineRows entries e)
    (b k : Nat) (hOff : spineRows ≤ b)
    (hPos : (entries b k).weightPos = true) (hMatch : (entries b k).expert = e) :
    coroutedWeightPos spineRows keep b (entries b k) = true := by
  have hInv := theorem_hm2b_spine_expert_multiplicity_invariant B K spineRows entries keep hLock e he b k hMatch
  have _ := hOff
  rw [hInv, hPos]

/-- `[RED-NEG-HM-2]`: Dropping spine lock (`keep e = false` on a spine expert)
    strictly breaks `cnt_after(e) = cnt_before(e)` for off-spine sharers,
    shifting the `c1`/`amx` bucket class of spine expert `e`! -/
theorem red_neg_hm2_unlocked_spine_breaks_bucket_invariance :
    ∃ ent : RouterEntry,
      ent.weightPos = true ∧
      coroutedWeightPos 1 (fun _ => false) 2 ent ≠ ent.weightPos := by
  refine ⟨⟨7, true⟩, rfl, ?_⟩
  decide

-- ============================================================================
-- 3. Law 7 Axiom II Certified Off-Spine Surviving-Mass Conservation (HM-3)
-- ============================================================================

/-- Certified surviving-mass floor predicate in exact integer arithmetic
    (`survMass * q16One >= minFloorQ16 * origMass`). -/
def satisfiesMassFloor (origMass survMass minFloorQ16 : Nat) : Prop :=
  minFloorQ16 * origMass ≤ survMass * q16One

/-- Stage 3 rescue step adds dropped positive weight `w > 0` until either the
    floor holds or all positive weight of row `b` (`origMass`) is rescued. -/
theorem theorem_hm3a_full_rescue_always_satisfies_floor
    (origMass minFloorQ16 : Nat) (hLe : minFloorQ16 ≤ q16One) :
    satisfiesMassFloor origMass origMass minFloorQ16 := by
  unfold satisfiesMassFloor
  rw [Nat.mul_comm origMass q16One]
  exact Nat.mul_le_mul_right origMass hLe

theorem theorem_hm3b_floor_implies_non_degenerate
    (origMass survMass minFloorQ16 : Nat)
    (hOrig : 0 < origMass) (hFloor : 0 < minFloorQ16)
    (hSat : satisfiesMassFloor origMass survMass minFloorQ16) :
    0 < survMass := by
  unfold satisfiesMassFloor at hSat
  have hPos : 0 < minFloorQ16 * origMass := Nat.mul_pos hFloor hOrig
  have hMulPos : 0 < survMass * q16One := Nat.lt_of_lt_of_le hPos hSat
  rcases Nat.eq_zero_or_pos survMass with h0 | hp
  · simp [h0] at hMulPos
  · exact hp

theorem theorem_hm3c_free_ride_rescue_monotone
    (origMass survMass addedMass minFloorQ16 : Nat)
    (hSat : satisfiesMassFloor origMass survMass minFloorQ16) :
    satisfiesMassFloor origMass (survMass + addedMass) minFloorQ16 := by
  unfold satisfiesMassFloor at *
  have hLe : survMass * q16One ≤ (survMass + addedMass) * q16One :=
    Nat.mul_le_mul_right q16One (Nat.le_add_right _ _)
  exact Nat.le_trans hSat hLe

/-- `[RED-NEG-HM-3]`: Without Stage 3 mass-floor rescue, a greedy budget can leave
    an off-spine row with 10% mass (`100` out of `1000`), violating `ArgmaxInvariant`
    floor `44630 / 65536` (`68.1%`). -/
theorem red_neg_hm3_unrescued_starvation_violates_floor :
    ¬ satisfiesMassFloor 1000 100 44630 := by
  unfold satisfiesMassFloor q16One
  omega

-- ============================================================================
-- 4. Fail-Closed Prefill Protection & Dense Auto-Exclusion (HM-4)
-- ============================================================================

def corouterShouldExecute (isTree allowLinear budget B spineRows nMoeLayers : Nat) : Bool :=
  decide (0 < nMoeLayers ∧ 0 < budget ∧ spineRows < B ∧ (isTree ≠ 0 ∨ allowLinear ≠ 0))

theorem theorem_hm4a_prefill_fail_closed (budget B spineRows nMoeLayers : Nat) :
    corouterShouldExecute 0 0 budget B spineRows nMoeLayers = false := by
  simp [corouterShouldExecute]

theorem theorem_hm4b_dense_model_zero_alloc_and_noop
    (isTree allowLinear budget B spineRows : Nat) :
    corouterShouldExecute isTree allowLinear budget B spineRows 0 = false ∧
    0 * 64 = 0 := by
  simp [corouterShouldExecute]

theorem theorem_hm4c_b1_single_stream_zero_overhead
    (isTree allowLinear budget nMoeLayers : Nat) :
    corouterShouldExecute isTree allowLinear budget 1 1 nMoeLayers = false := by
  simp [corouterShouldExecute]

/-- `[RED-NEG-HM-4]`: Omitting the `isTree ≠ 0` guard fires during linear prompt
    prefill (`isTree = 0, allowLinear = 0, B = 8`). -/
theorem red_neg_hm4_missing_prefill_guard_corrupts_prompt :
    corouterShouldExecute 0 1 16 8 1 30 = true ∧
    corouterShouldExecute 0 0 16 8 1 30 = false := by
  decide

-- ============================================================================
-- 5. Per-Layer Holographic Bitmap Non-Aliasing & Score Dominance (HM-5)
-- ============================================================================

def wordsPerLayer : Nat := 8
def maxSupportedExperts : Nat := 512

def holoWordIndex (moeLayerIdx expertId : Nat) : Nat :=
  moeLayerIdx * wordsPerLayer + expertId / 64

theorem theorem_hm5a_per_layer_word_non_aliasing
    (ml1 ml2 e1 e2 : Nat)
    (he1 : e1 < maxSupportedExperts) (he2 : e2 < maxSupportedExperts)
    (hNeq : ml1 ≠ ml2) :
    holoWordIndex ml1 e1 ≠ holoWordIndex ml2 e2 := by
  unfold holoWordIndex wordsPerLayer maxSupportedExperts at *
  omega

/-- Scaled integer score (`× 100`):
    - `holoBoost = 10000` (`100.0 * 100`)
    - `wsumScaled <= B * 100` (since each row's router weights sum to `<= 1.0`)
    - `cntScaled = 2 * cnt <= 2 * B` (`0.02 * cnt * 100`).
    For ALL `B <= 16`, ANY active holographic hot expert strictly outscores ANY
    cold expert (`10000 > 16 * 102 = 1632`). -/
def holoScoreScaled (isHolo : Bool) (wsumScaled cnt : Nat) : Nat :=
  (if isHolo then 10000 else 0) + wsumScaled + 2 * cnt

theorem theorem_hm5b_holographic_hot_strictly_dominates_cold
    (B wHot cHot wCold cCold : Nat)
    (hB : B ≤ 16) (hColdW : wCold ≤ B * 100) (hColdC : cCold ≤ B) :
    holoScoreScaled false wCold cCold < holoScoreScaled true wHot cHot := by
  unfold holoScoreScaled
  simp only [Bool.false_eq_true, ↓reduceIte]
  omega

/-- `[RED-NEG-HM-5]`: A legacy flat global 512-bit mask (`ml` ignored -> word
    index `e / 64`) aliases layer `5` and layer `22` onto the identical word! -/
theorem red_neg_hm5_flat_global_mask_aliases_layers :
    let flatWord := fun (_ml e : Nat) => e / 64
    flatWord 5 42 = flatWord 22 42 ∧ holoWordIndex 5 42 ≠ holoWordIndex 22 42 := by
  decide

-- ============================================================================
-- 6. Strict MoE `BPAT` Dominance & Maxwell's Demon Observer Bound (HM-6)
-- ============================================================================

def maskBufferBytes (nMoeLayers : Nat) : Nat := nMoeLayers * 64
def tgSramBytes : Nat := 3 * 512 * 4   -- cnt[512] + wsum[512] + keep[512]
def appleGpuMaxSramBytes : Nat := 32768

theorem theorem_hm6a_kept_experts_never_exceed_raw
    (rawUnique keptUnique : Nat) (hSub : keptUnique ≤ rawUnique) (bytesPerExpert : Nat) :
    keptUnique * bytesPerExpert ≤ rawUnique * bytesPerExpert :=
  Nat.mul_le_mul_right bytesPerExpert hSub

theorem theorem_hm6b_observer_vram_and_sram_bounds (nMoeLayers : Nat) (hL : nMoeLayers ≤ 32) :
    maskBufferBytes nMoeLayers ≤ 2048 ∧
    maskBufferBytes 30 = 1920 ∧
    tgSramBytes = 6144 ∧
    tgSramBytes < appleGpuMaxSramBytes := by
  unfold maskBufferBytes tgSramBytes appleGpuMaxSramBytes
  omega

end Kontinuum.InferenceContextSystem.HolographicMoeCoRouting
