/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Verification of Live Interactive Sparse-MoE Chat Wave Convergence
(`dev/proofs/lean/ChatWaveConvergenceSafety.lean`).

Unbounded universal safety theorems (`LCC-1..8`) and constructive adversarial
counterexample refutations (`[RED-NEG-LCC-1..8]`) bound 1-to-1 to:
  - `std/algorithms/wave-residency-convergence.ss`
  - `profiles/inference/chat-wave-convergence.ss`
  - `profiles/inference/specs/chat-wave-convergence-default.json`
  - `kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-multiquant-tiles.ss`

Zero `sorry`, zero `axiom`, `-DwarningAsError=true`.
-/

namespace Kontinuum.ChatWaveConvergence

/-! ## 1. Unbounded Mathematical Models of SSOT Policy (`LCC-1..8`) -/

def defaultExactMinCapPct : Nat := 75
def defaultBklSingleCbMinCapPct : Nat := 32
def defaultPrefillColdUnionCap : Nat := 6
def defaultPrefillChunkCapPrewired : Nat := 512
def defaultBklFloorQ16 : Nat := 39322
def defaultArgmaxFloorQ16 : Nat := 52429
def defaultZeroUlpFloorQ16 : Nat := 65536
def defaultSpecMinDraftLenBkl : Nat := 2
def defaultEnvCleanSharePct : Nat := 82
def defaultEnvWarnSharePct : Nat := 72
def defaultEnvOsSafetyFloorMib : Nat := 3072
def defaultBreakerHeadroomMib : Nat := 1024

/-- JSON-Prototype parameter contract validity predicate (`wave-residency-convergence-spec-valid?`). -/
def lccSpecValid
    (exactMinPct bklMinPct coldUnionCap pfChunkCap specMinDl
     cleanSharePct warnSharePct osFloorMib brkHeadroomMib : Nat) : Bool :=
  exactMinPct >= 50 && exactMinPct <= 100 &&
  bklMinPct >= 25 && bklMinPct <= exactMinPct &&
  coldUnionCap >= 2 && coldUnionCap <= 48 &&
  pfChunkCap >= 64 && pfChunkCap <= 1024 &&
  specMinDl >= 1 && specMinDl <= 8 &&
  cleanSharePct >= 50 && cleanSharePct <= 82 &&
  warnSharePct >= 40 && warnSharePct <= cleanSharePct &&
  osFloorMib >= 2048 && osFloorMib <= 8192 &&
  brkHeadroomMib >= 512 && brkHeadroomMib <= 4096

/-- `LCC-1`: Tight-UMA Pre-Wired Slab Bridge Coupling Guard (`live-slab-bridge-coupling-admissible?`). -/
def slabBridgeCouplingAdmissible
    (capPerLayer nExperts callerFloorRank exactMinPct : Nat) : Bool :=
  let effPct := max 50 (min 100 exactMinPct)
  callerFloorRank >= 1 || nExperts == 0 || capPerLayer * 100 >= nExperts * effPct

/-- `LCC-2`: Certificate-Stratified Single-CB Admission (`live-single-cb-b1-cert-admissible?`). -/
def singleCbB1CertAdmissible
    (batch capPerLayer nExperts floorQ16 bklMinPct exactMinPct : Nat) : Bool :=
  if batch < 1 || batch > 16 || nExperts == 0 || capPerLayer == 0 then
    false
  else
    let reqPct :=
      if batch > 1 then 25
      else if floorQ16 <= defaultBklFloorQ16 then max 25 (min 100 bklMinPct)
      else max 50 (min 100 exactMinPct)
    capPerLayer * 100 >= nExperts * reqPct

/-- `LCC-2b`: Single-CB Mode A (Full-30 1-CB + Fused Q6_K Pruner) Promotion Guard. -/
def singleCbModeACertAdmissible
    (batch capPerLayer nExperts floorQ16 : Nat)
    (canSplit : Bool)
    (consecClean promoteConsec bklMinPct exactMinPct : Nat) : Bool :=
  if batch > 8 then
    true
  else if batch == 1 then
    let needConsec :=
      if floorQ16 <= defaultBklFloorQ16 then 1 else max 1 promoteConsec
    singleCbB1CertAdmissible 1 capPerLayer nExperts floorQ16 bklMinPct exactMinPct &&
    ((!canSplit) || consecClean >= needConsec)
  else
    false

/-- `LCC-2c`: Harmonized GPU `mg_moe_gu_ind` Resident-Mass Predicate (`q4_k` / `q4_0`).
    Models integer-scaled weights `resW`, `totW` with `fl = floorQ16`. -/
def gpuIndMoeAdmit
    (fl actK resK kMin resW totW : Nat)
    (isRoot top1Res : Bool) : Bool :=
  if fl >= defaultZeroUlpFloorQ16 then
    actK > 0 && resK == actK
  else
    let flAdmit := if fl >= defaultArgmaxFloorQ16 then fl else if fl >= 42598 then (if isRoot then 39322 else fl / 2) else if isRoot then 32768 else fl / 2
    let kAdmit := if fl >= defaultArgmaxFloorQ16 then kMin else if isRoot then (if kMin > 1 then kMin - 1 else 1) else 1
    let t1Ok := if isRoot then top1Res else true
    let bklMass := fl < 42598 && resK >= kMin && totW > 0 && resW * 65536 >= totW * fl
    bklMass || (t1Ok && resK >= kAdmit && resK > 0 && totW > 0 && resW * 65536 >= totW * flAdmit)

/-- `LCC-3a`: Pure-GQA Anchor Split Elimination (`live-prefill-gqa-anchor-split-needed?`). -/
def prefillGqaAnchorSplitNeeded (hasRecurrent : Bool) : Bool := hasRecurrent

/-- `LCC-3b`: Nominal Prefill Chunk Cap (`live-prefill-effective-chunk-cap`). -/
def prefillEffectiveChunkCap
    (prewiredMoe nominal : Bool) (promptTokens prewiredHi : Nat) : Nat :=
  if !nominal then 64
  else
    let hi := if prewiredMoe then max 64 (min 1024 prewiredHi) else 512
    max 64 (min hi (max 64 promptTokens))

/-- `LCC-3c`: Cold-Boot-Safe Bulk Prefill Union Compaction Admissibility.
    Forbids bulk cold-union squeezing during cold boot (`liveN < min(cap, 24)`)
    and under `ZeroUlpExact` (`floorQ16 >= 65536`). -/
def prefillUnionCompactAdmissible
    (isPrefill : Bool) (batch floorQ16 liveN cap : Nat) : Bool :=
  isPrefill && batch >= 2 && floorQ16 < defaultZeroUlpFloorQ16 && liveN >= min cap 24

/-- `LCC-4`: Multi-Turn Folded-Prefix Subset Stability (`live-fold-reuse-cached-prefix?`). -/
def foldReuseCachedPrefix
    (hasCached : Bool) (prevMountedIds newSeeds : List Nat) : Bool :=
  hasCached && !prevMountedIds.isEmpty && !newSeeds.isEmpty &&
  newSeeds.all (fun s => prevMountedIds.contains s)

/-- `LCC-6`: Exact Hardware `R_trip(H)` Watermark (matching `AdaptiveResidencyCircuitBreakerSafety`). -/
def hardwareRTripMib (totalRamMib : Nat) : Nat :=
  let raw := 1024 + 28 * Nat.sqrt totalRamMib
  let lo := totalRamMib / 16
  let hi := (40 * totalRamMib) / 100
  let ros := min hi (max lo raw)
  ros / 2

/-- `LCC-6`: Scale-Invariant Breaker-Harmonic Adaptive Envelope Budget (`live-adaptive-envelope-budget-mib`). -/
def adaptiveEnvelopeBudgetMib
    (totalRamMib effectiveAvailMib antiSwapMarginMib hostUmaCapMib um2aFloorMib
     kernelPressure swapoutRate cleanSharePct warnSharePct osSafetyFloorMib breakerHeadroomMib : Nat) : Nat :=
  if kernelPressure >= 2 || swapoutRate > 0 then
    min hostUmaCapMib um2aFloorMib
  else
    let rTrip := hardwareRTripMib totalRamMib
    let brkRes := rTrip + max 512 breakerHeadroomMib
    let reserve := max antiSwapMarginMib (max (max 2048 osSafetyFloorMib) brkRes)
    let osBound := effectiveAvailMib - reserve
    let pct :=
      if kernelPressure == 0 then min 82 (max 50 cleanSharePct)
      else min 70 (max 40 warnSharePct)
    let share := (effectiveAvailMib * pct) / 100
    let target := max um2aFloorMib (min share osBound)
    min hostUmaCapMib (min osBound target)

/-- `LCC-7a`: Zero-Stall Prefill-to-Decode Mid-Turn Swap Gate (`live-handoff-midturn-swap-admissible?`). -/
def handoffMidturnSwapAdmissible (shiftArmed : Bool) (floorQ16 : Nat) : Bool :=
  shiftArmed && floorQ16 >= defaultZeroUlpFloorQ16

/-- `LCC-7b`: Zero-Hole Topic-Shift Pre-Prefill Reclaim Gate (`live-topic-shift-reclaim-admissible?`). -/
def topicShiftReclaimAdmissible (doShift : Bool) (floorQ16 : Nat) : Bool :=
  doShift && floorQ16 >= defaultZeroUlpFloorQ16

/-- `LCC-8`: Active-Wave Free-Slot Fill Freeze (`live-active-wave-free-fill-admissible?`). -/
def activeWaveFreeFillAdmissible
    (isPrefill : Bool) (rawHits liveN cap probationReserve : Nat) : Bool :=
  if !isPrefill then
    liveN < min cap 36
  else
    let warmFloor := min cap 24
    liveN < warmFloor && rawHits >= 2 && liveN < max (cap / 2) (cap - probationReserve)

/-! ## 2. Unbounded Universal Safety Theorems (`LCC-1..8`) -/

/-- Default JSON-Prototype spec satisfies all Lean 4 contract bounds. -/
theorem lcc_default_spec_valid :
    lccSpecValid
      defaultExactMinCapPct defaultBklSingleCbMinCapPct defaultPrefillColdUnionCap
      defaultPrefillChunkCapPrewired defaultSpecMinDraftLenBkl
      defaultEnvCleanSharePct defaultEnvWarnSharePct
      defaultEnvOsSafetyFloorMib defaultBreakerHeadroomMib = true := by
  native_decide

/-- `LCC-1a`: Tight UMA under `BoundedKl` (`rank = 0`) is strictly decoupled from `ZeroUlpExact` bridge snaps. -/
theorem lcc1_tight_uma_bkl_decouples
    (cap E exactMinPct : Nat)
    (hE : E > 0)
    (hPctLo : exactMinPct >= 50)
    (hPctHi : exactMinPct <= 100)
    (hTight : cap * 100 < E * exactMinPct) :
    slabBridgeCouplingAdmissible cap E 0 exactMinPct = false := by
  unfold slabBridgeCouplingAdmissible
  have hEff : max 50 (min 100 exactMinPct) = exactMinPct := by omega
  rw [hEff]
  have hEne : (E == 0) = false := by
    cases E with
    | zero => omega
    | succ _ => rfl
  have hLt : (cap * 100 >= E * exactMinPct) = false := by
    simp [Nat.not_le.mpr hTight]
  simp [hEne, hLt]

/-- `LCC-1b`: Strict callers (`callerFloorRank >= 1`) ALWAYS retain full bridge coupling. -/
theorem lcc1_strict_caller_always_coupled
    (cap E rank exactMinPct : Nat) (hRank : rank >= 1) :
    slabBridgeCouplingAdmissible cap E rank exactMinPct = true := by
  unfold slabBridgeCouplingAdmissible
  have hGe : (rank >= 1) = true := by simp [hRank]
  simp [hGe]

/-- `LCC-2a`: Under `ArgmaxInvariant` / `ZeroUlpExact` (`floorQ16 > 39322`), `B = 1` Single-CB
    strictly requires `cap * 100 >= E * exactMinPct` (honoring `[RED-NEG-R4]`). -/
theorem lcc2_strict_cert_requires_exact_cap
    (cap E floorQ16 bklMinPct exactMinPct : Nat)
    (hFloor : floorQ16 > defaultBklFloorQ16)
    (hExactLo : exactMinPct >= 50) (hExactHi : exactMinPct <= 100)
    (hAdmit : singleCbB1CertAdmissible 1 cap E floorQ16 bklMinPct exactMinPct = true) :
    cap * 100 >= E * exactMinPct := by
  unfold singleCbB1CertAdmissible at hAdmit
  have hNotLe : ¬(floorQ16 <= defaultBklFloorQ16) := by omega
  have hEff : max 50 (min 100 exactMinPct) = exactMinPct := by omega
  simp [hNotLe, hEff] at hAdmit
  exact hAdmit.2

/-- `LCC-2b`: Under `BoundedKl`, Mode A promotes after `1` clean wave once `cap * 100 >= E * 40`. -/
theorem lcc2_bkl_mode_a_unlocks_at_40pct
    (cap E floorQ16 consecClean : Nat)
    (hE : E > 0) (hCap : cap > 0)
    (hFloor : floorQ16 <= defaultBklFloorQ16)
    (hRes : cap * 100 >= E * 40)
    (hClean : consecClean >= 1) :
    singleCbModeACertAdmissible 1 cap E floorQ16 true consecClean 2 40 75 = true := by
  unfold singleCbModeACertAdmissible singleCbB1CertAdmissible
  have hEne : (E == 0) = false := by cases E with | zero => omega | succ _ => rfl
  have hCne : (cap == 0) = false := by cases cap with | zero => omega | succ _ => rfl
  simp [hFloor, hEne, hCne, hRes, hClean]

/-- `LCC-2c`: Harmonized GPU `mg_moe_gu_ind` under `ZeroUlpExact` admits ONLY when all active experts are resident. -/
theorem lcc2_gpu_ind_zero_ulp_exact_requires_all_resident
    (fl actK resK kMin resW totW : Nat) (isRoot top1Res : Bool)
    (hFl : fl >= defaultZeroUlpFloorQ16)
    (hAdmit : gpuIndMoeAdmit fl actK resK kMin resW totW isRoot top1Res = true) :
    actK > 0 ∧ resK = actK := by
  unfold gpuIndMoeAdmit at hAdmit
  simp [hFl] at hAdmit
  exact hAdmit

/-- `LCC-2d`: Harmonized GPU `mg_moe_gu_ind` under `ArgmaxInvariant` (`52429 <= fl < 65536`)
    on root row strictly requires `top1Res = true` AND `resW * 65536 >= totW * fl`. -/
theorem lcc2_gpu_ind_argmax_requires_top1_and_floor
    (fl actK resK kMin resW totW : Nat) (top1Res : Bool)
    (hLo : fl >= defaultArgmaxFloorQ16) (hHi : fl < defaultZeroUlpFloorQ16)
    (hAdmit : gpuIndMoeAdmit fl actK resK kMin resW totW true top1Res = true) :
    top1Res = true ∧ resW * 65536 >= totW * fl := by
  unfold gpuIndMoeAdmit at hAdmit
  have hNotZ : ¬(fl >= defaultZeroUlpFloorQ16) := by omega
  have hNotBkl : ¬(fl < 42598) := by
    unfold defaultArgmaxFloorQ16 at hLo
    omega
  simp [hNotZ, hLo, hNotBkl] at hAdmit
  exact ⟨hAdmit.1.1.1.1, hAdmit.2⟩

/-- `LCC-2d2`: Root `B = 1` Top-1 protection (`42598 <= fl < 65536`, including `45430`)
    strictly requires `top1Res = true` on root row `b = 0` (zero Top-1 drops in 1-CB!). -/
theorem lcc2_gpu_ind_b1_requires_top1
    (fl actK resK kMin resW totW : Nat) (top1Res : Bool)
    (hLo : fl >= 42598) (hHi : fl < defaultZeroUlpFloorQ16)
    (hAdmit : gpuIndMoeAdmit fl actK resK kMin resW totW true top1Res = true) :
    top1Res = true := by
  unfold gpuIndMoeAdmit at hAdmit
  have hNotZ : ¬(fl >= defaultZeroUlpFloorQ16) := by omega
  have hNotBkl : ¬(fl < 42598) := by omega
  simp [hNotZ, hNotBkl] at hAdmit
  exact hAdmit.1.1.1.1

/-- `LCC-2e`: Harmonized GPU `mg_moe_gu_ind` under think/spec `BoundedKl` (`fl < 42598`) unconditionally
    admits resident-only execution whenever `resK >= kMin` and `resW * 65536 >= totW * fl`,
    eliminating false-positive superblock rollbacks even when `top1Res = false`. -/
theorem lcc2_gpu_ind_bkl_resident_mass_eliminates_false_miss
    (fl actK resK kMin resW totW : Nat) (isRoot top1Res : Bool)
    (hFl : fl < 42598)
    (hK : resK >= kMin)
    (hTot : totW > 0)
    (hMass : resW * 65536 >= totW * fl) :
    gpuIndMoeAdmit fl actK resK kMin resW totW isRoot top1Res = true := by
  unfold gpuIndMoeAdmit
  have hNotZ : ¬(fl >= defaultZeroUlpFloorQ16) := by
    unfold defaultZeroUlpFloorQ16
    omega
  simp [hNotZ, hFl, hK, hTot, hMass]

/-- `LCC-3a`: Pure-GQA models (`hasRecurrent = false`) never perform redundant mid-prompt anchor splits. -/
theorem lcc3_gqa_eliminates_anchor_split :
    prefillGqaAnchorSplitNeeded false = false := rfl

/-- `LCC-3b`: Non-nominal OS pressure fails closed to chunk cap `64`. -/
theorem lcc3_non_nominal_chunk_fails_closed
    (prewiredMoe : Bool) (promptTokens prewiredHi : Nat) :
    prefillEffectiveChunkCap prewiredMoe false promptTokens prewiredHi = 64 := rfl

/-- `LCC-3c`: Cold-boot prefill (`liveN < min(cap, 24)`) NEVER runs bulk cold-union compaction. -/
theorem lcc3_cold_boot_forbids_bulk_compact
    (batch floorQ16 liveN cap : Nat) (hCold : liveN < min cap 24) :
    prefillUnionCompactAdmissible true batch floorQ16 liveN cap = false := by
  unfold prefillUnionCompactAdmissible
  have hNotGe : ¬(liveN >= min cap 24) := by omega
  simp [hNotGe]

/-- `LCC-3d`: `ZeroUlpExact` prefill (`floorQ16 >= 65536`) NEVER runs bulk cold-union compaction. -/
theorem lcc3_zero_ulp_forbids_bulk_compact
    (batch floorQ16 liveN cap : Nat) (hExact : floorQ16 >= defaultZeroUlpFloorQ16) :
    prefillUnionCompactAdmissible true batch floorQ16 liveN cap = false := by
  unfold prefillUnionCompactAdmissible
  have hNotLt : ¬(floorQ16 < defaultZeroUlpFloorQ16) := by omega
  simp [hNotLt]

/-- `LCC-4`: Cached folded-prefix reuse guarantees EVERY new focal seed is already mounted. -/
theorem lcc4_fold_prefix_reuse_preserves_all_seeds
    (prevMounted newSeeds : List Nat) (s : Nat)
    (hReuse : foldReuseCachedPrefix true prevMounted newSeeds = true)
    (hIn : s ∈ newSeeds) :
    prevMounted.contains s = true := by
  unfold foldReuseCachedPrefix at hReuse
  simp only [Bool.and_eq_true, List.all_eq_true] at hReuse
  exact hReuse.2 s hIn

/-- `LCC-6a`: Critical kernel pressure (`>= 2`) or ANY active swapout (`> 0`) fails closed to `min(hcap, flr)`. -/
theorem lcc6_critical_or_swap_fails_closed
    (tram eavail margin hcap flr press swp cs ws osf bhr : Nat)
    (hCrit : press >= 2 ∨ swp > 0) :
    adaptiveEnvelopeBudgetMib tram eavail margin hcap flr press swp cs ws osf bhr = min hcap flr := by
  unfold adaptiveEnvelopeBudgetMib
  rcases hCrit with hP | hS
  · have hC : (press >= 2 || swp > 0) = true := by simp [hP]
    simp [hC]
  · have hC : (press >= 2 || swp > 0) = true := by simp [hS]
    simp [hC]

/-- `LCC-6b`: Breaker-harmonic envelope budget NEVER exceeds `hcap` AND strictly reserves
    `max(antiSwapMargin, max(max(2048, osFloor), R_trip(tram) + max(512, brkHeadroom)))`,
    preventing `ResidencyCircuitBreaker` `memory-floor` self-trips! -/
theorem lcc6_breaker_harmonic_reserve_no_self_trip
    (tram eavail margin hcap flr press swp cs ws osf bhr : Nat)
    (hClean : press < 2 ∧ swp = 0) :
    let res := max margin (max (max 2048 osf) (hardwareRTripMib tram + max 512 bhr))
    let b := adaptiveEnvelopeBudgetMib tram eavail margin hcap flr press swp cs ws osf bhr
    b <= hcap ∧ b <= eavail - res := by
  unfold adaptiveEnvelopeBudgetMib
  have hNotCrit : (press >= 2 || swp > 0) = false := by
    have h1 : ¬(press >= 2) := by omega
    have h2 : ¬(swp > 0) := by omega
    simp [h1, h2]
  simp only [hNotCrit, Bool.false_eq_true, ↓reduceIte]
  constructor
  · exact Nat.min_le_left _ _
  · exact Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _)

/-- `LCC-7a`: Under `BoundedKl` (`floorQ16 < 65536`), mid-turn handoff eviction swaps are strictly forbidden. -/
theorem lcc7a_bkl_forbids_midturn_handoff_swap
    (shiftArmed : Bool) (floorQ16 : Nat) (hBkl : floorQ16 < defaultZeroUlpFloorQ16) :
    handoffMidturnSwapAdmissible shiftArmed floorQ16 = false := by
  unfold handoffMidturnSwapAdmissible
  have hNot : ¬(floorQ16 >= defaultZeroUlpFloorQ16) := by omega
  simp [hNot]

/-- `LCC-7b`: Under `BoundedKl` (`floorQ16 < 65536`), pre-prefill topic-shift slot unbinds are strictly forbidden. -/
theorem lcc7b_bkl_forbids_topic_shift_hole_reclaim
    (doShift : Bool) (floorQ16 : Nat) (hBkl : floorQ16 < defaultZeroUlpFloorQ16) :
    topicShiftReclaimAdmissible doShift floorQ16 = false := by
  unfold topicShiftReclaimAdmissible
  have hNot : ¬(floorQ16 >= defaultZeroUlpFloorQ16) := by omega
  simp [hNot]

/-- `LCC-8a`: Once warmed (`liveN >= min(cap, 24)`), active prefill waves NEVER issue synchronous `bit-62` free fills. -/
theorem lcc8a_prefill_free_fill_freezes_at_warm_floor
    (rawHits liveN cap probRes : Nat) (hWarm : liveN >= min cap 24) :
    activeWaveFreeFillAdmissible true rawHits liveN cap probRes = false := by
  unfold activeWaveFreeFillAdmissible
  have hNotLt : ¬(liveN < min cap 24) := by omega
  simp [hNotLt]

/-- `LCC-8b`: Once warmed (`liveN >= min(cap, 36)`), active decode waves NEVER issue synchronous `bit-62` free fills. -/
theorem lcc8b_decode_free_fill_freezes_at_36
    (rawHits liveN cap probRes : Nat) (hWarm : liveN >= min cap 36) :
    activeWaveFreeFillAdmissible false rawHits liveN cap probRes = false := by
  unfold activeWaveFreeFillAdmissible
  have hNotLt : ¬(liveN < min cap 36) := by omega
  simp [hNotLt]

/-! ## 3. Constructive Adversarial Counterexample Refutations (`[RED-NEG-LCC-1..8]`) -/

/-- `[RED-NEG-LCC-1]`: Tight-UMA `cap=55/128` under `BoundedKl` (`rank=0`) CANNOT couple into `ZeroUlpExact` bridge. -/
theorem red_neg_lcc1_tight_uma_snap_refuted :
    slabBridgeCouplingAdmissible 55 128 0 75 = false := by
  native_decide

/-- `[RED-NEG-LCC-2]`: `ArgmaxInvariant` (`floor=52431`) at `cap=58/128` CANNOT enter Single-CB (`[RED-NEG-R4]`). -/
theorem red_neg_lcc2_argmax_low_cap_single_cb_refuted :
    singleCbB1CertAdmissible 1 58 128 52431 40 75 = false := by
  native_decide

/-- `[RED-NEG-LCC-2b]`: Harmonized GPU `mg_moe_gu_ind` admits `BoundedKl` `resK=4, resW=65%, top1Res=false`
    (eliminating false-positive superblock rollback) while STILL rejecting `ArgmaxInvariant` `top1Res=false`! -/
theorem red_neg_lcc2b_gpu_ind_bkl_vs_argmax_separation :
    gpuIndMoeAdmit 39322 8 4 3 65 100 true false = true ∧
    gpuIndMoeAdmit 52429 8 4 3 85 100 true false = false := by
  native_decide

/-- `[RED-NEG-LCC-2c]`: Root `B = 1` Top-1 protection (`fl >= 42598`, e.g. `45430`)
    STRICTLY rejects Top-1 drops and sub-60% mass while admitting Top-1-resident `>= 60%` `1-CB`! -/
theorem red_neg_lcc2c_gpu_ind_b1_top1_drop_refuted :
    gpuIndMoeAdmit 45430 8 7 3 80 100 true false = false ∧
    gpuIndMoeAdmit 45430 8 4 3 55 100 true true = false ∧
    gpuIndMoeAdmit 45430 8 4 3 62 100 true true = true := by
  native_decide

/-- `[RED-NEG-LCC-3]`: Cold-boot Turn 1 (`liveN=0, cap=64`) CANNOT compact bulk prefill to 6 cold experts
    (refutes the real cold-boot KV corruption counterexample). -/
theorem red_neg_lcc3_cold_boot_compact_refuted :
    prefillUnionCompactAdmissible true 44 39322 0 64 = false := by
  native_decide

/-- `[RED-NEG-LCC-4]`: Turn 2 querying a new needle section `99` NOT in `prevMounted = [0, 32]`
    CANNOT reuse Turn 1's stale folded prefix. -/
theorem red_neg_lcc4_disjoint_seed_reuse_refuted :
    foldReuseCachedPrefix true [0, 32] [32, 99] = false := by
  native_decide

/-- `[RED-NEG-LCC-6]`: Active swapout (`swapoutRate = 1`) fails closed to `um2aFloor`, AND
    on 32 GiB (`32768 MiB`) with `eavail = 12350 MiB`, budget strictly leaves `>= R_trip(32768) + 1024 = 4070 MiB` free! -/
theorem red_neg_lcc6_swapout_and_breaker_reserve_refuted :
    adaptiveEnvelopeBudgetMib 32768 12350 1638 21300 4200 0 1 76 60 3072 1024 = 4200 ∧
    hardwareRTripMib 32768 = 3046 ∧
    adaptiveEnvelopeBudgetMib 32768 12350 1638 21300 4200 0 0 76 60 3072 1024 = 8280 ∧
    12350 - adaptiveEnvelopeBudgetMib 32768 12350 1638 21300 4200 0 0 76 60 3072 1024 >= 4070 := by
  native_decide

/-- `[RED-NEG-LCC-7]`: Under `BoundedKl` (`floor=39322`), BOTH mid-turn handoff eviction swaps
    AND pre-prefill 150-slot topic-shift unbinds are strictly rejected! -/
theorem red_neg_lcc7_bkl_midturn_swap_and_topic_hole_refuted :
    handoffMidturnSwapAdmissible true 39322 = false ∧
    topicShiftReclaimAdmissible true 39322 = false := by
  native_decide

/-- `[RED-NEG-LCC-8]`: Warm decode wave (`liveN=40, cap=64`) strictly rejects synchronous `bit-62` free fill
    (refutes the real 187 ms mid-decode stall counterexample). -/
theorem red_neg_lcc8_mid_decode_fill_stall_refuted :
    activeWaveFreeFillAdmissible false 1 40 64 2 = false ∧
    activeWaveFreeFillAdmissible true 4 24 64 2 = false := by
  native_decide

end Kontinuum.ChatWaveConvergence
