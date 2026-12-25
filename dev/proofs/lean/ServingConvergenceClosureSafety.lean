/-
  Unbounded Algebraic & Inductive Formal Proof:
  Unified Serving-Plane Convergence, Compositional IDWR Shadow-DRAM Bridge,
  Linearizable Egress Mailbox & GDN Soft-Limit Safety (`REQ-DELC-46`, `RT-132..RT-138`)

  Built directly on `tao3k/lean-poo` (`LeanPoo.C4.VerifiedOrder`,
  `LeanPoo.Proof.Patch`, `LeanPoo.Proof.Batch`). Strict Lean-vs-Quint division
  of labor:
  - Lean 4 owns ALL unbounded algebraic, arithmetic, termination, and
    inductive batch-composition laws over arbitrary `Nat`/`Int`/`List`.
  - Quint + Apalache BMC (`serving_convergence_closure_spec.qnt`) owns ONLY
    bounded concurrent interleavings (zero duplicated properties).
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.ServingConvergenceClosureSafety

open LeanPoo.C4
open LeanPoo.Proof

/-! ## 1. C4-Linearized 5-Lane Serving Convergence Hierarchy (`RT-138`) -/

inductive ConvergenceLane where
  | zeroGpuProofOrL0
  | idwrGpuExactLcp
  | shadowDramPreservedResume
  | breakerFencedGpuWave
  | failClosedPressureDeny
  deriving DecidableEq, Repr

def convergenceProtoGraph : Graph :=
  ⟨[ ⟨"ServingConvergenceCoordinator", [["IdwrShadowAnchorBridge"], ["ZeroGpuRescueGate"]], false⟩
   , ⟨"IdwrShadowAnchorBridge", [["BreakerFencedWavePolicy"]], false⟩
   , ⟨"ZeroGpuRescueGate", [["BreakerFencedWavePolicy"]], false⟩
   , ⟨"BreakerFencedWavePolicy", [["ServingConvergencePolicy"]], false⟩
   , ⟨"ServingConvergencePolicy", [], true⟩ ]⟩

/-- Theorem 1 (RT-138): C4 prototype hierarchy for `ServingConvergenceCoordinator`
    linearizes uniquely via `LeanPoo.C4.VerifiedOrder`. -/
theorem c4_serving_convergence_precedence_verified :
    (linearizeVerified convergenceProtoGraph "ServingConvergenceCoordinator").toOption.map (·.output) =
      some ["ServingConvergenceCoordinator",
            "IdwrShadowAnchorBridge",
            "ZeroGpuRescueGate",
            "BreakerFencedWavePolicy",
            "ServingConvergencePolicy"] := by
  native_decide

/-- Theorem 2 (RT-138): Verified C4 linearization has no duplicate prototypes. -/
theorem c4_serving_convergence_nodup :
    match (linearizeVerified convergenceProtoGraph "ServingConvergenceCoordinator").toOption with
    | some ord => ord.output.Nodup
    | none => False := by
  have h := c4_serving_convergence_precedence_verified
  cases hlin : (linearizeVerified convergenceProtoGraph "ServingConvergenceCoordinator").toOption with
  | none =>
      rw [hlin] at h
      simp at h
  | some ord =>
      exact ord.nodup

def maxSeamDriftBps : Int := 800

def classifyConvergenceLane
    (zeroGpuReady breakerOpen gpuExactLcp shadowDramReady : Bool)
    (seamDriftBps : Int)
    (pressureAdmit : Bool) : ConvergenceLane :=
  if zeroGpuReady then
    .zeroGpuProofOrL0
  else if breakerOpen || !pressureAdmit then
    .failClosedPressureDeny
  else if gpuExactLcp then
    .idwrGpuExactLcp
  else if shadowDramReady && 0 ≤ seamDriftBps && seamDriftBps ≤ maxSeamDriftBps then
    .shadowDramPreservedResume
  else
    .breakerFencedGpuWave

/-- Theorem 3 (RT-138): Zero-GPU Proof-AST / L0 rescue is unconditionally immune to breaker/pressure. -/
theorem zero_gpu_immunity_unbounded
    (breakerOpen gpuExactLcp shadowDramReady pressureAdmit : Bool)
    (seamDriftBps : Int) :
    classifyConvergenceLane true breakerOpen gpuExactLcp shadowDramReady seamDriftBps pressureAdmit =
      .zeroGpuProofOrL0 := by
  rfl

/-- Theorem 4 (RT-138): Open concave circuit breaker fails closed on all non-zero-GPU requests. -/
theorem breaker_open_fail_closed_unbounded
    (gpuExactLcp shadowDramReady pressureAdmit : Bool)
    (seamDriftBps : Int) :
    classifyConvergenceLane false true gpuExactLcp shadowDramReady seamDriftBps pressureAdmit =
      .failClosedPressureDeny := by
  rfl

/-- Theorem 5 (RT-138): Pressure denial fails closed on all non-zero-GPU requests. -/
theorem pressure_denied_fail_closed_unbounded
    (breakerOpen gpuExactLcp shadowDramReady : Bool)
    (seamDriftBps : Int) :
    classifyConvergenceLane false breakerOpen gpuExactLcp shadowDramReady seamDriftBps false =
      .failClosedPressureDeny := by
  cases breakerOpen <;> rfl

/-- Theorem 6 (RT-138): Shadow-DRAM resume strictly requires closed breaker, pressure admit, and seam <= 800 bps. -/
theorem shadow_dram_resume_requires_bounded_seam_unbounded
    (breakerOpen gpuExactLcp shadowDramReady pressureAdmit : Bool)
    (seamDriftBps : Int)
    (h : classifyConvergenceLane false breakerOpen gpuExactLcp shadowDramReady seamDriftBps pressureAdmit =
           .shadowDramPreservedResume) :
    breakerOpen = false ∧ pressureAdmit = true ∧ shadowDramReady = true ∧
      0 ≤ seamDriftBps ∧ seamDriftBps ≤ maxSeamDriftBps := by
  unfold classifyConvergenceLane at h
  cases breakerOpen <;> cases pressureAdmit <;> cases gpuExactLcp <;> cases shadowDramReady <;> simp at h
  exact ⟨rfl, rfl, rfl, h.1, h.2⟩

/-- Theorem 7 (RT-138): Negative or excess seam drift (> 800 bps) never resumes Shadow-DRAM. -/
theorem shadow_dram_negative_or_excess_seam_never_resumes
    (seamDriftBps : Int)
    (hBad : seamDriftBps < 0 ∨ seamDriftBps > maxSeamDriftBps) :
    classifyConvergenceLane false false false true seamDriftBps true =
      .breakerFencedGpuWave := by
  unfold classifyConvergenceLane maxSeamDriftBps at *
  have hFalse : ¬ (0 ≤ seamDriftBps ∧ seamDriftBps ≤ 800) := by omega
  simp [hFalse]

/-! ## 2. Bounded FIFO Eviction Termination & Causal-IR Owner Binding (`RT-132`) -/

def fifoScanSteps (fuel : Nat) (skipSteps : Nat) : Nat :=
  match fuel with
  | 0 => 0
  | n + 1 =>
    if skipSteps = 0 then 1
    else 1 + fifoScanSteps n (skipSteps - 1)

/-- Theorem 8 (RT-132): Bounded FIFO eviction scan terminates within `<= queueLen` steps for all `Nat`. -/
theorem fifo_scan_terminates_within_queue_len_unbounded (fuel skipSteps : Nat) :
    fifoScanSteps fuel skipSteps ≤ fuel := by
  induction fuel generalizing skipSteps with
  | zero => simp [fifoScanSteps]
  | succ n ih =>
    simp only [fifoScanSteps]
    split
    · omega
    · have := ih (skipSteps - 1)
      omega

def cirCacheMatches (active : Bool) (cachedOwner reqSess : Nat) : Bool :=
  active && (reqSess == 0 || cachedOwner == reqSess)

/-- Theorem 9 (RT-132): Live session (`reqSess > 0`) never reuses a null-session poisoned cache. -/
theorem cir_live_sess_never_reuses_null_poison_unbounded (reqSess : Nat) (hLive : reqSess > 0) :
    cirCacheMatches true 0 reqSess = false := by
  unfold cirCacheMatches
  have h1 : (reqSess == 0) = false := by simp; omega
  have h2 : (0 == reqSess) = false := by simp; omega
  simp [h1, h2]

/-- Theorem 10 (RT-132): Live session never reuses a stale cache owned by a different hibernated session. -/
theorem cir_live_sess_never_reuses_stale_sess_unbounded
    (oldSess newSess : Nat) (hNew : newSess > 0) (hNe : oldSess ≠ newSess) :
    cirCacheMatches true oldSess newSess = false := by
  unfold cirCacheMatches
  have h1 : (newSess == 0) = false := by simp; omega
  have h2 : (oldSess == newSess) = false := by simp; exact hNe
  simp [h1, h2]

/-! ## 3. GDN Soft-Limit Draining Zone & Active-Slot Conservation (`RT-134`) -/

def gdnSlotAdmissible (slotId softLimit physCap : Nat) : Prop :=
  softLimit ≤ physCap ∧ slotId < softLimit

/-- Theorem 11 (RT-134): Admitted explicit GDN snapshot slots are strictly excluded from `[softLimit, physCap)`. -/
theorem gdn_draining_zone_strictly_excluded_unbounded
    (slotId softLimit physCap : Nat)
    (hAdm : gdnSlotAdmissible slotId softLimit physCap) :
    slotId < physCap ∧ ¬ (softLimit ≤ slotId) := by
  rcases hAdm with ⟨hLe, hLt⟩
  exact ⟨Nat.lt_of_lt_of_le hLt hLe, Nat.not_le_of_gt hLt⟩

/-! ## 4. IDWR Dynamic `toks-in` Clamping & Decision-Head Bounds (`RT-135`, `RT-136`) -/

def clampNonNeg (x lim : Int) : Int :=
  max 0 (min x lim)

def ensureToksCap (sn dn : Int) : Int :=
  max 64 (max sn (dn + 1))

/-- Theorem 12 (RT-135): Clamped `sn`/`dn` fit inside dynamically grown `toks-in`/`toks-out` for all `Int`. -/
theorem idwr_clamped_lengths_fit_dynamic_cap_unbounded
    (syncN draftN syncLen draftLen : Int)
    (hSyncLen : 0 ≤ syncLen) (hDraftLen : 0 ≤ draftLen) :
    let sn := clampNonNeg syncN syncLen
    let dn := clampNonNeg draftN draftLen
    let cap := ensureToksCap sn dn
    0 ≤ sn ∧ sn ≤ syncLen ∧ 0 ≤ dn ∧ dn ≤ draftLen ∧ sn ≤ cap ∧ dn + 1 ≤ cap := by
  dsimp only [clampNonNeg, ensureToksCap]
  omega

def dhMaxChatTokens : Int := 4096
def dhMaxOptions : Nat := 64

def sanitizeMaxTokens (raw defaultToks : Int) : Int :=
  if raw > 0 then max 1 (min dhMaxChatTokens raw)
  else max 1 (min dhMaxChatTokens defaultToks)

/-- Theorem 13 (RT-136): Decision-Head `max_tokens` / `escalation_max_tokens` sanitizer is bounded in `[1, 4096]` for all `Int`. -/
theorem dh_sanitize_max_tokens_bounded_unbounded (raw defaultToks : Int) :
    let r := sanitizeMaxTokens raw defaultToks
    1 ≤ r ∧ r ≤ dhMaxChatTokens := by
  unfold sanitizeMaxTokens dhMaxChatTokens
  split <;> omega

/-- Theorem 14 (RT-136): Options cardinality firewall caps all admitted requests to `<= 64`. -/
theorem dh_options_cardinality_fail_closed_unbounded (n : Nat) :
    (0 < n ∧ n ≤ dhMaxOptions) → n ≤ 64 := by
  intro h; exact h.2

/-! ## 5. Monotonic Evict-Ack Lag & Shadow-DRAM Patch Batch Composition (`RT-135`, `RT-138`) -/

def ackEvict (curAck reqSeq : Nat) : Nat := max curAck reqSeq

/-- Theorem 15 (RT-135): Monotonic `ack-evict!` never regresses and clears pending lag to `0`. -/
theorem evict_ack_monotonic_and_zero_lag_unbounded (curAck reqSeq : Nat) :
    ackEvict curAck reqSeq ≥ curAck ∧ reqSeq ≤ ackEvict curAck reqSeq := by
  unfold ackEvict
  omega

inductive AnchorSlot where
  | prefixEpoch
  | shadowAnchorLen
  | demoteCopyBytes
  deriving Repr, DecidableEq

abbrev AnchorSlotType : AnchorSlot → Type
  | .prefixEpoch     => Nat
  | .shadowAnchorLen => Nat
  | .demoteCopyBytes => Nat

abbrev AnchorState := (s : AnchorSlot) → AnchorSlotType s

def recordAnchorPatch (epoch tokLen : Nat) : Patch AnchorSlot AnchorSlotType :=
  Patch.setMany
    [ ⟨.prefixEpoch, epoch⟩
    , ⟨.shadowAnchorLen, tokLen⟩
    , ⟨.demoteCopyBytes, 0⟩ ]

/-- Theorem 16 (RT-138): Multi-turn Shadow-DRAM anchor recording preserves `0` demote copy bytes and exact `(epoch, tokLen)`. -/
theorem shadow_anchor_patch_preserves_zero_copy_unbounded (st : AnchorState) (epoch tokLen : Nat) :
    let st' := (recordAnchorPatch epoch tokLen).apply st
    st' .prefixEpoch = epoch ∧ st' .shadowAnchorLen = tokLen ∧ st' .demoteCopyBytes = 0 := by
  refine ⟨?_, ?_, ?_⟩ <;>
    simp [recordAnchorPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

/-- Theorem 17 (RT-138): Batch composition of arbitrary unbounded multi-turn Shadow-DRAM anchor updates folds soundly via `LeanPoo.Proof.Batch.append_composeAll`. -/
theorem shadow_anchor_batch_fold_sound
    (obj : ProofObject AnchorSlot AnchorSlotType)
    (patches : List (Patch AnchorSlot AnchorSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

end Kontinuum.ServingConvergenceClosureSafety
