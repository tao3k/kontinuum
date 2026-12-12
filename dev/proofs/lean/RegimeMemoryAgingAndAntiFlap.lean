/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Kontinuum ADR-0074 (Phase 44): Formal Safety & Liveness Proofs for
  Contextual Regime Memory Neutral-Mean Aging, Anti-Flapping Suppression
  Cooldown, and Sybil-Bounded Evidence-Weighted Anti-Entropy Sync
  (`runtime/evolution/regime-champion-memory.ss` & `federated-strategy-gossip.ss`).

  Standalone Lean 4 core module (zero external packages, `-DwarningAsError=true`).
-/

namespace Kontinuum.Adr0074.RegimeMemoryAgingAndAntiFlap

def clampRegimeU (u : Nat) : Nat := Nat.max 50 (Nat.min 200 u)

/-- Phase 44: Pure-integer neutral-mean utility aging matching `age-utility-toward-neutral-x100`.
    Contracts clamped utility `uc ∈ [50, 200]` monotonically toward neutral `100` as logical
    generations elapse, preventing ancient stale champions from permanently locking out fresh ones. -/
def ageUtilityTowardNeutral (u elapsed halfLife : Nat) : Nat :=
  let uc := clampRegimeU u
  if elapsed = 0 ∨ halfLife = 0 ∨ uc = 100 then uc
  else if 100 ≤ uc then
    100 + ((uc - 100) * halfLife) / (halfLife + elapsed)
  else
    100 - ((100 - uc) * halfLife) / (halfLife + elapsed)

private theorem div_mul_halfLife_le (a halfLife elapsed : Nat) :
    (a * halfLife) / (halfLife + elapsed) ≤ a := by
  by_cases hDen : halfLife + elapsed = 0
  · simp [hDen]
  · exact Nat.div_le_of_le_mul (by
      calc a * halfLife
          ≤ a * (halfLife + elapsed) := Nat.mul_le_mul_left a (Nat.le_add_right halfLife elapsed)
        _ = (halfLife + elapsed) * a := Nat.mul_comm _ _)

/-- Theorem 1 (Neutral-Mean Utility Aging Convex Contraction, Bounds & Exact Idempotence):
    For ALL `u`, `elapsed`, and `halfLife`:
    1. Aged utility stays strictly inside the convex hull `[min(uc, 100), max(uc, 100)]`.
    2. Aged utility stays strictly bounded inside `[50, 200]`.
    3. Zero elapsed time (`elapsed = 0`) is exact identity (`= uc`).
    4. Neutral utility (`u = 100`) is a fixed point (`= 100`). -/
theorem age_utility_convex_contraction_and_idempotence (u elapsed halfLife : Nat) :
    let uc := clampRegimeU u
    let res := ageUtilityTowardNeutral u elapsed halfLife
    Nat.min uc 100 ≤ res ∧
    res ≤ Nat.max uc 100 ∧
    50 ≤ res ∧
    res ≤ 200 ∧
    ageUtilityTowardNeutral u 0 halfLife = uc ∧
    ageUtilityTowardNeutral 100 elapsed halfLife = 100 := by
  dsimp only
  have hUcLo : 50 ≤ clampRegimeU u := Nat.le_max_left 50 _
  have hUcHi : clampRegimeU u ≤ 200 := by
    unfold clampRegimeU
    exact Nat.max_le.mpr ⟨by omega, Nat.min_le_left 200 u⟩
  have hId0 : ageUtilityTowardNeutral u 0 halfLife = clampRegimeU u := by
    unfold ageUtilityTowardNeutral
    simp
  have hFix100 : ageUtilityTowardNeutral 100 elapsed halfLife = 100 := by
    unfold ageUtilityTowardNeutral clampRegimeU
    simp
  refine ⟨?_, ?_, ?_, ?_, hId0, hFix100⟩
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact Nat.min_le_left _ _
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (Nat.min_le_right _ _) (Nat.le_add_right 100 _)
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (100 - clampRegimeU u) halfLife elapsed
        have hMin : Nat.min (clampRegimeU u) 100 ≤ clampRegimeU u := Nat.min_le_left _ _
        omega
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact Nat.le_max_left _ _
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (clampRegimeU u - 100) halfLife elapsed
        have hMax : clampRegimeU u ≤ Nat.max (clampRegimeU u) 100 := Nat.le_max_left _ _
        omega
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (Nat.sub_le 100 _) (Nat.le_max_right _ _)
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact hUcLo
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (by decide : 50 ≤ 100) (Nat.le_add_right 100 _)
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (100 - clampRegimeU u) halfLife elapsed
        omega
  · unfold ageUtilityTowardNeutral
    dsimp only
    by_cases h0 : elapsed = 0 ∨ halfLife = 0 ∨ clampRegimeU u = 100
    · simp only [h0, ↓reduceIte]
      exact hUcHi
    · simp only [h0, ↓reduceIte]
      by_cases hGe : 100 ≤ clampRegimeU u
      · simp only [hGe, ↓reduceIte]
        have hDiv := div_mul_halfLife_le (clampRegimeU u - 100) halfLife elapsed
        omega
      · simp only [hGe, ↓reduceIte]
        exact Nat.le_trans (Nat.sub_le 100 _) (by decide : 100 ≤ 200)

/-- Phase 44: Anti-flapping suppression cooldown gate on federated seeding matching
    `.seed-federated-champion!` in `regime-champion-memory.ss`. -/
def seedWithAntiFlapCooldown
    (oldId : Option Nat) (peerId : Nat)
    (curGen expiryGen shrunkU : Nat) (safe : Bool) : Option Nat × Bool :=
  if decide (curGen < expiryGen) then
    (oldId, true)
  else if safe && decide (100 < shrunkU) then
    (some peerId, false)
  else
    (oldId, false)

/-- Theorem 2 (Anti-Flapping Suppression Cooldown Blocks Lagging Re-Seed & Guarantees Finite Liveness):
    1. While `curGen < expiryGen`, lagging peer Anti-Entropy re-seeding is STRICTLY BLOCKED
       (returning `(oldId, blocked = true)`), eliminating seed <-> suppress ping-pong livelock.
    2. Once `expiryGen ≤ curGen`, any safe strictly positive proposal (`100 < shrunkU`) recovers
       cleanly (`(some peerId, blocked = false)`). -/
theorem antiflap_cooldown_blocks_lagging_reseed_and_recovers
    (oldId : Option Nat) (peerId curGen expiryGen shrunkU : Nat) (safe : Bool) :
    (curGen < expiryGen →
      seedWithAntiFlapCooldown oldId peerId curGen expiryGen shrunkU safe = (oldId, true)) ∧
    (expiryGen ≤ curGen → safe = true → 100 < shrunkU →
      seedWithAntiFlapCooldown oldId peerId curGen expiryGen shrunkU safe = (some peerId, false)) := by
  refine ⟨?_, ?_⟩
  · intro hLt
    unfold seedWithAntiFlapCooldown
    have hD : decide (curGen < expiryGen) = true := decide_eq_true hLt
    simp [hD]
  · intro hGe hSafe hGt
    unfold seedWithAntiFlapCooldown
    have hNotLt : ¬ (curGen < expiryGen) := by omega
    have hD1 : decide (curGen < expiryGen) = false := decide_eq_false hNotLt
    have hD2 : decide (100 < shrunkU) = true := decide_eq_true hGt
    simp [hD1, hSafe, hD2]

/-- Phase 44: Sybil-bounded evidence count emitted by evidence-weighted Anti-Entropy sync. -/
def clampAntiEntropyEvidence (rawEn maxPeerEvidence : Nat) : Nat :=
  Nat.max 1 (Nat.min (Nat.max 1 maxPeerEvidence) rawEn)

/-- Theorem 3 (Evidence-Weighted Anti-Entropy Sybil Cap & Positive Progress):
    Every Anti-Entropy champion proposal carries an evidence count strictly within
    `[1, max(1, maxPeerEvidence)]`, preserving statistical weight without Sybil amplification. -/
theorem evidence_weighted_anti_entropy_sybil_bounded (rawEn maxPeerEvidence : Nat) :
    1 ≤ clampAntiEntropyEvidence rawEn maxPeerEvidence ∧
    clampAntiEntropyEvidence rawEn maxPeerEvidence ≤ Nat.max 1 maxPeerEvidence := by
  unfold clampAntiEntropyEvidence
  refine ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨Nat.le_max_left 1 maxPeerEvidence, Nat.min_le_left _ _⟩⟩

/-- Phase 45: Pure-integer exact-sum & convex-hull-preserving N-lane weight blend matching
    `blend-lane-weights-convex` in `regime-champion-memory.ss`. -/
def blendBase (c n a : Nat) : Nat :=
  (c * (100 - a) + n * a) / 100

def blendSlack (c n a : Nat) : Nat :=
  Nat.max c n - blendBase c n a

def distributeBlendRem (lanes : List (Nat × Nat)) (a rem : Nat) : List Nat :=
  match lanes with
  | [] => []
  | (c, n) :: rest =>
    let b := blendBase c n a
    let give := Nat.min rem (Nat.max c n - b)
    (b + give) :: distributeBlendRem rest a (rem - give)

def convexBlendLanes (lanes : List (Nat × Nat)) (a : Nat) : List Nat :=
  let rem := (lanes.map Prod.fst).sum - (lanes.map (fun p => blendBase p.1 p.2 a)).sum
  distributeBlendRem lanes a rem

private theorem blendBase_bounds (c n a : Nat) (ha : a ≤ 100) :
    Nat.min c n ≤ blendBase c n a ∧ blendBase c n a ≤ Nat.max c n := by
  unfold blendBase
  have hMinL : Nat.min c n ≤ c := Nat.min_le_left c n
  have hMinR : Nat.min c n ≤ n := Nat.min_le_right c n
  have hMaxL : c ≤ Nat.max c n := Nat.le_max_left c n
  have hMaxR : n ≤ Nat.max c n := Nat.le_max_right c n
  have hLo : Nat.min c n * 100 ≤ c * (100 - a) + n * a := by
    have h1 : Nat.min c n * (100 - a) ≤ c * (100 - a) := Nat.mul_le_mul_right (100 - a) hMinL
    have h2 : Nat.min c n * a ≤ n * a := Nat.mul_le_mul_right a hMinR
    have h3 : Nat.min c n * (100 - a) + Nat.min c n * a = Nat.min c n * 100 := by
      rw [← Nat.mul_add]; congr 1; omega
    omega
  have hHi : c * (100 - a) + n * a ≤ Nat.max c n * 100 := by
    have h1 : c * (100 - a) ≤ Nat.max c n * (100 - a) := Nat.mul_le_mul_right (100 - a) hMaxL
    have h2 : n * a ≤ Nat.max c n * a := Nat.mul_le_mul_right a hMaxR
    have h3 : Nat.max c n * (100 - a) + Nat.max c n * a = Nat.max c n * 100 := by
      rw [← Nat.mul_add]; congr 1; omega
    omega
  refine ⟨?_, ?_⟩
  · exact (Nat.le_div_iff_mul_le (by decide : 0 < 100)).mpr hLo
  · exact Nat.div_le_of_le_mul (by rw [Nat.mul_comm 100]; exact hHi)

private theorem blend_mod_le_100_slack (c n a : Nat) (ha : a ≤ 100) :
    (c * (100 - a) + n * a) % 100 ≤ 100 * blendSlack c n a := by
  unfold blendSlack blendBase
  have hHi : c * (100 - a) + n * a ≤ Nat.max c n * 100 := by
    have h1 : c * (100 - a) ≤ Nat.max c n * (100 - a) := Nat.mul_le_mul_right _ (Nat.le_max_left c n)
    have h2 : n * a ≤ Nat.max c n * a := Nat.mul_le_mul_right _ (Nat.le_max_right c n)
    have h3 : Nat.max c n * (100 - a) + Nat.max c n * a = Nat.max c n * 100 := by
      rw [← Nat.mul_add]; congr 1; omega
    omega
  have hDivMod := Nat.div_add_mod (c * (100 - a) + n * a) 100
  have hModLt : (c * (100 - a) + n * a) % 100 < 100 := Nat.mod_lt _ (by decide)
  by_cases hZero : (c * (100 - a) + n * a) % 100 = 0
  · omega
  · have hStrict : (c * (100 - a) + n * a) / 100 < Nat.max c n := by omega
    omega

private theorem blend_sum_ident (lanes : List (Nat × Nat)) (a : Nat) :
    (lanes.map (fun p => blendBase p.1 p.2 a)).sum * 100 +
    (lanes.map (fun p => (p.1 * (100 - a) + p.2 * a) % 100)).sum =
    (lanes.map Prod.fst).sum * (100 - a) + (lanes.map Prod.snd).sum * a := by
  induction lanes with
  | nil => simp
  | cons hd tl ih =>
    rcases hd with ⟨c, n⟩
    simp only [List.map_cons, List.sum_cons]
    have hHead : blendBase c n a * 100 + (c * (100 - a) + n * a) % 100 = c * (100 - a) + n * a := by
      unfold blendBase
      have hDM := Nat.div_add_mod (c * (100 - a) + n * a) 100
      omega
    have hDist1 : (blendBase c n a + (tl.map (fun p => blendBase p.1 p.2 a)).sum) * 100
        = blendBase c n a * 100 + (tl.map (fun p => blendBase p.1 p.2 a)).sum * 100 :=
      Nat.add_mul _ _ 100
    have hDist2 : (c + (tl.map Prod.fst).sum) * (100 - a) = c * (100 - a) + (tl.map Prod.fst).sum * (100 - a) :=
      Nat.add_mul _ _ _
    have hDist3 : (n + (tl.map Prod.snd).sum) * a = n * a + (tl.map Prod.snd).sum * a :=
      Nat.add_mul _ _ _
    omega

private theorem mod_sum_le_100_slack_sum (lanes : List (Nat × Nat)) (a : Nat) (ha : a ≤ 100) :
    (lanes.map (fun p => (p.1 * (100 - a) + p.2 * a) % 100)).sum ≤
    100 * (lanes.map (fun p => blendSlack p.1 p.2 a)).sum := by
  induction lanes with
  | nil => simp
  | cons hd tl ih =>
    rcases hd with ⟨c, n⟩
    simp only [List.map_cons, List.sum_cons]
    have hHd := blend_mod_le_100_slack c n a ha
    have hMul : 100 * (blendSlack c n a + (tl.map (fun p => blendSlack p.1 p.2 a)).sum) =
        100 * blendSlack c n a + 100 * (tl.map (fun p => blendSlack p.1 p.2 a)).sum :=
      Nat.mul_add 100 _ _
    omega

private theorem distributeBlendRem_props
    (lanes : List (Nat × Nat)) (a rem : Nat) (ha : a ≤ 100)
    (hRem : rem ≤ (lanes.map (fun p => blendSlack p.1 p.2 a)).sum) :
    (distributeBlendRem lanes a rem).sum = (lanes.map (fun p => blendBase p.1 p.2 a)).sum + rem ∧
    ∀ p x, (p, x) ∈ lanes.zip (distributeBlendRem lanes a rem) →
      Nat.min p.1 p.2 ≤ x ∧ x ≤ Nat.max p.1 p.2 := by
  induction lanes generalizing rem with
  | nil =>
    simp only [List.map_nil, List.sum_nil] at hRem
    refine ⟨?_, ?_⟩
    · simp only [distributeBlendRem, List.map_nil, List.sum_nil]
      omega
    · intro p x hMem
      simp [distributeBlendRem] at hMem
  | cons hd tl ih =>
    rcases hd with ⟨c, n⟩
    simp only [List.map_cons, List.sum_cons] at hRem
    have hSl : blendSlack c n a = Nat.max c n - blendBase c n a := rfl
    unfold distributeBlendRem
    dsimp only
    have hGiveLe : Nat.min rem (Nat.max c n - blendBase c n a) ≤ Nat.max c n - blendBase c n a :=
      Nat.min_le_right _ _
    have hGiveLeR : Nat.min rem (Nat.max c n - blendBase c n a) ≤ rem :=
      Nat.min_le_left _ _
    have hRecRem : rem - Nat.min rem (Nat.max c n - blendBase c n a) ≤
        (tl.map (fun p => blendSlack p.1 p.2 a)).sum := by
      unfold Nat.min; dsimp only [Min.min]
      by_cases hCmp : rem ≤ Nat.max c n - blendBase c n a
      · simp only [hCmp, ↓reduceIte]; omega
      · simp only [hCmp, ↓reduceIte]; omega
    have hRec := ih (rem - Nat.min rem (Nat.max c n - blendBase c n a)) hRecRem
    have hBaseB := blendBase_bounds c n a ha
    refine ⟨?_, ?_⟩
    · simp only [List.sum_cons, List.map_cons]
      omega
    · intro p x hMem
      simp only [List.zip_cons_cons, List.mem_cons] at hMem
      rcases hMem with hEq | hTl
      · rcases hEq with ⟨rfl, rfl⟩
        dsimp only
        omega
      · exact hRec.2 p x hTl

/-- Theorem 4 (Pure-Integer Convex Lane-Weight Blend Exact Sum Conservation & Per-Lane Hull):
    For ANY open list of N lanes whose incumbent & target weight vectors have equal total sum,
    and ANY `alpha ∈ [0, 100]`:
    1. Total weight sum is CONSERVED EXACTLY (`sum(blended) = sum(cur)`, zero rounding drift).
    2. Every lane `i` stays strictly inside `[min(c_i, n_i), max(c_i, n_i)]` (preserving all floors). -/
theorem convex_blend_preserves_sum_and_hull
    (lanes : List (Nat × Nat)) (a : Nat) (ha : a ≤ 100)
    (hEq : (lanes.map Prod.fst).sum = (lanes.map Prod.snd).sum) :
    (convexBlendLanes lanes a).sum = (lanes.map Prod.fst).sum ∧
    ∀ p x, (p, x) ∈ lanes.zip (convexBlendLanes lanes a) →
      Nat.min p.1 p.2 ≤ x ∧ x ≤ Nat.max p.1 p.2 := by
  unfold convexBlendLanes
  dsimp only
  have hId := blend_sum_ident lanes a
  have hMod := mod_sum_le_100_slack_sum lanes a ha
  have hTot : (lanes.map Prod.fst).sum * (100 - a) + (lanes.map Prod.snd).sum * a =
      (lanes.map Prod.fst).sum * 100 := by
    rw [← hEq, ← Nat.mul_add]; congr 1; omega
  have hBaseLe : (lanes.map (fun p => blendBase p.1 p.2 a)).sum ≤ (lanes.map Prod.fst).sum := by omega
  have hRemLe : (lanes.map Prod.fst).sum - (lanes.map (fun p => blendBase p.1 p.2 a)).sum ≤
      (lanes.map (fun p => blendSlack p.1 p.2 a)).sum := by omega
  have hP := distributeBlendRem_props lanes a
    ((lanes.map Prod.fst).sum - (lanes.map (fun p => blendBase p.1 p.2 a)).sum) ha hRemLe
  refine ⟨?_, hP.2⟩
  omega

/-- Theorem 5 (Convex Blend Endpoint Exactness):
    At `alpha = 0`, `blendBase c n 0 = c`; at `alpha = 100`, `blendBase c n 100 = n`. -/
theorem convex_blend_endpoints_exact (c n : Nat) :
    blendBase c n 0 = c ∧ blendBase c n 100 = n := by
  unfold blendBase
  refine ⟨by omega, by omega⟩

/-- Phase 45: Online Markov regime transition predictor gate matching `.predict-next-regime`. -/
def markovPredictorAdmissible (bestCnt total minObs minConf : Nat) : Bool :=
  decide (0 < total) &&
  decide (minObs ≤ total) &&
  decide (minConf ≤ (bestCnt * 100) / total)

/-- Theorem 6 (Markov Regime Predictor Confidence & Minimum-Sample Safety Gate):
    Any accepted proactive prediction strictly guarantees `total ≥ max(1, minObs)` and
    empirical transition confidence `(bestCnt * 100) / total ≥ minConf` (and `≤ 100` when `bestCnt ≤ total`). -/
theorem markov_predictor_gate_bounds_confidence_and_samples
    (bestCnt total minObs minConf : Nat)
    (hAdm : markovPredictorAdmissible bestCnt total minObs minConf = true) :
    0 < total ∧
    minObs ≤ total ∧
    minConf ≤ (bestCnt * 100) / total ∧
    (bestCnt ≤ total → (bestCnt * 100) / total ≤ 100) := by
  unfold markovPredictorAdmissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  refine ⟨hAdm.1.1, hAdm.1.2, hAdm.2, ?_⟩
  intro hLe
  exact Nat.div_le_of_le_mul (by
    calc bestCnt * 100 ≤ total * 100 := Nat.mul_le_mul_right 100 hLe)

/-- Phase 46: Bounded exponential-halving Markov transition row matching `record-tx!`. -/
def halveRow (xs : List Nat) : List Nat := xs.map (fun c => c / 2)

private theorem halveRow_sum_le_half (xs : List Nat) :
    (halveRow xs).sum * 2 ≤ xs.sum := by
  induction xs with
  | nil => simp [halveRow]
  | cons x rest ih =>
    simp only [halveRow, List.map_cons, List.sum_cons] at *
    omega

/-- Theorem 7 (Non-Stationary Markov Row Halving Bounds & Dominance Order Preservation):
    1. Halving reduces total row count to `≤ sum / 2`, bounding memory and enabling O(log cap)
       adaptation to day/night non-stationary regime drift.
    2. Pairwise dominance order is strictly preserved (`c1 ≤ c2 → c1 / 2 ≤ c2 / 2`). -/
theorem markov_row_halving_bounded_and_preserves_order
    (xs : List Nat) (c1 c2 : Nat) :
    (halveRow xs).sum ≤ xs.sum / 2 ∧
    (c1 ≤ c2 → c1 / 2 ≤ c2 / 2) := by
  have h2 := halveRow_sum_le_half xs
  refine ⟨by omega, fun hLe => Nat.div_le_div_right hLe⟩

/-- Phase 46: Closed-loop hit/miss adaptive pre-staging alpha update matching
    `update-adaptive-prestage-alpha`. -/
def updateAdaptivePrestageAlpha (curAlpha maxAlpha : Nat) (hit : Bool) : Nat :=
  let cap := Nat.min 100 maxAlpha
  let cur := Nat.min cap curAlpha
  if cap = 0 then 0
  else if hit then
    Nat.min cap (cur + Nat.max 1 (cap / 4))
  else
    cur / 2

/-- Theorem 8 (Adaptive Pre-Stage Alpha Bounds, Hit Recovery & Miss Damping):
    1. Output is ALWAYS bounded in `[0, min(100, maxAlpha)]`.
    2. On a prediction hit (`hit = true`), alpha never decreases (`min cap cur ≤ out`).
    3. On a prediction miss (`hit = false`), alpha halves (`out ≤ (min cap cur) / 2`). -/
theorem adaptive_prestage_alpha_bounded_and_monotone (curAlpha maxAlpha : Nat) (hit : Bool) :
    let cap := Nat.min 100 maxAlpha
    let out := updateAdaptivePrestageAlpha curAlpha maxAlpha hit
    out ≤ cap ∧
    out ≤ 100 ∧
    (hit = true → Nat.min cap curAlpha ≤ out) ∧
    (hit = false → out ≤ Nat.min cap curAlpha / 2) := by
  unfold updateAdaptivePrestageAlpha
  dsimp only
  have hCap100 : Nat.min 100 maxAlpha ≤ 100 := Nat.min_le_left 100 maxAlpha
  by_cases hZ : Nat.min 100 maxAlpha = 0
  · simp only [hZ, ↓reduceIte]
    have hMin0 : Nat.min 0 curAlpha = 0 := by
      unfold Nat.min; dsimp only [Min.min]; simp
    refine ⟨by omega, by omega, fun _ => by omega, fun _ => by omega⟩
  · simp only [hZ, ↓reduceIte]
    cases hit
    · simp only [Bool.false_eq_true, ↓reduceIte]
      have hLeCap : Nat.min (Nat.min 100 maxAlpha) curAlpha ≤ Nat.min 100 maxAlpha :=
        Nat.min_le_left _ _
      exact ⟨by omega, by omega, fun h => False.elim h, fun _ => Nat.le_refl _⟩
    · simp only [↓reduceIte]
      have hOutLeCap : Nat.min (Nat.min 100 maxAlpha)
          (Nat.min (Nat.min 100 maxAlpha) curAlpha + Nat.max 1 (Nat.min 100 maxAlpha / 4))
          ≤ Nat.min 100 maxAlpha := Nat.min_le_left _ _
      have hCurLeCap : Nat.min (Nat.min 100 maxAlpha) curAlpha ≤ Nat.min 100 maxAlpha :=
        Nat.min_le_left _ _
      have hCurLeSum : Nat.min (Nat.min 100 maxAlpha) curAlpha ≤
          Nat.min (Nat.min 100 maxAlpha) curAlpha + Nat.max 1 (Nat.min 100 maxAlpha / 4) :=
        Nat.le_add_right _ _
      exact ⟨hOutLeCap, by omega,
             fun _ => Nat.le_min.mpr ⟨hCurLeCap, hCurLeSum⟩,
             fun h => by cases h⟩

/-- Iterated consecutive-miss damping of `updateAdaptivePrestageAlpha`. -/
def dampMisses (curAlpha maxAlpha : Nat) : Nat → Nat
  | 0 => Nat.min (Nat.min 100 maxAlpha) curAlpha
  | k + 1 => updateAdaptivePrestageAlpha (dampMisses curAlpha maxAlpha k) maxAlpha false

/-- Theorem 9 (Finite-Step Zero-Overhead Shutdown Under Consecutive Random Misses):
    For ANY `curAlpha` and `maxAlpha` (since `cap ≤ 100 < 2^7 = 128`), 7 consecutive
    prediction misses strictly drive `effective_prestage_alpha` to `0`, guaranteeing
    zero steady-state overhead on unpredictable random workloads. -/
theorem adaptive_prestage_alpha_damps_to_zero_on_misses (curAlpha maxAlpha : Nat) :
    dampMisses curAlpha maxAlpha 7 = 0 := by
  have hStep : ∀ x, updateAdaptivePrestageAlpha x maxAlpha false ≤ x / 2 := by
    intro x
    unfold updateAdaptivePrestageAlpha
    dsimp only
    by_cases hZ : Nat.min 100 maxAlpha = 0
    · simp only [hZ, ↓reduceIte]; omega
    · simp only [hZ, ↓reduceIte, Bool.false_eq_true]
      have hLe : Nat.min (Nat.min 100 maxAlpha) x ≤ x := Nat.min_le_right _ _
      exact Nat.div_le_div_right hLe
  have h0 : dampMisses curAlpha maxAlpha 0 ≤ 100 := by
    unfold dampMisses
    exact Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left 100 maxAlpha)
  have h1 := hStep (dampMisses curAlpha maxAlpha 0)
  have h2 := hStep (dampMisses curAlpha maxAlpha 1)
  have h3 := hStep (dampMisses curAlpha maxAlpha 2)
  have h4 := hStep (dampMisses curAlpha maxAlpha 3)
  have h5 := hStep (dampMisses curAlpha maxAlpha 4)
  have h6 := hStep (dampMisses curAlpha maxAlpha 5)
  have h7 := hStep (dampMisses curAlpha maxAlpha 6)
  change dampMisses curAlpha maxAlpha 1 ≤ _ at h1
  change dampMisses curAlpha maxAlpha 2 ≤ _ at h2
  change dampMisses curAlpha maxAlpha 3 ≤ _ at h3
  change dampMisses curAlpha maxAlpha 4 ≤ _ at h4
  change dampMisses curAlpha maxAlpha 5 ≤ _ at h5
  change dampMisses curAlpha maxAlpha 6 ≤ _ at h6
  change dampMisses curAlpha maxAlpha 7 ≤ _ at h7
  omega

/-- Phase 47: Shadow prediction probe decision matching `.propose` when `curAlpha = 0`.
    Returns `(actuate, armShadow)`:
    - `actuate`: emits a proactive pre-stage mutation (requires `curAlpha > 0` and `maxAlpha > 0`).
    - `armShadow`: records shadow prediction without mutating lane weights (`curAlpha = 0`, `maxAlpha > 0`). -/
def shadowProbeDecision (curAlpha maxAlpha : Nat) (hasPred : Bool) : Bool × Bool :=
  if !hasPred || maxAlpha = 0 then (false, false)
  else if curAlpha > 0 then (true, false)
  else (false, true)

/-- Theorem 10 (Zero-Actuation Shadow Probe & Single-Hit Re-Awakening):
    When `curAlpha = 0`, `maxAlpha > 0`, and a high-confidence transition exists:
    1. Shadow mode emits ZERO hardware mutations (`actuate = false`) while arming the shadow probe (`armShadow = true`).
    2. A single shadow prediction hit strictly re-awakens `0 < out ≤ min(100, maxAlpha)`,
       breaking the `alpha = 0` absorbing deadlock trap! -/
theorem shadow_probe_zero_actuation_and_single_hit_recovery
    (maxAlpha : Nat) (hMax : maxAlpha > 0) :
    shadowProbeDecision 0 maxAlpha true = (false, true) ∧
    0 < updateAdaptivePrestageAlpha 0 maxAlpha true ∧
    updateAdaptivePrestageAlpha 0 maxAlpha true ≤ Nat.min 100 maxAlpha := by
  have hCapPos : Nat.min 100 maxAlpha > 0 := by
    unfold Nat.min; dsimp only [Min.min]; split <;> omega
  have hCapNe : Nat.min 100 maxAlpha ≠ 0 := by omega
  have hDec : shadowProbeDecision 0 maxAlpha true = (false, true) := by
    unfold shadowProbeDecision
    have hNe : maxAlpha ≠ 0 := by omega
    simp [hNe]
  have hOut : updateAdaptivePrestageAlpha 0 maxAlpha true =
      Nat.min (Nat.min 100 maxAlpha) (0 + Nat.max 1 (Nat.min 100 maxAlpha / 4)) := by
    unfold updateAdaptivePrestageAlpha
    dsimp only
    have hMin0 : Nat.min (Nat.min 100 maxAlpha) 0 = 0 := by
      unfold Nat.min; dsimp only [Min.min]; simp
    simp only [hCapNe, ↓reduceIte, hMin0]
  have hStepPos : 0 < 0 + Nat.max 1 (Nat.min 100 maxAlpha / 4) := by
    have h1 : 1 ≤ Nat.max 1 (Nat.min 100 maxAlpha / 4) := Nat.le_max_left _ _
    omega
  have hPos : 0 < updateAdaptivePrestageAlpha 0 maxAlpha true := by
    rw [hOut]
    exact Nat.lt_min.mpr ⟨hCapPos, hStepPos⟩
  have hLe : updateAdaptivePrestageAlpha 0 maxAlpha true ≤ Nat.min 100 maxAlpha := by
    rw [hOut]
    exact Nat.min_le_left _ _
  exact ⟨hDec, hPos, hLe⟩

/-- Phase 47: Anti-Sybil bounded federated Markov transition hint seeding matching
    `.seed-federated-transition!` (rejects empty/self-loop edges, clamps weight to `[1, 2]`). -/
def federatedTransitionSeedWeight (fromId toId rawWeight : Nat) : Nat :=
  if fromId = 0 ∨ toId = 0 ∨ fromId = toId then 0
  else Nat.max 1 (Nat.min 2 rawWeight)

/-- Theorem 11 (Federated Transition Hint Anti-Sybil Bound & No Self-Loop):
    1. Any empty (`0`) or self-loop (`fromId = toId`) hint contributes `0` weight.
    2. Any valid distinct edge contributes strictly bounded weight in `[1, 2]`.
    3. Globally bounded by `≤ 2` per proposal regardless of peer-claimed weight. -/
theorem federated_transition_seed_bounded_and_no_self_loop
    (fromId toId rawWeight : Nat) :
    ((fromId = 0 ∨ toId = 0 ∨ fromId = toId) →
      federatedTransitionSeedWeight fromId toId rawWeight = 0) ∧
    ((fromId ≠ 0 ∧ toId ≠ 0 ∧ fromId ≠ toId) →
      1 ≤ federatedTransitionSeedWeight fromId toId rawWeight ∧
      federatedTransitionSeedWeight fromId toId rawWeight ≤ 2) ∧
    federatedTransitionSeedWeight fromId toId rawWeight ≤ 2 := by
  unfold federatedTransitionSeedWeight
  have hLo : 1 ≤ Nat.max 1 (Nat.min 2 rawWeight) := Nat.le_max_left _ _
  have hHi : Nat.max 1 (Nat.min 2 rawWeight) ≤ 2 := by
    have hM : Nat.min 2 rawWeight ≤ 2 := Nat.min_le_left _ _
    unfold Nat.max; dsimp only [Max.max]; split <;> omega
  by_cases hBad : fromId = 0 ∨ toId = 0 ∨ fromId = toId
  · simp only [hBad, ↓reduceIte]
    refine ⟨fun _ => trivial, fun hGood => ?_, by omega⟩
    rcases hBad with rfl | rfl | hEq
    · exact False.elim (hGood.1 rfl)
    · exact False.elim (hGood.2.1 rfl)
    · exact False.elim (hGood.2.2 hEq)
  · simp only [hBad, ↓reduceIte]
    exact ⟨fun h => False.elim h, fun _ => ⟨hLo, hHi⟩, hHi⟩

/-- Theorem 12 (End-to-End Bidirectional Liveness: Random-Phase Shutdown & Periodic Re-Awakening):
    Combines Theorem 9 (7-miss zero-overhead shutdown) and Theorem 10 (shadow probe zero-actuation
    + 1-hit recovery): for ANY starting `curAlpha` and ANY `maxAlpha > 0`, random regimes damp to
    exact `0` actuation overhead within 7 misses AND re-awaken strictly positive on the very first
    shadow-verified periodic transition. -/
theorem shadow_damping_and_recovery_bi_liveness
    (curAlpha maxAlpha : Nat) (hMax : maxAlpha > 0) :
    let damped := dampMisses curAlpha maxAlpha 7
    damped = 0 ∧
    (shadowProbeDecision damped maxAlpha true).1 = false ∧
    0 < updateAdaptivePrestageAlpha damped maxAlpha true ∧
    updateAdaptivePrestageAlpha damped maxAlpha true ≤ Nat.min 100 maxAlpha := by
  have hDamp : dampMisses curAlpha maxAlpha 7 = 0 :=
    adaptive_prestage_alpha_damps_to_zero_on_misses curAlpha maxAlpha
  have hRec := shadow_probe_zero_actuation_and_single_hit_recovery maxAlpha hMax
  dsimp only
  rw [hDamp]
  exact ⟨rfl, by rw [hRec.1], hRec.2.1, hRec.2.2⟩

/-- Phase 48: Single-epoch per-peer federated transition seed update under cumulative
    quota `peerCap`, matching `markov-seed-federated!` in `regime-markov-predictor.ss`. -/
def seedPeerTransitionStep (used peerCap rawWeight : Nat) : Nat :=
  if used ≥ peerCap then used
  else used + Nat.min (peerCap - used) (Nat.max 1 (Nat.min 2 rawWeight))

/-- Repeated federated transition seeding attempts by a single peer across `epochs` epochs. -/
def seedPeerTransitionEpochs (used peerCap rawWeight : Nat) : Nat → Nat
  | 0 => used
  | n + 1 => seedPeerTransitionEpochs (seedPeerTransitionStep used peerCap rawWeight) peerCap rawWeight n

private theorem seedPeerTransitionStep_le (used peerCap rawWeight : Nat) (hUsed : used ≤ peerCap) :
    seedPeerTransitionStep used peerCap rawWeight ≤ peerCap := by
  unfold seedPeerTransitionStep
  split
  · exact hUsed
  · have hM : Nat.min (peerCap - used) (Nat.max 1 (Nat.min 2 rawWeight)) ≤ peerCap - used :=
      Nat.min_le_left _ _
    omega

/-- Theorem 13 (Cross-Epoch Single-Peer Transition Sybil Flooding Impossibility):
    For ANY number of epochs `epochs` and ANY peer-claimed weight `rawWeight`, a single
    peer starting at `0` NEVER exceeds `peerCap`. Consequently, whenever `peerCap < minObs`
    (default `2 < 3`), 1 Byzantine peer can NEVER unilaterally trigger cold-node prediction! -/
theorem per_peer_transition_quota_blocks_single_sybil_flooding
    (peerCap rawWeight epochs minObs : Nat) (hStrict : peerCap < minObs) :
    let cum := seedPeerTransitionEpochs 0 peerCap rawWeight epochs
    cum ≤ peerCap ∧ cum < minObs := by
  have hGen : ∀ (k u : Nat), u ≤ peerCap →
      seedPeerTransitionEpochs u peerCap rawWeight k ≤ peerCap := by
    intro k
    induction k with
    | zero => intro u hu; exact hu
    | succ n ih =>
      intro u hu
      exact ih _ (seedPeerTransitionStep_le u peerCap rawWeight hu)
  have hLe : seedPeerTransitionEpochs 0 peerCap rawWeight epochs ≤ peerCap :=
    hGen epochs 0 (Nat.zero_le peerCap)
  exact ⟨hLe, Nat.lt_of_le_of_lt hLe hStrict⟩

/-- Theorem 14 (Multi-Peer & Local-Assisted Liveness under Per-Peer Sybil Quota):
    For ANY `peerCap ≥ 2` and ANY peer-claimed weights `rawA`, `rawB`:
    1. Two distinct honest peers over 2 epochs each contribute `≥ 2`, achieving combined
       count `≥ 3 = minObs` for zero-shot cold-node activation.
    2. Even 1 honest peer over 2 epochs (`≥ 2`) plus 1 real local transition (`+1`)
       immediately reaches `≥ 3 = minObs`. -/
theorem two_honest_peers_overcome_per_peer_cap
    (peerCap rawA rawB : Nat) (hCap : peerCap ≥ 2) :
    let pA := seedPeerTransitionEpochs 0 peerCap rawA 2
    let pB := seedPeerTransitionEpochs 0 peerCap rawB 2
    pA ≥ 2 ∧ pB ≥ 2 ∧ pA + pB ≥ 3 ∧ pA + 1 ≥ 3 := by
  have hTwo : ∀ r, seedPeerTransitionEpochs 0 peerCap r 2 ≥ 2 := by
    intro r
    have hwLo : 1 ≤ Nat.max 1 (Nat.min 2 r) := Nat.le_max_left _ _
    have hwHi : Nat.max 1 (Nat.min 2 r) ≤ 2 := by
      have hm : Nat.min 2 r ≤ 2 := Nat.min_le_left _ _
      unfold Nat.max; dsimp only [Max.max]; split <;> omega
    have hStep1 : seedPeerTransitionStep 0 peerCap r = Nat.max 1 (Nat.min 2 r) := by
      unfold seedPeerTransitionStep
      have h0Not : ¬ (0 ≥ peerCap) := by omega
      simp only [h0Not, ↓reduceIte, Nat.sub_zero, Nat.zero_add]
      exact Nat.min_eq_right (by omega)
    have hStep2 : seedPeerTransitionStep (Nat.max 1 (Nat.min 2 r)) peerCap r ≥ 2 := by
      unfold seedPeerTransitionStep
      by_cases hGe : Nat.max 1 (Nat.min 2 r) ≥ peerCap
      · simp only [hGe, ↓reduceIte]; omega
      · simp only [hGe, ↓reduceIte]
        have hMinGe : 1 ≤ Nat.min (peerCap - Nat.max 1 (Nat.min 2 r)) (Nat.max 1 (Nat.min 2 r)) :=
          Nat.le_min.mpr ⟨by omega, hwLo⟩
        omega
    change seedPeerTransitionStep (seedPeerTransitionStep 0 peerCap r) peerCap r ≥ 2
    rw [hStep1]
    exact hStep2
  have hA := hTwo rawA
  have hB := hTwo rawB
  exact ⟨hA, hB, by omega, by omega⟩

/-- Phase 48: Hierarchical 2nd-order -> 1st-order Markov backoff decision matching
    `markov-predict-backoff`: returns `2` if 2nd-order `(prev, cur)` passes gate,
    `1` if falling back to 1st-order `cur`, or `0` if neither passes. -/
def markovBackoffActiveOrder
    (hasPrev : Bool) (best2 tot2 best1 tot1 minObs minConf : Nat) : Nat :=
  if hasPrev && markovPredictorAdmissible best2 tot2 minObs minConf then 2
  else if markovPredictorAdmissible best1 tot1 minObs minConf then 1
  else 0

/-- Theorem 15 (2nd-Order -> 1st-Order Backoff Soundness & Branching Disambiguation):
    1. Whenever backoff emits a prediction (`order = 2` or `1`), the active order strictly
       satisfies both `tot ≥ minObs` and `(best * 100) / tot ≥ minConf`.
    2. On balanced branching cycles (`A->B->C` & `D->B->E`, where 1st-order `B` is 50/50 blind:
       `best1 = k, tot1 = 2*k` with `minConf = 75`), 1st-order emits `false` while 2nd-order
       (`best2 = k, tot2 = k` for any `k ≥ 3`) strictly disambiguates at order `2`! -/
theorem order2_markov_backoff_sound_and_resolves_branching
    (hasPrev : Bool) (best2 tot2 best1 tot1 minObs minConf : Nat) :
    (markovBackoffActiveOrder hasPrev best2 tot2 best1 tot1 minObs minConf = 2 →
      minObs ≤ tot2 ∧ minConf ≤ (best2 * 100) / tot2) ∧
    (markovBackoffActiveOrder hasPrev best2 tot2 best1 tot1 minObs minConf = 1 →
      minObs ≤ tot1 ∧ minConf ≤ (best1 * 100) / tot1) ∧
    (∀ k : Nat, k ≥ 3 →
      markovPredictorAdmissible k (2 * k) 3 75 = false ∧
      markovBackoffActiveOrder true k k k (2 * k) 3 75 = 2) := by
  refine ⟨?_, ?_, ?_⟩
  · intro h2
    unfold markovBackoffActiveOrder at h2
    split at h2
    · rename_i hCond
      simp only [Bool.and_eq_true] at hCond
      have hOk := markov_predictor_gate_bounds_confidence_and_samples best2 tot2 minObs minConf hCond.2
      exact ⟨hOk.2.1, hOk.2.2.1⟩
    · split at h2 <;> omega
  · intro h1
    unfold markovBackoffActiveOrder at h1
    split at h1
    · omega
    · split at h1
      · rename_i hCond
        have hOk := markov_predictor_gate_bounds_confidence_and_samples best1 tot1 minObs minConf hCond
        exact ⟨hOk.2.1, hOk.2.2.1⟩
      · omega
  · intro k hk
    have hDiv1 : (k * 100) / (2 * k) = 50 := by
      have hEq : k * 100 = (2 * k) * 50 := by omega
      rw [hEq, Nat.mul_div_cancel_left 50 (by omega : 0 < 2 * k)]
    have h1False : markovPredictorAdmissible k (2 * k) 3 75 = false := by
      unfold markovPredictorAdmissible
      rw [hDiv1]
      simp
    have hDiv2 : (k * 100) / k = 100 := by
      rw [Nat.mul_div_cancel_left 100 (by omega : 0 < k)]
    have h2True : markovPredictorAdmissible k k 3 75 = true := by
      unfold markovPredictorAdmissible
      rw [hDiv2]
      have hPos : 0 < k := by omega
      simp [hPos, hk]
    refine ⟨h1False, ?_⟩
    unfold markovBackoffActiveOrder
    simp [h2True]

end Kontinuum.Adr0074.RegimeMemoryAgingAndAntiFlap
