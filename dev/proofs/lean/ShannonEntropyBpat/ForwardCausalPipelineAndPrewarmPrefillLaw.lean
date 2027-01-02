/-
  Forward-Causal Async Pipeline, Phase-Boundary Observer Hygiene, and
  Prewarm-Aligned Multi-Turn Delta Prefill Law
  (`dev/proofs/lean/ShannonEntropyBpat/ForwardCausalPipelineAndPrewarmPrefillLaw.lean`).

  Proves three decoupled correctness and throughput laws for multi-turn
  speculative decoding:
    1. Zero-Schizophrenia Forward-Causal Async Pipeline:
       In the 3-stage pipelined decode loop where Stage 1 commits `nAcc`
       tokens to GPU KV and immediately launches the next wave from
       `acc[nAcc - 1]`, Stage 2 stability evaluation MUST preserve
       `capN = nAcc` (`drop = 0`) and `asyncRollbackRewindLen = 0` so
       `emittedPos + inflightTokens = kvPos = dflashPos` at every step,
       while synchronous single-thread decoding preserves exact `capN = 1`
       retroactive truncation.
    2. Phase-Boundary Observer Reset & Syntax-Safe Paragraph-Loop Guard:
       Exiting reasoning into Answer (either naturally or via forced closure)
       always resets the rolling token loop observer, and non-CJK code/ASCII
       suffixes require `>= 24` contiguous tokens (`>= 2 * baseMin`) while
       CJK ideograph prose preserves `max(8, baseMin)` (`10`).
    3. Prewarm-Aligned Small-Delta Multi-Turn Prefill Partition:
       Every In-RAM Strided small delta `n in [1..31]` partitions into at
       most 3 chunks whose sum equals `n` and whose widths all belong to
       the SilenceWarm prewarmed set `{1..8, 12, 16}` (`0` cold compiles),
       leaving Over-RAM and large prefills (`n >= 32`) untouched.

  Zero `sorry`, zero `axiom`, zero warnings under `lean -M 1024 -DwarningAsError=true`.
-/

namespace ForwardCausalPipelineAndPrewarmPrefillLaw

def maxNat (a b : Nat) : Nat :=
  if a >= b then a else b

/-! ## Section 1: Zero-Schizophrenia Forward-Causal Async Pipeline Law -/

def effectiveStabilityCapN (allowRetroactiveTrunc : Bool) (veto : Bool) (nAcc : Nat) : Nat :=
  if allowRetroactiveTrunc && veto && decide (nAcc > 1) then 1 else nAcc

def effectiveStabilityDrop (allowRetroactiveTrunc : Bool) (veto : Bool) (nAcc : Nat) : Nat :=
  nAcc - effectiveStabilityCapN allowRetroactiveTrunc veto nAcc

def asyncRollbackRewindLen (allowRetroactiveTrunc : Bool) (drop : Nat) : Nat :=
  if allowRetroactiveTrunc then drop else 0

theorem async_pipeline_zero_drop (veto : Bool) (nAcc : Nat) :
    effectiveStabilityCapN false veto nAcc = nAcc ∧
    effectiveStabilityDrop false veto nAcc = 0 := by
  simp [effectiveStabilityCapN, effectiveStabilityDrop]

theorem async_pipeline_zero_stale_kv_rewind (drop : Nat) :
    asyncRollbackRewindLen false drop = 0 := by
  rfl

theorem async_pipeline_kv_transcript_conservation
    (kvPos emittedPos inflight nAcc : Nat) (veto : Bool)
    (hInv : emittedPos + inflight = kvPos)
    (hDrain : nAcc <= inflight) :
    let capN := effectiveStabilityCapN false veto nAcc
    let rewind := asyncRollbackRewindLen false (effectiveStabilityDrop false veto nAcc)
    (emittedPos + capN) + (inflight - nAcc) = kvPos - rewind := by
  simp only [effectiveStabilityCapN, asyncRollbackRewindLen,
    Bool.false_and, Bool.false_eq_true, ↓reduceIte, Nat.sub_zero]
  omega

theorem sync_pipeline_preserves_legacy_veto (nAcc : Nat) (h : nAcc > 1) :
    effectiveStabilityCapN true true nAcc = 1 ∧
    effectiveStabilityDrop true true nAcc = nAcc - 1 ∧
    asyncRollbackRewindLen true (effectiveStabilityDrop true true nAcc) = nAcc - 1 := by
  simp [effectiveStabilityCapN, effectiveStabilityDrop, asyncRollbackRewindLen, h]

theorem cap_n_never_exceeds_n_acc (allowRetro veto : Bool) (nAcc : Nat) :
    effectiveStabilityCapN allowRetro veto nAcc <= nAcc := by
  unfold effectiveStabilityCapN
  split
  · rename_i h
    have hgt : nAcc > 1 := by
      simp [Bool.and_eq_true] at h
      exact h.2
    omega
  · exact Nat.le_refl nAcc

/-! ## Section 2: Phase-Boundary Observer Reset & Syntax-Safe Paragraph-Loop Guard -/

def paragraphLoopEffectiveMinMatch (baseMin : Nat) (suffixHasCjk : Bool) : Nat :=
  let b := maxNat 8 baseMin
  if suffixHasCjk then b else maxNat 24 (2 * b)

def phaseExitResetRequired (phaseExited : Bool) (forceCloseThink : Bool) : Bool :=
  phaseExited || forceCloseThink

theorem paragraph_loop_cjk_identity (baseMin : Nat) (h : baseMin >= 8) :
    paragraphLoopEffectiveMinMatch baseMin true = baseMin := by
  simp only [paragraphLoopEffectiveMinMatch, maxNat, ↓reduceIte]
  split <;> omega

theorem paragraph_loop_ascii_code_protected (baseMin : Nat) :
    paragraphLoopEffectiveMinMatch baseMin false >= 24 := by
  simp only [paragraphLoopEffectiveMinMatch, maxNat, Bool.false_eq_true, ↓reduceIte]
  split <;> (split <;> omega)

theorem paragraph_loop_ascii_strictly_more_selective (baseMin : Nat) :
    paragraphLoopEffectiveMinMatch baseMin false >=
    paragraphLoopEffectiveMinMatch baseMin true := by
  simp only [paragraphLoopEffectiveMinMatch, maxNat, Bool.false_eq_true, ↓reduceIte]
  split
  · split <;> omega
  · split <;> omega

theorem phase_exit_always_resets_observer (phaseExited forceCloseThink : Bool)
    (h : phaseExited = true ∨ forceCloseThink = true) :
    phaseExitResetRequired phaseExited forceCloseThink = true := by
  unfold phaseExitResetRequired
  cases h with
  | inl hp => simp [hp]
  | inr hf => simp [hf]

def thinkCloseBySkeletonAdmissible (inThink : Bool) (cskel : Bool) (nextStalls : Nat) : Bool :=
  inThink && cskel && decide (nextStalls >= 3)

theorem single_skeleton_hit_never_force_closes_think (inThink cskel : Bool) (st : Nat)
    (h : st <= 2) :
    thinkCloseBySkeletonAdmissible inThink cskel st = false := by
  unfold thinkCloseBySkeletonAdmissible
  have hd : decide (st >= 3) = false := by simp; omega
  simp [hd]

theorem sustained_skeleton_loop_force_closes_think (st : Nat) (h : st >= 3) :
    thinkCloseBySkeletonAdmissible true true st = true := by
  unfold thinkCloseBySkeletonAdmissible
  simp [h]

/-! ## Section 3: Prewarm-Aligned Small-Delta Multi-Turn Prefill Partition Law -/

def isPrewarmedInRamWidth (w : Nat) : Bool :=
  (decide (1 <= w) && decide (w <= 8)) || (w == 12) || (w == 16)

def prewarmSmallSub16 (n : Nat) : List Nat :=
  if n == 0 then []
  else if (decide (n <= 8) || (n == 12) || (n == 16)) then [n]
  else [8, n - 8]

def prewarmAlignedSmallDeltaChunks (inramStrided : Bool) (n : Nat) : List Nat :=
  if n == 0 then []
  else if (!inramStrided || decide (n >= 32)) then [n]
  else if n <= 16 then prewarmSmallSub16 n
  else 16 :: prewarmSmallSub16 (n - 16)

def sumList : List Nat → Nat
  | [] => 0
  | x :: xs => x + sumList xs

def allPrewarmed : List Nat → Bool
  | [] => true
  | x :: xs => isPrewarmedInRamWidth x && allPrewarmed xs

private theorem sub16_sum_exact (n : Nat) (h : n <= 16) :
    sumList (prewarmSmallSub16 n) = n := by
  unfold prewarmSmallSub16
  split
  · rename_i h0
    have : n = 0 := beq_iff_eq.mp h0
    subst this; rfl
  · split
    · simp [sumList]
    · rename_i h0 hnot
      have hgt8 : n > 8 := by
        cases hd : decide (n <= 8)
        · have : ¬ (n <= 8) := of_decide_eq_false hd
          omega
        · exfalso; apply hnot; simp [hd]
      simp [sumList]
      omega

private theorem sub16_all_prewarmed (n : Nat) (h1 : 1 <= n) (h2 : n <= 16) :
    allPrewarmed (prewarmSmallSub16 n) = true := by
  unfold prewarmSmallSub16
  split
  · rename_i h0
    have : n = 0 := beq_iff_eq.mp h0
    omega
  · split
    · rename_i _ hdir
      simp only [allPrewarmed, Bool.and_true, isPrewarmedInRamWidth]
      have hge1 : decide (1 <= n) = true := by simp [h1]
      rw [hge1, Bool.true_and]
      exact hdir
    · rename_i _ hnot
      have hgt8 : n > 8 := by
        cases hd : decide (n <= 8)
        · have : ¬ (n <= 8) := of_decide_eq_false hd
          omega
        · exfalso; apply hnot; simp [hd]
      simp only [allPrewarmed, isPrewarmedInRamWidth, Bool.and_true]
      have hsub1 : 1 <= n - 8 := by omega
      have hsub8 : n - 8 <= 8 := by omega
      simp [hsub1, hsub8]

private theorem sub16_len_le_2 (n : Nat) :
    (prewarmSmallSub16 n).length <= 2 := by
  unfold prewarmSmallSub16
  split
  · simp
  · split <;> simp

theorem prewarm_small_delta_exact_token_conservation (inramStrided : Bool) (n : Nat) :
    sumList (prewarmAlignedSmallDeltaChunks inramStrided n) = n := by
  unfold prewarmAlignedSmallDeltaChunks
  split
  · rename_i h0
    have : n = 0 := beq_iff_eq.mp h0
    subst this; rfl
  · split
    · simp [sumList]
    · rename_i _ hnot
      have hlt32 : n < 32 := by
        cases hd : decide (n >= 32)
        · have : ¬ (n >= 32) := of_decide_eq_false hd
          omega
        · exfalso; apply hnot; simp [hd]
      split
      · rename_i h16
        exact sub16_sum_exact n h16
      · rename_i hgt16
        simp only [sumList]
        have hs := sub16_sum_exact (n - 16) (by omega)
        omega

theorem prewarm_small_delta_all_chunks_prewarmed (n : Nat) (h1 : 1 <= n) (h2 : n <= 31) :
    allPrewarmed (prewarmAlignedSmallDeltaChunks true n) = true := by
  unfold prewarmAlignedSmallDeltaChunks
  split
  · rename_i h0
    have : n = 0 := beq_iff_eq.mp h0
    omega
  · split
    · rename_i _ hskip
      simp at hskip
      omega
    · split
      · rename_i _ _ h16
        exact sub16_all_prewarmed n h1 h16
      · rename_i _ _ hgt16
        simp only [allPrewarmed, isPrewarmedInRamWidth]
        have htail := sub16_all_prewarmed (n - 16) (by omega) (by omega)
        simp [htail]

theorem prewarm_small_delta_bounded_chunk_count (inramStrided : Bool) (n : Nat) :
    (prewarmAlignedSmallDeltaChunks inramStrided n).length <= 3 := by
  unfold prewarmAlignedSmallDeltaChunks
  split
  · simp
  · split
    · simp
    · split
      · have h := sub16_len_le_2 n; omega
      · simp only [List.length_cons]
        have h := sub16_len_le_2 (n - 16); omega

theorem prewarm_small_delta_overram_identity (n : Nat) (h : n > 0) :
    prewarmAlignedSmallDeltaChunks false n = [n] := by
  unfold prewarmAlignedSmallDeltaChunks
  split
  · rename_i h0
    have : n = 0 := beq_iff_eq.mp h0
    omega
  · simp

theorem prewarm_turn4_15_exact :
    prewarmAlignedSmallDeltaChunks true 15 = [8, 7] := by
  rfl

theorem prewarm_turn1_27_exact :
    prewarmAlignedSmallDeltaChunks true 27 = [16, 8, 3] := by
  rfl

end ForwardCausalPipelineAndPrewarmPrefillLaw
