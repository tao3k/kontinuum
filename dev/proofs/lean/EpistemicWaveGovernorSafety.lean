/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Optimality Mechanization for the Single-Authority
  DecodeEngine Epistemic Wave-Execution & Pareto Roofline Batch Governor.

  Standalone zero-import Lean proof covering six coupled domains:
    1. Canonical Pareto batch lattice quantization with zero dummy padding.
    2. Exact integer yield-per-microsecond break-even batch selection.
    3. Fused single-command-buffer cached recurrent restore-and-replay with
       orthogonal linear-chain vs. physical-recurrence separation.
    4. Profile-revision-fenced tile shape-plan memoization.
    5. Generation-versioned Ascent lineage verification cache equivalence.
    6. Bounded integer EWMA convergence, monotonic epoch fencing, and
       exact-once closed lifecycle conservation.
-/

namespace Kontinuum.EpistemicWaveGovernor

/-! ## Domain 1: Canonical Pareto Batch Lattice & Zero-Dummy-Padding Safety -/

def isCanonicalBatch (b : Nat) : Bool :=
  b == 1 || b == 2 || b == 4 || b == 8 || b == 16 || b == 32
def floorCanonicalBatch (cap : Nat) : Nat :=
  if cap >= 32 then 32 else if cap >= 16 then 16 else if cap >= 8 then 8
  else if cap >= 4 then 4 else if cap >= 2 then 2 else 1
def effectiveBatchCap (draftLen maxGamma seqRem maxBatch : Nat) : Nat :=
  max 1 (min (min (min (draftLen + 1) (maxGamma + 1)) seqRem) maxBatch)
def canonicalBucketIndex (b : Nat) : Nat :=
  if b <= 1 then 0 else if b <= 2 then 1 else if b <= 4 then 2
  else if b <= 8 then 3 else if b <= 16 then 4 else 5

theorem canonical_one_admitted : isCanonicalBatch 1 = true := by decide
theorem canonical_two_admitted : isCanonicalBatch 2 = true := by decide
theorem canonical_four_admitted : isCanonicalBatch 4 = true := by decide
theorem canonical_eight_admitted : isCanonicalBatch 8 = true := by decide
theorem canonical_sixteen_admitted : isCanonicalBatch 16 = true := by decide
theorem canonical_thirtytwo_admitted : isCanonicalBatch 32 = true := by decide
theorem noncanonical_three_rejected : isCanonicalBatch 3 = false := by decide
theorem noncanonical_twelve_rejected : isCanonicalBatch 12 = false := by decide
theorem noncanonical_twentyfour_rejected : isCanonicalBatch 24 = false := by decide
theorem noncanonical_zero_rejected : isCanonicalBatch 0 = false := by decide
theorem floor_canonical_always_canonical (cap : Nat) :
    isCanonicalBatch (floorCanonicalBatch cap) = true := by
  unfold floorCanonicalBatch; repeat (first | decide | split)
theorem floor_canonical_positive (cap : Nat) : 1 <= floorCanonicalBatch cap := by
  unfold floorCanonicalBatch; repeat (first | omega | split)
theorem floor_canonical_le_thirtytwo (cap : Nat) : floorCanonicalBatch cap <= 32 := by
  unfold floorCanonicalBatch; repeat (first | omega | split)
theorem floor_canonical_never_exceeds_pos_cap (cap : Nat) (h : 1 <= cap) :
    floorCanonicalBatch cap <= cap := by
  unfold floorCanonicalBatch; repeat (first | omega | split)
theorem floor_canonical_monotone (a b : Nat) (h : a <= b) :
    floorCanonicalBatch a <= floorCanonicalBatch b := by
  unfold floorCanonicalBatch; repeat (first | omega | split)
theorem floor_canonical_idempotent (cap : Nat) :
    floorCanonicalBatch (floorCanonicalBatch cap) = floorCanonicalBatch cap := by
  unfold floorCanonicalBatch; repeat (first | decide | split)
theorem effective_cap_positive (d g s m : Nat) : 1 <= effectiveBatchCap d g s m := by
  unfold effectiveBatchCap; omega
theorem effective_cap_zero_dummy_padding (d g s m : Nat) (_hs : 1 <= s) (_hm : 1 <= m) :
    effectiveBatchCap d g s m <= d + 1 := by
  unfold effectiveBatchCap; omega
theorem effective_cap_respects_gamma (d g s m : Nat) (_hs : 1 <= s) (_hm : 1 <= m) :
    effectiveBatchCap d g s m <= g + 1 := by
  unfold effectiveBatchCap; omega
theorem effective_cap_respects_seq_rem (d g s m : Nat) (hs : 1 <= s) (_hm : 1 <= m) :
    effectiveBatchCap d g s m <= s := by
  unfold effectiveBatchCap; omega
theorem effective_cap_respects_max_batch (d g s m : Nat) (_hs : 1 <= s) (hm : 1 <= m) :
    effectiveBatchCap d g s m <= m := by
  unfold effectiveBatchCap; omega
theorem bucket_index_bounded (b : Nat) : canonicalBucketIndex b < 6 := by
  unfold canonicalBucketIndex; repeat (first | omega | split)
theorem bucket_index_monotone (a b : Nat) (h : a <= b) :
    canonicalBucketIndex a <= canonicalBucketIndex b := by
  unfold canonicalBucketIndex; repeat (first | omega | split)

/-! ## Domain 2: Exact Integer Roofline Yield/Cost Break-Even Optimality -/

def bpScale : Nat := 10000
def clampAlphaBp (alphaBp : Nat) : Nat := min alphaBp bpScale
def expectedTokensBp (b alphaBp : Nat) : Nat :=
  if b <= 1 then bpScale else bpScale + (b - 1) * clampAlphaBp alphaBp
def yieldBeats (candB refB alphaBp latCandUs latRefUs : Nat) : Bool :=
  decide (expectedTokensBp candB alphaBp * latRefUs >
          expectedTokensBp refB alphaBp * latCandUs)

structure BucketLatencies where
  latOne : Nat
  latTwo : Nat
  latFour : Nat
  latEight : Nat
  latSixteen : Nat
  latThirty : Nat

def latencyForBucket (ls : BucketLatencies) (b : Nat) : Nat :=
  if b <= 1 then ls.latOne else if b <= 2 then ls.latTwo
  else if b <= 4 then ls.latFour else if b <= 8 then ls.latEight
  else if b <= 16 then ls.latSixteen else ls.latThirty
def validLatencies (ls : BucketLatencies) : Prop :=
  ls.latOne > 0 /\ ls.latTwo > 0 /\ ls.latFour > 0 /\
  ls.latEight > 0 /\ ls.latSixteen > 0 /\ ls.latThirty > 0
def monotoneLatencies (ls : BucketLatencies) : Prop :=
  ls.latOne <= ls.latTwo /\ ls.latTwo <= ls.latFour /\
  ls.latFour <= ls.latEight /\ ls.latEight <= ls.latSixteen /\
  ls.latSixteen <= ls.latThirty
def pickBetterBucket (ls : BucketLatencies) (alphaBp bestB candB cap : Nat) : Nat :=
  if candB <= cap then
    if yieldBeats candB bestB alphaBp (latencyForBucket ls candB) (latencyForBucket ls bestB)
    then candB else bestB
  else bestB
def selectOptimalBatch (ls : BucketLatencies) (alphaBp cap : Nat) : Nat :=
  let bTwo := pickBetterBucket ls alphaBp 1 2 cap
  let bFour := pickBetterBucket ls alphaBp bTwo 4 cap
  let bEight := pickBetterBucket ls alphaBp bFour 8 cap
  let bSixteen := pickBetterBucket ls alphaBp bEight 16 cap
  pickBetterBucket ls alphaBp bSixteen 32 cap

theorem clamp_alpha_le_scale (a : Nat) : clampAlphaBp a <= bpScale := by
  unfold clampAlphaBp bpScale; omega
theorem expected_tokens_one (a : Nat) : expectedTokensBp 1 a = bpScale := rfl
theorem expected_tokens_ge_scale (b a : Nat) : bpScale <= expectedTokensBp b a := by
  unfold expectedTokensBp; split <;> omega
theorem expected_tokens_zero_alpha (b : Nat) : expectedTokensBp b 0 = bpScale := by
  unfold expectedTokensBp clampAlphaBp bpScale; split <;> simp
theorem expected_tokens_upper_bound (b a : Nat) (hb : 1 <= b) :
    expectedTokensBp b a <= b * bpScale := by
  unfold expectedTokensBp
  have hcl : clampAlphaBp a <= bpScale := clamp_alpha_le_scale a
  split
  · have : b = 1 := by omega
    subst this; simp [bpScale]
  · have hmul : (b - 1) * clampAlphaBp a <= (b - 1) * bpScale := Nat.mul_le_mul_left (b - 1) hcl
    have hsplit : bpScale + (b - 1) * bpScale = b * bpScale := by
      cases b with | zero => omega | succ k => simp [Nat.succ_mul, Nat.add_comm]
    omega
theorem expected_tokens_monotone_batch (bOne bTwo a : Nat) (h : bOne <= bTwo) :
    expectedTokensBp bOne a <= expectedTokensBp bTwo a := by
  unfold expectedTokensBp; split <;> split
  · omega
  · omega
  · omega
  · have hmul := Nat.mul_le_mul_right (clampAlphaBp a) (show bOne - 1 <= bTwo - 1 by omega)
    omega
theorem expected_tokens_monotone_alpha (b aOne aTwo : Nat) (h : aOne <= aTwo) :
    expectedTokensBp b aOne <= expectedTokensBp b aTwo := by
  unfold expectedTokensBp
  have hcl : clampAlphaBp aOne <= clampAlphaBp aTwo := by unfold clampAlphaBp; omega
  split
  · omega
  · have hmul := Nat.mul_le_mul_left (b - 1) hcl; omega
theorem yield_beats_irreflexive (b a l : Nat) : yieldBeats b b a l l = false := by
  unfold yieldBeats; simp
theorem yield_beats_zero_alpha_false_when_slower (b lCand lOne : Nat) (hl : lOne <= lCand) :
    yieldBeats b 1 0 lCand lOne = false := by
  unfold yieldBeats; rw [expected_tokens_zero_alpha, expected_tokens_one]
  simp only [decide_eq_false_iff_not, Nat.not_lt]; exact Nat.mul_le_mul_left bpScale hl
theorem pick_better_preserves_canonical (ls : BucketLatencies) (a bestB candB cap : Nat)
    (hBest : isCanonicalBatch bestB = true) (hCand : isCanonicalBatch candB = true) :
    isCanonicalBatch (pickBetterBucket ls a bestB candB cap) = true := by
  unfold pickBetterBucket; split; (split <;> assumption); exact hBest
theorem pick_better_preserves_cap (ls : BucketLatencies) (a bestB candB cap : Nat)
    (hBest : bestB <= cap) : pickBetterBucket ls a bestB candB cap <= cap := by
  unfold pickBetterBucket; split; (split <;> assumption); exact hBest
theorem pick_better_preserves_pos (ls : BucketLatencies) (a bestB candB cap : Nat)
    (hBest : 1 <= bestB) (hCand : 1 <= candB) : 1 <= pickBetterBucket ls a bestB candB cap := by
  unfold pickBetterBucket; split; (split <;> assumption); exact hBest
theorem pick_better_yield_nondecreasing (ls : BucketLatencies) (a bestB candB cap : Nat) :
    expectedTokensBp (pickBetterBucket ls a bestB candB cap) a * latencyForBucket ls bestB >=
    expectedTokensBp bestB a * latencyForBucket ls (pickBetterBucket ls a bestB candB cap) := by
  unfold pickBetterBucket; split
  · cases hbeat : yieldBeats candB bestB a (latencyForBucket ls candB) (latencyForBucket ls bestB) with
    | false => simp only [Bool.false_eq_true, ↓reduceIte]; exact Nat.le_refl _
    | true =>
      simp only [↓reduceIte]; unfold yieldBeats at hbeat
      have hgt := of_decide_eq_true hbeat; omega
  · exact Nat.le_refl _
theorem select_optimal_always_canonical (ls : BucketLatencies) (a cap : Nat) :
    isCanonicalBatch (selectOptimalBatch ls a cap) = true := by
  unfold selectOptimalBatch; dsimp only
  apply pick_better_preserves_canonical _ _ _ _ _ _ canonical_thirtytwo_admitted
  apply pick_better_preserves_canonical _ _ _ _ _ _ canonical_sixteen_admitted
  apply pick_better_preserves_canonical _ _ _ _ _ _ canonical_eight_admitted
  apply pick_better_preserves_canonical _ _ _ _ _ _ canonical_four_admitted
  apply pick_better_preserves_canonical _ _ _ _ _ canonical_one_admitted canonical_two_admitted
theorem select_optimal_positive (ls : BucketLatencies) (a cap : Nat) :
    1 <= selectOptimalBatch ls a cap := by
  unfold selectOptimalBatch; dsimp only
  apply pick_better_preserves_pos _ _ _ _ _ _ (by omega)
  apply pick_better_preserves_pos _ _ _ _ _ _ (by omega)
  apply pick_better_preserves_pos _ _ _ _ _ _ (by omega)
  apply pick_better_preserves_pos _ _ _ _ _ _ (by omega)
  apply pick_better_preserves_pos _ _ _ _ _ (by omega) (by omega)
theorem select_optimal_never_exceeds_cap (ls : BucketLatencies) (a cap : Nat) (hc : 1 <= cap) :
    selectOptimalBatch ls a cap <= cap := by
  unfold selectOptimalBatch; dsimp only
  apply pick_better_preserves_cap; apply pick_better_preserves_cap
  apply pick_better_preserves_cap; apply pick_better_preserves_cap
  apply pick_better_preserves_cap; exact hc
theorem select_optimal_zero_alpha_falls_back_to_one (ls : BucketLatencies) (cap : Nat)
    (hm : monotoneLatencies ls) : selectOptimalBatch ls 0 cap = 1 := by
  rcases hm with ⟨hAB, hBC, hCD, hDE, hEF⟩
  have hAC : ls.latOne <= ls.latFour := Nat.le_trans hAB hBC
  have hAD : ls.latOne <= ls.latEight := Nat.le_trans hAC hCD
  have hAE : ls.latOne <= ls.latSixteen := Nat.le_trans hAD hDE
  have hAF : ls.latOne <= ls.latThirty := Nat.le_trans hAE hEF
  have step : ∀ cand, ls.latOne <= latencyForBucket ls cand ->
      pickBetterBucket ls 0 1 cand cap = 1 := by
    intro cand hlat; unfold pickBetterBucket; split
    · have hfl := yield_beats_zero_alpha_false_when_slower cand (latencyForBucket ls cand) ls.latOne hlat
      change (if yieldBeats cand 1 0 (latencyForBucket ls cand) ls.latOne = true then cand else 1) = 1
      simp [hfl]
    · rfl
  unfold selectOptimalBatch; dsimp only
  rw [step 2 hAB, step 4 hAC, step 8 hAD, step 16 hAE, step 32 hAF]
theorem select_optimal_cap_one_returns_one (ls : BucketLatencies) (a : Nat) :
    selectOptimalBatch ls a 1 = 1 := by
  have h := select_optimal_never_exceeds_cap ls a 1 (by omega)
  have hp := select_optimal_positive ls a 1; omega
theorem select_optimal_yield_ge_baseline_step (ls : BucketLatencies) (a bestB candB cap : Nat)
    (hv : validLatencies ls)
    (hBase : expectedTokensBp bestB a * ls.latOne >= bpScale * latencyForBucket ls bestB) :
    expectedTokensBp (pickBetterBucket ls a bestB candB cap) a * ls.latOne >=
    bpScale * latencyForBucket ls (pickBetterBucket ls a bestB candB cap) := by
  unfold pickBetterBucket; split
  · cases hbeat : yieldBeats candB bestB a (latencyForBucket ls candB) (latencyForBucket ls bestB) with
    | false => simp only [Bool.false_eq_true, ↓reduceIte]; exact hBase
    | true =>
      simp only [↓reduceIte]; unfold yieldBeats at hbeat
      have hgt := of_decide_eq_true hbeat
      have hlatPos : latencyForBucket ls bestB > 0 := by
        rcases hv with ⟨_, _, _, _, _, _⟩; unfold latencyForBucket; repeat (first | omega | split)
      have hSOne := Nat.mul_le_mul_right ls.latOne (Nat.le_of_lt hgt)
      have hSTwo := Nat.mul_le_mul_right (latencyForBucket ls candB) hBase
      have hComb : (expectedTokensBp candB a * ls.latOne) * latencyForBucket ls bestB >=
                   (bpScale * latencyForBucket ls candB) * latencyForBucket ls bestB := by
        have hL : (expectedTokensBp candB a * ls.latOne) * latencyForBucket ls bestB =
                  expectedTokensBp candB a * latencyForBucket ls bestB * ls.latOne := Nat.mul_right_comm _ _ _
        have hM : expectedTokensBp bestB a * latencyForBucket ls candB * ls.latOne =
                  expectedTokensBp bestB a * ls.latOne * latencyForBucket ls candB := Nat.mul_right_comm _ _ _
        have hR : (bpScale * latencyForBucket ls candB) * latencyForBucket ls bestB =
                  bpScale * latencyForBucket ls bestB * latencyForBucket ls candB := Nat.mul_right_comm _ _ _
        omega
      exact Nat.le_of_mul_le_mul_right hComb hlatPos
  · exact hBase
theorem select_optimal_always_beats_or_equals_baseline (ls : BucketLatencies) (a cap : Nat)
    (hv : validLatencies ls) :
    expectedTokensBp (selectOptimalBatch ls a cap) a * ls.latOne >=
    bpScale * latencyForBucket ls (selectOptimalBatch ls a cap) := by
  have hBase : expectedTokensBp 1 a * ls.latOne >= bpScale * latencyForBucket ls 1 := by
    simp [expectedTokensBp, latencyForBucket]
  unfold selectOptimalBatch; dsimp only
  apply select_optimal_yield_ge_baseline_step ls a _ 32 cap hv
  apply select_optimal_yield_ge_baseline_step ls a _ 16 cap hv
  apply select_optimal_yield_ge_baseline_step ls a _ 8 cap hv
  apply select_optimal_yield_ge_baseline_step ls a _ 4 cap hv
  apply select_optimal_yield_ge_baseline_step ls a 1 2 cap hv hBase

/-! ## Domain 3: Fused Single-CB Cached Recurrent Restore+Replay & Recurrence Separation -/

structure RecurrentVerifyState where
  hasRecurrent : Bool
  forceChain : Bool
  pos : Nat
  snapCount : Nat
  fusedCbCount : Nat
  unfusedSaved : Nat
  replayHits : Nat
  replayMisses : Nat
  cacheVersion : Nat
  cachedNAcc : Nat
  cacheValid : Bool

def initRecurrentState (hasRec forceCh : Bool) : RecurrentVerifyState :=
  { hasRecurrent := hasRec, forceChain := forceCh, pos := 0, snapCount := 0,
    fusedCbCount := 0, unfusedSaved := 0, replayHits := 0, replayMisses := 0,
    cacheVersion := 1, cachedNAcc := 0, cacheValid := false }
def stepRecurrentVerify (st : RecurrentVerifyState) (effN nAcc : Nat) : RecurrentVerifyState :=
  if effN <= 1 || nAcc == 0 || nAcc > effN then st
  else
    let newPos := st.pos + nAcc
    if !st.hasRecurrent then { st with pos := newPos }
    else
      let stSnap := { st with snapCount := st.snapCount + 1 }
      if nAcc < effN then
        let hit := stSnap.cacheValid && stSnap.cachedNAcc == nAcc
        { stSnap with
            pos := newPos, fusedCbCount := stSnap.fusedCbCount + 1,
            unfusedSaved := stSnap.unfusedSaved + 1,
            replayHits := if hit then stSnap.replayHits + 1 else stSnap.replayHits,
            replayMisses := if hit then stSnap.replayMisses else stSnap.replayMisses + 1,
            cachedNAcc := nAcc, cacheValid := true }
      else { stSnap with pos := newPos }
def resetRecurrentState (st : RecurrentVerifyState) : RecurrentVerifyState :=
  { st with pos := 0, cacheVersion := st.cacheVersion + 1, cacheValid := false, cachedNAcc := 0 }

theorem nonrecurrent_linear_chain_zero_snaps (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hNoRec : st.hasRecurrent = false) : (stepRecurrentVerify st effN nAcc).snapCount = st.snapCount := by
  unfold stepRecurrentVerify; split; rfl; simp [hNoRec]
theorem nonrecurrent_linear_chain_zero_fused_cbs (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hNoRec : st.hasRecurrent = false) : (stepRecurrentVerify st effN nAcc).fusedCbCount = st.fusedCbCount := by
  unfold stepRecurrentVerify; split; rfl; simp [hNoRec]
theorem nonrecurrent_linear_chain_advances_pos (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hNoRec : st.hasRecurrent = false) (hEff : 2 <= effN) (hPos : 1 <= nAcc) (hLe : nAcc <= effN) :
    (stepRecurrentVerify st effN nAcc).pos = st.pos + nAcc := by
  unfold stepRecurrentVerify
  have hCond : (effN <= 1 || nAcc == 0 || nAcc > effN) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]; omega
  simp [hCond, hNoRec]
theorem recurrent_full_accept_zero_replay_cb (st : RecurrentVerifyState) (effN : Nat)
    (hRec : st.hasRecurrent = true) (_hEff : 2 <= effN) :
    (stepRecurrentVerify st effN effN).fusedCbCount = st.fusedCbCount := by
  unfold stepRecurrentVerify
  split
  · rfl
  · simp [hRec]
theorem recurrent_partial_accept_uses_single_fused_cb (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hRec : st.hasRecurrent = true) (hEff : 2 <= effN) (hPos : 1 <= nAcc) (hLt : nAcc < effN) :
    (stepRecurrentVerify st effN nAcc).fusedCbCount = st.fusedCbCount + 1 := by
  unfold stepRecurrentVerify
  have hCond : (effN <= 1 || nAcc == 0 || nAcc > effN) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]; omega
  simp [hCond, hRec, hLt]
theorem recurrent_partial_accept_saves_one_cb (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hRec : st.hasRecurrent = true) (hEff : 2 <= effN) (hPos : 1 <= nAcc) (hLt : nAcc < effN) :
    (stepRecurrentVerify st effN nAcc).unfusedSaved = st.unfusedSaved + 1 := by
  unfold stepRecurrentVerify
  have hCond : (effN <= 1 || nAcc == 0 || nAcc > effN) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]; omega
  simp [hCond, hRec, hLt]
theorem recurrent_partial_accept_advances_exact_pos (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hRec : st.hasRecurrent = true) (hEff : 2 <= effN) (hPos : 1 <= nAcc) (hLt : nAcc < effN) :
    (stepRecurrentVerify st effN nAcc).pos = st.pos + nAcc := by
  unfold stepRecurrentVerify
  have hCond : (effN <= 1 || nAcc == 0 || nAcc > effN) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]; omega
  simp [hCond, hRec, hLt]
theorem recurrent_replay_cache_hits_on_repeat_nacc (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hRec : st.hasRecurrent = true) (hEff : 2 <= effN) (hPos : 1 <= nAcc) (hLt : nAcc < effN)
    (hValid : st.cacheValid = true) (hSame : st.cachedNAcc = nAcc) :
    (stepRecurrentVerify st effN nAcc).replayHits = st.replayHits + 1 := by
  unfold stepRecurrentVerify
  have hCond : (effN <= 1 || nAcc == 0 || nAcc > effN) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]; omega
  simp [hCond, hRec, hLt, hValid, hSame]
theorem recurrent_replay_conservation (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hInv : st.fusedCbCount = st.replayHits + st.replayMisses) :
    (stepRecurrentVerify st effN nAcc).fusedCbCount =
    (stepRecurrentVerify st effN nAcc).replayHits + (stepRecurrentVerify st effN nAcc).replayMisses := by
  unfold stepRecurrentVerify; split
  · exact hInv
  · split
    · exact hInv
    · split
      · dsimp only; cases (st.cacheValid && st.cachedNAcc == nAcc) <;> simp <;> omega
      · exact hInv
theorem recurrent_cb_savings_parity (st : RecurrentVerifyState) (effN nAcc : Nat)
    (hInv : st.unfusedSaved = st.fusedCbCount) :
    (stepRecurrentVerify st effN nAcc).unfusedSaved = (stepRecurrentVerify st effN nAcc).fusedCbCount := by
  unfold stepRecurrentVerify; split
  · exact hInv
  · split
    · exact hInv
    · split
      · dsimp only; omega
      · exact hInv
theorem recurrent_reset_invalidates_cache (st : RecurrentVerifyState) :
    (resetRecurrentState st).cacheValid = false := rfl
theorem recurrent_reset_bumps_version (st : RecurrentVerifyState) :
    (resetRecurrentState st).cacheVersion = st.cacheVersion + 1 := rfl
theorem recurrent_reset_zeroes_pos (st : RecurrentVerifyState) :
    (resetRecurrentState st).pos = 0 := rfl
theorem init_recurrent_conservation (hasRec forceCh : Bool) :
    (initRecurrentState hasRec forceCh).fusedCbCount =
    (initRecurrentState hasRec forceCh).replayHits + (initRecurrentState hasRec forceCh).replayMisses := rfl
theorem force_chain_preserved_on_step (st : RecurrentVerifyState) (effN nAcc : Nat) :
    (stepRecurrentVerify st effN nAcc).forceChain = st.forceChain := by
  unfold stepRecurrentVerify; split; rfl; split; rfl; split <;> rfl
theorem force_chain_preserved_on_reset (st : RecurrentVerifyState) :
    (resetRecurrentState st).forceChain = st.forceChain := rfl

/-! ## Domain 4: Profile-Revision-Fenced Shape-Plan Memoization -/

structure ShapeMemoState where
  liveRev : Nat
  seenRev : Nat
  distinctCap : Nat
  entries : Nat
  hits : Nat
  misses : Nat
  staleReads : Nat
  invalidates : Nat

def initShapeMemo (cap : Nat) : ShapeMemoState :=
  { liveRev := 1, seenRev := 1, distinctCap := cap, entries := 0,
    hits := 0, misses := 0, staleReads := 0, invalidates := 0 }
def bumpProfileRevision (st : ShapeMemoState) : ShapeMemoState :=
  { st with liveRev := st.liveRev + 1 }
def syncShapeMemo (st : ShapeMemoState) : ShapeMemoState :=
  if st.seenRev == st.liveRev then st
  else { st with seenRev := st.liveRev, entries := 0, invalidates := st.invalidates + 1 }
def queryShapeMemo (st : ShapeMemoState) (shapePresent : Bool) : ShapeMemoState :=
  let synced := syncShapeMemo st
  if shapePresent && synced.entries > 0 then { synced with hits := synced.hits + 1 }
  else
    let nextEntries := if synced.entries < synced.distinctCap then synced.entries + 1 else synced.entries
    { synced with entries := nextEntries, misses := synced.misses + 1 }

theorem shape_memo_sync_aligns_revision (st : ShapeMemoState) :
    (syncShapeMemo st).seenRev = st.liveRev := by
  unfold syncShapeMemo; split; (rename_i h; exact of_decide_eq_true h); rfl
theorem shape_memo_sync_clears_on_bump (st : ShapeMemoState) (hRev : st.seenRev <= st.liveRev) :
    (syncShapeMemo (bumpProfileRevision st)).entries = 0 := by
  unfold bumpProfileRevision syncShapeMemo; dsimp only; split
  · rename_i h; have := of_decide_eq_true h; omega
  · rfl
theorem shape_memo_sync_increments_invalidates_on_bump (st : ShapeMemoState)
    (hRev : st.seenRev <= st.liveRev) :
    (syncShapeMemo (bumpProfileRevision st)).invalidates = st.invalidates + 1 := by
  unfold bumpProfileRevision syncShapeMemo; dsimp only; split
  · rename_i h; have := of_decide_eq_true h; omega
  · rfl
theorem shape_memo_sync_preserves_rev_bound (st : ShapeMemoState) :
    (syncShapeMemo st).seenRev <= (syncShapeMemo st).liveRev := by
  unfold syncShapeMemo; split
  · rename_i h; have := of_decide_eq_true h; omega
  · exact Nat.le_refl _
theorem shape_memo_sync_preserves_cap (st : ShapeMemoState) (hCap : st.entries <= st.distinctCap) :
    (syncShapeMemo st).entries <= (syncShapeMemo st).distinctCap := by
  unfold syncShapeMemo; split; exact hCap; dsimp only; omega
theorem shape_memo_sync_preserves_hits_misses (st : ShapeMemoState) :
    (syncShapeMemo st).hits = st.hits /\ (syncShapeMemo st).misses = st.misses := by
  unfold syncShapeMemo; split <;> exact ⟨rfl, rfl⟩
theorem shape_memo_query_preserves_rev_bound (st : ShapeMemoState) (present : Bool) :
    (queryShapeMemo st present).seenRev <= (queryShapeMemo st present).liveRev := by
  unfold queryShapeMemo; dsimp only; split <;> exact shape_memo_sync_preserves_rev_bound st
theorem shape_memo_query_preserves_cap (st : ShapeMemoState) (present : Bool)
    (hCap : st.entries <= st.distinctCap) :
    (queryShapeMemo st present).entries <= (queryShapeMemo st present).distinctCap := by
  have hS := shape_memo_sync_preserves_cap st hCap
  unfold queryShapeMemo; generalize syncShapeMemo st = s at hS ⊢
  dsimp only; split
  · exact hS
  · dsimp only; split <;> omega
theorem shape_memo_query_increments_hits_or_misses (st : ShapeMemoState) (present : Bool) :
    (queryShapeMemo st present).hits + (queryShapeMemo st present).misses =
    st.hits + st.misses + 1 := by
  have ⟨hH, hM⟩ := shape_memo_sync_preserves_hits_misses st
  unfold queryShapeMemo; generalize syncShapeMemo st = s at hH hM ⊢
  dsimp only; split <;> dsimp only <;> omega
theorem shape_memo_query_never_hits_after_bump (st : ShapeMemoState) (present : Bool)
    (hRev : st.seenRev <= st.liveRev) :
    (queryShapeMemo (bumpProfileRevision st) present).hits = st.hits := by
  have hZero := shape_memo_sync_clears_on_bump st hRev
  have hHits : (syncShapeMemo (bumpProfileRevision st)).hits = st.hits := by
    unfold bumpProfileRevision syncShapeMemo; split <;> rfl
  unfold queryShapeMemo; dsimp only; rw [hZero]; simp [hHits]
theorem shape_memo_query_preserves_zero_stale (st : ShapeMemoState) (present : Bool)
    (hZero : st.staleReads = 0) : (queryShapeMemo st present).staleReads = 0 := by
  have hS : (syncShapeMemo st).staleReads = 0 := by
    unfold syncShapeMemo; split <;> exact hZero
  unfold queryShapeMemo; generalize syncShapeMemo st = s at hS ⊢
  dsimp only; split <;> exact hS
theorem shape_memo_init_valid (cap : Nat) :
    (initShapeMemo cap).seenRev <= (initShapeMemo cap).liveRev /\
    (initShapeMemo cap).entries <= (initShapeMemo cap).distinctCap /\
    (initShapeMemo cap).staleReads = 0 := by simp [initShapeMemo]
theorem shape_memo_bump_preserves_rev_bound (st : ShapeMemoState) (hRev : st.seenRev <= st.liveRev) :
    (bumpProfileRevision st).seenRev <= (bumpProfileRevision st).liveRev := by
  unfold bumpProfileRevision; dsimp only; omega
theorem shape_memo_hit_preserves_entries (st : ShapeMemoState)
    (hSame : st.seenRev = st.liveRev) (hPos : st.entries > 0) :
    (queryShapeMemo st true).entries = st.entries := by
  unfold queryShapeMemo syncShapeMemo
  have hEq : (st.seenRev == st.liveRev) = true := beq_iff_eq.mpr hSame
  simp [hEq, hPos]

/-! ## Domain 5: Exact Generation-Versioned Ascent Lineage DAG Cache Equivalence -/

structure LineageDagCacheState where
  genCount : Nat
  genVersion : Nat
  cachedVersion : Nat
  cachedTarget : Nat
  cachedValid : Bool
  cachePresent : Bool
  ascentRuns : Nat
  cacheHits : Nat

def oracleDagValid (genCount target : Nat) : Bool := decide (genCount >= 1 /\ target < genCount)
def initLineageCache : LineageDagCacheState :=
  { genCount := 1, genVersion := 1, cachedVersion := 0, cachedTarget := 0,
    cachedValid := false, cachePresent := false, ascentRuns := 0, cacheHits := 0 }
def appendLineageGeneration (st : LineageDagCacheState) : LineageDagCacheState :=
  { st with genCount := st.genCount + 1, genVersion := st.genVersion + 1 }
def lineageCacheFresh (st : LineageDagCacheState) (target : Nat) : Bool :=
  st.cachePresent && st.cachedVersion == st.genVersion && st.cachedTarget == target
def queryLineageDag (st : LineageDagCacheState) (target : Nat) : LineageDagCacheState × Bool :=
  if lineageCacheFresh st target then ({ st with cacheHits := st.cacheHits + 1 }, st.cachedValid)
  else
    let fresh := oracleDagValid st.genCount target
    ({ st with cachedVersion := st.genVersion, cachedTarget := target,
               cachedValid := fresh, cachePresent := true, ascentRuns := st.ascentRuns + 1 }, fresh)
def lineageCacheInv (st : LineageDagCacheState) : Prop :=
  st.genCount >= 1 /\ st.genVersion = st.genCount /\ st.cachedVersion <= st.genVersion /\
  (st.cachePresent = true -> st.cachedVersion = st.genVersion ->
    st.cachedValid = oracleDagValid st.genCount st.cachedTarget)

theorem init_lineage_cache_inv : lineageCacheInv initLineageCache := by
  unfold lineageCacheInv initLineageCache; dsimp only
  refine ⟨by omega, rfl, by omega, ?_⟩; intro hP _; cases hP
theorem append_lineage_preserves_inv (st : LineageDagCacheState) (hInv : lineageCacheInv st) :
    lineageCacheInv (appendLineageGeneration st) := by
  rcases hInv with ⟨hCnt, hVer, hLe, _⟩
  unfold lineageCacheInv appendLineageGeneration; dsimp only
  refine ⟨by omega, by omega, by omega, ?_⟩; intro _ hEq; omega
theorem append_lineage_invalidates_cache (st : LineageDagCacheState) (target : Nat)
    (hInv : lineageCacheInv st) : lineageCacheFresh (appendLineageGeneration st) target = false := by
  rcases hInv with ⟨_, _, hLe, _⟩
  unfold lineageCacheFresh appendLineageGeneration; dsimp only
  have hNe : (st.cachedVersion == st.genVersion + 1) = false := by
    simp only [beq_eq_false_iff_ne]; omega
  simp [hNe]
theorem query_lineage_preserves_inv (st : LineageDagCacheState) (target : Nat)
    (hInv : lineageCacheInv st) : lineageCacheInv (queryLineageDag st target).1 := by
  rcases hInv with ⟨hCnt, hVer, hLe, hMatch⟩
  unfold queryLineageDag; split
  · exact ⟨hCnt, hVer, hLe, hMatch⟩
  · unfold lineageCacheInv; refine ⟨hCnt, hVer, Nat.le_refl _, ?_⟩; intro _ _; rfl
theorem query_lineage_exact_oracle_equivalence (st : LineageDagCacheState) (target : Nat)
    (hInv : lineageCacheInv st) : (queryLineageDag st target).2 = oracleDagValid st.genCount target := by
  rcases hInv with ⟨_, _, _, hMatch⟩
  unfold queryLineageDag; split
  · rename_i hFresh; unfold lineageCacheFresh at hFresh
    simp only [Bool.and_eq_true, beq_iff_eq] at hFresh
    rcases hFresh with ⟨⟨hPres, hVerEq⟩, hTgtEq⟩; rw [← hTgtEq]; exact hMatch hPres hVerEq
  · rfl
theorem query_lineage_hit_zero_ascent_runs (st : LineageDagCacheState) (target : Nat)
    (hFresh : lineageCacheFresh st target = true) :
    (queryLineageDag st target).1.ascentRuns = st.ascentRuns := by
  unfold queryLineageDag; simp [hFresh]
theorem query_lineage_hit_increments_hits (st : LineageDagCacheState) (target : Nat)
    (hFresh : lineageCacheFresh st target = true) :
    (queryLineageDag st target).1.cacheHits = st.cacheHits + 1 := by
  unfold queryLineageDag; simp [hFresh]
theorem query_lineage_miss_increments_ascent_runs (st : LineageDagCacheState) (target : Nat)
    (hMiss : lineageCacheFresh st target = false) :
    (queryLineageDag st target).1.ascentRuns = st.ascentRuns + 1 := by
  unfold queryLineageDag; simp [hMiss]
theorem query_lineage_populates_fresh_cache (st : LineageDagCacheState) (target : Nat) :
    lineageCacheFresh (queryLineageDag st target).1 target = true := by
  unfold queryLineageDag; split
  · rename_i hFresh; exact hFresh
  · unfold lineageCacheFresh; simp
theorem query_lineage_repeat_zero_extra_ascent (st : LineageDagCacheState) (target : Nat) :
    (queryLineageDag (queryLineageDag st target).1 target).1.ascentRuns =
    (queryLineageDag st target).1.ascentRuns :=
  query_lineage_hit_zero_ascent_runs _ target (query_lineage_populates_fresh_cache st target)
theorem query_lineage_conservation (st : LineageDagCacheState) (target : Nat) :
    (queryLineageDag st target).1.ascentRuns + (queryLineageDag st target).1.cacheHits =
    st.ascentRuns + st.cacheHits + 1 := by
  unfold queryLineageDag; split <;> dsimp only <;> omega
theorem append_lineage_strictly_monotone_version (st : LineageDagCacheState) :
    st.genVersion < (appendLineageGeneration st).genVersion := by
  unfold appendLineageGeneration; dsimp only; omega

/-! ## Domain 6: Bounded EWMA Convergence, Monotonic Epoch Fence & Lifecycle Conservation -/

def clampBounded (v lo hi : Nat) : Nat := if v < lo then lo else if v > hi then hi else v
def ewmaBlend (oldVal sampleVal lo hi : Nat) : Nat :=
  clampBounded ((oldVal * 3 + clampBounded sampleVal lo hi) / 4) lo hi
def winsorizedLatEwma (oldVal sampleVal lo hi : Nat) : Nat :=
  let cap := min hi (oldVal * 2)
  let s := clampBounded sampleVal lo cap
  clampBounded ((oldVal * 3 + s) / 4) lo hi

structure WaveGovernorState where
  closed : Bool
  epoch : Nat
  alphaBp : Nat
  lats : BucketLatencies
  wavesGoverned : Nat
  bOneWaves : Nat
  batchedWaves : Nat
  staleRejected : Nat

def minLatUs : Nat := 1000
def maxLatUs : Nat := 500000
def defaultBucketLatencies : BucketLatencies :=
  { latOne := 18000, latTwo := 25000, latFour := 38000,
    latEight := 47000, latSixteen := 70000, latThirty := 119000 }
def updateBucketLatencies (ls : BucketLatencies) (b obsUs : Nat) : BucketLatencies :=
  let upd := fun old => winsorizedLatEwma old obsUs minLatUs maxLatUs
  if b <= 1 then { ls with latOne := upd ls.latOne }
  else if b <= 2 then { ls with latTwo := upd ls.latTwo }
  else if b <= 4 then { ls with latFour := upd ls.latFour }
  else if b <= 8 then { ls with latEight := upd ls.latEight }
  else if b <= 16 then { ls with latSixteen := upd ls.latSixteen }
  else { ls with latThirty := upd ls.latThirty }
def initWaveGovernor : WaveGovernorState :=
  { closed := false, epoch := 1, alphaBp := 6500, lats := defaultBucketLatencies,
    wavesGoverned := 0, bOneWaves := 0, batchedWaves := 0, staleRejected := 0 }
def governSelectWave (g : WaveGovernorState) (draftLen maxGamma seqRem maxBatch : Nat) :
    WaveGovernorState × Nat :=
  let cap := effectiveBatchCap draftLen maxGamma seqRem maxBatch
  let chosen := if g.closed then 1 else selectOptimalBatch g.lats g.alphaBp cap
  ({ g with wavesGoverned := g.wavesGoverned + 1,
            bOneWaves := if chosen == 1 then g.bOneWaves + 1 else g.bOneWaves,
            batchedWaves := if chosen > 1 then g.batchedWaves + 1 else g.batchedWaves }, chosen)
def governObserveWave (g : WaveGovernorState) (obsEpoch b sampleAlphaBp obsUs : Nat) :
    WaveGovernorState :=
  if g.closed || obsEpoch != g.epoch then { g with staleRejected := g.staleRejected + 1 }
  else { g with alphaBp := if b > 1 then ewmaBlend g.alphaBp sampleAlphaBp 0 bpScale else g.alphaBp,
                lats := updateBucketLatencies g.lats b obsUs }
def governResetEpoch (g : WaveGovernorState) : WaveGovernorState :=
  if g.closed then g
  else { g with epoch := g.epoch + 1, alphaBp := 5000, lats := defaultBucketLatencies }
def governBeginTurn (g : WaveGovernorState) : WaveGovernorState :=
  if g.closed then g
  else { g with alphaBp := min bpScale (max g.alphaBp 6500) }
def governClose (g : WaveGovernorState) : WaveGovernorState := { g with closed := true }
def boundedLatencies (ls : BucketLatencies) : Prop :=
  minLatUs <= ls.latOne /\ ls.latOne <= maxLatUs /\
  minLatUs <= ls.latTwo /\ ls.latTwo <= maxLatUs /\
  minLatUs <= ls.latFour /\ ls.latFour <= maxLatUs /\
  minLatUs <= ls.latEight /\ ls.latEight <= maxLatUs /\
  minLatUs <= ls.latSixteen /\ ls.latSixteen <= maxLatUs /\
  minLatUs <= ls.latThirty /\ ls.latThirty <= maxLatUs

theorem clamp_bounded_in_range (v lo hi : Nat) (h : lo <= hi) :
    lo <= clampBounded v lo hi /\ clampBounded v lo hi <= hi := by
  unfold clampBounded; split <;> try omega
  split <;> omega
theorem ewma_blend_in_range (oldVal sampleVal lo hi : Nat) (h : lo <= hi) :
    lo <= ewmaBlend oldVal sampleVal lo hi /\ ewmaBlend oldVal sampleVal lo hi <= hi :=
  clamp_bounded_in_range _ lo hi h
theorem winsorized_lat_ewma_in_range (oldVal sampleVal lo hi : Nat) (h : lo <= hi) :
    lo <= winsorizedLatEwma oldVal sampleVal lo hi /\ winsorizedLatEwma oldVal sampleVal lo hi <= hi :=
  clamp_bounded_in_range _ lo hi h
theorem winsorized_lat_ewma_bounded_jump (oldVal sampleVal lo hi : Nat)
    (hLo : lo <= oldVal) (hHi : oldVal <= hi) :
    winsorizedLatEwma oldVal sampleVal lo hi <= (oldVal * 5) / 4 := by
  unfold winsorizedLatEwma clampBounded
  dsimp only
  repeat (first | omega | split)
theorem ewma_blend_fixed_point (x lo hi : Nat) (hLo : lo <= x) (hHi : x <= hi) :
    ewmaBlend x x lo hi = x := by
  unfold ewmaBlend clampBounded
  have hNotLt : ¬ (x < lo) := by omega
  have hNotGt : ¬ (x > hi) := by omega
  have hAvg : (x * 3 + x) / 4 = x := by omega
  simp [hNotLt, hNotGt, hAvg]
theorem default_latencies_bounded : boundedLatencies defaultBucketLatencies := by
  simp [boundedLatencies, defaultBucketLatencies, minLatUs, maxLatUs]
theorem default_latencies_valid : validLatencies defaultBucketLatencies := by
  simp [validLatencies, defaultBucketLatencies]
theorem default_latencies_monotone : monotoneLatencies defaultBucketLatencies := by
  simp [monotoneLatencies, defaultBucketLatencies]
theorem bounded_implies_valid_latencies (ls : BucketLatencies) (h : boundedLatencies ls) :
    validLatencies ls := by
  unfold boundedLatencies minLatUs at h; unfold validLatencies; omega
theorem update_latencies_preserves_bounded (ls : BucketLatencies) (b obsUs : Nat)
    (h : boundedLatencies ls) : boundedLatencies (updateBucketLatencies ls b obsUs) := by
  have hLe : minLatUs <= maxLatUs := by simp [minLatUs, maxLatUs]
  rcases h with ⟨hOneL, hOneH, hTwoL, hTwoH, hFourL, hFourH,
                 hEightL, hEightH, hSixL, hSixH, hThrL, hThrH⟩
  unfold updateBucketLatencies; dsimp only; split
  · have ⟨a, c⟩ := winsorized_lat_ewma_in_range ls.latOne obsUs minLatUs maxLatUs hLe
    exact ⟨a, c, hTwoL, hTwoH, hFourL, hFourH, hEightL, hEightH, hSixL, hSixH, hThrL, hThrH⟩
  · split
    · have ⟨a, c⟩ := winsorized_lat_ewma_in_range ls.latTwo obsUs minLatUs maxLatUs hLe
      exact ⟨hOneL, hOneH, a, c, hFourL, hFourH, hEightL, hEightH, hSixL, hSixH, hThrL, hThrH⟩
    · split
      · have ⟨a, c⟩ := winsorized_lat_ewma_in_range ls.latFour obsUs minLatUs maxLatUs hLe
        exact ⟨hOneL, hOneH, hTwoL, hTwoH, a, c, hEightL, hEightH, hSixL, hSixH, hThrL, hThrH⟩
      · split
        · have ⟨a, c⟩ := winsorized_lat_ewma_in_range ls.latEight obsUs minLatUs maxLatUs hLe
          exact ⟨hOneL, hOneH, hTwoL, hTwoH, hFourL, hFourH, a, c, hSixL, hSixH, hThrL, hThrH⟩
        · split
          · have ⟨a, c⟩ := winsorized_lat_ewma_in_range ls.latSixteen obsUs minLatUs maxLatUs hLe
            exact ⟨hOneL, hOneH, hTwoL, hTwoH, hFourL, hFourH, hEightL, hEightH, a, c, hThrL, hThrH⟩
          · have ⟨a, c⟩ := winsorized_lat_ewma_in_range ls.latThirty obsUs minLatUs maxLatUs hLe
            exact ⟨hOneL, hOneH, hTwoL, hTwoH, hFourL, hFourH, hEightL, hEightH, hSixL, hSixH, a, c⟩
theorem govern_select_always_canonical (g : WaveGovernorState) (d m s x : Nat) :
    isCanonicalBatch (governSelectWave g d m s x).2 = true := by
  unfold governSelectWave; dsimp only; split
  · exact canonical_one_admitted
  · exact select_optimal_always_canonical _ _ _
theorem govern_select_closed_returns_one (g : WaveGovernorState) (d m s x : Nat)
    (hCl : g.closed = true) : (governSelectWave g d m s x).2 = 1 := by
  unfold governSelectWave; simp [hCl]
theorem govern_select_zero_dummy_padding (g : WaveGovernorState) (d m s x : Nat)
    (hs : 1 <= s) (hx : 1 <= x) : (governSelectWave g d m s x).2 <= d + 1 := by
  unfold governSelectWave; dsimp only; split
  · omega
  · have hP := effective_cap_positive d m s x
    have hZ := effective_cap_zero_dummy_padding d m s x hs hx
    have hS := select_optimal_never_exceeds_cap g.lats g.alphaBp (effectiveBatchCap d m s x) hP
    omega
theorem govern_select_preserves_wave_conservation (g : WaveGovernorState) (d m s x : Nat)
    (hInv : g.wavesGoverned = g.bOneWaves + g.batchedWaves) :
    (governSelectWave g d m s x).1.wavesGoverned =
    (governSelectWave g d m s x).1.bOneWaves + (governSelectWave g d m s x).1.batchedWaves := by
  have hPos : 1 <= (if g.closed then 1 else selectOptimalBatch g.lats g.alphaBp (effectiveBatchCap d m s x)) := by
    split; omega; exact select_optimal_positive _ _ _
  unfold governSelectWave; dsimp only
  generalize (if g.closed = true then 1 else selectOptimalBatch g.lats g.alphaBp (effectiveBatchCap d m s x)) = ch at hPos ⊢
  cases hEq : (ch == 1) with
  | true => have hOne : ch = 1 := beq_iff_eq.mp hEq; subst hOne; simp; omega
  | false =>
    have hNe : ch ≠ 1 := beq_eq_false_iff_ne.mp hEq
    have hGt : ch > 1 := by omega
    simp only [Bool.false_eq_true, ↓reduceIte, hGt]; omega
theorem govern_observe_stale_epoch_rejected (g : WaveGovernorState) (obsEp b a u : Nat)
    (hNe : obsEp ≠ g.epoch) :
    (governObserveWave g obsEp b a u).staleRejected = g.staleRejected + 1 /\
    (governObserveWave g obsEp b a u).alphaBp = g.alphaBp := by
  unfold governObserveWave
  have hC : (g.closed || obsEp != g.epoch) = true := by simp [bne_iff_ne, hNe]
  simp [hC]
theorem govern_observe_closed_rejected (g : WaveGovernorState) (obsEp b a u : Nat)
    (hCl : g.closed = true) :
    (governObserveWave g obsEp b a u).staleRejected = g.staleRejected + 1 /\
    (governObserveWave g obsEp b a u).alphaBp = g.alphaBp := by
  unfold governObserveWave; simp [hCl]
theorem govern_observe_preserves_alpha_and_latencies (g : WaveGovernorState) (obsEp b a u : Nat)
    (hAlpha : g.alphaBp <= bpScale) (hLat : boundedLatencies g.lats) :
    (governObserveWave g obsEp b a u).alphaBp <= bpScale /\
    boundedLatencies (governObserveWave g obsEp b a u).lats := by
  unfold governObserveWave; split
  · exact ⟨hAlpha, hLat⟩
  · constructor
    · split
      · exact (ewma_blend_in_range g.alphaBp a 0 bpScale (by simp [bpScale])).2
      · exact hAlpha
    · exact update_latencies_preserves_bounded g.lats b u hLat
theorem govern_close_is_sticky_on_reset (g : WaveGovernorState) :
    (governResetEpoch (governClose g)).closed = true := by
  unfold governClose governResetEpoch; simp
theorem govern_close_is_sticky_on_observe (g : WaveGovernorState) (obsEp b a u : Nat) :
    (governObserveWave (governClose g) obsEp b a u).closed = true := by
  unfold governClose governObserveWave; simp
theorem govern_reset_strictly_advances_epoch (g : WaveGovernorState) (hOpen : g.closed = false) :
    g.epoch < (governResetEpoch g).epoch := by
  unfold governResetEpoch; simp [hOpen]
theorem govern_reset_preserves_bounded_latencies (g : WaveGovernorState)
    (hLat : boundedLatencies g.lats) : boundedLatencies (governResetEpoch g).lats := by
  unfold governResetEpoch; split; exact hLat; exact default_latencies_bounded
theorem govern_begin_turn_preserves_alpha_bound (g : WaveGovernorState)
    (hAlpha : g.alphaBp <= bpScale) : (governBeginTurn g).alphaBp <= bpScale := by
  unfold governBeginTurn bpScale; split; exact hAlpha; dsimp only; omega
theorem govern_begin_turn_preserves_latencies (g : WaveGovernorState) :
    (governBeginTurn g).lats = g.lats := by
  unfold governBeginTurn; split <;> rfl
theorem govern_begin_turn_sticky_closed (g : WaveGovernorState) :
    (governBeginTurn (governClose g)).closed = true := by
  unfold governBeginTurn governClose; simp
theorem govern_begin_turn_lifts_collapsed_alpha (g : WaveGovernorState)
    (hOpen : g.closed = false) : 6500 <= (governBeginTurn g).alphaBp := by
  unfold governBeginTurn bpScale; simp [hOpen]; omega
theorem govern_init_satisfies_all_invariants :
    initWaveGovernor.closed = false /\ initWaveGovernor.epoch = 1 /\
    initWaveGovernor.alphaBp <= bpScale /\ boundedLatencies initWaveGovernor.lats /\
    initWaveGovernor.wavesGoverned = initWaveGovernor.bOneWaves + initWaveGovernor.batchedWaves := by
  refine ⟨rfl, rfl, by simp [initWaveGovernor, bpScale], default_latencies_bounded, rfl⟩

end Kontinuum.EpistemicWaveGovernor
