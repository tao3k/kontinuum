/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of Prefetch-Preserving Multi-Aux Graft Arbitration,
  Topological Tree Spine-Capacity Right-Censoring, Spine-Preserving Fork
  Allocation, Probation-Preserving Adaptive Eblk Wakeup, and Vectorized
  BF16 Ground Max-Chunk-4 Striping.

  Pure constructive Lean 4 proofs matching the Tier-1 `Std.Decoding` SSOT.
-/

namespace ShannonEntropyBpat.PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeup

-- ---------------------------------------------------------------------------
-- Part 1: Prefetch-Preserving Multi-Aux Graft Arbitration
-- ---------------------------------------------------------------------------

/--
  Pure arbitration law deciding whether an auxiliary drafter (`epistemic-ctx`,
  `suffix`, `trace-jit`, or soft-shadow grammar) may solo-preempt `DFlash`.
  When `DFlash` is active, not in cooldown, and already has a valid in-flight
  prefetched GPU diffusion (`dfPfHit = true`), any sub-capacity auxiliary
  branch (`auxN < dfCap`) defers to `DFlash` so the already-paid GPU diffusion
  is harvested with zero extra launch cost and the auxiliary branch is grafted
  as a disjoint `0-ULP` sibling inside `dfCap`.
-/
def stdDecodingAuxPreemptDflashAdmissible
    (auxN dfCap : Nat)
    (dfOn dfPfHit dfNotInCooldown auxCand : Bool) : Bool :=
  if !auxCand then false
  else if dfOn && dfPfHit && dfNotInCooldown && auxN < dfCap then false
  else true

theorem aux_preempt_false_when_not_cand
    (auxN dfCap : Nat) (dfOn dfPfHit dfNotInCooldown : Bool) :
    stdDecodingAuxPreemptDflashAdmissible auxN dfCap dfOn dfPfHit dfNotInCooldown false = false := by
  simp [stdDecodingAuxPreemptDflashAdmissible]

theorem aux_preempt_preserves_live_prefetch_subcap
    (auxN dfCap : Nat) (auxCand : Bool) (hLt : auxN < dfCap) :
    stdDecodingAuxPreemptDflashAdmissible auxN dfCap true true true auxCand = false := by
  cases auxCand <;> simp [stdDecodingAuxPreemptDflashAdmissible, hLt]

theorem aux_preempt_admits_full_cap_saturation
    (auxN dfCap : Nat) (dfOn dfPfHit dfNotInCooldown : Bool) (hGe : auxN ≥ dfCap) :
    stdDecodingAuxPreemptDflashAdmissible auxN dfCap dfOn dfPfHit dfNotInCooldown true = true := by
  have hNotLt : ¬ (auxN < dfCap) := by omega
  simp [stdDecodingAuxPreemptDflashAdmissible, hNotLt]

theorem aux_preempt_admits_without_live_prefetch
    (auxN dfCap : Nat) (dfOn dfNotInCooldown : Bool) :
    stdDecodingAuxPreemptDflashAdmissible auxN dfCap dfOn false dfNotInCooldown true = true := by
  simp [stdDecodingAuxPreemptDflashAdmissible]

theorem aux_preempt_admits_when_df_in_cooldown
    (auxN dfCap : Nat) (dfOn dfPfHit : Bool) :
    stdDecodingAuxPreemptDflashAdmissible auxN dfCap dfOn dfPfHit false true = true := by
  simp [stdDecodingAuxPreemptDflashAdmissible]

theorem aux_preempt_monotone_in_aux_len
    (a1 a2 dfCap : Nat) (dfOn dfPfHit dfNotInCooldown auxCand : Bool)
    (hLe : a1 ≤ a2)
    (h1 : stdDecodingAuxPreemptDflashAdmissible a1 dfCap dfOn dfPfHit dfNotInCooldown auxCand = true) :
    stdDecodingAuxPreemptDflashAdmissible a2 dfCap dfOn dfPfHit dfNotInCooldown auxCand = true := by
  cases auxCand <;> cases dfOn <;> cases dfPfHit <;> cases dfNotInCooldown <;>
    simp [stdDecodingAuxPreemptDflashAdmissible] at h1 ⊢
  omega

-- ---------------------------------------------------------------------------
-- Part 2: Topological Tree Spine Capacity & Spine-Preserving Fork Budget
-- ---------------------------------------------------------------------------

/--
  Effective linear spine capacity of a proposed topological verification tree
  with `propN` total nodes and `brCnt` dead-end leaf forks.
  Any valid tree (`propN >= 2`, `brCnt + 2 <= propN`) has maximum root-to-leaf
  accepted path length exactly `propN - brCnt`.
-/
def stdDecodingTreeSpineCapacity (propN brCnt : Nat) : Nat :=
  if propN ≤ 1 then propN
  else max 2 (propN - brCnt)

theorem spine_cap_exact_on_valid_tree
    (propN brCnt : Nat) (hGe : propN ≥ 2) (hTree : brCnt + 2 ≤ propN) :
    stdDecodingTreeSpineCapacity propN brCnt = propN - brCnt := by
  have hNotLe : ¬ (propN ≤ 1) := by omega
  simp [stdDecodingTreeSpineCapacity, hNotLe]
  omega

theorem spine_cap_bounded
    (propN brCnt : Nat) (hGe : propN ≥ 2) :
    2 ≤ stdDecodingTreeSpineCapacity propN brCnt ∧
    stdDecodingTreeSpineCapacity propN brCnt ≤ propN := by
  have hNotLe : ¬ (propN ≤ 1) := by omega
  simp [stdDecodingTreeSpineCapacity, hNotLe]
  omega

theorem spine_cap_pure_spine_identity (propN : Nat) :
    stdDecodingTreeSpineCapacity propN 0 = propN := by
  by_cases h : propN ≤ 1
  · simp [stdDecodingTreeSpineCapacity, h]
  · simp [stdDecodingTreeSpineCapacity, h]
    omega

theorem spine_cap_antitone_in_branches
    (propN b1 b2 : Nat) (hLe : b1 ≤ b2) :
    stdDecodingTreeSpineCapacity propN b2 ≤ stdDecodingTreeSpineCapacity propN b1 := by
  by_cases h : propN ≤ 1
  · simp [stdDecodingTreeSpineCapacity, h]
  · simp [stdDecodingTreeSpineCapacity, h]
    omega

theorem spine_cap_right_censor_sound
    (propN brCnt nAcc : Nat)
    (hGe : propN ≥ 2) (hTree : brCnt + 2 ≤ propN) (hFull : nAcc ≥ propN - brCnt) :
    nAcc ≥ stdDecodingTreeSpineCapacity propN brCnt := by
  rw [spine_cap_exact_on_valid_tree propN brCnt hGe hTree]
  exact hFull

/--
  Conditional-entropy adaptive fork budget that preserves 100% pure linear
  spine depth under high-confidence lock-in (`p01Milli >= 850 -> 0` forks),
  permitting at most 1 fork in medium-confidence regimes (`650..849`) and at
  most 2 forks in high-uncertainty regimes (`< 650`).
-/
def stdDecodingSpinePreservingMaxForks (p01Milli : Nat) (allowBranch : Bool) : Nat :=
  if !allowBranch then 0
  else if p01Milli ≥ 850 then 0
  else if p01Milli ≥ 650 then 1
  else 2

theorem max_forks_zero_when_disabled (p01Milli : Nat) :
    stdDecodingSpinePreservingMaxForks p01Milli false = 0 := by
  simp [stdDecodingSpinePreservingMaxForks]

theorem max_forks_zero_at_lockin (p01Milli : Nat) (allowBranch : Bool) (hHi : p01Milli ≥ 850) :
    stdDecodingSpinePreservingMaxForks p01Milli allowBranch = 0 := by
  cases allowBranch <;> simp [stdDecodingSpinePreservingMaxForks, hHi]

theorem max_forks_bounded_le_2 (p01Milli : Nat) (allowBranch : Bool) :
    stdDecodingSpinePreservingMaxForks p01Milli allowBranch ≤ 2 := by
  cases allowBranch
  · simp [stdDecodingSpinePreservingMaxForks]
  · unfold stdDecodingSpinePreservingMaxForks
    by_cases h1 : p01Milli ≥ 850
    · simp [h1]
    · by_cases h2 : p01Milli ≥ 650
      · simp [h1, h2]
      · simp [h1, h2]

theorem max_forks_antitone_in_p01
    (p1 p2 : Nat) (allowBranch : Bool) (hLe : p1 ≤ p2) :
    stdDecodingSpinePreservingMaxForks p2 allowBranch ≤
    stdDecodingSpinePreservingMaxForks p1 allowBranch := by
  cases allowBranch
  · simp [stdDecodingSpinePreservingMaxForks]
  · unfold stdDecodingSpinePreservingMaxForks
    by_cases h2a : p2 ≥ 850
    · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, h2a]; omega
    · by_cases h2b : p2 ≥ 650
      · have h1a : ¬ (p1 ≥ 850) := by omega
        by_cases h1b : p1 ≥ 650 <;>
          (simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, h2a, h2b, h1a, h1b]; omega)
      · have h1a : ¬ (p1 ≥ 850) := by omega
        have h1b : ¬ (p1 ≥ 650) := by omega
        simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, h2a, h2b, h1a, h1b]
        omega

-- ---------------------------------------------------------------------------
-- Part 3: Probation-Preserving Adaptive In-RAM Eblk Backoff Wakeup
-- ---------------------------------------------------------------------------

/-- Adaptive calm entropy wakeup threshold: 900 mbits on initial pause,
    tightening to 650 mbits once sustained deep backoff (`>= 6` waves) is active. -/
def stdDecodingInramEblkWakeupHCap (backoffCur : Nat) : Nat :=
  if backoffCur ≥ 6 then 650 else 900

/-- Probation-aware calm entropy wakeup admissibility predicate. -/
def stdDecodingInramEblkProbationWakeup
    (pauseRem backoffCur : Nat) (liveHValid : Bool) (liveHMbits : Nat) : Bool :=
  pauseRem > 0 && liveHValid && liveHMbits ≤ stdDecodingInramEblkWakeupHCap backoffCur

/--
  Probation-preserving wakeup state transition `(nextPauseRem, nextConsec, nextBackoffCur)`:
  clears `pauseRem` to allow 1 canary probe while preserving `consec >= 1` and
  `backoffCur` so a failed canary escalates in 1 wave instead of burning 2 waves
  and resetting the backoff ladder to 0.
-/
def stdDecodingInramEblkProbationWakeupState (consec backoffCur : Nat) : Nat × Nat × Nat :=
  (0, max 1 consec, backoffCur)

/-- Reference adaptive exponential backoff transition (matches `Std.Decoding` SSOT). -/
def stdDecodingInramEblkBackoffNextRef (blocked : Bool) (consec curPause : Nat) : Nat × Nat × Nat :=
  if !blocked then
    (0, 0, 0)
  else
    let nc := consec + 1
    if nc ≥ 2 then
      let nxt := min 12 (if curPause == 0 then 3 else curPause * 2)
      (0, nxt, nxt)
    else
      (nc, 0, curPause)

theorem wakeup_h_cap_antitone_in_backoff (b1 b2 : Nat) (hLe : b1 ≤ b2) :
    stdDecodingInramEblkWakeupHCap b2 ≤ stdDecodingInramEblkWakeupHCap b1 := by
  unfold stdDecodingInramEblkWakeupHCap
  by_cases h2 : b2 ≥ 6
  · by_cases h1 : b1 ≥ 6 <;> simp only [h2, h1, ↓reduceIte] <;> omega
  · have h1 : ¬ (b1 ≥ 6) := by omega
    simp only [h2, h1, ↓reduceIte]
    exact Nat.le_refl _

theorem probation_wakeup_requires_active_pause_and_valid_h
    (backoffCur liveHMbits : Nat) :
    stdDecodingInramEblkProbationWakeup 0 backoffCur true liveHMbits = false ∧
    stdDecodingInramEblkProbationWakeup 6 backoffCur false liveHMbits = false := by
  simp [stdDecodingInramEblkProbationWakeup]

theorem probation_wakeup_admits_single_canary (consec backoffCur : Nat) :
    (stdDecodingInramEblkProbationWakeupState consec backoffCur).1 = 0 := by
  rfl

theorem probation_wakeup_failed_canary_escalates_in_one_wave
    (consec backoffCur : Nat)
    (hValid : backoffCur = 0 ∨ backoffCur ≥ 3) :
    let st := stdDecodingInramEblkProbationWakeupState consec backoffCur
    let after := stdDecodingInramEblkBackoffNextRef true st.2.1 st.2.2
    after.1 = 0 ∧
    after.2.1 = min 12 (if backoffCur == 0 then 3 else backoffCur * 2) ∧
    after.2.1 ≥ 3 ∧
    after.2.1 ≤ 12 := by
  dsimp only [stdDecodingInramEblkProbationWakeupState, stdDecodingInramEblkBackoffNextRef]
  have hGe : max 1 consec + 1 ≥ 2 := by omega
  simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte, hGe]
  refine ⟨trivial, trivial, ?_, Nat.min_le_left 12 _⟩
  rcases hValid with h0 | h3
  · subst h0; simp
  · have hNe : (backoffCur == 0) = false := beq_false_of_ne (by omega)
    simp only [hNe, Bool.false_eq_true, ↓reduceIte]
    omega

theorem probation_wakeup_succeeded_canary_resets_cleanly
    (consec backoffCur : Nat) :
    let st := stdDecodingInramEblkProbationWakeupState consec backoffCur
    stdDecodingInramEblkBackoffNextRef false st.2.1 st.2.2 = (0, 0, 0) := by
  rfl

-- ---------------------------------------------------------------------------
-- Part 4: Vectorized BF16 V4 Ground Max-Chunk-4 Striping Law
-- ---------------------------------------------------------------------------

/--
  Maximum chunk row height for native BF16 context grounding:
  selects `4` (`NR=2` vectorized `m1/m2/m4` tiles, 8 rows/TG) when `v4` is
  admissible (`v4Ready && K > 0 && K % 4 == 0`), and falls back cleanly to `8`
  for legacy `mg_qmm_spec_bf16_m8`.
-/
def stdDecodingBf16GroundMaxChunk (v4Ready : Bool) (K : Nat) : Nat :=
  if v4Ready && K > 0 && K % 4 == 0 then 4 else 8

theorem bf16_max_chunk_v4_selects_4
    (K : Nat) (hPos : K > 0) (hMod : K % 4 = 0) :
    stdDecodingBf16GroundMaxChunk true K = 4 := by
  simp [stdDecodingBf16GroundMaxChunk, hPos, hMod]

theorem bf16_max_chunk_fallback_8_when_not_ready (K : Nat) :
    stdDecodingBf16GroundMaxChunk false K = 8 := by
  simp [stdDecodingBf16GroundMaxChunk]

theorem bf16_max_chunk_fallback_8_when_unaligned (v4Ready : Bool) (K : Nat) (hBad : K % 4 ≠ 0) :
    stdDecodingBf16GroundMaxChunk v4Ready K = 8 := by
  have hBeq : (K % 4 == 0) = false := beq_false_of_ne hBad
  simp [stdDecodingBf16GroundMaxChunk, hBeq]

theorem bf16_max_chunk_positive_and_le_8 (v4Ready : Bool) (K : Nat) :
    1 ≤ stdDecodingBf16GroundMaxChunk v4Ready K ∧
    stdDecodingBf16GroundMaxChunk v4Ready K ≤ 8 := by
  unfold stdDecodingBf16GroundMaxChunk
  split <;> omega

end ShannonEntropyBpat.PrefetchPreservingAuxGraftSpineCapacityAndProbationWakeup
