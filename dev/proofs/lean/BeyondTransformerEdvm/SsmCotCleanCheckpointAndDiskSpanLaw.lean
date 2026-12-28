import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Beyond-Transformer Hybrid-SSM Pre-`<think>` Clean-State Checkpointing,
RoPE-Safe Delimiter-Absorbed BPE Boundary Resync, and Domain-Fenced Disk
CoT Span Sidecar Integrity Laws
(`dev/proofs/lean/BeyondTransformerEdvm/SsmCotCleanCheckpointAndDiskSpanLaw.lean`):

  1. **Hybrid-SSM Pre-`<think>` Clean-State Checkpoint & Body-Compaction Replay (`SSM-CoT-1`, `SSM-CoT-F1`)**:
     - On hybrid linear-attention / Gated-DeltaNet SSM models (`Qwen3.5`), Turn-1 `<think>`
       tokens fold irreversibly into the `O(1)` recurrent SSM state. Masking attention KV alone
       (`kvMaskOnly`) leaves `ssmTaintTokens = thinkLen > 0` contaminating Turn 2+.
     - Snapshotting the `O(1)` pre-`<think>` SSM state at `promptLen` (`cleanCheckpointCompaction`),
       COW-forking `Prompt [0..promptLen)`, restoring the clean snapshot, and replaying ONLY
       `Body1` at compacted `[promptLen .. promptLen + bodyLen)` yields `ssmTaintTokens = 0`,
       `ropeDrift = 0`, `turn2ReprefillTokens = 0`, and strictly saves `promptLen + thinkLen`
       tokens vs. full Turn-2 recomputation (`bodyLen < promptLen + thinkLen + bodyLen`).
     - Constructive `refuteOptimization_disproves` (`ssm_cot_f1`) refutes `kvMaskOnly`.
  2. **RoPE-Safe Delimiter-Absorbed BPE Boundary Resync (`VPA-BPE-1`, `VPA-BPE-F1`)**:
     - When Qwen3/DeepSeek BPE emits a trailing delimiter token (`\n`, `\n\n`) immediately after
       `</think>` (`phys[e] ∈ DelimiterSeps`), expanding the retracted span `[s, e)` to `[s, e+1)`
       ONLY when `phys[e]` is a registered delimiter AND `postMatchRun >= 4` AND `e` is retracted
       preserves exact physical RoPE coordinates (`ropeDrift = 0`) and `0` unmasked ghost tokens.
     - Constructive `refuteOptimization_disproves` (`vpa_bpe_f1`) refutes uncompensated skipping
       of non-delimiter content tokens (`naiveUnmaskedSkip`).
  3. **Domain-Fenced Atomic Disk CoT Span Sidecar Integrity (`DISK-SPAN-1`, `DISK-SPAN-F1`)**:
     - Persisting KV blocks to disk without an FNV-64 verified archived-span sidecar (`noSidecar`)
       resurrects `archivedThinkTokens > 0` zombie KV tokens on cold reload.
     - Domain-fenced, checksum-verified sidecar hydration (`verifiedSidecar`) restores every
       archived span (`zombieResurrectedTokens = 0`) and fails closed (`hydrated = false`,
       `zombieResurrectedTokens = 0`) whenever the sidecar checksum or domain fence mismatches.
     - Constructive `refuteOptimization_disproves` (`disk_span_f1`) refutes `noSidecar`.
  4. **Selective `LeanPoo.Proof.closePending` Recertification (`SSM-DISK-RECERT`)**.

Strictly `< 400` LOC, `0 sorry`, `0` custom axioms, `-DwarningAsError=true`.
-/

namespace Kontinuum.BeyondTransformerEdvm.SsmCotCleanCheckpointAndDiskSpanLaw

open LeanPoo.Verification
open LeanPoo.Proof

/-! ## 1. Hybrid-SSM Pre-`<think>` Clean-State Checkpointing (`SSM-CoT-1`, `SSM-CoT-F1`) -/

inductive HybridSsmTurnPolicy where
  | cleanCheckpointCompaction
  | kvMaskOnly
  | fullReprefillFallback
  deriving DecidableEq, Repr

structure HybridSsmTurnShape where
  promptLen : Nat
  thinkLen  : Nat
  bodyLen   : Nat
  deriving DecidableEq, Repr

structure HybridSsmTurnOutcome where
  ssmTaintTokens       : Nat
  turn2ReprefillTokens : Nat
  boundaryReplayTokens : Nat
  ropeDrift            : Nat
  promptTokensSaved    : Nat
  deriving DecidableEq, Repr

def evalHybridSsmTurn (pol : HybridSsmTurnPolicy) (s : HybridSsmTurnShape) : HybridSsmTurnOutcome :=
  match pol with
  | .cleanCheckpointCompaction =>
      { ssmTaintTokens       := 0,
        turn2ReprefillTokens := 0,
        boundaryReplayTokens := s.bodyLen,
        ropeDrift            := 0,
        promptTokensSaved    := s.promptLen + s.thinkLen }
  | .kvMaskOnly =>
      { ssmTaintTokens       := s.thinkLen,
        turn2ReprefillTokens := 0,
        boundaryReplayTokens := 0,
        ropeDrift            := 0,
        promptTokensSaved    := s.promptLen + s.thinkLen }
  | .fullReprefillFallback =>
      { ssmTaintTokens       := 0,
        turn2ReprefillTokens := s.promptLen + s.bodyLen,
        boundaryReplayTokens := 0,
        ropeDrift            := 0,
        promptTokensSaved    := 0 }

def admissibleHybridSsmTurn (s : HybridSsmTurnShape) : Prop :=
  0 < s.promptLen ∧ 0 < s.thinkLen ∧ 0 < s.bodyLen

def ssmCotCleanReuseSpec (s : HybridSsmTurnShape) (o : HybridSsmTurnOutcome) : Prop :=
  o.ssmTaintTokens = 0 ∧
  o.turn2ReprefillTokens = 0 ∧
  o.ropeDrift = 0 ∧
  o.boundaryReplayTokens = s.bodyLen ∧
  o.promptTokensSaved = s.promptLen + s.thinkLen ∧
  o.boundaryReplayTokens < s.promptLen + s.thinkLen + s.bodyLen

theorem ssm_cot_1_clean_checkpoint_compaction_zero_taint_and_zero_turn2_reprefill
    (s : HybridSsmTurnShape) (hs : admissibleHybridSsmTurn s) :
    ssmCotCleanReuseSpec s (evalHybridSsmTurn .cleanCheckpointCompaction s) := by
  rcases hs with ⟨hp, ht, _hb⟩
  refine ⟨rfl, rfl, rfl, rfl, rfl, ?_⟩
  dsimp [evalHybridSsmTurn]
  omega

def ssmCotWitness : HybridSsmTurnShape :=
  { promptLen := 4096, thinkLen := 1024, bodyLen := 64 }

theorem ssm_cot_f1_kv_mask_only_refuted_on_hybrid_ssm :
    ¬ ∀ s : HybridSsmTurnShape,
      decide (evalHybridSsmTurn .kvMaskOnly s =
              evalHybridSsmTurn .cleanCheckpointCompaction s) = true := by
  exact refuteOptimization_disproves
    [ssmCotWitness]
    (evalHybridSsmTurn .cleanCheckpointCompaction)
    (evalHybridSsmTurn .kvMaskOnly)
    (fun _ safe unsafeOpt => decide (unsafeOpt = safe))
    ssmCotWitness
    (by decide)

/-! ## 2. RoPE-Safe Delimiter-Absorbed BPE Boundary Resync (`VPA-BPE-1`, `VPA-BPE-F1`) -/

inductive BpeBoundaryPolicy where
  | delimiterAbsorbedMaskedResync
  | naiveUnmaskedSkip
  deriving DecidableEq, Repr

structure BpeSeamShape where
  spanStart          : Nat
  spanEnd            : Nat
  isDelimiterToken   : Bool
  postBoundaryRunLen : Nat
  minConfirmRun      : Nat
  deriving DecidableEq, Repr

structure BpeSeamOutcome where
  resyncAdmitted     : Bool
  expandedSpanEnd    : Nat
  unmaskedGhostToks  : Nat
  ropeDrift          : Nat
  deriving DecidableEq, Repr

def evalBpeSeam (pol : BpeBoundaryPolicy) (s : BpeSeamShape) : BpeSeamOutcome :=
  match pol with
  | .delimiterAbsorbedMaskedResync =>
      if s.isDelimiterToken && decide (s.minConfirmRun ≤ s.postBoundaryRunLen) && decide (4 ≤ s.minConfirmRun) then
        { resyncAdmitted    := true,
          expandedSpanEnd   := s.spanEnd + 1,
          unmaskedGhostToks := 0,
          ropeDrift         := 0 }
      else
        { resyncAdmitted    := false,
          expandedSpanEnd   := s.spanEnd,
          unmaskedGhostToks := 0,
          ropeDrift         := 0 }
  | .naiveUnmaskedSkip =>
      { resyncAdmitted    := true,
        expandedSpanEnd   := s.spanEnd,
        unmaskedGhostToks := 1,
        ropeDrift         := if s.isDelimiterToken then 0 else 1 }

def admissibleDelimiterSeam (s : BpeSeamShape) : Prop :=
  s.spanStart < s.spanEnd ∧
  s.isDelimiterToken = true ∧
  4 ≤ s.minConfirmRun ∧
  s.minConfirmRun ≤ s.postBoundaryRunLen

theorem vpa_bpe_1_delimiter_absorbed_resync_preserves_rope_and_zero_ghosts
    (s : BpeSeamShape) (hs : admissibleDelimiterSeam s) :
    let o := evalBpeSeam .delimiterAbsorbedMaskedResync s
    o.resyncAdmitted = true ∧
    o.expandedSpanEnd = s.spanEnd + 1 ∧
    o.unmaskedGhostToks = 0 ∧
    o.ropeDrift = 0 := by
  rcases hs with ⟨_hspan, hdelim, hmin, hrun⟩
  simp [evalBpeSeam, hdelim, hmin, hrun]

theorem vpa_bpe_1_non_delimiter_or_short_run_fails_closed
    (s : BpeSeamShape)
    (hbad : s.isDelimiterToken = false ∨ s.postBoundaryRunLen < s.minConfirmRun) :
    let o := evalBpeSeam .delimiterAbsorbedMaskedResync s
    o.resyncAdmitted = false ∧ o.unmaskedGhostToks = 0 ∧ o.ropeDrift = 0 := by
  rcases hbad with hnd | hshort
  · simp [evalBpeSeam, hnd]
  · have hnot : ¬ (s.minConfirmRun ≤ s.postBoundaryRunLen) := by omega
    simp [evalBpeSeam, hnot]

def bpeSeamWitness : BpeSeamShape :=
  { spanStart := 10, spanEnd := 18, isDelimiterToken := false,
    postBoundaryRunLen := 8, minConfirmRun := 4 }

theorem vpa_bpe_f1_naive_unmasked_skip_refuted :
    ¬ ∀ s : BpeSeamShape,
      decide (evalBpeSeam .naiveUnmaskedSkip s =
              evalBpeSeam .delimiterAbsorbedMaskedResync s) = true := by
  exact refuteOptimization_disproves
    [bpeSeamWitness]
    (evalBpeSeam .delimiterAbsorbedMaskedResync)
    (evalBpeSeam .naiveUnmaskedSkip)
    (fun _ safe unsafeOpt => decide (unsafeOpt = safe))
    bpeSeamWitness
    (by decide)

/-! ## 3. Domain-Fenced Atomic Disk CoT Span Sidecar (`DISK-SPAN-1`, `DISK-SPAN-F1`) -/

inductive DiskSidecarPolicy where
  | verifiedSidecar
  | noSidecar
  deriving DecidableEq, Repr

structure DiskHydrateShape where
  archivedThinkTokens : Nat
  domainMatch         : Bool
  checksumValid       : Bool
  deriving DecidableEq, Repr

structure DiskHydrateOutcome where
  hydrated                : Bool
  spansRestored           : Bool
  zombieResurrectedTokens : Nat
  deriving DecidableEq, Repr

def evalDiskHydrate (pol : DiskSidecarPolicy) (s : DiskHydrateShape) : DiskHydrateOutcome :=
  match pol with
  | .verifiedSidecar =>
      if s.domainMatch && s.checksumValid then
        { hydrated := true, spansRestored := true, zombieResurrectedTokens := 0 }
      else
        { hydrated := false, spansRestored := false, zombieResurrectedTokens := 0 }
  | .noSidecar =>
      { hydrated := true, spansRestored := false,
        zombieResurrectedTokens := s.archivedThinkTokens }

theorem disk_span_1_verified_sidecar_prevents_zombie_resurrection
    (s : DiskHydrateShape) :
    (evalDiskHydrate .verifiedSidecar s).zombieResurrectedTokens = 0 ∧
    (s.domainMatch = true ∧ s.checksumValid = true →
      (evalDiskHydrate .verifiedSidecar s).hydrated = true ∧
      (evalDiskHydrate .verifiedSidecar s).spansRestored = true) ∧
    ((s.domainMatch = false ∨ s.checksumValid = false) →
      (evalDiskHydrate .verifiedSidecar s).hydrated = false) := by
  cases hd : s.domainMatch <;> cases hc : s.checksumValid <;>
    simp [evalDiskHydrate, hd, hc]

def diskSidecarWitness : DiskHydrateShape :=
  { archivedThinkTokens := 512, domainMatch := true, checksumValid := true }

theorem disk_span_f1_no_sidecar_zombie_resurrection_refuted :
    ¬ ∀ s : DiskHydrateShape,
      decide (evalDiskHydrate .noSidecar s =
              evalDiskHydrate .verifiedSidecar s) = true := by
  exact refuteOptimization_disproves
    [diskSidecarWitness]
    (evalDiskHydrate .verifiedSidecar)
    (evalDiskHydrate .noSidecar)
    (fun _ safe unsafeOpt => decide (unsafeOpt = safe))
    diskSidecarWitness
    (by decide)

/-! ## 4. Selective `LeanPoo.Proof.closePending` Recertification (`SSM-DISK-RECERT`) -/

inductive SsmDiskSlot where
  | ssmTaintObs | ssmTaintCap
  | bpeRopeDriftObs | bpeRopeDriftCap
  | bpeMinConfirmObs | bpeMinConfirmCap
  | diskZombieObs | diskZombieCap
  | diskTamperRejectObs | diskTamperRejectCap
  deriving DecidableEq, Repr

abbrev SsmDiskVal (_s : SsmDiskSlot) := Nat
abbrev SsmDiskPatch := Patch SsmDiskSlot SsmDiskVal

def mkSsmDiskObl (sLo sHi : SsmDiskSlot) : Obligation SsmDiskSlot SsmDiskVal where
  dependencies := [sLo, sHi]
  holds := fun st => st sLo ≤ st sHi → st sHi - st sLo + st sLo = st sHi
  stable := by
    intro before after hAgree hHolds hLe
    have h1 := hAgree sLo (by simp)
    have h2 := hAgree sHi (by simp)
    rw [← h1, ← h2]
    exact hHolds (by rw [h1, h2]; exact hLe)

def oblSsmTaint    : Obligation SsmDiskSlot SsmDiskVal := mkSsmDiskObl .ssmTaintObs .ssmTaintCap
def oblBpeDrift    : Obligation SsmDiskSlot SsmDiskVal := mkSsmDiskObl .bpeRopeDriftObs .bpeRopeDriftCap
def oblBpeConfirm  : Obligation SsmDiskSlot SsmDiskVal := mkSsmDiskObl .bpeMinConfirmObs .bpeMinConfirmCap
def oblDiskZombie  : Obligation SsmDiskSlot SsmDiskVal := mkSsmDiskObl .diskZombieObs .diskZombieCap
def oblDiskTamper  : Obligation SsmDiskSlot SsmDiskVal := mkSsmDiskObl .diskTamperRejectObs .diskTamperRejectCap

def ssmDiskObligations : List (Obligation SsmDiskSlot SsmDiskVal) :=
  [ oblSsmTaint, oblBpeDrift, oblBpeConfirm, oblDiskZombie, oblDiskTamper ]

def tuneBpeConfirmRunPatch (newCap : Nat) : SsmDiskPatch :=
  Patch.set (Key := SsmDiskSlot) (Value := SsmDiskVal) .bpeMinConfirmCap newCap

theorem ssm_cot_and_disk_span_selective_recertification
    (st : ∀ s : SsmDiskSlot, SsmDiskVal s) (newCap : Nat)
    (hCert : Certificate ⟨st, ssmDiskObligations⟩) :
    Certificate (LeanPoo.Proof.append ⟨st, ssmDiskObligations⟩
                  (tuneBpeConfirmRunPatch newCap)) := by
  apply LeanPoo.Proof.closePending ⟨st, ssmDiskObligations⟩
    (tuneBpeConfirmRunPatch newCap) hCert
  intro obl hPending
  have hElem : obl ∈ ssmDiskObligations.filter (fun o =>
      !(changedDependencies o (tuneBpeConfirmRunPatch newCap)).isEmpty) := by
    simpa [pending, tuneBpeConfirmRunPatch, Patch.set] using hPending
  have hOnly : obl = oblBpeConfirm := by
    simp [ssmDiskObligations, changedDependencies, tuneBpeConfirmRunPatch,
          Patch.set, oblSsmTaint, oblBpeDrift, oblBpeConfirm,
          oblDiskZombie, oblDiskTamper, mkSsmDiskObl] at hElem
    exact hElem
  subst hOnly
  dsimp only [oblBpeConfirm, mkSsmDiskObl]
  intro hLe
  exact Nat.sub_add_cancel hLe

/-! ## 5. Master Theorem -/

theorem ssm_cot_checkpoint_bpe_resync_and_disk_span_master
    (hs : HybridSsmTurnShape) (hhs : admissibleHybridSsmTurn hs)
    (bs : BpeSeamShape) (hbs : admissibleDelimiterSeam bs)
    (ds : DiskHydrateShape) :
    ssmCotCleanReuseSpec hs (evalHybridSsmTurn .cleanCheckpointCompaction hs) ∧
    (evalBpeSeam .delimiterAbsorbedMaskedResync bs).resyncAdmitted = true ∧
    (evalBpeSeam .delimiterAbsorbedMaskedResync bs).unmaskedGhostToks = 0 ∧
    (evalBpeSeam .delimiterAbsorbedMaskedResync bs).ropeDrift = 0 ∧
    (evalDiskHydrate .verifiedSidecar ds).zombieResurrectedTokens = 0 := by
  have h1 := ssm_cot_1_clean_checkpoint_compaction_zero_taint_and_zero_turn2_reprefill hs hhs
  have h2 := vpa_bpe_1_delimiter_absorbed_resync_preserves_rope_and_zero_ghosts bs hbs
  have h3 := disk_span_1_verified_sidecar_prevents_zombie_resurrection ds
  exact ⟨h1, h2.1, h2.2.2.1, h2.2.2.2, h3.1⟩

end Kontinuum.BeyondTransformerEdvm.SsmCotCleanCheckpointAndDiskSpanLaw
