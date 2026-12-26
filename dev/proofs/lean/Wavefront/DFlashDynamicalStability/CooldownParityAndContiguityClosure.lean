-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 3/3 of `DFlashDynamicalStabilityAndAtomicitySafety`:
--   - Single-Authority Cooldown Law (Refutes 104-Wave Dual-Cooldown Starvation)
--   - Draft-Verify Cap Parity Law (Refutes Silent 12 -> 8 Tree Truncation)
--   - Unbiased Wave Latency Accounting (Refutes DFlash Ground Inflation of `tau(B)`)
--   - All-Regime KV Contiguity Law (Refutes `R1` / `R0` / `Flush` DFlash KV Holes)
--   - Native Bundle Build (`O(N^2)` dyld4 Cliff), Single-Softcap Partition Exactness,
--     Rejected-Draft Buffer Immutability & Cooldown Zero-Phantom-Observer-Cost

import Wavefront.DFlashDynamicalStability.TapFreshnessShortlistAndPrefillGround

namespace Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety

/-! ## Single-Authority Cooldown Law (Refutes 104-Wave Dual-Cooldown Starvation) -/

/-- Legacy multiplicative dual-cooldown stall waves: when `tree-grammar-driver` skips
    `outerSkip` waves on each `dn <= 1` return while `dflash-block-drafter` holds
    `innerCooldown` waves, each inner tick re-triggers an outer skip, yielding
    `(outerSkip + 1) * innerCooldown` consecutive waves with zero DFlash execution. -/
def legacyDualCooldownStallWaves (outerSkip innerCooldown : Nat) : Nat :=
  (outerSkip + 1) * innerCooldown

/-- Single-authority cooldown owned solely by `dflash-block-drafter`: bounded strictly
    by `min innerCooldown maxCooldown` with `outerSkip = 0`. -/
def singleAuthorityCooldownWaves (innerCooldown maxCooldown : Nat) : Nat :=
  min innerCooldown maxCooldown

theorem single_authority_cooldown_strictly_bounded
    (innerCooldown maxCooldown : Nat) :
    singleAuthorityCooldownWaves innerCooldown maxCooldown ≤ maxCooldown := by
  dsimp only [singleAuthorityCooldownWaves]
  omega

theorem red_neg_df_double_cooldown_104_starvation_refuted :
    legacyDualCooldownStallWaves 12 8 = 104 ∧
    legacyDualCooldownStallWaves 12 4 = 52 ∧
    singleAuthorityCooldownWaves 8 8 = 8 ∧
    singleAuthorityCooldownWaves 4 8 = 4 ∧
    singleAuthorityCooldownWaves 8 8 < legacyDualCooldownStallWaves 12 8 := by
  decide

/-! ## Draft-Verify Cap Parity Law (Refutes Silent 12 -> 8 Tree Truncation) -/

/-- Number of drafted DFlash tree nodes silently discarded when `verifyCap < draftLen`. -/
def truncatedDraftNodes (draftLen verifyCap : Nat) : Nat :=
  draftLen - verifyCap

/-- Effective verification cap when `tree-grammar-driver` honors DFlash's proposal cap
    (`effCap = min hwLim (min room (max waveCap draftLen))`). -/
def alignedVerifyCap (waveCap draftLen hwLim room : Nat) : Nat :=
  min hwLim (min room (max waveCap draftLen))

theorem draft_verify_cap_parity_no_loss
    (waveCap draftLen hwLim room : Nat)
    (hHw : draftLen ≤ hwLim)
    (hRoom : draftLen ≤ room) :
    let effCap := alignedVerifyCap waveCap draftLen hwLim room
    draftLen ≤ effCap ∧ truncatedDraftNodes draftLen effCap = 0 := by
  dsimp only [alignedVerifyCap, truncatedDraftNodes]
  omega

theorem red_neg_df_cap_truncation_12_to_8_refuted :
    truncatedDraftNodes 12 8 = 4 ∧
    alignedVerifyCap 8 12 16 64 = 12 ∧
    truncatedDraftNodes 12 (alignedVerifyCap 8 12 16 64) = 0 := by
  decide

/-! ## Unbiased Wave Latency Accounting (Refutes DFlash Ground Inflation of `tau(B)`) -/

/-- Legacy post-commit verify latency includes DFlash context-ground CB time `tGroundUs`. -/
def legacyPostCommitVerifyUs (tTargetUs tGroundUs : Nat) : Nat :=
  tTargetUs + tGroundUs

/-- Pre-commit verify latency isolates pure target verification bandwidth `tTargetUs`. -/
def preCommitVerifyUs (tTargetUs : Nat) : Nat :=
  tTargetUs

theorem pre_commit_verify_timing_unbiased
    (tTargetUs tGroundUs : Nat)
    (hGround : tGroundUs > 0) :
    preCommitVerifyUs tTargetUs = tTargetUs ∧
    preCommitVerifyUs tTargetUs < legacyPostCommitVerifyUs tTargetUs tGroundUs := by
  dsimp only [preCommitVerifyUs, legacyPostCommitVerifyUs]
  omega

theorem red_neg_df_tau_ground_inflation_refuted :
    legacyPostCommitVerifyUs 27400 2600 = 30000 ∧
    preCommitVerifyUs 27400 = 27400 ∧
    preCommitVerifyUs 27400 < legacyPostCommitVerifyUs 27400 2600 := by
  decide

/-! ## All-Regime KV Contiguity Law (Refutes `R1` / `R0` / `Flush` DFlash KV Holes) -/

/-- Legacy `R1` forced span advances target `kvPos` by `syncN` without updating DFlash KV,
    leaving a permanent RoPE/KV hole `kvPos - (basePos + ctxLen) = syncN`. -/
def dflashKvHole (kvPos basePos ctxLen : Nat) : Nat :=
  kvPos - (basePos + ctxLen)

theorem all_regime_kv_contiguity_preserved
    (basePos ctxLen kvPos syncN blockSize maxCtx : Nat)
    (hEq : basePos + ctxLen = kvPos)
    (hSync : syncN > 0)
    (hCap : maxCtx > blockSize)
    (hBase : ctxLen = 0 → basePos = 0) :
    let nextKv := kvPos + syncN
    let r := dflashPrefillGroundPlan basePos ctxLen nextKv syncN blockSize maxCtx
    dflashKvHole nextKv r.newBase r.newCtx = 0 ∧
    r.newCtx + blockSize ≤ maxCtx := by
  have hGap : kvPos + syncN > basePos + ctxLen := by omega
  have hP := df11b_prefill_ground_plan_exact_parity basePos ctxLen (kvPos + syncN) syncN blockSize maxCtx hGap hSync hCap hBase
  dsimp only [dflashKvHole]
  omega

theorem red_neg_df_r1_kv_hole_refuted :
    dflashKvHole (128 + 12) 0 128 = 12 ∧
    (let r := dflashPrefillGroundPlan 0 128 (128 + 12) 12 16 1024
     dflashKvHole (128 + 12) r.newBase r.newCtx = 0 ∧ r.newCtx = 140) := by
  decide

/-! ## Native Bundle Build & Clean Phase-1 Invariant (Refutes `O(N^2)` dyld4 Load Cliff) -/

/-- Pairwise macOS `dyld4` loader lock comparisons scale quadratically with loaded `.o1` count. -/
def dyld4PairwiseLockOps (nLoadedO1 : Nat) : Nat :=
  nLoadedO1 * (nLoadedO1 - 1) / 2

theorem native_bundle_o1_eliminates_quadratic_dyld4_cliff :
    dyld4PairwiseLockOps 1200 = 719400 ∧
    dyld4PairwiseLockOps 2 = 1 ∧
    dyld4PairwiseLockOps 1 = 0 ∧
    dyld4PairwiseLockOps 2 * 100000 < dyld4PairwiseLockOps 1200 := by
  decide

/-! ## Single-Softcap Partition Function Exactness (Refutes 81x Double-Softcap Collapse) -/

/-- Exact integer milli-unit check for `mg_dflash_block_topk_entropy_b`:
    when Pass 1 finds raw `argmax` (exploiting strict monotonicity of `s * tanh(x / s)`)
    and applies `softcap` ONCE to `sTopV[k]` and ONCE to Pass 2 `cv`, the shift error
    `|cv_max - m|` is strictly `0` (`exp(0) = 1`), preserving exact `p0 = 1 / Z`.
    Applying `softcap` twice shifts `m` below `cv_max` by `delta > 0`, collapsing
    `p0 = 1 / Z` by a factor of `exp(delta)` (~81x for `cv_max=24.7, m=20.3`). -/
def softcapShiftErrorMilli (cvMaxMilli mMilli : Nat) : Nat :=
  cvMaxMilli - mMilli

theorem single_softcap_zero_shift_error (cvMaxMilli : Nat) :
    softcapShiftErrorMilli cvMaxMilli cvMaxMilli = 0 := by
  dsimp only [softcapShiftErrorMilli]
  omega

theorem red_neg_df_double_softcap_partition_collapse_refuted :
    softcapShiftErrorMilli 24700 20300 = 4400 ∧
    softcapShiftErrorMilli 24700 24700 = 0 := by
  decide

/-! ## Rejected-Draft Buffer Immutability (Refutes Fallback Tree Clobber) -/

/-- Exact predicate for whether a speculative drafter is allowed to commit into
    the caller's shared verify buffer (`out-toks`/`out-pars`): strictly iff
    `selectedWidth > 1`. Rejected proposals (`selectedWidth ≤ 1`) MUST leave any
    existing fallback tree (`suffix`/`trace-jit`/`epistemic-ctx`) bit-identical. -/
def rejectedDraftCommitsBuffer (selectedWidth : Nat) : Bool :=
  selectedWidth > 1

def fallbackBufferAfterProposal (fallbackSig draftSig : Nat) (selectedWidth : Nat) : Nat :=
  if rejectedDraftCommitsBuffer selectedWidth then draftSig else fallbackSig

theorem rejected_draft_preserves_fallback_buffer
    (fallbackSig draftSig selectedWidth : Nat)
    (hRej : selectedWidth ≤ 1) :
    fallbackBufferAfterProposal fallbackSig draftSig selectedWidth = fallbackSig := by
  have hFalse : rejectedDraftCommitsBuffer selectedWidth = false := by
    dsimp only [rejectedDraftCommitsBuffer]
    exact decide_eq_false (by omega)
  simp [fallbackBufferAfterProposal, hFalse]

theorem red_neg_df_rejected_buffer_clobber_refuted :
    fallbackBufferAfterProposal 4040 9999 1 = 4040 ∧
    fallbackBufferAfterProposal 4040 9999 0 = 4040 ∧
    fallbackBufferAfterProposal 4040 9999 4 = 9999 := by
  decide

/-! ## Cooldown Zero-Phantom-Observer-Cost & Hysteresis Reset (Refutes t1 Deflation Loop) -/

/-- Exact per-step observer cost reported to the entropy governor:
    strictly `0` when GPU diffusion was skipped (cooldown or guard early exit),
    and `measuredUs` ONLY when diffusion actually executed on this wave. -/
def effectiveStepObsUs (didRun : Bool) (measuredUs : Nat) : Nat :=
  if didRun then measuredUs else 0

/-- Observed `t1` latency after subtracting step observer cost from wave wall-clock. -/
def observedB1Us (waveUs : Nat) (didRun : Bool) (staleDraftUs : Nat) : Nat :=
  waveUs - effectiveStepObsUs didRun staleDraftUs

theorem cooldown_skip_zero_phantom_t1_deflation
    (waveUs staleDraftUs : Nat) :
    effectiveStepObsUs false staleDraftUs = 0 ∧
    observedB1Us waveUs false staleDraftUs = waveUs := by
  simp [effectiveStepObsUs, observedB1Us]

/-- Bounded cooldown transition with hysteresis reset: once `consec + 1 ≥ maxConsec`
    engages cooldown (`cdWaves`), `consec` resets to `0` so post-cooldown probing gets
    a full `maxConsec` window instead of permanent 1-strike re-locking. -/
def cooldownNextConsec (blocked : Bool) (consec maxConsec : Nat) : Nat :=
  if !blocked then 0
  else if consec + 1 ≥ maxConsec then 0
  else consec + 1

def cooldownNextRem (blocked : Bool) (consec maxConsec cdWaves : Nat) : Nat :=
  if blocked && (consec + 1 ≥ maxConsec) then cdWaves else 0

theorem cooldown_engage_resets_consec_hysteresis
    (consec maxConsec cdWaves : Nat)
    (hPos : maxConsec ≥ 1) :
    cooldownNextConsec true consec maxConsec < maxConsec ∧
    cooldownNextRem true consec maxConsec cdWaves ≤ cdWaves := by
  dsimp only [cooldownNextConsec, cooldownNextRem]
  by_cases h : consec + 1 ≥ maxConsec
  · simp [h]; omega
  · simp [h]; omega

theorem red_neg_df_cooldown_phantom_obs_deflation_refuted :
    observedB1Us 25800 false 6400 = 25800 ∧
    (25800 - 6400 = 19400) ∧
    cooldownNextConsec true 2 3 = 0 ∧
    cooldownNextRem true 2 3 8 = 8 ∧
    cooldownNextConsec true 0 3 = 1 ∧
    cooldownNextRem true 0 3 8 = 0 := by
  decide

end Kontinuum.Wavefront.DFlashDynamicalStabilityAndAtomicitySafety
