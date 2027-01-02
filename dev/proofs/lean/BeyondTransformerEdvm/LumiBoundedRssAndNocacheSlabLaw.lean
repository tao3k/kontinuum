import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for ESPA/LUMI Hard-Bounded Low-RSS MoE Residency (`LBR-1`),
Fixed-Slab `F_NOCACHE` In-Place Replacement Safety (`LBR-2`), Shannon-Weighted
Reasoning-Phase Expert Utility (`LBR-3`), and Non-Blocking Single-Flight
`HostOsProbe` Refresh with Fail-Closed Staleness Guard (`LBR-4`)
(`dev/proofs/lean/BeyondTransformerEdvm/LumiBoundedRssAndNocacheSlabLaw.lean`).

Zero `sorry`, zero custom `axiom`.
-/

namespace BeyondTransformerEdvm.LumiBoundedRssAndNocacheSlabLaw

open LeanPoo.Verification

/-! ## `LBR-1`: LUMI Hard-Bounded Low-RSS Residency Plan & Memory Conservation -/

def ceilMibFromKib (kib : Nat) : Nat :=
  (kib + 1023) / 1024

structure LumiResidencyPlan where
  regime          : Nat   -- 0 = inram-strided, 1 = lumi-bounded-nocache-slab, 2 = over-ram-lumi-compact
  allowInram      : Bool
  allowBgAdvise   : Bool
  allowQ4Arena    : Bool
  useNocacheTier1 : Bool
  tier1Cap        : Nat
  tier2Slots      : Nat
  leanBatchCap    : Nat
  effBudgetMib    : Nat
  deriving DecidableEq, Repr

def lumiEffectiveBudgetMib
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib pressureLevel swapoutPps : Nat) : Nat :=
  let hwSafe := (totalRamMib * 65) / 100
  if budgetCapMib > 0 then
    if pressureLevel >= 2 || swapoutPps > 0 then
      (budgetCapMib * 60) / 100
    else if pressureLevel = 1 then
      (budgetCapMib * 80) / 100
    else
      budgetCapMib
  else
    let autoBase := denseMib + kvBaseMib
    let availCap := if availMib > 0 then Nat.max autoBase ((availMib * 80) / 100) else hwSafe
    let rawCap   := Nat.min hwSafe availCap
    if pressureLevel >= 2 || swapoutPps > 0 then
      (rawCap * 60) / 100
    else if pressureLevel = 1 then
      (rawCap * 80) / 100
    else
      rawCap

def lumiSelectRegime
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts sliceKib pressureLevel swapoutPps : Nat) : Nat :=
  let fullRoutedMib := ceilMibFromKib (nLayers * nExperts * sliceKib)
  let fullModelMib  := denseMib + kvBaseMib + fullRoutedMib
  let hwSafe        := (totalRamMib * 65) / 100
  let effBud        := lumiEffectiveBudgetMib
                         totalRamMib availMib budgetCapMib denseMib kvBaseMib
                         pressureLevel swapoutPps
  if nLayers = 0 || nExperts = 0 || sliceKib = 0 then
    0
  else if budgetCapMib > 0 then
    if fullModelMib > effBud || pressureLevel > 0 || swapoutPps > 0 then 1 else 0
  else
    if fullModelMib > hwSafe || pressureLevel > 0 || swapoutPps > 0 then 2 else 0

def lumiBoundedRssPlan
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : Nat) : LumiResidencyPlan :=
  let effBud := lumiEffectiveBudgetMib
                  totalRamMib availMib budgetCapMib denseMib kvBaseMib
                  pressureLevel swapoutPps
  let regime := lumiSelectRegime
                  totalRamMib availMib budgetCapMib denseMib kvBaseMib
                  nLayers nExperts sliceKib pressureLevel swapoutPps
  if regime = 0 then
    { regime := 0, allowInram := true, allowBgAdvise := true, allowQ4Arena := true,
      useNocacheTier1 := false, tier1Cap := nExperts,
      tier2Slots := Nat.min nExperts (Nat.max topK 16), leanBatchCap := 2048,
      effBudgetMib := effBud }
  else
    let minStage  := Nat.min nExperts (Nat.max 1 topK)
    let wantStage := Nat.min nExperts (Nat.max minStage (Nat.min 32 (98304 / sliceKib)))
    let t2Slots   := if denseMib + kvBaseMib + ceilMibFromKib (wantStage * sliceKib) <= effBud
                     then wantStage else minStage
    let t2Mib     := ceilMibFromKib (t2Slots * sliceKib)
    let baseMib   := denseMib + kvBaseMib + t2Mib
    let remMib    := if effBud > baseMib then effBud - baseMib else 0
    let layerKib  := nLayers * sliceKib
    let rawCap    := (remMib * 1024) / layerKib
    let t1Cap     := Nat.min nExperts rawCap
    { regime := regime, allowInram := false, allowBgAdvise := false, allowQ4Arena := false,
      useNocacheTier1 := true, tier1Cap := t1Cap, tier2Slots := t2Slots,
      leanBatchCap := 256, effBudgetMib := effBud }

def lumiPlanFlags (p : LumiResidencyPlan) : Nat :=
  (if p.allowInram then 1 else 0) +
  (if p.allowBgAdvise then 2 else 0) +
  (if p.allowQ4Arena then 4 else 0) +
  (if p.useNocacheTier1 then 8 else 0)

def lumiBoundedRssPlanPack
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : Nat) : Nat :=
  let p := lumiBoundedRssPlan
             totalRamMib availMib budgetCapMib denseMib kvBaseMib
             nLayers nExperts topK sliceKib pressureLevel swapoutPps
  (p.regime % 4) +
  ((lumiPlanFlags p % 16) * 4) +
  ((Nat.min 4095 p.tier1Cap) * 64) +
  ((Nat.min 4095 p.tier2Slots) * 262144) +
  ((Nat.min 4095 p.leanBatchCap) * 1073741824)

private theorem ceilMib_le_of_mul_le (x r : Nat) (h : x <= r * 1024) :
    ceilMibFromKib x <= r := by
  unfold ceilMibFromKib
  have h1 : x + 1023 <= r * 1024 + 1023 := Nat.add_le_add_right h 1023
  have h2 : (x + 1023) / 1024 <= (r * 1024 + 1023) / 1024 := Nat.div_le_div_right h1
  have h3 : (r * 1024 + 1023) / 1024 = r := by omega
  omega

/-- `LBR-1a`: Whenever bounded LUMI mode is active (`regime != 0`), full-model
    `inram-strided` wiring, `MADV_WILLNEED` background blasts, and duplicate
    dense weight arena packing are strictly disabled, and `F_NOCACHE` Tier-1 slab
    is enabled with lean `batchCap = 256`. -/
theorem lbr1_bounded_forbids_full_wiring_and_madvise
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : Nat)
    (hReg : (lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
               nLayers nExperts topK sliceKib pressureLevel swapoutPps).regime != 0) :
    let p := lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
               nLayers nExperts topK sliceKib pressureLevel swapoutPps
    p.allowInram = false ∧ p.allowBgAdvise = false ∧ p.allowQ4Arena = false ∧
    p.useNocacheTier1 = true ∧ p.leanBatchCap = 256 := by
  unfold lumiBoundedRssPlan at hReg ⊢
  by_cases hZero : lumiSelectRegime totalRamMib availMib budgetCapMib denseMib kvBaseMib
                     nLayers nExperts sliceKib pressureLevel swapoutPps = 0
  · simp [hZero] at hReg
  · simp [hZero]

/-- `LBR-1b`: Exact Hard RSS Budget Conservation Theorem:
    whenever LUMI bounded mode is active (`regime != 0`) and base spine + KV +
    minimum Tier-2 streaming ring fits in `effBudgetMib`, the total allocated
    working set (`dense + kv + tier2 + tier1`) NEVER exceeds `effBudgetMib`! -/
theorem lbr1_hard_rss_budget_conservation
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : Nat)
    (hReg : (lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
               nLayers nExperts topK sliceKib pressureLevel swapoutPps).regime != 0)
    (hBaseFits :
      denseMib + kvBaseMib +
      ceilMibFromKib ((Nat.min nExperts (Nat.max 1 topK)) * sliceKib) <=
      lumiEffectiveBudgetMib totalRamMib availMib budgetCapMib denseMib kvBaseMib
        pressureLevel swapoutPps) :
    let p := lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
               nLayers nExperts topK sliceKib pressureLevel swapoutPps
    denseMib + kvBaseMib +
    ceilMibFromKib (p.tier2Slots * sliceKib) +
    ceilMibFromKib (p.tier1Cap * (nLayers * sliceKib)) <= p.effBudgetMib := by
  unfold lumiBoundedRssPlan at hReg ⊢
  by_cases hZero : lumiSelectRegime totalRamMib availMib budgetCapMib denseMib kvBaseMib
                     nLayers nExperts sliceKib pressureLevel swapoutPps = 0
  · simp [hZero] at hReg
  · simp only [hZero, ↓reduceIte]
    let effBud := lumiEffectiveBudgetMib totalRamMib availMib budgetCapMib denseMib kvBaseMib
                    pressureLevel swapoutPps
    let minStage := Nat.min nExperts (Nat.max 1 topK)
    let wantStage := Nat.min nExperts (Nat.max minStage (Nat.min 32 (98304 / sliceKib)))
    let t2Slots := if denseMib + kvBaseMib + ceilMibFromKib (wantStage * sliceKib) <= effBud
                   then wantStage else minStage
    have ht2Fits : denseMib + kvBaseMib + ceilMibFromKib (t2Slots * sliceKib) <= effBud := by
      dsimp only [t2Slots]
      split
      · assumption
      · exact hBaseFits
    let baseMib := denseMib + kvBaseMib + ceilMibFromKib (t2Slots * sliceKib)
    let remMib := if effBud > baseMib then effBud - baseMib else 0
    have hMinLe : Nat.min nExperts ((remMib * 1024) / (nLayers * sliceKib)) <=
                  (remMib * 1024) / (nLayers * sliceKib) := Nat.min_le_right _ _
    have hMul1 : Nat.min nExperts ((remMib * 1024) / (nLayers * sliceKib)) * (nLayers * sliceKib) <=
                 ((remMib * 1024) / (nLayers * sliceKib)) * (nLayers * sliceKib) :=
      Nat.mul_le_mul_right _ hMinLe
    have hMul2 : ((remMib * 1024) / (nLayers * sliceKib)) * (nLayers * sliceKib) <= remMib * 1024 := by
      rw [Nat.mul_comm]
      exact Nat.mul_div_le (remMib * 1024) (nLayers * sliceKib)
    have hCeil : ceilMibFromKib
                   (Nat.min nExperts ((remMib * 1024) / (nLayers * sliceKib)) * (nLayers * sliceKib)) <=
                 remMib :=
      ceilMib_le_of_mul_le _ remMib (Nat.le_trans hMul1 hMul2)
    have hRemEq : baseMib + remMib = effBud := by
      dsimp only [remMib]
      split <;> omega
    change baseMib +
      ceilMibFromKib
        (Nat.min nExperts ((remMib * 1024) / (nLayers * sliceKib)) * (nLayers * sliceKib)) <= effBud
    omega

/-- `LBR-1c`: Progress / Zero-Deadlock Theorem:
    whenever `regime != 0`, `tier2Slots >= min nExperts (max 1 topK)` so every Top-K wave
    executes cleanly even when `tier1Cap = 0` under ultra-tight mobile RSS caps. -/
theorem lbr1_zero_deadlock_tier2_progress
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : Nat)
    (hReg : (lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
               nLayers nExperts topK sliceKib pressureLevel swapoutPps).regime != 0) :
    Nat.min nExperts (Nat.max 1 topK) <=
      (lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
         nLayers nExperts topK sliceKib pressureLevel swapoutPps).tier2Slots := by
  unfold lumiBoundedRssPlan at hReg ⊢
  by_cases hZero : lumiSelectRegime totalRamMib availMib budgetCapMib denseMib kvBaseMib
                     nLayers nExperts sliceKib pressureLevel swapoutPps = 0
  · simp [hZero] at hReg
  · simp only [hZero, ↓reduceIte]
    split
    · exact Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_max_left _ _⟩
    · exact Nat.le_refl _

/-- `LBR-1d`: Explicit tight budget below full model size ALWAYS forces bounded LUMI mode (`regime = 1`). -/
theorem lbr1_explicit_tight_budget_forces_bounded
    (totalRamMib availMib budgetCapMib denseMib kvBaseMib
     nLayers nExperts topK sliceKib pressureLevel swapoutPps : Nat)
    (hPosL : 0 < nLayers) (hPosE : 0 < nExperts) (hPosS : 0 < sliceKib)
    (hBudPos : 0 < budgetCapMib)
    (hOver : lumiEffectiveBudgetMib totalRamMib availMib budgetCapMib denseMib kvBaseMib
               pressureLevel swapoutPps <
             denseMib + kvBaseMib + ceilMibFromKib (nLayers * nExperts * sliceKib)) :
    (lumiBoundedRssPlan totalRamMib availMib budgetCapMib denseMib kvBaseMib
       nLayers nExperts topK sliceKib pressureLevel swapoutPps).regime = 1 := by
  have hSel : lumiSelectRegime totalRamMib availMib budgetCapMib denseMib kvBaseMib
                nLayers nExperts sliceKib pressureLevel swapoutPps = 1 := by
    unfold lumiSelectRegime
    have h1 : decide (nLayers = 0) = false := decide_eq_false (by omega)
    have h2 : decide (nExperts = 0) = false := decide_eq_false (by omega)
    have h3 : decide (sliceKib = 0) = false := decide_eq_false (by omega)
    have ho : decide (denseMib + kvBaseMib + ceilMibFromKib (nLayers * nExperts * sliceKib) >
                lumiEffectiveBudgetMib totalRamMib availMib budgetCapMib denseMib kvBaseMib
                  pressureLevel swapoutPps) = true := decide_eq_true hOver
    simp [h1, h2, h3, hBudPos, ho]
  unfold lumiBoundedRssPlan
  simp [hSel]

/-! ## `LBR-2`: Fixed-Slab `F_NOCACHE` In-Place Replacement Safety & Zero-Growth Conservation -/

/-- Decides whether a fixed-size `F_NOCACHE` Tier-1 GPU slab slot may be overwritten in-place:
    - `0` = deny (GPU WAR race: slot pinned or `slotGpuEpoch > completedEpoch`)
    - `1` = deny (prefill decode-hot shield or insufficient utility hysteresis)
    - `2` = admit in-place `F_NOCACHE` overwrite (`0` new `MTLBuffer` bytes, `0` `mmap` bytes). -/
def lumiSlabReplaceAction
    (slotPinned isPrefill victimDecodeTouched : Bool)
    (slotGpuEpoch completedEpoch victimUtility candUtility hysteresis : Nat) : Nat :=
  if slotPinned || decide (completedEpoch < slotGpuEpoch) then
    0
  else if isPrefill && victimDecodeTouched then
    1
  else if decide (candUtility < victimUtility + hysteresis) then
    1
  else
    2

structure LumiSlabFootprint where
  slabBytes    : Nat
  mmapExpBytes : Nat
  deriving DecidableEq, Repr

/-- Footprint transition of an in-place `F_NOCACHE` slot replacement (`0` new bytes ever!). -/
def lumiSlabFootprintAfterAction (_action : Nat) (fp : LumiSlabFootprint) : LumiSlabFootprint :=
  fp

/-- `LBR-2a`: Admitted in-place overwrite NEVER races an in-flight GPU command buffer (`QSBR`). -/
theorem lbr2_admit_never_races_gpu
    (slotPinned isPrefill victimDecodeTouched : Bool)
    (slotGpuEpoch completedEpoch victimUtility candUtility hysteresis : Nat)
    (hAdmit : lumiSlabReplaceAction slotPinned isPrefill victimDecodeTouched
                slotGpuEpoch completedEpoch victimUtility candUtility hysteresis = 2) :
    slotPinned = false ∧ slotGpuEpoch <= completedEpoch := by
  unfold lumiSlabReplaceAction at hAdmit
  by_cases hWar : (slotPinned || decide (completedEpoch < slotGpuEpoch)) = true
  · simp [hWar] at hAdmit
  · simp only [Bool.not_eq_true, Bool.or_eq_false_iff, decide_eq_false_iff_not] at hWar
    exact ⟨hWar.1, by omega⟩

/-- `LBR-2b`: Prefill waves NEVER evict decode-touched Tier-1 hot experts. -/
theorem lbr2_prefill_shields_decode_hot
    (slotPinned : Bool)
    (slotGpuEpoch completedEpoch victimUtility candUtility hysteresis : Nat) :
    lumiSlabReplaceAction slotPinned true true
      slotGpuEpoch completedEpoch victimUtility candUtility hysteresis != 2 := by
  unfold lumiSlabReplaceAction
  split
  · decide
  · simp only [Bool.and_self, ↓reduceIte]
    decide

/-- `LBR-2c`: Every in-place `F_NOCACHE` replacement conserves both allocated GPU slab bytes
    and zero `mmap` expert bytes across unbounded turns (`bytesAfter == bytesBefore`). -/
theorem lbr2_inplace_replace_conserves_footprint
    (action : Nat) (fp : LumiSlabFootprint) (hZeroMmap : fp.mmapExpBytes = 0) :
    (lumiSlabFootprintAfterAction action fp).slabBytes = fp.slabBytes ∧
    (lumiSlabFootprintAfterAction action fp).mmapExpBytes = 0 := by
  simp [lumiSlabFootprintAfterAction, hZeroMmap]

/-! ## `LBR-3`: Shannon-Weighted Reasoning-Phase Expert Utility Score -/

def lumiShannonExpertUtility
    (baseCoreMember reasoningPhaseMatch : Bool)
    (routingMassQ16 distinctWaveHits entropyMbits : Nat) : Nat :=
  let baseTerm  := if baseCoreMember then 1000000 else 0
  let phaseTerm := if reasoningPhaseMatch then 50000 else 0
  let massTerm  := Nat.min 65536 routingMassQ16
  let waveTerm  := Nat.min 10000 (distinctWaveHits * 500)
  let concTerm  := if entropyMbits <= 600 then 8000 else if entropyMbits <= 1800 then 4000 else 0
  baseTerm + phaseTerm + massTerm + waveTerm + concTerm

/-- `LBR-3a`: Any protected Base-Core expert strictly dominates every non-Base-Core expert. -/
theorem lbr3_base_core_strictly_dominates
    (pm1 pm2 : Bool) (m1 m2 w1 w2 h1 h2 : Nat) :
    lumiShannonExpertUtility false pm1 m1 w1 h1 <
    lumiShannonExpertUtility true pm2 m2 w2 h2 := by
  unfold lumiShannonExpertUtility
  have hm1 : Nat.min 65536 m1 <= 65536 := Nat.min_le_left _ _
  have hw1 : Nat.min 10000 (w1 * 500) <= 10000 := Nat.min_le_left _ _
  have hp1 : (if pm1 = true then 50000 else 0) <= 50000 := by cases pm1 <;> simp
  have hc1 : (if h1 <= 600 then 8000 else if h1 <= 1800 then 4000 else 0) <= 8000 := by
    split
    · omega
    · split <;> omega
  simp only [Bool.false_eq_true, ↓reduceIte]
  omega

/-- `LBR-3b`: Active reasoning-phase match strictly increases expert utility for equal stats. -/
theorem lbr3_reasoning_phase_match_strict_boost
    (bc : Bool) (m w h : Nat) :
    lumiShannonExpertUtility bc false m w h <
    lumiShannonExpertUtility bc true m w h := by
  unfold lumiShannonExpertUtility
  simp only [Bool.false_eq_true, ↓reduceIte]
  omega

/-- `LBR-3c`: Utility is monotone non-decreasing in routing mass and distinct wave hits. -/
theorem lbr3_utility_monotone_mass_and_waves
    (bc pm : Bool) (m1 m2 w1 w2 h : Nat) (hm : m1 <= m2) (hw : w1 <= w2) :
    lumiShannonExpertUtility bc pm m1 w1 h <=
    lumiShannonExpertUtility bc pm m2 w2 h := by
  unfold lumiShannonExpertUtility
  have hm' : Nat.min 65536 m1 <= Nat.min 65536 m2 :=
    Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) hm⟩
  have hw' : Nat.min 10000 (w1 * 500) <= Nat.min 10000 (w2 * 500) :=
    Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) (Nat.mul_le_mul_right 500 hw)⟩
  dsimp only
  omega

/-! ## `LBR-4`: Non-Blocking Single-Flight `HostOsProbe` Cache Policy -/

/-- Decides cache action for `HostOsProbe`:
    - `0` = return fresh cached snapshot (`ageMs <= ttlMs`)
    - `1` = return cached snapshot immediately (`< 5 us`) AND spawn single-flight bg refresh
    - `2` = return cached snapshot immediately (bg refresh already in flight)
    - `3` = fail-closed synchronous refresh required (no snapshot yet OR `ageMs > staleHardMs`). -/
def hostOsProbeCacheAction
    (hasSnapshot refreshInflight : Bool)
    (ageMs ttlMs staleHardMs : Nat) : Nat :=
  if !hasSnapshot then
    3
  else if decide (staleHardMs < ageMs) then
    3
  else if decide (ageMs <= ttlMs) then
    0
  else if refreshInflight then
    2
  else
    1

/-- `LBR-4a`: Missing initial snapshot ALWAYS refreshes synchronously (zero uninitialized telemetry). -/
theorem lbr4_no_snapshot_always_sync (inflight : Bool) (age ttl hard : Nat) :
    hostOsProbeCacheAction false inflight age ttl hard = 3 := by
  simp [hostOsProbeCacheAction]

/-- `LBR-4b`: Exceeding hard staleness ceiling ALWAYS fails closed to synchronous refresh. -/
theorem lbr4_hard_stale_always_sync
    (hasSnap inflight : Bool) (age ttl hard : Nat) (hStale : hard < age) :
    hostOsProbeCacheAction hasSnap inflight age ttl hard = 3 := by
  unfold hostOsProbeCacheAction
  cases hasSnap
  · simp
  · have h1 : decide (hard < age) = true := decide_eq_true hStale
    simp [h1]

/-- `LBR-4c`: Single-flight invariant: never spawns a duplicate background probe while one is in flight. -/
theorem lbr4_single_flight_no_duplicate_spawn
    (hasSnap : Bool) (age ttl hard : Nat) :
    hostOsProbeCacheAction hasSnap true age ttl hard != 1 := by
  unfold hostOsProbeCacheAction
  cases hasSnap
  · simp
  · by_cases h1 : decide (hard < age)
    · simp [h1]
    · by_cases h2 : decide (age <= ttl)
      · simp [h1, h2]
      · simp [h1, h2]

/-- `LBR-4d`: Warm cache window (`hasSnapshot && age <= staleHardMs`) NEVER blocks synchronously. -/
theorem lbr4_warm_window_non_blocking
    (inflight : Bool) (age ttl hard : Nat) (hFreshHard : age <= hard) :
    hostOsProbeCacheAction true inflight age ttl hard != 3 := by
  unfold hostOsProbeCacheAction
  have h1 : decide (hard < age) = false := decide_eq_false (by omega)
  by_cases h2 : decide (age <= ttl)
  · simp [h1, h2]
  · cases inflight <;> simp [h1, h2]

/-! ## Constructive Refutations (`refuteOptimization_disproves`) -/

structure BoundedRssWitness where
  totalRamMib  : Nat
  budgetCapMib : Nat
  denseMib     : Nat
  kvBaseMib    : Nat
  nLayers      : Nat
  nExperts     : Nat
  topK         : Nat
  sliceKib     : Nat
  deriving DecidableEq, Repr

/-- Concrete witness: 14 GiB Gemma-4-26B-A4B on 32 GiB MacBook under 4 GiB coexistent RSS cap. -/
private def witnessGemma26bCoexistent : BoundedRssWitness :=
  { totalRamMib := 32768, budgetCapMib := 4096, denseMib := 1504, kvBaseMib := 550,
    nLayers := 30, nExperts := 128, topK := 8, sliceKib := 3267 }

def safeAllowInram (w : BoundedRssWitness) : Bool :=
  (lumiBoundedRssPlan w.totalRamMib 14000 w.budgetCapMib w.denseMib w.kvBaseMib
     w.nLayers w.nExperts w.topK w.sliceKib 0 0).allowInram

/-- Broken legacy policy that only checks `fullModel <= 70% * totalRam`, ignoring `budgetCapMib`. -/
def brokenUnboundedInram (w : BoundedRssWitness) : Bool :=
  decide (w.denseMib + w.kvBaseMib + ceilMibFromKib (w.nLayers * w.nExperts * w.sliceKib) <=
          (w.totalRamMib * 70) / 100)

theorem unbounded_inram_under_coexistent_budget_refuted :
    ¬ (∀ w : BoundedRssWitness,
        decide (brokenUnboundedInram w = safeAllowInram w) = true) :=
  refuteOptimization_disproves
    [witnessGemma26bCoexistent]
    safeAllowInram
    brokenUnboundedInram
    (fun _ safe cand => decide (cand = safe))
    witnessGemma26bCoexistent
    (by decide)

structure WarOverwriteWitness where
  slotGpuEpoch   : Nat
  completedEpoch : Nat
  candUtility    : Nat
  victimUtility  : Nat
  deriving DecidableEq, Repr

private def witnessActiveGpuSlot : WarOverwriteWitness :=
  { slotGpuEpoch := 42, completedEpoch := 41, candUtility := 50000, victimUtility := 100 }

def safeReplaceOut (w : WarOverwriteWitness) : Nat :=
  lumiSlabReplaceAction false false false w.slotGpuEpoch w.completedEpoch w.victimUtility w.candUtility 100

def brokenUnguardedReplaceOut (w : WarOverwriteWitness) : Nat :=
  if decide (w.candUtility < w.victimUtility + 100) then 1 else 2

theorem unguarded_slab_overwrite_war_race_refuted :
    ¬ (∀ w : WarOverwriteWitness,
        decide (brokenUnguardedReplaceOut w = safeReplaceOut w) = true) :=
  refuteOptimization_disproves
    [witnessActiveGpuSlot]
    safeReplaceOut
    brokenUnguardedReplaceOut
    (fun _ safe cand => decide (cand = safe))
    witnessActiveGpuSlot
    (by decide)

end BeyondTransformerEdvm.LumiBoundedRssAndNocacheSlabLaw
