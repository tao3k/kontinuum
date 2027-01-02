/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Red-Blue Verification of Full-KV Exact Chunked Prefill Coordination,
  `run-lm? = #f` Prefill Tail-Chunk Isolation, and Zero-Re-Prefill Live
  Single-Stream -> M-Cone (`is_tree = 2`) Handoff
  (`FullKvPrefillAndLiveMconeHandoffSafety.lean`):
    1. `LeanPoo.C4.VerifiedOrder` acyclic layering across
       `AlgorithmEngineBase -> C4RewriterStack -> CrossTurnCartridge ->
        EpistemicFullKvPrefill -> EpistemicChatSession -> MconeLiveSubgoalEngine`
       (`GLOBAL_SCC = 0`).
    2. Declarative `c4RequiresFullKv` Prefill Policy & Compacted-State Fail-Closed
       Reset (`[RED-NEG-FK-1..2]`):
       - Whenever any full-KV C4 attention accelerator (`certified-super32`,
         `mimo-sparse-topm`, `super-topm`, `mimo-flash`, `super32`) is active on
         `C4RewriterStack.`, `selectPrefillMode` chooses `exactLinearChunked`
         with chunk cap `<= 512` (`ooppCompacted = false`), guaranteeing the
         attached accelerator is NEVER silently bypassed by OOPP compaction.
       - If a prior session turn compacted KV (`ooppCompacted = true`) and a
         full-KV accelerator is subsequently attached, `resolvePrefillStart`
         fails closed to `coldReset` (`startPos = 0, ooppCompacted = false`).
    3. `run-lm? = #f` Prefill Tail-Chunk Isolation (`[RED-NEG-FK-3]`):
       - Both `CertifiedSuper32` and `MimoSparseTopm` record `activeRunLm := runLm`
         in `pre-submit-hook` and require `activeRunLm = true` in `op-rewriter`,
         so small prefill tail chunks (`1 <= B <= 16, runLm = false`) NEVER fire
         approximate pruning or read stale `wave_ctrl` from a prior decode step.
    4. Zero-Re-Prefill Live Single-Stream -> M-Cone (`is_tree = 2`) Handoff &
       Post-M-Cone Barrier (`[RED-NEG-FK-4..5]`):
       - `resolveMconeLivePrefix` admits `0`-token spine reuse ONLY via:
         (a) Direct live hit (`P > 0 ∧ ¬ ooppCompacted ∧ gpuPos = P ∧ lcp >= P`), or
         (b) Intact uncompacted cartridge checkpoint at exact `pos = P`
             (`¬ ckpt.ooppCompacted ∧ ckpt.swaIntact ∧ lcp >= P`).
       - Post-M-Cone `dynamic-wind` cleanup resets `liveLen := 0`, preventing
         Turn `t + 1` from aliasing M-Cone-mutated KV lanes.
    5. `LeanPoo.Proof.Patch` & `Invalidation` isolation (`[RED-NEG-FK-6]`):
       - Updating `prefillMode` affects only the prefill obligation while
         preserving unrelated decode slots, and a compacted-full-KV violation
         is deterministically flagged.

  Strictly grounded in `tao3k/lean-poo`: `0 sorry`, `0 axiom`, `< 800 LOC`.
-/
import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch
import LeanPoo.Proof.Invalidation

namespace Kontinuum.InferenceContextSystem.FullKvPrefillAndLiveMconeHandoffSafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- Section 1: Acyclic `LeanPoo.C4.VerifiedOrder` Layering
-- ============================================================================

private def fullKvHandoffGraph : Graph := ⟨[
  ⟨"AlgorithmEngineBase",    [],                                                      true⟩,
  ⟨"C4RewriterStack",        [["AlgorithmEngineBase"]],                               false⟩,
  ⟨"CrossTurnCartridge",     [["AlgorithmEngineBase"]],                               false⟩,
  ⟨"EpistemicFullKvPrefill", [["C4RewriterStack"], ["CrossTurnCartridge"]],           false⟩,
  ⟨"EpistemicChatSession",   [["EpistemicFullKvPrefill"]],                            false⟩,
  ⟨"MconeLiveSubgoalEngine", [["EpistemicFullKvPrefill"]],                            false⟩,
]⟩

private def linearizedOrder (g : Graph) (root : String) : Option (List String) :=
  (linearizeVerified g root).toOption.map (fun o => o.output)

#guard linearizedOrder fullKvHandoffGraph "EpistemicChatSession" ==
  some ["EpistemicChatSession",
        "EpistemicFullKvPrefill",
        "C4RewriterStack",
        "CrossTurnCartridge",
        "AlgorithmEngineBase"]

theorem fk_c4_verified_order_acyclic :
    (linearizeVerified fullKvHandoffGraph "EpistemicChatSession").isOk = true := by
  native_decide

theorem fk_c4_verified_order_mcone_acyclic :
    (linearizeVerified fullKvHandoffGraph "MconeLiveSubgoalEngine").isOk = true := by
  native_decide

-- ============================================================================
-- Section 2: Declarative `c4RequiresFullKv` Prefill Policy (`[RED-NEG-FK-1..2]`)
-- ============================================================================

structure C4FullKvFlags where
  certifiedSuper32 : Bool
  mimoSparseTopm   : Bool
  superTopm        : Bool
  mimoFlash        : Bool
  super32          : Bool
  deriving Repr, DecidableEq

def c4RequiresFullKv (f : C4FullKvFlags) : Bool :=
  f.certifiedSuper32 || f.mimoSparseTopm || f.superTopm || f.mimoFlash || f.super32

inductive PrefillMode where
  | exactLinearChunked
  | ooppAsyncCompacted
  deriving Repr, DecidableEq

def exactLinearMaxChunk : Nat := 512

def selectPrefillMode (f : C4FullKvFlags) : PrefillMode :=
  if c4RequiresFullKv f then .exactLinearChunked else .ooppAsyncCompacted

structure GpuPrefillState where
  gpuPos        : Nat
  ooppCompacted : Bool
  deriving Repr, DecidableEq

inductive ResumeAction where
  | liveContinue
  | cartridgeRestore
  | coldReset
  deriving Repr, DecidableEq

structure ResumeCandidate where
  action            : ResumeAction
  startPos          : Nat
  resultingCompacted : Bool
  deriving Repr, DecidableEq

/-- Fail-closed start resolution: when `c4RequiresFullKv` is true, any compacted
    live state or compacted cartridge checkpoint is rejected into `coldReset`. -/
def resolvePrefillStart (f : C4FullKvFlags) (cand : ResumeCandidate) : Nat × Bool :=
  match cand.action with
  | .coldReset => (0, false)
  | .liveContinue | .cartridgeRestore =>
      if c4RequiresFullKv f && cand.resultingCompacted then
        (0, false)
      else
        (cand.startPos, cand.resultingCompacted)

/-- Exact chunked linear delta prefill advances `gpuPos` by `delN` in chunks
    `<= 512` and strictly preserves `ooppCompacted = false`. -/
def runExactLinearChunked (st : GpuPrefillState) (delN : Nat) : GpuPrefillState :=
  { gpuPos := st.gpuPos + delN, ooppCompacted := false }

def exactChunkSize (rem : Nat) : Nat :=
  Nat.min exactLinearMaxChunk rem

/-- Full-KV attention accelerators admit a decode wave only when `ooppCompacted = false`. -/
def fullKvAcceleratorAdmissible (f : C4FullKvFlags) (st : GpuPrefillState) : Bool :=
  c4RequiresFullKv f && !st.ooppCompacted

theorem fk_select_exact_when_full_kv (f : C4FullKvFlags)
    (hReq : c4RequiresFullKv f = true) :
    selectPrefillMode f = .exactLinearChunked := by
  simp [selectPrefillMode, hReq]

theorem fk_select_oopp_when_no_full_kv (f : C4FullKvFlags)
    (hNo : c4RequiresFullKv f = false) :
    selectPrefillMode f = .ooppAsyncCompacted := by
  simp [selectPrefillMode, hNo]

theorem fk_exact_chunk_bounded (rem : Nat) (hPos : 0 < rem) :
    0 < exactChunkSize rem ∧ exactChunkSize rem ≤ 512 := by
  unfold exactChunkSize exactLinearMaxChunk
  constructor
  · exact Nat.lt_min.mpr ⟨by decide, hPos⟩
  · exact Nat.min_le_left 512 rem

theorem fk_prefill_preserves_uncompacted_and_admissible
    (f : C4FullKvFlags) (cand : ResumeCandidate) (delN : Nat)
    (hReq : c4RequiresFullKv f = true) :
    let (stPos, stComp) := resolvePrefillStart f cand
    let post := runExactLinearChunked { gpuPos := stPos, ooppCompacted := stComp } delN
    stComp = false ∧
    post.ooppCompacted = false ∧
    post.gpuPos = stPos + delN ∧
    fullKvAcceleratorAdmissible f post = true := by
  cases hAct : cand.action <;> cases hCmp : cand.resultingCompacted <;>
    simp [resolvePrefillStart, runExactLinearChunked, fullKvAcceleratorAdmissible,
          hReq, hAct, hCmp]

/-- `[RED-NEG-FK-1]` Red-Team witness: unconditional OOPP compaction on a 32K prompt
    sets `ooppCompacted = true`, silently disabling `mimoSparseTopm` even though
    `c4RequiresFullKv = true`. -/
theorem red_neg_fk_1_unconditional_oopp_disables_sparse_mimo :
    let f : C4FullKvFlags := ⟨false, true, false, false, false⟩
    let badPost : GpuPrefillState := ⟨31200, true⟩
    c4RequiresFullKv f = true ∧ fullKvAcceleratorAdmissible f badPost = false := by
  decide

/-- `[RED-NEG-FK-2]` Red-Team witness: resuming a compacted checkpoint without the
    fail-closed full-KV check leaves `ooppCompacted = true`, whereas `resolvePrefillStart`
    forces `(0, false)`. -/
theorem red_neg_fk_2_compacted_checkpoint_rejected_under_full_kv :
    let f : C4FullKvFlags := ⟨true, false, false, false, false⟩
    let cand : ResumeCandidate := ⟨.cartridgeRestore, 16384, true⟩
    resolvePrefillStart f cand = (0, false) := by
  decide

-- ============================================================================
-- Section 3: `run-lm? = #f` Prefill Tail-Chunk Isolation (`[RED-NEG-FK-3]`)
-- ============================================================================

structure AttentionBankWaveState where
  freed       : Bool
  activeRunLm : Bool
  waveCtrlPos : Nat
  envSyncs    : Nat
  deriving Repr, DecidableEq

/-- `pre-submit-hook` records `activeRunLm := runLm`. When `runLm = false`, it
    performs ZERO envelope rebuilds and leaves `waveCtrlPos` untouched. -/
def bankPreSubmit (s : AttentionBankWaveState) (ooppCompacted : Bool)
    (B pos0 : Nat) (runLm : Bool) : AttentionBankWaveState :=
  let s1 := { s with activeRunLm := runLm }
  if !s1.freed && runLm && !ooppCompacted && 1 ≤ B && B ≤ 16 then
    { s1 with waveCtrlPos := pos0, envSyncs := s1.envSyncs + 1 }
  else
    s1

/-- `op-rewriter` fires ONLY when `activeRunLm = true` (never during `runLm = false`
    prefill tail chunks). -/
def bankOpRewriterFires (s : AttentionBankWaveState) (ooppCompacted : Bool)
    (B : Nat) : Bool :=
  !s.freed && s.activeRunLm && !ooppCompacted && 1 ≤ B && B ≤ 16

/-- Legacy buggy `op-rewriter` omitting `activeRunLm`. -/
def legacyOpRewriterFires (s : AttentionBankWaveState) (ooppCompacted : Bool)
    (B : Nat) : Bool :=
  !s.freed && !ooppCompacted && 1 ≤ B && B ≤ 16

theorem fk_prefill_tail_never_fires_decode_rewriter
    (s : AttentionBankWaveState) (ooppCompacted : Bool) (B pos0 : Nat) :
    let s' := bankPreSubmit s ooppCompacted B pos0 false
    s'.envSyncs = s.envSyncs ∧
    bankOpRewriterFires s' ooppCompacted B = false := by
  simp [bankPreSubmit, bankOpRewriterFires]

theorem fk_decode_wave_syncs_fresh_pos_before_rewrite
    (s : AttentionBankWaveState) (B pos0 : Nat)
    (hLive : s.freed = false) (hB1 : 1 ≤ B) (hB16 : B ≤ 16) :
    let s' := bankPreSubmit s false B pos0 true
    s'.waveCtrlPos = pos0 ∧
    bankOpRewriterFires s' false B = true := by
  simp [bankPreSubmit, bankOpRewriterFires, hLive, hB1, hB16]

/-- `[RED-NEG-FK-3]` Red-Team witness: during a `B = 10`, `runLm = false` Turn-2
    delta prefill at `pos0 = 31264` after a Turn-1 decode at `waveCtrlPos = 31263`,
    the legacy rewriter fires with stale `waveCtrlPos != pos0`, whereas our guarded
    rewriter cleanly falls through (`false`). -/
theorem red_neg_fk_3_legacy_rewriter_fires_stale_on_prefill_tail :
    let s0 : AttentionBankWaveState := ⟨false, true, 31263, 64⟩
    let s' := bankPreSubmit s0 false 10 31264 false
    s'.waveCtrlPos ≠ 31264 ∧
    legacyOpRewriterFires s' false 10 = true ∧
    bankOpRewriterFires s' false 10 = false := by
  decide

-- ============================================================================
-- Section 4: Zero-Re-Prefill Live Single-Stream -> M-Cone Handoff (`[RED-NEG-FK-4..5]`)
-- ============================================================================

structure LiveCartridgeView where
  gpuPos        : Nat
  ooppCompacted : Bool
  liveLen       : Nat
  liveLcpSpine  : Nat    -- exact LCP between `live-toks[0..liveLen)` and `spine[0..P)`
  deriving Repr, DecidableEq

structure CheckpointCandidate where
  present       : Bool
  pos           : Nat
  ooppCompacted : Bool
  swaIntact     : Bool
  ckptLcpSpine  : Nat    -- exact LCP between `ckpt.prefix-toks[0..pos)` and `spine[0..P)`
  deriving Repr, DecidableEq

inductive MconeHandoffKind where
  | liveDirect
  | cartridgeRestore
  | coldSpinePrefill
  deriving Repr, DecidableEq

structure MconeHandoffDecision where
  kind            : MconeHandoffKind
  reuseLivePos    : Option Nat
  prefillTokens   : Nat
  postGpuPos      : Nat
  postCompacted   : Bool
  deriving Repr, DecidableEq

def resolveMconeLivePrefix (P : Nat) (live : LiveCartridgeView)
    (ckpt : CheckpointCandidate) : MconeHandoffDecision :=
  if 0 < P && !live.ooppCompacted && live.gpuPos = P &&
     P ≤ live.liveLen && live.liveLcpSpine = P then
    ⟨.liveDirect, some P, 0, P, false⟩
  else if 0 < P && ckpt.present && ckpt.pos = P &&
          !ckpt.ooppCompacted && ckpt.swaIntact && ckpt.ckptLcpSpine = P then
    ⟨.cartridgeRestore, some P, 0, P, false⟩
  else
    ⟨.coldSpinePrefill, none, P, P, false⟩

theorem fk_live_handoff_sound (P : Nat) (live : LiveCartridgeView)
    (ckpt : CheckpointCandidate) :
    let d := resolveMconeLivePrefix P live ckpt
    d.postGpuPos = P ∧
    d.postCompacted = false ∧
    (d.reuseLivePos = some P → d.prefillTokens = 0 ∧ 0 < P) := by
  dsimp only
  unfold resolveMconeLivePrefix
  by_cases h1 :
      (0 < P && !live.ooppCompacted && live.gpuPos = P &&
       P ≤ live.liveLen && live.liveLcpSpine = P) = true
  · simp [h1]
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
    exact h1.1.1.1.1
  · simp only [h1]
    by_cases h2 :
        (0 < P && ckpt.present && ckpt.pos = P &&
         !ckpt.ooppCompacted && ckpt.swaIntact && ckpt.ckptLcpSpine = P) = true
    · simp [h2]
      simp only [Bool.and_eq_true, decide_eq_true_eq] at h2
      exact h2.1.1.1.1.1
    · simp [h2]

theorem fk_live_direct_zero_reprefill (P : Nat) (live : LiveCartridgeView)
    (ckpt : CheckpointCandidate)
    (hP : 0 < P) (hUnc : live.ooppCompacted = false)
    (hPos : live.gpuPos = P) (hLen : P ≤ live.liveLen) (hLcp : live.liveLcpSpine = P) :
    resolveMconeLivePrefix P live ckpt = ⟨.liveDirect, some P, 0, P, false⟩ := by
  simp [resolveMconeLivePrefix, hP, hUnc, hPos, hLen, hLcp]

theorem fk_cartridge_restore_zero_reprefill (P : Nat) (live : LiveCartridgeView)
    (ckpt : CheckpointCandidate)
    (hNoDirect : !(0 < P && !live.ooppCompacted && live.gpuPos = P &&
                   P ≤ live.liveLen && live.liveLcpSpine = P) = true)
    (hP : 0 < P) (hPres : ckpt.present = true) (hPos : ckpt.pos = P)
    (hUnc : ckpt.ooppCompacted = false) (hSwa : ckpt.swaIntact = true)
    (hLcp : ckpt.ckptLcpSpine = P) :
    resolveMconeLivePrefix P live ckpt = ⟨.cartridgeRestore, some P, 0, P, false⟩ := by
  unfold resolveMconeLivePrefix
  have hFalse : (0 < P && !live.ooppCompacted && live.gpuPos = P &&
                 P ≤ live.liveLen && live.liveLcpSpine = P) = false := by
    cases h : (0 < P && !live.ooppCompacted && live.gpuPos = P &&
               P ≤ live.liveLen && live.liveLcpSpine = P)
    · rfl
    · simp [h] at hNoDirect
  rw [hFalse]
  simp [hP, hPres, hPos, hUnc, hSwa, hLcp]

/-- Post-M-Cone `dynamic-wind` cleanup invalidates linear live trajectory so Turn `t + 1`
    can never reuse M-Cone-mutated KV lanes. -/
def invalidateAfterMcone (live : LiveCartridgeView) : LiveCartridgeView :=
  { live with liveLen := 0, liveLcpSpine := 0 }

theorem fk_post_mcone_barrier_blocks_direct_reuse (P : Nat) (hP : 0 < P)
    (live : LiveCartridgeView) (ckpt : CheckpointCandidate)
    (hNoCkpt : ckpt.present = false) :
    (resolveMconeLivePrefix P (invalidateAfterMcone live) ckpt).kind = .coldSpinePrefill := by
  unfold resolveMconeLivePrefix invalidateAfterMcone
  have h1 : ¬ (P ≤ 0) := by omega
  simp [h1, hNoCkpt]

/-- `[RED-NEG-FK-4]` Red-Team witness: compacted GPU state (`ooppCompacted = true`)
    or mismatched `gpuPos != P` MUST NOT admit `liveDirect`. -/
theorem red_neg_fk_4_compacted_or_mismatched_pos_blocked :
    let liveComp : LiveCartridgeView := ⟨31200, true, 31200, 31200⟩
    let livePos  : LiveCartridgeView := ⟨31264, false, 31264, 31200⟩
    let noCkpt   : CheckpointCandidate := ⟨false, 0, false, false, 0⟩
    (resolveMconeLivePrefix 31200 liveComp noCkpt).reuseLivePos = none ∧
    (resolveMconeLivePrefix 31200 livePos  noCkpt).reuseLivePos = none := by
  decide

/-- `[RED-NEG-FK-5]` Red-Team witness: a cartridge checkpoint whose circular SWA
    ring wrapped (`swaIntact = false`) MUST be rejected fail-closed! -/
theorem red_neg_fk_5_wrapped_swa_checkpoint_blocked :
    let livePos : LiveCartridgeView := ⟨8192, false, 8192, 4096⟩
    let badCkpt : CheckpointCandidate := ⟨true, 4096, false, false, 4096⟩
    resolveMconeLivePrefix 4096 livePos badCkpt = ⟨.coldSpinePrefill, none, 4096, 4096, false⟩ := by
  decide

-- ============================================================================
-- Section 5: `LeanPoo.Proof.Patch` & `Invalidation` Isolation (`[RED-NEG-FK-6]`)
-- ============================================================================

inductive FkDriverKey where
  | c4FullKvActive
  | ooppCompacted
  | maxChunk
  | q4gpuArena
  deriving DecidableEq, Repr

abbrev fkDriverVal : FkDriverKey → Type
  | .c4FullKvActive => Bool
  | .ooppCompacted  => Bool
  | .maxChunk       => Nat
  | .q4gpuArena     => Bool

abbrev FkDriverState := State FkDriverKey fkDriverVal
abbrev FkDriverPatch := Patch FkDriverKey fkDriverVal

def fullKvUncompactedObl : Obligation FkDriverKey fkDriverVal where
  dependencies := [.c4FullKvActive, .ooppCompacted]
  holds        := fun st => st .c4FullKvActive = true → st .ooppCompacted = false
  stable       := by
    intro st₁ st₂ h
    have h1 : st₁ .c4FullKvActive = st₂ .c4FullKvActive := h .c4FullKvActive (by simp)
    have h2 : st₁ .ooppCompacted  = st₂ .ooppCompacted  := h .ooppCompacted  (by simp)
    simp [h1, h2]

def q4gpuOrthogonalObl (en : Bool) : Obligation FkDriverKey fkDriverVal where
  dependencies := [.q4gpuArena]
  holds        := fun st => st .q4gpuArena = en
  stable       := by
    intro st₁ st₂ h
    have hEq : st₁ .q4gpuArena = st₂ .q4gpuArena := h .q4gpuArena (by simp)
    simp [hEq]

def updatePrefillChunkPatch (newChunk : Nat) : FkDriverPatch :=
  Patch.set .maxChunk newChunk

theorem fk_chunk_tuning_isolates_q4gpu_and_full_kv
    (st : FkDriverState)
    (obj : ProofObject FkDriverKey fkDriverVal)
    (en : Bool) (newChunk : Nat)
    (hQ4 : (q4gpuOrthogonalObl en).holds st)
    (hFk : fullKvUncompactedObl.holds st) :
    let p := updatePrefillChunkPatch newChunk
    (q4gpuOrthogonalObl en).holds (p.apply st) ∧
    fullKvUncompactedObl.holds (p.apply st) ∧
    changedDependencies (q4gpuOrthogonalObl en) p = [] ∧
    q4gpuOrthogonalObl en ∉ pending obj p := by
  let p := updatePrefillChunkPatch newChunk
  have hNotQ4 : FkDriverKey.q4gpuArena ∉ p.touched := by
    simp [p, updatePrefillChunkPatch, Patch.set]
  have hNotFk1 : FkDriverKey.c4FullKvActive ∉ p.touched := by
    simp [p, updatePrefillChunkPatch, Patch.set]
  have hNotFk2 : FkDriverKey.ooppCompacted ∉ p.touched := by
    simp [p, updatePrefillChunkPatch, Patch.set]
  have hEmptyQ4 : changedDependencies (q4gpuOrthogonalObl en) p = [] := by
    unfold changedDependencies q4gpuOrthogonalObl
    simp [hNotQ4]
  refine ⟨?_, ?_, hEmptyQ4, ?_⟩
  · change p.apply st .q4gpuArena = en
    rw [p.frame st .q4gpuArena hNotQ4]
    exact hQ4
  · intro hAct
    change p.apply st .ooppCompacted = false
    rw [p.frame st .ooppCompacted hNotFk2]
    apply hFk
    rw [← p.frame st .c4FullKvActive hNotFk1]
    exact hAct
  · intro hMem
    have hIff := (mem_pending_iff obj p (q4gpuOrthogonalObl en)).mp hMem
    rcases hIff with ⟨_, hAff⟩ | hInPatch
    · apply hAff
      intro k hDep hTouch
      have hIn : k ∈ changedDependencies (q4gpuOrthogonalObl en) p := by
        simp [changedDependencies, hDep, hTouch]
      rw [hEmptyQ4] at hIn
      exact List.not_mem_nil hIn
    · simp [p, updatePrefillChunkPatch, Patch.set] at hInPatch

/-- `[RED-NEG-FK-6]` Red-Team witness: mutating `ooppCompacted := true` while
    `c4FullKvActive := true` violates `fullKvUncompactedObl` and deterministically
    flags `[.ooppCompacted]` in `changedDependencies`. -/
theorem red_neg_fk_6_compacted_mutation_caught (st : FkDriverState) :
    let p : FkDriverPatch := Patch.setMany [⟨.c4FullKvActive, true⟩, ⟨.ooppCompacted, true⟩]
    ¬ fullKvUncompactedObl.holds (p.apply st) ∧
    changedDependencies fullKvUncompactedObl p = [.c4FullKvActive, .ooppCompacted] := by
  constructor
  · simp [fullKvUncompactedObl, Patch.setMany, Patch.composeAll,
          Patch.then, Patch.set, Patch.empty]
  · simp [changedDependencies, fullKvUncompactedObl, Patch.setMany,
          Patch.composeAll, Patch.then, Patch.set, Patch.empty]

end Kontinuum.InferenceContextSystem.FullKvPrefillAndLiveMconeHandoffSafety
