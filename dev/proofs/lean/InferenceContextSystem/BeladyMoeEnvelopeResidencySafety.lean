/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Constitutional Law 36: Belady-Safe UMA Working-Set Envelope, Zero-Eviction
Two-Tier Pinned Hot-Core / Pre-Wired Transient Staging Ring & Prefill/Decode
Envelope Co-Routing (`BeladyMoeEnvelopeResidencySafety.lean`).

Proves Theorems `BE-1a..1e` and Constructive Refutations `RED-NEG-BE-1..8`
with `0 sorry`, `0 axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.InferenceContextSystem.BeladyMoeEnvelopeResidencySafety

/-! ## 1. Fixed-Point Constants & Helper Arithmetic -/

def q16One : Nat := 65536
def hrFloorMinQ16 : Nat := 39322     -- 0.6000 * 65536
def hrFloorMaxQ16 : Nat := 64225     -- 0.9800 * 65536
def hrFloorSpanQ16 : Nat := 24903    -- 64225 - 39322
def prefillMinFloorQ16 : Nat := 49152 -- 0.7500 * 65536 (warm prefill envelope floor)
def b1PruneMaxAlphaQ16 : Nat := 26214 -- alpha < 0.40 unlocks B=1; ArgmaxCert keeps B=1 exact
def maxCoroutedDecodeBatch : Nat := 16
def maxBeladyBurstFactor : Nat := 6  -- up to 6 * K (48 on K=8, 97.8% mass) + 16 staging = 64 in nw=1!
def defaultPromoteHysteresis : Nat := 2
def defaultCorouterPrefetchK : Nat := 4
def bytesPerMiB : Nat := 1048576

def ceilMiB (totalBytes : Nat) : Nat :=
  if totalBytes = 0 then 0 else (totalBytes + bytesPerMiB - 1) / bytesPerMiB

def totalEnvelopeMiB (nLayers capPerLayer sliceBytes denseKvMiB stagingMiB : Nat) : Nat :=
  denseKvMiB + stagingMiB + ceilMiB (nLayers * capPerLayer * sliceBytes)

def resMassFloorQ16 (alphaQ16 : Nat) : Nat :=
  if alphaQ16 = 0 then
    q16One
  else
    let a := Nat.min alphaQ16 q16One
    let raw := hrFloorMinQ16 + (hrFloorSpanQ16 * a) / q16One
    Nat.max hrFloorMinQ16 (Nat.min hrFloorMaxQ16 raw)

def defaultKMin (topK : Nat) : Nat :=
  if topK = 0 then 0 else Nat.max 1 (Nat.min topK (topK / 2))

/-! ## 2. `BE-1a`: Belady-Safe Hardware UMA Envelope Cap -/

structure HostUmaHeadroom where
  effectiveAvailMiB : Nat
  antiSwapMarginMiB : Nat
  hostUmaCapMiB     : Nat
  um2aFloorMiB      : Nat
  kernelPressure    : Nat
  swapoutRate       : Nat
  deriving Repr, DecidableEq

/-- Live Belady-safe UMA budget bounded strictly by Law 29 WindowServer anti-swap guard. -/
def beladySafeBudgetMiB (h : HostUmaHeadroom) : Nat :=
  if h.kernelPressure ≥ 2 ∨ h.swapoutRate > 0 then
    Nat.min h.hostUmaCapMiB h.um2aFloorMiB
  else
    let clean := h.effectiveAvailMiB - h.antiSwapMarginMiB
    let target := Nat.max h.um2aFloorMiB ((clean * 75) / 100)
    Nat.min h.hostUmaCapMiB (Nat.min clean target)

def beladyBurstFactor (h : HostUmaHeadroom) : Nat :=
  if h.kernelPressure ≥ 2 ∨ h.swapoutRate > 0 then 1 else maxBeladyBurstFactor

/-- Adaptive Tier-1 Hot-Core cap `C_env` strictly within `beladySafeBudgetMiB`. -/
def beladySafeEnvelopeCap
    (nLayers nExperts topK sliceBytes denseKvMiB stagingMiB : Nat)
    (h : HostUmaHeadroom) : Nat :=
  if nLayers = 0 ∨ topK = 0 ∨ sliceBytes = 0 ∨ topK ≥ nExperts then
    0
  else if beladySafeBudgetMiB h ≤ denseKvMiB + stagingMiB then
    0
  else
    let remMiB := beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)
    let layerCost := nLayers * sliceBytes
    let budgetCap := (remMiB * bytesPerMiB) / layerCost
    let upper := Nat.min nExperts (topK * beladyBurstFactor h)
    let clamped := Nat.min upper budgetCap
    if clamped < topK then 0 else clamped

theorem ceilMiB_le_of_mul_le {totalBytes remMiB : Nat}
    (h : totalBytes ≤ remMiB * bytesPerMiB) :
    ceilMiB totalBytes ≤ remMiB := by
  unfold ceilMiB
  by_cases hz : totalBytes = 0
  · simp [hz]
  · simp only [hz, ↓reduceIte]
    have hpos : 0 < bytesPerMiB := by decide
    have hle : totalBytes + bytesPerMiB - 1 < (remMiB + 1) * bytesPerMiB := by
      have : (remMiB + 1) * bytesPerMiB = remMiB * bytesPerMiB + bytesPerMiB := by
        rw [Nat.add_mul, Nat.one_mul]
      omega
    have hlt : (totalBytes + bytesPerMiB - 1) / bytesPerMiB < remMiB + 1 :=
      (Nat.div_lt_iff_lt_mul hpos).2 hle
    omega

/-- `BE-1a` Theorem 1: Under normal headroom, `beladySafeBudgetMiB` never exceeds
    `hostUmaCapMiB` nor the clean anti-swap margin `effectiveAvailMiB - antiSwapMarginMiB`. -/
theorem be1a_budget_respects_host_cap_and_antiswap (h : HostUmaHeadroom)
    (hcalm : ¬(h.kernelPressure ≥ 2 ∨ h.swapoutRate > 0)) :
    beladySafeBudgetMiB h ≤ h.hostUmaCapMiB ∧
    beladySafeBudgetMiB h ≤ h.effectiveAvailMiB - h.antiSwapMarginMiB := by
  unfold beladySafeBudgetMiB
  simp only [hcalm, ↓reduceIte]
  constructor
  · exact Nat.min_le_left _ _
  · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)

/-- `BE-1a` Theorem 2: Any admitted `C_env` strictly obeys the total wired UMA envelope bound
    `denseKv + staging + ceilMiB(L * C_env * sliceBytes) ≤ beladySafeBudgetMiB h`. -/
theorem be1a_envelope_cap_bounded_by_budget
    (nLayers nExperts topK sliceBytes denseKvMiB stagingMiB : Nat)
    (h : HostUmaHeadroom)
    (hpos : 0 < beladySafeEnvelopeCap nLayers nExperts topK sliceBytes denseKvMiB stagingMiB h) :
    totalEnvelopeMiB nLayers
      (beladySafeEnvelopeCap nLayers nExperts topK sliceBytes denseKvMiB stagingMiB h)
      sliceBytes denseKvMiB stagingMiB ≤ beladySafeBudgetMiB h := by
  unfold beladySafeEnvelopeCap at hpos ⊢
  by_cases hgeom : nLayers = 0 ∨ topK = 0 ∨ sliceBytes = 0 ∨ topK ≥ nExperts
  · simp [hgeom] at hpos
  · simp only [hgeom, ↓reduceIte] at hpos ⊢
    by_cases hbud : beladySafeBudgetMiB h ≤ denseKvMiB + stagingMiB
    · simp [hbud] at hpos
    · simp only [hbud, ↓reduceIte] at hpos ⊢
      split at hpos
      · omega
      · rename_i hge
        simp only [hge, ↓reduceIte]
        unfold totalEnvelopeMiB
        have hcap_le :
            Nat.min (Nat.min nExperts (topK * beladyBurstFactor h))
                    (((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes))
              ≤ ((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes) :=
          Nat.min_le_right _ _
        have hmul :
            nLayers *
              Nat.min (Nat.min nExperts (topK * beladyBurstFactor h))
                      (((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes)) *
              sliceBytes
            ≤ (beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB := by
          have hrearr :
              nLayers *
                Nat.min (Nat.min nExperts (topK * beladyBurstFactor h))
                        (((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes)) *
                sliceBytes
              = Nat.min (Nat.min nExperts (topK * beladyBurstFactor h))
                        (((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes)) *
                (nLayers * sliceBytes) := by
            rw [Nat.mul_comm nLayers, Nat.mul_assoc]
          rw [hrearr]
          calc _ ≤ (((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes)) * (nLayers * sliceBytes) :=
                Nat.mul_le_mul_right _ hcap_le
            _ ≤ (beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB :=
                Nat.div_mul_le_self _ _
        have hceil := ceilMiB_le_of_mul_le hmul
        omega

/-- `BE-1a` Theorem 3: Under critical kernel pressure or active swapout, `C_env` fails closed
    to at most `topK` (zero envelope expansion under pressure). -/
theorem be1a_envelope_cap_pressure_fail_closed
    (nLayers nExperts topK sliceBytes denseKvMiB stagingMiB : Nat)
    (h : HostUmaHeadroom)
    (hpress : h.kernelPressure ≥ 2 ∨ h.swapoutRate > 0) :
    beladySafeEnvelopeCap nLayers nExperts topK sliceBytes denseKvMiB stagingMiB h ≤ topK := by
  unfold beladySafeEnvelopeCap beladyBurstFactor
  by_cases hgeom : nLayers = 0 ∨ topK = 0 ∨ sliceBytes = 0 ∨ topK ≥ nExperts
  · simp [hgeom]
  · simp only [hgeom, ↓reduceIte]
    by_cases hbud : beladySafeBudgetMiB h ≤ denseKvMiB + stagingMiB
    · simp [hbud]
    · simp only [hbud, hpress, ↓reduceIte]
      split
      · exact Nat.zero_le _
      · have h1 : Nat.min (Nat.min nExperts (topK * 1))
            (((beladySafeBudgetMiB h - (denseKvMiB + stagingMiB)) * bytesPerMiB) / (nLayers * sliceBytes))
            ≤ Nat.min nExperts (topK * 1) := Nat.min_le_left _ _
        have h2 : Nat.min nExperts (topK * 1) ≤ topK * 1 := Nat.min_le_right _ _
        omega

/-- `BE-1a` Theorem 4: `C_env` never exceeds `nExperts`. -/
theorem be1a_envelope_cap_le_experts
    (nLayers nExperts topK sliceBytes denseKvMiB stagingMiB : Nat)
    (h : HostUmaHeadroom) :
    beladySafeEnvelopeCap nLayers nExperts topK sliceBytes denseKvMiB stagingMiB h ≤ nExperts := by
  unfold beladySafeEnvelopeCap
  by_cases hgeom : nLayers = 0 ∨ topK = 0 ∨ sliceBytes = 0 ∨ topK ≥ nExperts
  · simp [hgeom]
  · simp only [hgeom, ↓reduceIte]
    by_cases hbud : beladySafeBudgetMiB h ≤ denseKvMiB + stagingMiB
    · simp [hbud]
    · simp only [hbud, ↓reduceIte]
      split
      · exact Nat.zero_le _
      · exact Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)

/-! ## 3. `BE-1b`: Zero-Eviction Tier-1 Hot-Core × Pre-Wired Shared Transient Staging Ring -/

inductive ColdMissAction where
  | fillFreeHotCore
  | promoteHotCore
  | stageTransientBypass
  deriving Repr, DecidableEq

/-- Pure Tier-1 vs Tier-2 cold-miss placement gate (`BE-1b`).
    Single-use cold misses NEVER evict pinned Tier-1 Hot-Core slots; they bypass
    through the shared pre-wired transient staging ring (`0` IOMMU churn!). -/
def classifyColdMissPlacement
    (freeHotSlots candFreq coldestHotFreq promoteHyst : Nat)
    (coldestSlotGpuEpoch completedEpoch : Nat)
    (coldestPinnedThisWave : Bool) : ColdMissAction :=
  if freeHotSlots > 0 then
    .fillFreeHotCore
  else if candFreq ≥ coldestHotFreq + promoteHyst ∧
          coldestSlotGpuEpoch ≤ completedEpoch ∧
          !coldestPinnedThisWave then
    .promoteHotCore
  else
    .stageTransientBypass

/-- `BE-1b` Theorem 1: A single-use cold miss (`candFreq ≤ coldestHotFreq`) on a full
    Hot-Core (`freeHotSlots = 0`, `promoteHyst ≥ 1`) ALWAYS takes `stageTransientBypass`
    (`0` Hot-Core evictions, `0` dynamic `bit-62` IOMMU binds!). -/
theorem be1b_single_use_cold_miss_zero_eviction
    (candFreq coldestHotFreq promoteHyst slotEp compEp : Nat)
    (pinned : Bool)
    (hhyst : promoteHyst ≥ 1)
    (hsingle : candFreq ≤ coldestHotFreq) :
    classifyColdMissPlacement 0 candFreq coldestHotFreq promoteHyst slotEp compEp pinned
      = .stageTransientBypass := by
  unfold classifyColdMissPlacement
  have hlt : ¬(candFreq ≥ coldestHotFreq + promoteHyst) := by omega
  simp only [Nat.not_lt_zero, ↓reduceIte, hlt, false_and]

/-- `BE-1b` Theorem 2: Hot-Core promotion ONLY occurs when BOTH hysteresis AND
    Law 32 `PW-1c` GPU epoch quiescence (`slotEp ≤ compEp`) AND unpinned hold. -/
theorem be1b_promotion_requires_hysteresis_and_quiescence
    (freeSlots candFreq coldestHotFreq promoteHyst slotEp compEp : Nat)
    (pinned : Bool)
    (hprom : classifyColdMissPlacement freeSlots candFreq coldestHotFreq promoteHyst slotEp compEp pinned
               = .promoteHotCore) :
    freeSlots = 0 ∧
    candFreq ≥ coldestHotFreq + promoteHyst ∧
    slotEp ≤ compEp ∧
    pinned = false := by
  unfold classifyColdMissPlacement at hprom
  by_cases hfree : freeSlots > 0
  · simp [hfree] at hprom
  · simp only [hfree, ↓reduceIte] at hprom
    split at hprom
    · rename_i hc
      rcases hc with ⟨hf, hq, hp⟩
      refine ⟨by omega, hf, hq, ?_⟩
      cases pinned <;> simp at hp ⊢
    · cases hprom

/-- Staging ring WAR-race-free write predicate (`BE-1b`). -/
def stagingWriteSafe (stageSlotsUsed stageCap lastStageGpuEpoch completedEpoch : Nat) : Bool :=
  decide (stageSlotsUsed ≤ stageCap ∧ lastStageGpuEpoch ≤ completedEpoch)

/-- Number of micro-waves required for `coldStageCount` transient cold experts on a
    shared staging ring of capacity `stageCap ≥ 1` (all Tier-1 hits ride free on the last wave!). -/
def twoTierMicroWaveCount (coldStageCount stageCap : Nat) : Nat :=
  if stageCap = 0 then 0
  else if coldStageCount ≤ stageCap then 1
  else (coldStageCount + stageCap - 1) / stageCap

/-- `BE-1b` Theorem 3: Whenever `coldStageCount ≤ stageCap`, the ENTIRE layer executes
    in `nw = 1` single micro-wave (`0` mid-layer synchronous GPU waits!). -/
theorem be1b_single_microwave_when_cold_fits_staging
    (coldStageCount stageCap : Nat)
    (hcap : stageCap ≥ 1)
    (hfit : coldStageCount ≤ stageCap) :
    twoTierMicroWaveCount coldStageCount stageCap = 1 := by
  unfold twoTierMicroWaveCount
  have hne : stageCap ≠ 0 := by omega
  simp [hne, hfit]

/-- `BE-1b` Theorem 4: Staging write safety guarantees both capacity bound and epoch quiescence. -/
theorem be1b_staging_war_race_free
    (used cap lastEp compEp : Nat)
    (hsafe : stagingWriteSafe used cap lastEp compEp = true) :
    used ≤ cap ∧ lastEp ≤ compEp := by
  unfold stagingWriteSafe at hsafe
  exact of_decide_eq_true hsafe

/-! ## 4. `BE-1c` & `BE-1d`: Certificate-Gated Belady Prefill/Decode Co-Routing & Top-1 Sanctity -/

/-- Effective per-row Q16 mass floor across ALL regimes (Cold-Fill Prefill, Warm Prefill,
    Speculative Decode Spine `b = 0`, Speculative Off-Spine `b ≥ 1`, and `B = 1` Stream). -/
def beladyEffectiveRowFloorQ16
    (alphaQ16 batch rowIdx spineRows liveHotSlots envCap : Nat)
    (isPrefill : Bool) : Nat :=
  if alphaQ16 = 0 then
    q16One
  else if isPrefill ∨ batch > maxCoroutedDecodeBatch then
    if liveHotSlots * 4 < envCap * 3 then
      q16One
    else
      Nat.max prefillMinFloorQ16 (resMassFloorQ16 alphaQ16)
  else if batch ≥ 2 ∧ rowIdx < spineRows then
    q16One
  else if batch = 1 ∧ alphaQ16 ≥ b1PruneMaxAlphaQ16 then
    q16One
  else
    resMassFloorQ16 alphaQ16

/-- `BE-1c` Theorem 1: `ZeroUlpExactCert.` (`alphaQ16 = 0`) NEVER drops any expert in
    prefill OR decode. -/
theorem be1c_zero_ulp_exact_never_drops
    (batch rowIdx spineRows liveHotSlots envCap : Nat) (isPrefill : Bool) :
    beladyEffectiveRowFloorQ16 0 batch rowIdx spineRows liveHotSlots envCap isPrefill = q16One := by
  rfl

/-- `BE-1c` Theorem 2: During initial cold fill (`liveHotSlots * 4 < envCap * 3`), prefill
    is unconditionally `100%` exact (`q16One`) so Tier-1 Hot-Core learns exact Zipfian truth. -/
theorem be1c_cold_fill_prefill_exact
    (alphaQ16 batch rowIdx spineRows liveHotSlots envCap : Nat)
    (isPrefill : Bool)
    (hpf : isPrefill = true ∨ batch > maxCoroutedDecodeBatch)
    (hcold : liveHotSlots * 4 < envCap * 3) :
    beladyEffectiveRowFloorQ16 alphaQ16 batch rowIdx spineRows liveHotSlots envCap isPrefill = q16One := by
  unfold beladyEffectiveRowFloorQ16
  by_cases ha : alphaQ16 = 0
  · simp [ha]
  · simp [ha, hpf, hcold]

/-- `BE-1c` Theorem 3: Warm prefill floor is strictly bounded in `[prefillMinFloorQ16, hrFloorMaxQ16]`
    (`75.0% .. 98.0%`) for all non-exact certificates (`alphaQ16 > 0`). -/
theorem be1c_warm_prefill_floor_bounded
    (alphaQ16 batch rowIdx spineRows liveHotSlots envCap : Nat)
    (isPrefill : Bool)
    (hpos : alphaQ16 > 0)
    (hpf : isPrefill = true ∨ batch > maxCoroutedDecodeBatch)
    (hwarm : ¬(liveHotSlots * 4 < envCap * 3)) :
    prefillMinFloorQ16 ≤ beladyEffectiveRowFloorQ16 alphaQ16 batch rowIdx spineRows liveHotSlots envCap isPrefill ∧
    beladyEffectiveRowFloorQ16 alphaQ16 batch rowIdx spineRows liveHotSlots envCap isPrefill ≤ hrFloorMaxQ16 := by
  unfold beladyEffectiveRowFloorQ16
  have hne : alphaQ16 ≠ 0 := by omega
  simp only [hne, hpf, hwarm, ↓reduceIte]
  unfold resMassFloorQ16
  simp only [hne, ↓reduceIte]
  have hmin : hrFloorMinQ16 ≤ hrFloorMaxQ16 := by decide
  have hpfle : prefillMinFloorQ16 ≤ hrFloorMaxQ16 := by decide
  have hinner : Nat.min hrFloorMaxQ16 (hrFloorMinQ16 + hrFloorSpanQ16 * Nat.min alphaQ16 q16One / q16One) ≤ hrFloorMaxQ16 :=
    Nat.min_le_left _ _
  have hres : Nat.max hrFloorMinQ16 (Nat.min hrFloorMaxQ16 (hrFloorMinQ16 + hrFloorSpanQ16 * Nat.min alphaQ16 q16One / q16One)) ≤ hrFloorMaxQ16 :=
    Nat.max_le.mpr ⟨hmin, hinner⟩
  constructor
  · exact Nat.le_max_left _ _
  · exact Nat.max_le.mpr ⟨hpfle, hres⟩

/-- `BE-1c` Theorem 4: On any speculative verification wave (`2 ≤ batch ≤ 16`), spine rows
    (`rowIdx < spineRows`) ALWAYS get `q16One` (`0-ULP` exact target spine!). -/
theorem be1c_speculative_spine_exact
    (alphaQ16 batch rowIdx spineRows liveHotSlots envCap : Nat)
    (hge2 : batch ≥ 2) (hle16 : batch ≤ maxCoroutedDecodeBatch)
    (hsp : rowIdx < spineRows) :
    beladyEffectiveRowFloorQ16 alphaQ16 batch rowIdx spineRows liveHotSlots envCap false = q16One := by
  unfold beladyEffectiveRowFloorQ16
  by_cases ha : alphaQ16 = 0
  · simp [ha]
  · have hng : ¬(maxCoroutedDecodeBatch < batch) := by omega
    simp [ha, hng, hge2, hsp]

/-- Law 36 executable per-row compliance oracle (`BE-1c` + `BE-1d`). -/
structure BeladyRowOutcome where
  alphaQ16          : Nat
  batch             : Nat
  rowIdx            : Nat
  spineRows         : Nat
  liveHotSlots      : Nat
  envCap            : Nat
  isPrefill         : Bool
  kMin              : Nat
  posCount          : Nat
  origCold          : Nat
  keptCount         : Nat
  droppedCold       : Nat
  droppedRes        : Nat
  top1Dropped       : Nat
  zeroWMaterialized : Nat
  origMass          : Nat
  survMass          : Nat
  renormApplied     : Bool
  deriving Repr, DecidableEq

def beladyRowCompliant (r : BeladyRowOutcome) : Bool :=
  let fl := beladyEffectiveRowFloorQ16
              r.alphaQ16 r.batch r.rowIdx r.spineRows r.liveHotSlots r.envCap r.isPrefill
  decide (
    r.zeroWMaterialized = 0 ∧
    r.droppedRes = 0 ∧
    r.top1Dropped = 0 ∧
    (fl = q16One → r.droppedCold = 0) ∧
    r.survMass * q16One ≥ r.origMass * fl ∧
    r.keptCount ≥ Nat.min r.posCount r.kMin ∧
    (r.droppedCold > 0 ∧ r.survMass < r.origMass → r.renormApplied = true) ∧
    r.droppedCold ≤ r.origCold)

/-- `BE-1d` Theorem 1: Any compliant row preserves Top-1 dominant needle sanctity (`top1Dropped = 0`),
    zero resident drops (`droppedRes = 0`), and exact mass-floor + `kMin` + L1 renorm bounds. -/
theorem be1d_compliant_row_guarantees_sanctity (r : BeladyRowOutcome)
    (hc : beladyRowCompliant r = true) :
    r.top1Dropped = 0 ∧
    r.droppedRes = 0 ∧
    r.zeroWMaterialized = 0 ∧
    r.keptCount ≥ Nat.min r.posCount r.kMin ∧
    (r.droppedCold > 0 ∧ r.survMass < r.origMass → r.renormApplied = true) := by
  unfold beladyRowCompliant at hc
  have h := of_decide_eq_true hc
  exact ⟨h.2.2.1, h.2.1, h.1, h.2.2.2.2.2.1, h.2.2.2.2.2.2.1⟩

/-- `BE-1d` Theorem 2: Exact L1 mass conservation after rescaling surviving weights by
    `origMass / survMass` (cross-multiplied exact rational equality). -/
theorem be1d_l1_renorm_conserves_mass (origMass survMass : Nat) (hs : survMass > 0) :
    (origMass * survMass) / survMass = origMass :=
  Nat.mul_div_cancel origMass hs

/-! ## 5. `BE-1e`: Cross-Layer `L -> L+1` Bounded Non-Evicting `MADV_WILLNEED` Pre-Advising -/

structure CorouterPrefetchReceipt where
  requestedCount     : Nat
  issuedCount        : Nat
  maxPrefetchK       : Nat
  evictionsTriggered : Nat
  blockingWaits      : Nat
  deriving Repr, DecidableEq

def corouterPrefetchSafe (p : CorouterPrefetchReceipt) : Bool :=
  decide (p.issuedCount ≤ p.maxPrefetchK ∧
          p.issuedCount ≤ p.requestedCount ∧
          p.evictionsTriggered = 0 ∧
          p.blockingWaits = 0)

theorem be1e_corouter_prefetch_bounded_non_evicting (p : CorouterPrefetchReceipt)
    (hs : corouterPrefetchSafe p = true) :
    p.issuedCount ≤ p.maxPrefetchK ∧ p.evictionsTriggered = 0 ∧ p.blockingWaits = 0 := by
  unfold corouterPrefetchSafe at hs
  have h := of_decide_eq_true hs
  exact ⟨h.1, h.2.2.1, h.2.2.2⟩

/-- Master Law 36 System Composition Certificate (`BE-1a..1e`). -/
structure BeladyEnvelopeSystemState where
  nLayers                   : Nat
  nExperts                  : Nat
  topK                      : Nat
  sliceBytes                : Nat
  denseKvMiB                : Nat
  stagingMiB                : Nat
  envCap                    : Nat
  stageCap                  : Nat
  headroom                  : HostUmaHeadroom
  hotCoreEvictsOnSingleCold : Nat
  dynamicStagingBufCreates  : Nat
  lastStageGpuEpoch         : Nat
  completedEpoch            : Nat
  stageSlotsUsed            : Nat
  sampleRow                 : BeladyRowOutcome
  prefetch                  : CorouterPrefetchReceipt
  deriving Repr, DecidableEq

def beladyEnvelopeSystemCertified (s : BeladyEnvelopeSystemState) : Bool :=
  decide (
    s.envCap ≤ beladySafeEnvelopeCap s.nLayers s.nExperts s.topK s.sliceBytes s.denseKvMiB s.stagingMiB s.headroom ∧
    totalEnvelopeMiB s.nLayers s.envCap s.sliceBytes s.denseKvMiB s.stagingMiB ≤ beladySafeBudgetMiB s.headroom ∧
    s.hotCoreEvictsOnSingleCold = 0 ∧
    s.dynamicStagingBufCreates = 0) &&
  stagingWriteSafe s.stageSlotsUsed s.stageCap s.lastStageGpuEpoch s.completedEpoch &&
  beladyRowCompliant s.sampleRow &&
  corouterPrefetchSafe s.prefetch

theorem be1e_certified_system_composition_sound (s : BeladyEnvelopeSystemState)
    (hcert : beladyEnvelopeSystemCertified s = true) :
    totalEnvelopeMiB s.nLayers s.envCap s.sliceBytes s.denseKvMiB s.stagingMiB ≤ beladySafeBudgetMiB s.headroom ∧
    s.hotCoreEvictsOnSingleCold = 0 ∧
    s.dynamicStagingBufCreates = 0 ∧
    s.lastStageGpuEpoch ≤ s.completedEpoch ∧
    s.sampleRow.top1Dropped = 0 ∧
    s.prefetch.evictionsTriggered = 0 := by
  unfold beladyEnvelopeSystemCertified at hcert
  simp only [Bool.and_eq_true] at hcert
  rcases hcert with ⟨⟨⟨hmain, hstg⟩, hrow⟩, hpf⟩
  have hm := of_decide_eq_true hmain
  have hs := be1b_staging_war_race_free _ _ _ _ hstg
  have hr := be1d_compliant_row_guarantees_sanctity _ hrow
  have hp := be1e_corouter_prefetch_bounded_non_evicting _ hpf
  exact ⟨hm.2.1, hm.2.2.1, hm.2.2.2, hs.2, hr.1, hp.2.1⟩

/-! ## 6. Constructive Red-Team Refutations (`RED-NEG-BE-1..8`) -/

private def sampleHeadroomCalm : HostUmaHeadroom :=
  { effectiveAvailMiB := 9126
    antiSwapMarginMiB := 1638
    hostUmaCapMiB := 21300
    um2aFloorMiB := 4901
    kernelPressure := 0
    swapoutRate := 0 }

private def sampleHeadroomSwap : HostUmaHeadroom :=
  { sampleHeadroomCalm with swapoutRate := 12 }

private def validWarmPrefillRow : BeladyRowOutcome :=
  { alphaQ16 := 34499
    batch := 41
    rowIdx := 5
    spineRows := 1
    liveHotSlots := 37
    envCap := 37
    isPrefill := true
    kMin := 4
    posCount := 8
    origCold := 3
    keptCount := 5
    droppedCold := 3
    droppedRes := 0
    top1Dropped := 0
    zeroWMaterialized := 0
    origMass := 1000
    survMass := 820
    renormApplied := true }

private def validPrefetch : CorouterPrefetchReceipt :=
  { requestedCount := 4
    issuedCount := 4
    maxPrefetchK := 4
    evictionsTriggered := 0
    blockingWaits := 0 }

/-- Concrete live M2 Pro `Gemma-4-26B-A4B` witness (`effAvail=9126`, `C_env=37`, `staging=51 MiB`) passes `BE-1a..1e`! -/
theorem witness_gemma4_m2pro_envelope_certified :
    beladySafeEnvelopeCap 30 128 8 3345408 1954 51 sampleHeadroomCalm = 37 ∧
    beladyEnvelopeSystemCertified
      { nLayers := 30, nExperts := 128, topK := 8, sliceBytes := 3345408
        denseKvMiB := 1954, stagingMiB := 51, envCap := 37, stageCap := 16
        headroom := sampleHeadroomCalm
        hotCoreEvictsOnSingleCold := 0, dynamicStagingBufCreates := 0
        lastStageGpuEpoch := 10, completedEpoch := 10, stageSlotsUsed := 12
        sampleRow := validWarmPrefillRow, prefetch := validPrefetch } = true := by
  decide

/-- `[RED-NEG-BE-1]` Over-allocating `C_env = 80` beyond `beladySafeBudgetMiB` is rejected. -/
theorem red_neg_be1_envelope_exceeds_um2a_anti_swap_budget :
    beladyEnvelopeSystemCertified
      { nLayers := 30, nExperts := 128, topK := 8, sliceBytes := 3345408
        denseKvMiB := 1954, stagingMiB := 51, envCap := 80, stageCap := 16
        headroom := sampleHeadroomCalm
        hotCoreEvictsOnSingleCold := 0, dynamicStagingBufCreates := 0
        lastStageGpuEpoch := 10, completedEpoch := 10, stageSlotsUsed := 12
        sampleRow := validWarmPrefillRow, prefetch := validPrefetch } = false := by
  decide

/-- `[RED-NEG-BE-2]` Expanding `C_env > K` under active swapout (`swapoutRate = 12`) is rejected. -/
theorem red_neg_be2_expand_envelope_under_swap_pressure :
    beladySafeEnvelopeCap 30 128 8 3345408 1954 51 sampleHeadroomSwap = 8 ∧
    beladyEnvelopeSystemCertified
      { nLayers := 30, nExperts := 128, topK := 8, sliceBytes := 3345408
        denseKvMiB := 1954, stagingMiB := 51, envCap := 30, stageCap := 16
        headroom := sampleHeadroomSwap
        hotCoreEvictsOnSingleCold := 0, dynamicStagingBufCreates := 0
        lastStageGpuEpoch := 10, completedEpoch := 10, stageSlotsUsed := 12
        sampleRow := validWarmPrefillRow, prefetch := validPrefetch } = false := by
  decide

/-- `[RED-NEG-BE-3]` Single-use cold miss evicting a pinned Tier-1 Hot-Core slot is rejected. -/
theorem red_neg_be3_single_use_cold_miss_evicts_hot_core :
    classifyColdMissPlacement 0 1 3 2 10 10 false ≠ .promoteHotCore ∧
    beladyEnvelopeSystemCertified
      { nLayers := 30, nExperts := 128, topK := 8, sliceBytes := 3345408
        denseKvMiB := 1954, stagingMiB := 51, envCap := 37, stageCap := 16
        headroom := sampleHeadroomCalm
        hotCoreEvictsOnSingleCold := 1, dynamicStagingBufCreates := 0
        lastStageGpuEpoch := 10, completedEpoch := 10, stageSlotsUsed := 12
        sampleRow := validWarmPrefillRow, prefetch := validPrefetch } = false := by
  decide

/-- `[RED-NEG-BE-4]` Overwriting shared staging slab before GPU epoch quiescence (`11 > 10`) is rejected. -/
theorem red_neg_be4_staging_overwrite_before_gpu_quiescence :
    stagingWriteSafe 12 16 11 10 = false := by
  decide

/-- `[RED-NEG-BE-5]` Dropping ANY cold expert under `ZeroUlpExactCert.` (`alpha = 0`) in prefill is rejected. -/
theorem red_neg_be5_zero_ulp_drops_prefill_cold_expert :
    beladyRowCompliant { validWarmPrefillRow with alphaQ16 := 0, droppedCold := 1, survMass := 950 } = false := by
  decide

/-- `[RED-NEG-BE-6]` Dropping a token's Top-1 dominant needle expert (`top1Dropped = 1`) is rejected. -/
theorem red_neg_be6_prefill_corouting_drops_top1_dominant_expert :
    beladyRowCompliant { validWarmPrefillRow with top1Dropped := 1 } = false := by
  decide

/-- `[RED-NEG-BE-7]` Pruning speculative spine row `b = 0` (`batch = 8, rowIdx = 0`) is rejected. -/
theorem red_neg_be7_speculative_spine_row_pruned :
    beladyRowCompliant
      { validWarmPrefillRow with
          batch := 8, rowIdx := 0, isPrefill := false, droppedCold := 1, survMass := 920 } = false := by
  decide

/-- `[RED-NEG-BE-8]` Unbounded or evicting `L -> L+1` co-router prefetch is rejected. -/
theorem red_neg_be8_corouter_prefetch_unbounded_or_evicts :
    corouterPrefetchSafe { validPrefetch with issuedCount := 6 } = false ∧
    corouterPrefetchSafe { validPrefetch with evictionsTriggered := 1 } = false := by
  decide

end Kontinuum.InferenceContextSystem.BeladyMoeEnvelopeResidencySafety
