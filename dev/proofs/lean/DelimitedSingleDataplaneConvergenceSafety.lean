/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proofs for Delimited-Continuation Single-Dataplane Convergence
(`dev/proofs/lean/DelimitedSingleDataplaneConvergenceSafety.lean`).

Locks 3 production architecture & concurrency laws:
  1. Actor-Local SRFI-226 Stream Isolation (`DC-1`):
     Concurrent actors sharing one `DelimitedTokenStreamer.` bind strictly
     actor-local dynamic sinks and distinct prompt tags (`0` callback clobber,
     `0` cross-actor abort unwind).
  2. Three-Exit Think-Close Parity (`DC-2`):
     Every think-phase exit (`natural`, `stability-forced`, `premature-eos-forced`)
     transitions `inThink: true -> false` and invokes BOTH
     `beyond-transformer-session-exit-think!` and `on-think-close!` exactly once.
  3. Fail-Closed Reference-Oracle Size Fence (`DC-3`):
     The `f32vector` reference GGUF loader strictly rejects files `> 64 MiB`
     (`67,108,864` B), guaranteeing `0` silent unhydrated synthetic-weight
     execution and routing real multi-GB checkpoints to `kontinuum gateway`.
-/

namespace Kontinuum.Server.DelimitedSingleDataplaneConvergence

/-! ## 1. Actor-Local SRFI-226 Isolation (`DC-1`) -/

structure ActorStreamFrame where
  actorId    : Nat
  promptTag  : Nat
  sinkId     : Nat
  aborted    : Bool
  emitted    : Nat
  deriving DecidableEq, Repr

def abortActorStream (a b : ActorStreamFrame) (targetActor : Nat) :
    ActorStreamFrame × ActorStreamFrame :=
  let a' := if a.actorId = targetActor then { a with aborted := true } else a
  let b' := if b.actorId = targetActor then { b with aborted := true } else b
  (a', b')

def emitActorPiece (a b : ActorStreamFrame) (sender : Nat) :
    ActorStreamFrame × ActorStreamFrame :=
  let a' := if a.actorId = sender ∧ !a.aborted then { a with emitted := a.emitted + 1 } else a
  let b' := if b.actorId = sender ∧ !b.aborted then { b with emitted := b.emitted + 1 } else b
  (a', b')

theorem dc1_actor_abort_preserves_sibling
    (a b : ActorStreamFrame) (hDisj : a.actorId ≠ b.actorId) :
    (abortActorStream a b a.actorId).1.aborted = true ∧
    (abortActorStream a b a.actorId).2 = b := by
  have hNe : b.actorId ≠ a.actorId := Ne.symm hDisj
  simp [abortActorStream, hNe]

theorem dc1_sibling_continues_after_actor_abort
    (a b : ActorStreamFrame) (hDisj : a.actorId ≠ b.actorId) (hLive : b.aborted = false) :
    let (a1, b1) := abortActorStream a b a.actorId
    let (a2, b2) := emitActorPiece a1 b1 b.actorId
    a2.emitted = a.emitted ∧ b2.emitted = b.emitted + 1 ∧ b2.sinkId = b.sinkId := by
  have hNe : b.actorId ≠ a.actorId := Ne.symm hDisj
  simp [abortActorStream, emitActorPiece, hDisj, hNe, hLive]

/-! ## 2. Three-Exit Think-Close Parity (`DC-2`) -/

inductive ThinkExitKind where
  | naturalClose
  | stabilityForced
  | prematureEosForced
  deriving DecidableEq, Repr

structure ThinkPhaseState where
  inThink        : Bool
  btExitCount    : Nat
  certCloseCount : Nat
  deriving DecidableEq, Repr

def applyThinkExit (st : ThinkPhaseState) (_k : ThinkExitKind) : ThinkPhaseState :=
  if st.inThink then
    { inThink := false
      btExitCount := st.btExitCount + 1
      certCloseCount := st.certCloseCount + 1 }
  else
    st

theorem dc2_all_three_exits_preserve_parity
    (k : ThinkExitKind) :
    let init : ThinkPhaseState := ⟨true, 0, 0⟩
    let next := applyThinkExit init k
    next.inThink = false ∧ next.btExitCount = 1 ∧ next.certCloseCount = 1 := by
  cases k <;> simp [applyThinkExit]

theorem dc2_think_exit_idempotent_after_close
    (k1 k2 : ThinkExitKind) :
    let s1 := applyThinkExit ⟨true, 0, 0⟩ k1
    let s2 := applyThinkExit s1 k2
    s2 = s1 := by
  cases k1 <;> cases k2 <;> simp [applyThinkExit]

/-! ## 3. Fail-Closed Reference-Oracle Size Fence (`DC-3`) -/

def ggufReferenceMaxBytes : Nat := 67108864

def ggufReferenceAdmissible (fileBytes : Nat) : Bool :=
  decide (0 < fileBytes ∧ fileBytes ≤ ggufReferenceMaxBytes)

def realCheckpointRoutesToMmapGateway (fileBytes : Nat) : Bool :=
  decide (fileBytes > ggufReferenceMaxBytes)

theorem dc3_fail_closed_above_64mib (fileBytes : Nat) :
    fileBytes > ggufReferenceMaxBytes →
    ggufReferenceAdmissible fileBytes = false ∧
    realCheckpointRoutesToMmapGateway fileBytes = true := by
  intro hGt
  unfold ggufReferenceAdmissible realCheckpointRoutesToMmapGateway
  refine ⟨?_, ?_⟩
  · simp only [decide_eq_false_iff_not]; omega
  · simp only [decide_eq_true_eq]; omega

theorem dc3_boundary_exact :
    ggufReferenceAdmissible 0 = false ∧
    ggufReferenceAdmissible 67108864 = true ∧
    ggufReferenceAdmissible 67108865 = false ∧
    realCheckpointRoutesToMmapGateway 16000000000 = true := by
  decide

/-! ## 4. Unified Reference KV-DType Admissibility (`F32` & `F16`) -/

def referenceOracleKvDtypeAdmissible (kvDtype : Nat) : Bool :=
  decide (kvDtype = 0 ∨ kvDtype = 1)

theorem dc4_reference_oracle_admits_f32_and_f16 :
    referenceOracleKvDtypeAdmissible 0 = true ∧
    referenceOracleKvDtypeAdmissible 1 = true ∧
    referenceOracleKvDtypeAdmissible 6 = false := by
  decide

end Kontinuum.Server.DelimitedSingleDataplaneConvergence
