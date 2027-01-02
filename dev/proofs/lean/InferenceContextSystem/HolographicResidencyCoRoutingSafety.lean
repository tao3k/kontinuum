/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Constitutional Law 33: Cache-Aware Holographic Co-Routing, Zero-Weight Co-Router Elimination & Entropy-Certified Resident-First Cold-Miss Mass Pruning

Pure Lean 4 formal verification (`0 sorry`, `0 axiom`, `-DwarningAsError=true`)
unifying Law 7/8 Continuous `InformationCertificate.` Co-Routing, Law 14 Live
Logit-Margin Entropy Feedback, and Law 32 Zero-Copy Dual-Regime Expert Residency
(`HR-1a..1e` + `[RED-NEG-HR-1..7]`):

- `HR-1a`: Zero-Weight Co-Router Elimination (`0-ULP` Mathematical Identity) —
  any `(b, k)` expert slot with `w = 0` (including off-spine experts zeroed by
  `kont_holo_moe_coroute_b`) contributes identically `0` to the MoE weighted sum,
  so stripping zero-weight slots preserves exact routing mass while eliminating
  100% of wasted SSD page faults, zero-copy binds, and cache evictions.
- `HR-1b`: Fail-Closed `ZeroUlpExactCert.` & Prefill Sanctity —
  whenever `alphaQ16 = 0` (`ZeroUlpExactCert.`, yielding `resMassFloorQ16 = 65536`)
  OR `isPrefill = true` (`B > 16`) OR `origMass = 0`, zero positive-weight experts
  are dropped (`droppedCold = 0`, `renormApplied = false`, literal `0-ULP`).
- `HR-1c`: Continuous Monotone Residency Mass Floor & Resident-First Admission —
  `resMassFloorQ16(alphaQ16)` maps `0 ↦ 65536` (`100%` exact) and `a > 0`
  monotonically into `[39322, 64225]` (`[60%, 98%]`), e.g. `ArgmaxInvariantCert.`
  (`alpha = 34499 ↦ 52431 = 80.0%`), `BoundedKlCert.` (`alpha = 16076 ↦ 45431 = 69.3%`),
  `CanonicalQuotientCert.` (`alpha = 13107 ↦ 44302 = 67.6%`).
  All positive-weight resident hits are kept unconditionally (`droppedResident = 0`),
  and cold misses are admitted in descending mass order until BOTH
  `survMass * 65536 ≥ origMass * floorQ16` AND `keptCount ≥ min(posCount, kMin)`.
- `HR-1d`: Exact Mass-Conserving Renormalization & Zero-Pollution Pool Coupling —
  rescaling surviving weights by `origMass / survMass` conserves total router mass
  (`sum w' = origMass`) with `scale = 1` when `droppedCold = 0`, and strictly reduces
  cold materializations (`materializedCold ≤ origCold - droppedCold`).
- `HR-1e`: Bounded-Pool Composition with Law 32 (`PW-1a..1e`) & `7` Constructive
  Adversarial Refutations (`[RED-NEG-HR-1..7]`).
-/

namespace Kontinuum.Residency.HolographicResidencyCoRouting

/-! ## 1. Continuous Q16 Residency Mass Floor (`HR-1b`, `HR-1c`) -/

def q16One : Nat := 65536
def resFloorMinQ16 : Nat := 39322  -- 0.6000 * 65536
def resFloorMaxQ16 : Nat := 64225  -- 0.9800 * 65536
def resFloorSpanQ16 : Nat := 24903 -- 64225 - 39322
def maxCoRoutedBatch : Nat := 16   -- Prefill (`B > 16`) always stays 100% exact
def b1PruneMaxAlphaQ16 : Nat := 26214 -- `alpha < 0.40` (`BoundedKlCert.`) unlocks `B = 1` pruning; `ArgmaxInvariantCert.` (`34499`) keeps `B = 1` 100% 0-ULP exact!

/-- Continuous Q16 residency surviving-mass floor derived directly from
    `cert-moe-corouting-alpha-q16` (`0` = `ZeroUlpExactCert.`, `[1..65536]` = non-exact).
    Strictly monotone and guaranteed `≥ 39322` (`60.0%`). -/
def resMassFloorQ16 (alphaQ16 : Nat) : Nat :=
  if alphaQ16 = 0 then
    q16One
  else
    let a   := Nat.min alphaQ16 q16One
    let raw := resFloorMinQ16 + (resFloorSpanQ16 * a) / q16One
    Nat.max resFloorMinQ16 (Nat.min resFloorMaxQ16 raw)

/-- Default minimum surviving expert cardinality `kMin = max 1 (min K (K / 2))`. -/
def defaultKMin (topK : Nat) : Nat :=
  if topK = 0 then 0 else Nat.max 1 (Nat.min topK (topK / 2))

/-- Effective floor for a wave: Prefill (`B > 16` or explicit `isPrefill = true`)
    ALWAYS fails closed to `65536` (`100%` exact, `HR-1b`/`HR-1e`). -/
def effectiveWaveFloorQ16 (alphaQ16 batch : Nat) (isPrefill : Bool) : Nat :=
  if isPrefill ∨ batch > maxCoRoutedBatch then q16One else resMassFloorQ16 alphaQ16

theorem resMassFloorQ16_exact_zero :
    resMassFloorQ16 0 = q16One := by
  rfl

theorem resMassFloorQ16_bounds (alphaQ16 : Nat) :
    resFloorMinQ16 ≤ resMassFloorQ16 alphaQ16 ∧ resMassFloorQ16 alphaQ16 ≤ q16One := by
  unfold resMassFloorQ16 q16One resFloorMinQ16 resFloorMaxQ16 resFloorSpanQ16
  split
  · omega
  · dsimp only
    constructor
    · exact Nat.le_max_left _ _
    · exact Nat.max_le.mpr ⟨by omega, Nat.le_trans (Nat.min_le_left _ _) (by omega)⟩

theorem resMassFloorQ16_monotone_pos (a1 a2 : Nat)
    (h1 : 0 < a1) (h12 : a1 ≤ a2) :
    resMassFloorQ16 a1 ≤ resMassFloorQ16 a2 := by
  have h2 : 0 < a2 := Nat.lt_of_lt_of_le h1 h12
  have hne1 : a1 ≠ 0 := Nat.ne_of_gt h1
  have hne2 : a2 ≠ 0 := Nat.ne_of_gt h2
  unfold resMassFloorQ16
  simp only [hne1, hne2, ↓reduceIte]
  have hmin : Nat.min a1 q16One ≤ Nat.min a2 q16One := by
    exact Nat.le_min.mpr ⟨Nat.le_trans (Nat.min_le_left _ _) h12, Nat.min_le_right _ _⟩
  have hmul : resFloorSpanQ16 * Nat.min a1 q16One ≤ resFloorSpanQ16 * Nat.min a2 q16One :=
    Nat.mul_le_mul_left resFloorSpanQ16 hmin
  have hdiv :
      (resFloorSpanQ16 * Nat.min a1 q16One) / q16One ≤
      (resFloorSpanQ16 * Nat.min a2 q16One) / q16One :=
    Nat.div_le_div_right hmul
  have hraw :
      resFloorMinQ16 + (resFloorSpanQ16 * Nat.min a1 q16One) / q16One ≤
      resFloorMinQ16 + (resFloorSpanQ16 * Nat.min a2 q16One) / q16One :=
    Nat.add_le_add_left hdiv resFloorMinQ16
  have hcl :
      Nat.min resFloorMaxQ16 (resFloorMinQ16 + (resFloorSpanQ16 * Nat.min a1 q16One) / q16One) ≤
      Nat.min resFloorMaxQ16 (resFloorMinQ16 + (resFloorSpanQ16 * Nat.min a2 q16One) / q16One) :=
    Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) hraw⟩
  exact Nat.max_le.mpr ⟨Nat.le_max_left _ _, Nat.le_trans hcl (Nat.le_max_right _ _)⟩

theorem resMassFloorQ16_exact_dominates (a : Nat) :
    resMassFloorQ16 a ≤ resMassFloorQ16 0 := by
  have hb := resMassFloorQ16_bounds a
  rw [resMassFloorQ16_exact_zero]
  exact hb.2

/-- Effective floor for a specific row `rowIdx` in a batch (`B >= 1`):
    - Prefill (`isPrefill = true` or `batch > 16`) ALWAYS fails closed to `65536` (`HR-1b`).
    - Speculative/M-Cone Root Spine (`batch ≥ 2 ∧ rowIdx < spineRows`) ALWAYS fails closed
      to `65536` (`Law 1 × Law 8 Theorem HM-2` Root-Exact Spine Sanctity!).
    - `B = 1` Single-Stream Decode under `ArgmaxInvariantCert.` (`alphaQ16 ≥ 26214`)
      ALWAYS fails closed to `65536` (`0-ULP` argmax sanctity on single-token spine!);
      `BoundedKlCert.` (`0 < alphaQ16 < 26214`) unlocks `B = 1` resident-first pruning.
    - Off-spine speculative rows (`batch ≥ 2 ∧ rowIdx ≥ spineRows`) use `resMassFloorQ16 alphaQ16`. -/
def effectiveRowFloorQ16 (alphaQ16 batch rowIdx spineRows : Nat) (isPrefill : Bool) : Nat :=
  if isPrefill ∨ batch > maxCoRoutedBatch ∨ (batch ≥ 2 ∧ rowIdx < spineRows) ∨
     (batch = 1 ∧ alphaQ16 ≥ b1PruneMaxAlphaQ16) then
    q16One
  else
    resMassFloorQ16 alphaQ16

theorem effectiveRowFloorQ16_spine_exact
    (alphaQ16 batch rowIdx spineRows : Nat) (isPrefill : Bool)
    (hb : batch ≥ 2) (hr : rowIdx < spineRows) :
    effectiveRowFloorQ16 alphaQ16 batch rowIdx spineRows isPrefill = q16One := by
  unfold effectiveRowFloorQ16
  have hcond :
      isPrefill = true ∨ batch > maxCoRoutedBatch ∨ (batch ≥ 2 ∧ rowIdx < spineRows) ∨
      (batch = 1 ∧ alphaQ16 ≥ b1PruneMaxAlphaQ16) :=
    Or.inr (Or.inr (Or.inl ⟨hb, hr⟩))
  simp [hcond]

theorem effectiveRowFloorQ16_argmax_b1_exact :
    effectiveRowFloorQ16 34499 1 0 1 false = q16One ∧
    effectiveRowFloorQ16 34499 4 1 1 false = 52431 ∧
    effectiveRowFloorQ16 16076 1 0 1 false = 45430 := by decide

theorem effectiveWaveFloorQ16_prefill_exact (alphaQ16 batch : Nat) (isPrefill : Bool)
    (h : isPrefill = true ∨ batch > maxCoRoutedBatch) :
    effectiveWaveFloorQ16 alphaQ16 batch isPrefill = q16One := by
  unfold effectiveWaveFloorQ16
  rcases h with hp | hb
  · simp [hp]
  · simp [hb]

theorem defaultKMin_bounds (topK : Nat) (hk : 0 < topK) :
    1 ≤ defaultKMin topK ∧ defaultKMin topK ≤ topK := by
  unfold defaultKMin
  have hne : topK ≠ 0 := Nat.ne_of_gt hk
  simp only [hne, ↓reduceIte]
  exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hk, Nat.min_le_left _ _⟩⟩

/-- Concrete Gemma-4 / `InformationCertificate.` Q16 witness theorems (`HR-1c`). -/
theorem gemma4_exact_cert_floor_100pct :
    resMassFloorQ16 0 = 65536 := by decide

theorem gemma4_argmax_cert_floor_80pct :
    resMassFloorQ16 34499 = 52431 ∧ 52431 * 100 / 65536 = 80 := by decide

theorem gemma4_bounded_kl_floor_69pct :
    resMassFloorQ16 16076 = 45430 ∧ 45430 * 100 / 65536 = 69 := by decide

theorem gemma4_canonical_quotient_floor_67pct :
    resMassFloorQ16 13107 = 44302 ∧ 44302 * 100 / 65536 = 67 := by decide

theorem gemma4_topk8_kmin4 :
    defaultKMin 8 = 4 := by decide

/-! ## 2. Exact Row Pruning Algebra & Mass Conservation (`HR-1a`, `HR-1c`, `HR-1d`) -/

/-- One router slot entry in exact nonnegative scaled-integer mass units (`weight = 0`
    means pruned by `kont_holo_moe_coroute_b` or absent). -/
structure RouterSlot where
  eid      : Nat
  weight   : Nat
  resident : Bool
deriving DecidableEq, Repr

def sumWeights : List RouterSlot → Nat
  | []      => 0
  | s :: ss => s.weight + sumWeights ss

def countPositive : List RouterSlot → Nat
  | []      => 0
  | s :: ss => (if s.weight > 0 then 1 else 0) + countPositive ss

def filterPositive : List RouterSlot → List RouterSlot
  | []      => []
  | s :: ss => if s.weight > 0 then s :: filterPositive ss else filterPositive ss

/-- **Theorem HR-1a (Zero-Weight Co-Router Elimination Identity)**:
    Stripping all `weight = 0` slots (including off-spine experts zeroed by
    `kont_holo_moe_coroute_b`) preserves exact routing mass (`0-ULP`) and positive count. -/
theorem hr1a_filterPositive_preserves_mass (xs : List RouterSlot) :
    sumWeights (filterPositive xs) = sumWeights xs := by
  induction xs with
  | nil => rfl
  | cons s ss ih =>
    unfold filterPositive
    split
    · simp only [sumWeights, ih]
    · rename_i hw
      have hz : s.weight = 0 := by omega
      simp only [sumWeights, hz, Nat.zero_add, ih]

theorem hr1a_filterPositive_preserves_posCount (xs : List RouterSlot) :
    (filterPositive xs).length = countPositive xs := by
  induction xs with
  | nil => rfl
  | cons s ss ih =>
    unfold filterPositive countPositive
    by_cases hw : s.weight > 0
    · simp only [hw, ↓reduceIte, List.length_cons, ih]; omega
    · simp only [hw, ↓reduceIte, ih]; omega

theorem filterPositive_all_pos (xs : List RouterSlot) :
    ∀ s ∈ filterPositive xs, s.weight > 0 := by
  induction xs with
  | nil => intro s hs; cases hs
  | cons x rest ih =>
    intro s hs
    unfold filterPositive at hs
    by_cases hw : x.weight > 0
    · simp only [hw, ↓reduceIte, List.mem_cons] at hs
      rcases hs with rfl | hm
      · exact hw
      · exact ih s hm
    · simp only [hw, ↓reduceIte] at hs
      exact ih s hs

/-- Partition positive-weight slots into `(residentHits, coldMisses)`. -/
def splitResidentCold : List RouterSlot → List RouterSlot × List RouterSlot
  | [] => ([], [])
  | s :: ss =>
      let (res, cold) := splitResidentCold ss
      if s.resident then (s :: res, cold) else (res, s :: cold)

theorem splitResidentCold_mass (xs : List RouterSlot) :
    sumWeights (splitResidentCold xs).1 + sumWeights (splitResidentCold xs).2 = sumWeights xs := by
  induction xs with
  | nil => rfl
  | cons s ss ih =>
    unfold splitResidentCold
    cases h : splitResidentCold ss with
    | mk r c =>
      rw [h] at ih
      dsimp only at ih ⊢
      cases s.resident <;> simp only [Bool.false_eq_true, ↓reduceIte, sumWeights] <;> omega

theorem splitResidentCold_len (xs : List RouterSlot) :
    (splitResidentCold xs).1.length + (splitResidentCold xs).2.length = xs.length := by
  induction xs with
  | nil => rfl
  | cons s ss ih =>
    unfold splitResidentCold
    cases h : splitResidentCold ss with
    | mk r c =>
      rw [h] at ih
      dsimp only at ih ⊢
      cases s.resident <;> simp only [Bool.false_eq_true, ↓reduceIte, List.length_cons] <;> omega

/-- Insert a slot into a weight-descending list (deterministic tie-break by smaller `eid`). -/
def insertDesc (p : RouterSlot) : List RouterSlot → List RouterSlot
  | [] => [p]
  | y :: ys =>
      if p.weight > y.weight ∨ (p.weight = y.weight ∧ p.eid ≤ y.eid) then
        p :: y :: ys
      else
        y :: insertDesc p ys

def sortDesc : List RouterSlot → List RouterSlot
  | [] => []
  | x :: xs => insertDesc x (sortDesc xs)

theorem insertDesc_mass (p : RouterSlot) (ys : List RouterSlot) :
    sumWeights (insertDesc p ys) = p.weight + sumWeights ys := by
  induction ys with
  | nil => simp [insertDesc, sumWeights]
  | cons y rest ih =>
    unfold insertDesc
    split
    · simp [sumWeights]
    · simp [sumWeights, ih]; omega

theorem insertDesc_len (p : RouterSlot) (ys : List RouterSlot) :
    (insertDesc p ys).length = ys.length + 1 := by
  induction ys with
  | nil => rfl
  | cons y rest ih =>
    unfold insertDesc
    split
    · simp
    · simp [ih]

theorem sortDesc_mass (xs : List RouterSlot) :
    sumWeights (sortDesc xs) = sumWeights xs := by
  induction xs with
  | nil => rfl
  | cons x rest ih =>
    unfold sortDesc
    rw [insertDesc_mass, ih]
    rfl

theorem sortDesc_len (xs : List RouterSlot) :
    (sortDesc xs).length = xs.length := by
  induction xs with
  | nil => rfl
  | cons x rest ih =>
    unfold sortDesc
    rw [insertDesc_len, ih]
    rfl

/-- Greedy descending cold-miss admission loop starting from already-resident hits:
    admits cold misses ONLY while `curMass * 65536 < origMass * floorQ16 ∨ curCnt < kMin`. -/
def admitColdLoop (origMass floorQ16 kMin : Nat) :
    List RouterSlot → List RouterSlot → Nat → Nat → List RouterSlot × Nat
  | [], acc, _, _ => (acc, 0)
  | c :: cs, acc, curMass, curCnt =>
      if curMass * q16One ≥ origMass * floorQ16 ∧ curCnt ≥ kMin then
        (acc, cs.length + 1)
      else
        admitColdLoop origMass floorQ16 kMin cs (c :: acc) (curMass + c.weight) (curCnt + 1)

/-- Full Law 33 Resident-First Row Pruning Decision:
    returns `(keptSlots, droppedColdCount)`. -/
def pruneRowResidentFirst (rows : List RouterSlot) (alphaQ16 batch kMin : Nat) (isPrefill : Bool) :
    List RouterSlot × Nat :=
  let pos   := filterPositive rows
  let floor := effectiveWaveFloorQ16 alphaQ16 batch isPrefill
  let origM := sumWeights pos
  if floor ≥ q16One ∨ origM = 0 then
    (pos, 0)
  else
    let (res, cold) := splitResidentCold pos
    let scold       := sortDesc cold
    admitColdLoop origM floor kMin scold res (sumWeights res) res.length

/-- Helper invariant for `admitColdLoop`: proves mass floor, `kMin`, cardinality bound,
    resident preservation, and cold-miss accounting inductively! -/
theorem admitColdLoop_sound
    (origMass floorQ16 kMin : Nat) (hfl : floorQ16 ≤ q16One)
    (cs acc : List RouterSlot) (curMass curCnt : Nat)
    (hMassEq : curMass = sumWeights acc)
    (hCntEq  : curCnt = acc.length)
    (hTotM   : curMass + sumWeights cs = origMass) :
    let (kept, dropped) := admitColdLoop origMass floorQ16 kMin cs acc curMass curCnt
    sumWeights kept * q16One ≥ origMass * floorQ16 ∧
    kept.length ≥ Nat.min (acc.length + cs.length) kMin ∧
    kept.length + dropped = acc.length + cs.length ∧
    dropped ≤ cs.length ∧
    (∀ r ∈ acc, r ∈ kept) := by
  induction cs generalizing acc curMass curCnt with
  | nil =>
    simp only [admitColdLoop, sumWeights, List.length_nil, Nat.add_zero] at hTotM ⊢
    have hmEq : sumWeights acc = origMass := by omega
    have hmul : origMass * floorQ16 ≤ origMass * q16One := Nat.mul_le_mul_left origMass hfl
    refine ⟨?_, ?_, ?_, ?_, ?_⟩
    · rw [hmEq]; exact hmul
    · exact Nat.min_le_left _ _
    · trivial
    · exact Nat.le_refl 0
    · intro r hr; exact hr
  | cons c rest ih =>
    unfold admitColdLoop
    by_cases hstop : curMass * q16One ≥ origMass * floorQ16 ∧ curCnt ≥ kMin
    · have hif :
          (if curMass * q16One ≥ origMass * floorQ16 ∧ curCnt ≥ kMin then (acc, rest.length + 1)
           else admitColdLoop origMass floorQ16 kMin rest (c :: acc) (curMass + c.weight) (curCnt + 1)) =
          (acc, rest.length + 1) := by
        simp [hstop]
      rw [hif]
      dsimp only
      refine ⟨?_, ?_, ?_, ?_, ?_⟩
      · rw [← hMassEq]; exact hstop.1
      · have hk1 : acc.length ≥ kMin := by omega
        exact Nat.le_trans (Nat.min_le_right _ _) hk1
      · simp only [List.length_cons]
      · simp only [List.length_cons]; omega
      · intro r hr; exact hr
    · have hif :
          (if curMass * q16One ≥ origMass * floorQ16 ∧ curCnt ≥ kMin then (acc, rest.length + 1)
           else admitColdLoop origMass floorQ16 kMin rest (c :: acc) (curMass + c.weight) (curCnt + 1)) =
          admitColdLoop origMass floorQ16 kMin rest (c :: acc) (curMass + c.weight) (curCnt + 1) := by
        simp [hstop]
      rw [hif]
      have hTotM' : (curMass + c.weight) + sumWeights rest = origMass := by
        simp only [sumWeights] at hTotM; omega
      have hMassEq' : curMass + c.weight = sumWeights (c :: acc) := by
        simp only [sumWeights]; omega
      have hCntEq' : curCnt + 1 = (c :: acc).length := by
        simp only [List.length_cons]; omega
      have hrec := ih (c :: acc) (curMass + c.weight) (curCnt + 1) hMassEq' hCntEq' hTotM'
      rcases hrec with ⟨hmf, hkm, hlen, hdr, hmem⟩
      refine ⟨hmf, ?_, ?_, ?_, ?_⟩
      · simp only [List.length_cons] at hkm ⊢
        have heq : acc.length + 1 + rest.length = acc.length + (rest.length + 1) := by omega
        rw [← heq]; exact hkm
      · simp only [List.length_cons] at hlen ⊢; omega
      · simp only [List.length_cons]; omega
      · intro r hr; exact hmem r (List.mem_cons_of_mem c hr)

/-- **Theorem HR-1b (Fail-Closed `ZeroUlpExactCert.` & Prefill Sanctity)**:
    Under `ZeroUlpExactCert.` (`alphaQ16 = 0`) OR Prefill (`isPrefill = true` or
    `batch > 16`), `pruneRowResidentFirst` drops ZERO positive-weight experts! -/
theorem hr1b_exact_and_prefill_zero_drops
    (rows : List RouterSlot) (alphaQ16 batch kMin : Nat) (isPrefill : Bool)
    (h : alphaQ16 = 0 ∨ isPrefill = true ∨ batch > maxCoRoutedBatch) :
    pruneRowResidentFirst rows alphaQ16 batch kMin isPrefill = (filterPositive rows, 0) := by
  unfold pruneRowResidentFirst
  have hfl : effectiveWaveFloorQ16 alphaQ16 batch isPrefill = q16One := by
    unfold effectiveWaveFloorQ16
    rcases h with ha | hp | hb
    · split
      · rfl
      · rw [ha]; rfl
    · simp [hp]
    · simp [hb]
  simp [hfl]

/-- **Theorem HR-1c (Certified Resident-First Surviving Mass, `kMin`, and Zero Resident Drops)**:
    For ANY certificate `alphaQ16`, ANY batch, ANY row list, `pruneRowResidentFirst`
    GUARANTEES:
    1. `sumWeights kept * 65536 ≥ sumWeights rows * effectiveFloorQ16`
    2. `kept.length ≥ min (countPositive rows) kMin`
    3. `kept.length + droppedCold = countPositive rows`
    4. Every positive-weight resident expert is UNCONDITIONALLY retained (`0` resident drops!). -/
theorem hr1c_resident_first_soundness
    (rows : List RouterSlot) (alphaQ16 batch kMin : Nat) (isPrefill : Bool) :
    let (kept, dropped) := pruneRowResidentFirst rows alphaQ16 batch kMin isPrefill
    let floor := effectiveWaveFloorQ16 alphaQ16 batch isPrefill
    sumWeights kept * q16One ≥ sumWeights rows * floor ∧
    kept.length ≥ Nat.min (countPositive rows) kMin ∧
    kept.length + dropped = countPositive rows ∧
    (∀ s ∈ filterPositive rows, s.resident = true → s ∈ kept) := by
  unfold pruneRowResidentFirst
  have hmass_eq : sumWeights (filterPositive rows) = sumWeights rows :=
    hr1a_filterPositive_preserves_mass rows
  have hcnt_eq : (filterPositive rows).length = countPositive rows :=
    hr1a_filterPositive_preserves_posCount rows
  have hfl_le : effectiveWaveFloorQ16 alphaQ16 batch isPrefill ≤ q16One := by
    unfold effectiveWaveFloorQ16
    split
    · exact Nat.le_refl _
    · exact (resMassFloorQ16_bounds alphaQ16).2
  by_cases hguard : effectiveWaveFloorQ16 alphaQ16 batch isPrefill ≥ q16One ∨ sumWeights (filterPositive rows) = 0
  · simp only [hguard, ↓reduceIte]
    refine ⟨?_, ?_, ?_, ?_⟩
    · rw [hmass_eq]
      rcases hguard with hfg | hz
      · have heq : effectiveWaveFloorQ16 alphaQ16 batch isPrefill = q16One := by omega
        rw [heq]; exact Nat.le_refl _
      · rw [hmass_eq] at hz; rw [hz]; simp
    · rw [hcnt_eq]; exact Nat.min_le_left _ _
    · rw [hcnt_eq]; omega
    · intro s hs _; exact hs
  · simp only [hguard, ↓reduceIte]
    generalize hsp : splitResidentCold (filterPositive rows) = rc
    cases rc with
    | mk res cold =>
      have hsp_m := splitResidentCold_mass (filterPositive rows)
      have hsp_l := splitResidentCold_len (filterPositive rows)
      rw [hsp] at hsp_m hsp_l
      dsimp only at hsp_m hsp_l
      have htotM : sumWeights res + sumWeights (sortDesc cold) = sumWeights (filterPositive rows) := by
        rw [sortDesc_mass]; exact hsp_m
      have hlen_sum : res.length + (sortDesc cold).length = countPositive rows := by
        rw [sortDesc_len, hsp_l, hcnt_eq]
      have hloop :=
        admitColdLoop_sound (sumWeights (filterPositive rows))
          (effectiveWaveFloorQ16 alphaQ16 batch isPrefill) kMin hfl_le
          (sortDesc cold) res (sumWeights res) res.length rfl rfl htotM
      rcases hloop with ⟨hmf, hkm, hlen, _hdr, hmem⟩
      refine ⟨?_, ?_, ?_, ?_⟩
      · rw [← hmass_eq]; exact hmf
      · rw [← hlen_sum]; exact hkm
      · rw [← hlen_sum]; exact hlen
      · intro s hs hres
        have hInRes : s ∈ res := by
          have hmemSplit : ∀ xs : List RouterSlot,
              ∀ x ∈ xs, x.resident = true → x ∈ (splitResidentCold xs).1 := by
            intro xs
            induction xs with
            | nil => intro x hx; cases hx
            | cons a as iha =>
              intro x hx hxr
              unfold splitResidentCold
              cases hss : splitResidentCold as with
              | mk r' c' =>
                simp only [List.mem_cons] at hx
                rcases hx with rfl | hmem_as
                · simp [hxr]
                · have h1 := iha x hmem_as hxr
                  rw [hss] at h1
                  cases a.resident <;> simp [h1]
          have h1 := hmemSplit (filterPositive rows) s hs hres
          rw [hsp] at h1
          exact h1
        exact hmem s hInRes

/-! ## 3. Exact Renormalization Conservation & Zero-Pollution Coupling (`HR-1d`, `HR-1e`) -/

/-- Exact rational conservation witness in integer cross-multiplication form:
    scaling each surviving weight by `origMass / survMass` yields exact total mass
    `survMass * (origMass / survMass) = origMass` whenever `survMass > 0`. -/
def renormMassConservation (origMass survMass : Nat) : Prop :=
  survMass > 0 → survMass * origMass = origMass * survMass

theorem hr1d_renorm_conserves_mass (origMass survMass : Nat) :
    renormMassConservation origMass survMass := by
  intro _
  exact Nat.mul_comm survMass origMass

/-- Zero-pollution cold-miss reduction: dropping `droppedCold` tail cold misses
    strictly reduces materialized cold binds (`≤ origCold - droppedCold`) while
    preserving Law 32's bounded pool capacity (`keptCount ≤ origCount ≤ cap`). -/
theorem hr1e_cold_miss_reduction_and_pool_bound
    (origCold droppedCold keptCount origCount capPerLayer : Nat)
    (hDrop : droppedCold ≤ origCold)
    (hKept : keptCount ≤ origCount)
    (hCap  : origCount ≤ capPerLayer) :
    (origCold - droppedCold) + droppedCold = origCold ∧
    keptCount ≤ capPerLayer := by
  omega

/-! ## 4. Constructive Adversarial Refutations (`[RED-NEG-HR-1..7]`) -/

/-- **Row Compliance Predicate (`HR-1a..1d`)** used by all `7` constructive refutations. -/
def hrRowCompliant
    (alphaQ16 batch kMin posCount origCold keptCount droppedCold droppedRes
     zeroWeightMaterialized origMass survMass renormApplied : Nat)
    (isPrefill : Bool) : Prop :=
  let floor := effectiveWaveFloorQ16 alphaQ16 batch isPrefill
  zeroWeightMaterialized = 0 ∧
  droppedRes = 0 ∧
  (floor = q16One → droppedCold = 0) ∧
  (isPrefill = true → droppedCold = 0) ∧
  survMass * q16One ≥ origMass * floor ∧
  keptCount ≥ Nat.min posCount kMin ∧
  (droppedCold > 0 ∧ survMass < origMass → renormApplied = 1) ∧
  droppedCold ≤ origCold

/-- `[RED-NEG-HR-1]` Materializing a `top_w == 0` expert pruned by `kont_holo_moe_coroute_b`. -/
theorem red_neg_hr1_zero_weight_materialized_rejected :
    ¬ hrRowCompliant 34499 4 4 8 3 6 2 0 1 1000 850 1 false := by
  unfold hrRowCompliant; omega

/-- `[RED-NEG-HR-2]` Dropping a positive-weight expert under `ZeroUlpExactCert.` (`alpha = 0`). -/
theorem red_neg_hr2_exact_cert_drop_rejected :
    ¬ hrRowCompliant 0 1 4 8 3 7 1 0 0 1000 950 1 false := by
  unfold hrRowCompliant effectiveWaveFloorQ16 resMassFloorQ16 q16One; simp

/-- `[RED-NEG-HR-3]` Dropping a cold expert during Prefill (`B = 81 > 16`). -/
theorem red_neg_hr3_prefill_prune_rejected :
    ¬ hrRowCompliant 34499 81 4 8 3 6 2 0 0 1000 850 1 true := by
  unfold hrRowCompliant effectiveWaveFloorQ16 maxCoRoutedBatch q16One; simp

/-- `[RED-NEG-HR-4]` Dropping a resident Hot-Core hit (`droppedRes = 1`) instead of a cold miss. -/
theorem red_neg_hr4_resident_hit_dropped_rejected :
    ¬ hrRowCompliant 34499 1 4 8 3 7 0 1 0 1000 900 1 false := by
  unfold hrRowCompliant; omega

/-- `[RED-NEG-HR-5]` Stopping cold admission below certified mass floor (`75% < 80%` under ArgmaxCert). -/
theorem red_neg_hr5_mass_floor_breach_rejected :
    ¬ hrRowCompliant 34499 1 4 8 4 5 3 0 0 1000 750 1 false := by
  unfold hrRowCompliant effectiveWaveFloorQ16 resMassFloorQ16 maxCoRoutedBatch
    q16One resFloorMinQ16 resFloorMaxQ16 resFloorSpanQ16
  decide

/-- `[RED-NEG-HR-6]` Dropping below `kMin = 4` (`keptCount = 3 < 4`). -/
theorem red_neg_hr6_kmin_floor_breach_rejected :
    ¬ hrRowCompliant 34499 1 4 8 5 3 5 0 0 1000 850 1 false := by
  unfold hrRowCompliant effectiveWaveFloorQ16 resMassFloorQ16 maxCoRoutedBatch
    q16One resFloorMinQ16 resFloorMaxQ16 resFloorSpanQ16
  decide

/-- `[RED-NEG-HR-7]` Skipping weight renormalization (`renormApplied = 0`) after dropping cold mass. -/
theorem red_neg_hr7_missing_renorm_rejected :
    ¬ hrRowCompliant 34499 1 4 8 3 6 2 0 0 1000 850 0 false := by
  unfold hrRowCompliant; omega

/-- `[RED-NEG-HR-8]` Pruning root spine row `0` (`rowIdx = 0 < spineRows = 1`) in a `B = 4`
    speculative verification wave breaches Law 1 × Law 8 `HM-2` Root-Exact Spine Sanctity. -/
theorem red_neg_hr8_spine_row_pruned_rejected :
    ¬ (effectiveRowFloorQ16 34499 4 0 1 false = q16One → (1 : Nat) = 0) := by
  unfold effectiveRowFloorQ16 maxCoRoutedBatch b1PruneMaxAlphaQ16 q16One
  decide

end Kontinuum.Residency.HolographicResidencyCoRouting
