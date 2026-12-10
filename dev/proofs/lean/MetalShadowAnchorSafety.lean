import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

/-!
  Metal Shadow-DRAM Anchor Convergence & Concave Circuit-Breaker Safety
  (`dev/proofs/lean/MetalShadowAnchorSafety.lean`, `REQ-DELC-43`, `RT-118..RT-124`).

  Unbounded algebraic & inductive safety theorems mechanized directly on
  `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof.Patch`,
  `LeanPoo.Proof.Batch`) — strictly non-overlapping with the bounded
  concurrent interleaving checks in `dev/proofs/quint/metal_shadow_anchor_spec.qnt`.
-/

namespace MetalShadowAnchorSafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Prototype Precedence Linearization via `LeanPoo.C4.VerifiedOrder`
-- ============================================================================

def shadowAnchorProtoGraph : Graph :=
  ⟨[ ⟨"MetalShadowAnchorCoordinator",
        [["MetalShadowAnchorPolicy", "DramCompositionalFrameFabric", "DramTierCascadeCoordinator"]],
        false⟩
   , ⟨"MetalShadowAnchorPolicy", [["ResidencyFloorPolicy"]], false⟩
   , ⟨"DramCompositionalFrameFabric", [["ResidencyFloorPolicy"]], false⟩
   , ⟨"DramTierCascadeCoordinator", [["ResidencyFloorPolicy"]], false⟩
   , ⟨"ResidencyFloorPolicy", [], true⟩ ]⟩

theorem thm1_shadow_anchor_c4_verified_linearization :
    (linearizeVerified shadowAnchorProtoGraph "MetalShadowAnchorCoordinator").toOption.map (·.output) =
      some ["MetalShadowAnchorCoordinator",
            "MetalShadowAnchorPolicy",
            "DramCompositionalFrameFabric",
            "DramTierCascadeCoordinator",
            "ResidencyFloorPolicy"] := by
  native_decide

theorem thm2_shadow_anchor_c4_nodup :
    match (linearizeVerified shadowAnchorProtoGraph "MetalShadowAnchorCoordinator").toOption with
    | some ord => ord.output.Nodup
    | none => False := by
  have h := thm1_shadow_anchor_c4_verified_linearization
  cases hlin : (linearizeVerified shadowAnchorProtoGraph "MetalShadowAnchorCoordinator").toOption with
  | none =>
      rw [hlin] at h
      simp at h
  | some ord =>
      exact ord.nodup

-- ============================================================================
-- 2. Unbounded 4-Tier Compositional Resume & Cryptographic Tenant Isolation
--    (`RT-122`, `RT-123`, `RT-124`)
-- ============================================================================

inductive ResumeTier where
  | gpuExactPrefix
  | dramShadowExact
  | dramCompositional
  | coldFullPrefill
  deriving DecidableEq, Repr

def maxSeamBps : Nat := 800

def classifyResumeTier
    (tenantMatch : Bool)
    (gpuLive : Bool)
    (shadowLive : Bool)
    (exactPrefix : Bool)
    (compOk : Bool)
    (seamBps : Nat) : ResumeTier :=
  if !tenantMatch then
    .coldFullPrefill
  else if gpuLive && exactPrefix then
    .gpuExactPrefix
  else if shadowLive && exactPrefix then
    .dramShadowExact
  else if compOk && decide (seamBps < maxSeamBps) then
    .dramCompositional
  else
    .coldFullPrefill

theorem thm3_tenant_mismatch_always_fails_closed
    (gpuLive shadowLive exactPrefix compOk : Bool) (seamBps : Nat) :
    classifyResumeTier false gpuLive shadowLive exactPrefix compOk seamBps =
      .coldFullPrefill := by
  simp [classifyResumeTier]

theorem thm4_gpu_exact_dominates_shadow_and_comp
    (shadowLive compOk : Bool) (seamBps : Nat) :
    classifyResumeTier true true shadowLive true compOk seamBps =
      .gpuExactPrefix := by
  simp [classifyResumeTier]

theorem thm5_breaker_evicted_gpu_resumes_from_dram_shadow
    (compOk : Bool) (seamBps : Nat) :
    classifyResumeTier true false true true compOk seamBps =
      .dramShadowExact := by
  simp [classifyResumeTier]

theorem thm6_reordered_par_blocks_use_compositional_below_seam_gate
    (gpuLive shadowLive : Bool) (seamBps : Nat) (hSeam : seamBps < maxSeamBps) :
    classifyResumeTier true gpuLive shadowLive false true seamBps =
      .dramCompositional := by
  simp [classifyResumeTier, hSeam]

theorem thm7_seam_ge_800bps_always_fails_closed
    (gpuLive shadowLive compOk : Bool) (seamBps : Nat) (hSeam : maxSeamBps ≤ seamBps) :
    classifyResumeTier true gpuLive shadowLive false compOk seamBps =
      .coldFullPrefill := by
  have hnot : ¬ (seamBps < maxSeamBps) := Nat.not_lt.mpr hSeam
  simp [classifyResumeTier, hnot]

-- ============================================================================
-- 3. Unbounded Monotonic Multi-Turn Prefix Anchor Advance (`RT-123`)
-- ============================================================================

structure AnchorProgress where
  prefixLen : Nat
  advanceGen : Nat
  deriving DecidableEq

def advanceAnchor (cur : AnchorProgress) (nextLen : Nat) : AnchorProgress :=
  if cur.prefixLen < nextLen then
    ⟨nextLen, cur.advanceGen + 1⟩
  else
    cur

theorem thm8_anchor_advance_monotone_len (cur : AnchorProgress) (nextLen : Nat) :
    cur.prefixLen ≤ (advanceAnchor cur nextLen).prefixLen := by
  unfold advanceAnchor
  split
  · exact Nat.le_of_lt ‹_›
  · exact Nat.le_refl _

theorem thm9_anchor_advance_strict_on_extension (cur : AnchorProgress) (nextLen : Nat)
    (hExt : cur.prefixLen < nextLen) :
    (advanceAnchor cur nextLen).prefixLen = nextLen ∧
    (advanceAnchor cur nextLen).advanceGen = cur.advanceGen + 1 := by
  simp [advanceAnchor, hExt]

theorem thm10_multiturn_anchor_fold_monotone (cur : AnchorProgress) (turns : List Nat) :
    cur.prefixLen ≤ (turns.foldl advanceAnchor cur).prefixLen ∧
    cur.advanceGen ≤ (turns.foldl advanceAnchor cur).advanceGen := by
  induction turns generalizing cur with
  | nil => exact ⟨Nat.le_refl _, Nat.le_refl _⟩
  | cons t ts ih =>
      have h1 : cur.prefixLen ≤ (advanceAnchor cur t).prefixLen :=
        thm8_anchor_advance_monotone_len cur t
      have h2 : cur.advanceGen ≤ (advanceAnchor cur t).advanceGen := by
        unfold advanceAnchor
        split
        · exact Nat.le_succ _
        · exact Nat.le_refl _
      have hrest := ih (advanceAnchor cur t)
      exact ⟨Nat.le_trans h1 hrest.1, Nat.le_trans h2 hrest.2⟩

-- ============================================================================
-- 4. Unbounded Epoch-Fenced Circuit Breaker & Burn-Velocity Gate (`RT-118`)
-- ============================================================================

def breakerRecoveryEligible
    (isOpen : Bool) (nowUs openUntilUs availMib rRecoverMib swapRate pageRate burnRate burnTrip : Nat)
    (kernelCrit : Bool) : Bool :=
  isOpen &&
  decide (openUntilUs ≤ nowUs) &&
  decide (rRecoverMib ≤ availMib) &&
  decide (swapRate = 0) &&
  decide (pageRate = 0) &&
  decide (burnRate < burnTrip) &&
  !kernelCrit

theorem thm11_burn_velocity_blocks_recovery
    (isOpen kernelCrit : Bool)
    (nowUs openUntilUs availMib rRecoverMib swapRate pageRate burnRate burnTrip : Nat)
    (hBurn : burnTrip ≤ burnRate) :
    breakerRecoveryEligible isOpen nowUs openUntilUs availMib rRecoverMib
      swapRate pageRate burnRate burnTrip kernelCrit = false := by
  have hnot : ¬ (burnRate < burnTrip) := Nat.not_lt.mpr hBurn
  simp [breakerRecoveryEligible, hnot]

def probeExitAdmissible (activeProbeEpoch exitEpoch : Nat) : Bool :=
  decide (0 < activeProbeEpoch) && decide (exitEpoch = activeProbeEpoch)

theorem thm12_stale_probe_exit_rejected (activeProbeEpoch exitEpoch : Nat)
    (hMismatch : exitEpoch ≠ activeProbeEpoch) :
    probeExitAdmissible activeProbeEpoch exitEpoch = false := by
  simp [probeExitAdmissible, hMismatch]

theorem thm13_post_reset_probe_exit_rejected (exitEpoch : Nat) :
    probeExitAdmissible 0 exitEpoch = false := by
  simp [probeExitAdmissible]

-- ============================================================================
-- 5. Unbounded Chunked DFA Sync Flush Arithmetic (`RT-121c`)
-- ============================================================================

def flushChunkCount (rem maxBatch : Nat) : Nat :=
  if rem ≤ maxBatch then rem else maxBatch

theorem thm14_flush_chunk_bounded (rem maxBatch : Nat) (hPos : 0 < maxBatch) :
    flushChunkCount rem maxBatch ≤ maxBatch ∧
    (0 < rem → 0 < flushChunkCount rem maxBatch) ∧
    flushChunkCount rem maxBatch ≤ rem := by
  unfold flushChunkCount
  split <;> omega

-- ============================================================================
-- 6. Unbounded Zero-Copy Shadow Demotion & Framing on `LeanPoo.Proof.{Patch,Batch}`
--    (`RT-122`, `RT-124`)
-- ============================================================================

inductive AnchorSlot where
  | gpuSlotId
  | dramShadowBytes
  | dramOnlyBytes
  | copiedBytes
  | tenantSeal
  deriving DecidableEq, Repr

abbrev AnchorSlotType : AnchorSlot → Type
  | .gpuSlotId => Int
  | .dramShadowBytes => Nat
  | .dramOnlyBytes => Nat
  | .copiedBytes => Nat
  | .tenantSeal => Nat

def zeroCopyDemoteUpdates (shadowBytes : Nat) : List (Sigma AnchorSlotType) :=
  [ ⟨AnchorSlot.gpuSlotId, (-1 : Int)⟩
  , ⟨AnchorSlot.dramShadowBytes, (0 : Nat)⟩
  , ⟨AnchorSlot.dramOnlyBytes, shadowBytes⟩
  , ⟨AnchorSlot.copiedBytes, (0 : Nat)⟩ ]

def zeroCopyDemotePatch (shadowBytes : Nat) : Patch AnchorSlot AnchorSlotType :=
  Patch.setMany (zeroCopyDemoteUpdates shadowBytes)

theorem thm15_zero_copy_demote_preserves_tenant_seal
    (st : State AnchorSlot AnchorSlotType) (shadowBytes : Nat) :
    (zeroCopyDemotePatch shadowBytes).apply st .tenantSeal = st .tenantSeal := by
  apply (zeroCopyDemotePatch shadowBytes).frame
  intro hmem
  rw [zeroCopyDemotePatch, Patch.setMany_touched] at hmem
  simp [zeroCopyDemoteUpdates] at hmem

theorem thm16_zero_copy_demote_copies_zero_bytes
    (st : State AnchorSlot AnchorSlotType) (shadowBytes : Nat) :
    (zeroCopyDemotePatch shadowBytes).apply st .copiedBytes = 0 ∧
    (zeroCopyDemotePatch shadowBytes).apply st .dramOnlyBytes = shadowBytes ∧
    (zeroCopyDemotePatch shadowBytes).apply st .gpuSlotId = -1 := by
  simp [zeroCopyDemotePatch, zeroCopyDemoteUpdates, Patch.setMany, Patch.composeAll,
        Patch.then, Patch.empty, Patch.set]

theorem thm17_batch_shadow_updates_fold_sound
    (obj : ProofObject AnchorSlot AnchorSlotType)
    (patches : List (Patch AnchorSlot AnchorSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

end MetalShadowAnchorSafety
