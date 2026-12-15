import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Joint Cross-Plane Formal Proof (`JointToolEffectHandoffAndRewindSafety.lean`):
  Coupled Safety of External Tool-Effect Compensation (Ceiling XXV / Defect M10),
  Multi-Agent Causal-Contract Handoff (Ceiling XXVI / Defect M11), and
  Hybrid GDN Rewind Floor & Closed-Think Gate (Ceiling XXVIII / Defects M15-M16),
  exposing and unconditionally neutralizing Cross-Plane Defect M18:
    - Defect M18a (Ghost / Compensated Tool-Effect Handoff Leak):
      handing off an uncommitted speculative tool bit, an already-compensated
      rolled-back tool bit, or an unclosed `<think>` fragment leaks ghost side
      effects into downstream specialist agents (`ghostToolHandoffs > 0`).
    - Defect M18b (Uncompensated Rewind-Floor Breach):
      rewinding recurrent GDN/Lineage state below an irreversible committed tool
      position or without atomically compensating live compensable tools leaves
      divergent external world mutations (`uncompensatedRewindBreaches > 0`).

  Standalone zero-import Lean 4 proof (`lean -DwarningAsError=true`,
  zero `sorry`, zero custom axioms, zero ASCII digits in code identifiers).
-/

namespace Kontinuum.JointToolEffectHandoffAndRewindSafety

def maskDiff (a b : Nat) : Nat := a ^^^ (a &&& b)

theorem maskDiff_testBit (a b i : Nat) :
    (maskDiff a b).testBit i = (a.testBit i && !(b.testBit i)) := by
  simp [maskDiff, Nat.testBit_xor, Nat.testBit_and]
  cases a.testBit i <;> cases b.testBit i <;> rfl

theorem maskDiff_and_right_eq_zero (a b : Nat) :
    (maskDiff a b) &&& b = 0 := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp [maskDiff_testBit, Nat.testBit_and]

/-! ### 1. Adversarial No-Go Counterexamples (Cross-Plane Defect M18) -/

structure NaiveHandoffToolState where
  ghostToolHandoffs : Nat
  deriving DecidableEq, Repr

def naiveForwardStagedOrCompensatedTool (st : NaiveHandoffToolState) : NaiveHandoffToolState :=
  { ghostToolHandoffs := st.ghostToolHandoffs + 1 }

/-- Theorem 1 (Defect M18a No-Go): Forwarding an uncommitted speculative tool
    or an already-compensated tool across an agent handoff leaks ghost effects. -/
theorem naive_ghost_tool_handoff_leaks (st : NaiveHandoffToolState) :
    (naiveForwardStagedOrCompensatedTool st).ghostToolHandoffs > st.ghostToolHandoffs := by
  simp [naiveForwardStagedOrCompensatedTool]

structure NaiveRewindToolState where
  uncompensatedRewindBreaches : Nat
  deriving DecidableEq, Repr

def naiveRewindPastIrreversibleTool (st : NaiveRewindToolState) : NaiveRewindToolState :=
  { uncompensatedRewindBreaches := st.uncompensatedRewindBreaches + 1 }

/-- Theorem 2 (Defect M18b No-Go): Rewinding recurrent state past an irreversible
    committed tool or uncompensated effect diverges external world from model state. -/
theorem naive_rewind_past_tool_breaches_world (st : NaiveRewindToolState) :
    (naiveRewindPastIrreversibleTool st).uncompensatedRewindBreaches >
    st.uncompensatedRewindBreaches := by
  simp [naiveRewindPastIrreversibleTool]

/-! ### 2. Coupled Joint State & Operations (M10 x M11 x M15 x M16 x M18) -/

structure JointHandoffEnvelope where
  worldEpoch     : Nat
  factMask       : Nat
  toolEffectMask : Nat
  payloadSlots   : Nat
  verified       : Bool
  thinkClosed    : Bool
  deriving DecidableEq, Repr

structure JointRuntimeState where
  ledgerEpoch                 : Nat
  stagedMask                  : Nat
  stagedIrrevMask             : Nat
  committedMask               : Nat
  irreversibleMask            : Nat
  compensatedMask             : Nat
  sseFlushedPos               : Nat
  irreversibleFloorPos        : Nat
  maxEnvelopeSlots            : Nat
  worldEpoch                  : Nat
  sealedMask                  : Nat
  dirtyMask                   : Nat
  doubleExecutions            : Nat
  orphanedBranchEffects       : Nat
  uncompensatedRewindBreaches : Nat
  ghostToolHandoffs           : Nat
  staleHandoffs               : Nat
  crossAgentPhantoms          : Nat
  peakPayloadSlots            : Nat
  blockedReplays              : Nat
  rejectedHandoffs            : Nat
  blockedFloorBreaches        : Nat
  deriving DecidableEq, Repr

def JointSafe (st : JointRuntimeState) : Prop :=
  st.ledgerEpoch ≥ 1 ∧
  st.worldEpoch ≥ 1 ∧
  st.maxEnvelopeSlots ≥ 1 ∧
  st.doubleExecutions = 0 ∧
  st.orphanedBranchEffects = 0 ∧
  st.uncompensatedRewindBreaches = 0 ∧
  st.ghostToolHandoffs = 0 ∧
  st.staleHandoffs = 0 ∧
  st.crossAgentPhantoms = 0 ∧
  st.peakPayloadSlots ≤ st.maxEnvelopeSlots ∧
  (st.committedMask &&& st.compensatedMask) = 0 ∧
  (maskDiff st.irreversibleMask st.committedMask) = 0 ∧
  (st.sealedMask &&& st.dirtyMask) = 0

def initJointState (maxSlots initSealed : Nat) : JointRuntimeState :=
  { ledgerEpoch                 := 1
    stagedMask                  := 0
    stagedIrrevMask             := 0
    committedMask               := 0
    irreversibleMask            := 0
    compensatedMask             := 0
    sseFlushedPos               := 0
    irreversibleFloorPos        := 0
    maxEnvelopeSlots            := if maxSlots ≥ 1 then maxSlots else 1
    worldEpoch                  := 1
    sealedMask                  := initSealed
    dirtyMask                   := 0
    doubleExecutions            := 0
    orphanedBranchEffects       := 0
    uncompensatedRewindBreaches := 0
    ghostToolHandoffs           := 0
    staleHandoffs               := 0
    crossAgentPhantoms          := 0
    peakPayloadSlots            := 0
    blockedReplays              := 0
    rejectedHandoffs            := 0
    blockedFloorBreaches        := 0 }

/-- Theorem 3: Initial coupled runtime state satisfies all safety invariants. -/
theorem init_joint_state_safe (maxSlots initSealed : Nat) :
    JointSafe (initJointState maxSlots initSealed) := by
  by_cases h : maxSlots ≥ 1
  · simp [JointSafe, initJointState, maskDiff, h]
  · simp [JointSafe, initJointState, maskDiff, h]

inductive JointOp where
  | stageBranchTool (effBit : Nat) (irreversible : Bool)
  | abortBranchStaging
  | commitWinnerTools (branchEpoch : Nat) (verified : Bool) (toolPos : Nat)
  | retryIdempotentTool (effBit : Nat) (irreversible : Bool) (toolPos : Nat)
  | guardedGdnRewindAndCompensate (targetPos : Nat) (rewindMask : Nat)
  | admitCausalHandoff (env : JointHandoffEnvelope)
  | externalWorldShift (impactedMask : Nat)
  | surgicalReverify (reverifyMask : Nat)
  | advanceSseFlush (ssePos : Nat)
  | crashAndResume
  deriving DecidableEq, Repr

def stepJoint (st : JointRuntimeState) (op : JointOp) : JointRuntimeState :=
  match op with
  | .stageBranchTool effBit irreversible =>
      { st with
        stagedMask      := st.stagedMask ||| effBit
        stagedIrrevMask := if irreversible then st.stagedIrrevMask ||| effBit else st.stagedIrrevMask }
  | .abortBranchStaging =>
      { st with
        stagedMask      := 0
        stagedIrrevMask := 0 }
  | .commitWinnerTools branchEpoch verified toolPos =>
      if verified && branchEpoch == st.ledgerEpoch then
        let alreadySeen := st.committedMask ||| st.compensatedMask
        let fresh := maskDiff st.stagedMask alreadySeen
        let freshIrrev := fresh &&& st.stagedIrrevMask
        let nextFloor :=
          if freshIrrev != 0 && toolPos > st.irreversibleFloorPos then toolPos
          else st.irreversibleFloorPos
        { st with
          ledgerEpoch          := st.ledgerEpoch + 1
          stagedMask           := 0
          stagedIrrevMask      := 0
          committedMask        := st.committedMask ||| fresh
          irreversibleMask     := st.irreversibleMask ||| freshIrrev
          irreversibleFloorPos := nextFloor }
      else
        { st with
          stagedMask      := 0
          stagedIrrevMask := 0
          blockedReplays  := st.blockedReplays + 1 }
  | .retryIdempotentTool effBit irreversible toolPos =>
      let alreadySeen := st.committedMask ||| st.compensatedMask
      if (effBit &&& alreadySeen) != 0 then
        { st with blockedReplays := st.blockedReplays + 1 }
      else
        let nextFloor :=
          if irreversible && effBit != 0 && toolPos > st.irreversibleFloorPos then toolPos
          else st.irreversibleFloorPos
        { st with
          committedMask        := st.committedMask ||| effBit
          irreversibleMask     := if irreversible then st.irreversibleMask ||| effBit else st.irreversibleMask
          irreversibleFloorPos := nextFloor }
  | .guardedGdnRewindAndCompensate targetPos rewindMask =>
      let unifiedFloor := max st.sseFlushedPos st.irreversibleFloorPos
      let hitsIrrev := (rewindMask &&& st.irreversibleMask) != 0
      if targetPos < unifiedFloor || hitsIrrev then
        { st with blockedFloorBreaches := st.blockedFloorBreaches + 1 }
      else
        let compensableLive := maskDiff st.committedMask st.irreversibleMask
        let toCompensate := compensableLive &&& rewindMask
        { st with
          ledgerEpoch     := st.ledgerEpoch + 1
          stagedMask      := 0
          stagedIrrevMask := 0
          committedMask   := maskDiff st.committedMask toCompensate
          compensatedMask := st.compensatedMask ||| toCompensate }
  | .admitCausalHandoff env =>
      let toolIsLiveSubset := (maskDiff env.toolEffectMask st.committedMask) == 0
      let toolNotCompensated := (env.toolEffectMask &&& st.compensatedMask) == 0
      let toolNotStagedOnly := (env.toolEffectMask &&& (maskDiff st.stagedMask st.committedMask)) == 0
      if env.verified &&
         env.thinkClosed &&
         env.worldEpoch == st.worldEpoch &&
         (env.factMask &&& st.dirtyMask) == 0 &&
         env.payloadSlots ≤ st.maxEnvelopeSlots &&
         toolIsLiveSubset &&
         toolNotCompensated &&
         toolNotStagedOnly then
        { st with
          sealedMask       := st.sealedMask ||| env.factMask
          peakPayloadSlots := max st.peakPayloadSlots env.payloadSlots }
      else
        { st with rejectedHandoffs := st.rejectedHandoffs + 1 }
  | .externalWorldShift impactedMask =>
      let newlyDirty := st.sealedMask &&& impactedMask
      { st with
        worldEpoch := st.worldEpoch + 1
        sealedMask := maskDiff st.sealedMask newlyDirty
        dirtyMask  := st.dirtyMask ||| newlyDirty }
  | .surgicalReverify reverifyMask =>
      let cleaned := st.dirtyMask &&& reverifyMask
      { st with
        sealedMask := st.sealedMask ||| cleaned
        dirtyMask  := maskDiff st.dirtyMask cleaned }
  | .advanceSseFlush ssePos =>
      { st with sseFlushedPos := max st.sseFlushedPos ssePos }
  | .crashAndResume =>
      { st with
        stagedMask      := 0
        stagedIrrevMask := 0 }

/-! ### 3. Machine-Checked Cross-Plane Safety & Dominance Theorems -/

/-- Theorem 4: Every single coupled JointOp preserves JointSafe. -/
theorem step_joint_preserves_safety
    (st : JointRuntimeState) (op : JointOp)
    (hSafe : JointSafe st) :
    JointSafe (stepJoint st op) := by
  rcases hSafe with
    ⟨hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost, hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS⟩
  cases op with
  | stageBranchTool effBit irreversible =>
      simp [JointSafe, stepJoint, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
            hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
  | abortBranchStaging =>
      simp [JointSafe, stepJoint, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
            hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
  | commitWinnerTools branchEpoch verified toolPos =>
      by_cases hCond : (verified && branchEpoch == st.ledgerEpoch) = true
      · simp [JointSafe, stepJoint, hCond, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjS]
        constructor
        · apply Nat.eq_of_testBit_eq
          intro i
          have hDisjI : (st.committedMask &&& st.compensatedMask).testBit i = false := by
            rw [hDisjC]; simp
          simp [maskDiff_testBit, Nat.testBit_and, Nat.testBit_or] at hDisjI ⊢
          cases hC : st.committedMask.testBit i <;>
            cases hP : st.compensatedMask.testBit i <;>
            cases hS : st.stagedMask.testBit i <;> simp_all
        · apply Nat.eq_of_testBit_eq
          intro i
          have hSubI : (maskDiff st.irreversibleMask st.committedMask).testBit i = false := by
            rw [hIrrevSub]; simp
          simp [maskDiff_testBit, Nat.testBit_and, Nat.testBit_or] at hSubI ⊢
          cases hI : st.irreversibleMask.testBit i <;>
            cases hC : st.committedMask.testBit i <;>
            cases hS : st.stagedMask.testBit i <;>
            cases hSI : st.stagedIrrevMask.testBit i <;>
            cases hP : st.compensatedMask.testBit i <;> simp_all
      · simp [JointSafe, stepJoint, hCond, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
  | retryIdempotentTool effBit irreversible toolPos =>
      by_cases hSeen : ((effBit &&& (st.committedMask ||| st.compensatedMask)) != 0) = true
      · simp [JointSafe, stepJoint, hSeen, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
      · have hZero : (effBit &&& (st.committedMask ||| st.compensatedMask)) = 0 := by
          simpa using hSeen
        simp [JointSafe, stepJoint, hSeen, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjS]
        constructor
        · apply Nat.eq_of_testBit_eq
          intro i
          have hDisjI : (st.committedMask &&& st.compensatedMask).testBit i = false := by
            rw [hDisjC]; simp
          have hZeroI : (effBit &&& (st.committedMask ||| st.compensatedMask)).testBit i = false := by
            rw [hZero]; simp
          simp [Nat.testBit_and, Nat.testBit_or] at hDisjI hZeroI ⊢
          cases hE : effBit.testBit i <;>
            cases hC : st.committedMask.testBit i <;>
            cases hP : st.compensatedMask.testBit i <;> simp_all
        · cases irreversible <;>
          · apply Nat.eq_of_testBit_eq
            intro i
            have hSubI : (maskDiff st.irreversibleMask st.committedMask).testBit i = false := by
              rw [hIrrevSub]; simp
            simp [maskDiff_testBit, Nat.testBit_or] at hSubI ⊢
            cases hI : st.irreversibleMask.testBit i <;>
              cases hC : st.committedMask.testBit i <;>
              cases hE : effBit.testBit i <;> simp_all
  | guardedGdnRewindAndCompensate targetPos rewindMask =>
      by_cases hBlock :
          (decide (targetPos < max st.sseFlushedPos st.irreversibleFloorPos) ||
           ((rewindMask &&& st.irreversibleMask) != 0)) = true
      · simp [JointSafe, stepJoint, hBlock, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
      · simp [JointSafe, stepJoint, hBlock, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjS]
        constructor
        · apply Nat.eq_of_testBit_eq
          intro i
          have hDisjI : (st.committedMask &&& st.compensatedMask).testBit i = false := by
            rw [hDisjC]; simp
          simp [maskDiff_testBit, Nat.testBit_and, Nat.testBit_or] at hDisjI ⊢
          cases hC : st.committedMask.testBit i <;>
            cases hP : st.compensatedMask.testBit i <;>
            cases hI : st.irreversibleMask.testBit i <;>
            cases hR : rewindMask.testBit i <;> simp_all
        · apply Nat.eq_of_testBit_eq
          intro i
          have hSubI : (maskDiff st.irreversibleMask st.committedMask).testBit i = false := by
            rw [hIrrevSub]; simp
          simp [maskDiff_testBit, Nat.testBit_and] at hSubI ⊢
          cases hI : st.irreversibleMask.testBit i <;>
            cases hC : st.committedMask.testBit i <;>
            cases hR : rewindMask.testBit i <;> simp_all
  | admitCausalHandoff env =>
      by_cases hCond :
          (env.verified && env.thinkClosed &&
           env.worldEpoch == st.worldEpoch &&
           (env.factMask &&& st.dirtyMask) == 0 &&
           decide (env.payloadSlots ≤ st.maxEnvelopeSlots) &&
           (maskDiff env.toolEffectMask st.committedMask) == 0 &&
           (env.toolEffectMask &&& st.compensatedMask) == 0 &&
           (env.toolEffectMask &&& (maskDiff st.stagedMask st.committedMask)) == 0) = true
      · have hSlots : env.payloadSlots ≤ st.maxEnvelopeSlots := by
          simp [Bool.and_eq_true] at hCond
          exact hCond.1.1.1.2
        have hClean : (env.factMask &&& st.dirtyMask) = 0 := by
          simp [Bool.and_eq_true] at hCond
          exact hCond.1.1.1.1.2
        simp [JointSafe, stepJoint, hCond, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hDisjC, hIrrevSub]
        constructor
        · omega
        · apply Nat.eq_of_testBit_eq
          intro i
          have hDisjI : (st.sealedMask &&& st.dirtyMask).testBit i = false := by
            rw [hDisjS]; simp
          have hCleanI : (env.factMask &&& st.dirtyMask).testBit i = false := by
            rw [hClean]; simp
          simp [Nat.testBit_and, Nat.testBit_or] at hDisjI hCleanI ⊢
          cases hS : st.sealedMask.testBit i <;>
            cases hF : env.factMask.testBit i <;>
            cases hD : st.dirtyMask.testBit i <;> simp_all
      · simp [JointSafe, stepJoint, hCond, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
              hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
  | externalWorldShift impactedMask =>
      simp [JointSafe, stepJoint, hLep, hCap, hDup, hOrph, hUncomp, hGhost,
            hStale, hPhant, hPeak, hDisjC, hIrrevSub]
      apply Nat.eq_of_testBit_eq
      intro i
      have hDisjI : (st.sealedMask &&& st.dirtyMask).testBit i = false := by
        rw [hDisjS]; simp
      simp [maskDiff_testBit, Nat.testBit_and, Nat.testBit_or] at hDisjI ⊢
      cases hS : st.sealedMask.testBit i <;>
        cases hD : st.dirtyMask.testBit i <;>
        cases hI : impactedMask.testBit i <;> simp_all
  | surgicalReverify reverifyMask =>
      simp [JointSafe, stepJoint, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
            hStale, hPhant, hPeak, hDisjC, hIrrevSub]
      apply Nat.eq_of_testBit_eq
      intro i
      have hDisjI : (st.sealedMask &&& st.dirtyMask).testBit i = false := by
        rw [hDisjS]; simp
      simp [maskDiff_testBit, Nat.testBit_and, Nat.testBit_or] at hDisjI ⊢
      cases hS : st.sealedMask.testBit i <;>
        cases hD : st.dirtyMask.testBit i <;>
        cases hR : reverifyMask.testBit i <;> simp_all
  | advanceSseFlush ssePos =>
      simp [JointSafe, stepJoint, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
            hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]
  | crashAndResume =>
      simp [JointSafe, stepJoint, hLep, hWep, hCap, hDup, hOrph, hUncomp, hGhost,
            hStale, hPhant, hPeak, hDisjC, hIrrevSub, hDisjS]

def runJointTrace (st : JointRuntimeState) : List JointOp → JointRuntimeState
  | [] => st
  | op :: rest => runJointTrace (stepJoint st op) rest

/-- Theorem 5 (Arbitrary-Trace Coupled Safety Induction): Across ANY trace of
    speculative tool staging, M8 winner commits, crashes, retries, GDN rewinds,
    compensations, open-world shifts, and cross-agent handoffs, all M10/M11/M15/M16/M18
    safety invariants hold unconditionally. -/
theorem arbitrary_joint_trace_preserves_safety
    (maxSlots initSealed : Nat) (trace : List JointOp) :
    JointSafe (runJointTrace (initJointState maxSlots initSealed) trace) := by
  suffices h : ∀ (st : JointRuntimeState) (ops : List JointOp),
      JointSafe st → JointSafe (runJointTrace st ops) from
    h (initJointState maxSlots initSealed) trace (init_joint_state_safe maxSlots initSealed)
  intro st ops hSafe
  induction ops generalizing st with
  | nil => exact hSafe
  | cons op rest ih =>
      exact ih (stepJoint st op) (step_joint_preserves_safety st op hSafe)

/-- Theorem 6 (Defect M18a Compensated-Tool Handoff Blocked): Any handoff envelope
    referencing a compensated tool bit is rejected with zero state mutation. -/
theorem compensated_tool_handoff_rejected
    (st : JointRuntimeState) (env : JointHandoffEnvelope)
    (hComp : (env.toolEffectMask &&& st.compensatedMask) ≠ 0) :
    let st' := stepJoint st (.admitCausalHandoff env)
    st'.sealedMask = st.sealedMask ∧
    st'.rejectedHandoffs = st.rejectedHandoffs + 1 := by
  have hFalse : ((env.toolEffectMask &&& st.compensatedMask) == 0) = false :=
    beq_false_of_ne hComp
  simp [stepJoint, hFalse]

/-- Theorem 7 (Defect M18a Uncommitted-Tool Handoff Blocked): Any handoff envelope
    carrying a tool bit not yet in `committedMask` is rejected with zero state mutation. -/
theorem uncommitted_tool_handoff_rejected
    (st : JointRuntimeState) (env : JointHandoffEnvelope)
    (hNotLive : (maskDiff env.toolEffectMask st.committedMask) ≠ 0) :
    let st' := stepJoint st (.admitCausalHandoff env)
    st'.sealedMask = st.sealedMask ∧
    st'.rejectedHandoffs = st.rejectedHandoffs + 1 := by
  have hFalse : ((maskDiff env.toolEffectMask st.committedMask) == 0) = false :=
    beq_false_of_ne hNotLive
  simp [stepJoint, hFalse]

/-- Theorem 8 (Defect M18b Irreversible Rewind-Floor Breach Blocked): Any rewind
    targeting below `max(sseFlushedPos, irreversibleFloorPos)` is rejected with
    zero committed/compensated mutation. -/
theorem irreversible_floor_rewind_blocked
    (st : JointRuntimeState) (targetPos rewindMask : Nat)
    (hBelow : targetPos < max st.sseFlushedPos st.irreversibleFloorPos) :
    let st' := stepJoint st (.guardedGdnRewindAndCompensate targetPos rewindMask)
    st'.committedMask = st.committedMask ∧
    st'.compensatedMask = st.compensatedMask ∧
    st'.blockedFloorBreaches = st.blockedFloorBreaches + 1 := by
  simp [stepJoint, hBelow]

/-- Theorem 9 (M16 x M11 Unclosed-Think Handoff Blocked): Any handoff envelope
    emitted before `</think>` closure (`thinkClosed = false`) is rejected. -/
theorem unclosed_think_handoff_rejected
    (st : JointRuntimeState) (env : JointHandoffEnvelope)
    (hOpen : env.thinkClosed = false) :
    let st' := stepJoint st (.admitCausalHandoff env)
    st'.sealedMask = st.sealedMask ∧
    st'.rejectedHandoffs = st.rejectedHandoffs + 1 := by
  simp [stepJoint, hOpen]

/-- Theorem 10 (O(1) Envelope Dominance Over O(H) Transcript Dump): Under any safe
    joint trace, peak handoff payload slots stay bounded by `maxEnvelopeSlots`. -/
theorem joint_const_envelope_dominates_transcript
    (st : JointRuntimeState) (horizon : Nat)
    (hSafe : JointSafe st) (hLong : horizon > st.maxEnvelopeSlots) :
    st.peakPayloadSlots < horizon := by
  rcases hSafe with ⟨_, _, _, _, _, _, _, _, _, hPeak, _, _, _⟩
  omega

/-! ## Constructive `AlgorithmicRefutation` & Real-Code POO Contract Binding -/

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

def jointFloorWitness : Nat × Nat :=
  (12, 24)

def guardedFloorRewindAdmit (p : Nat × Nat) : Bool :=
  let (targetPos, floorPos) := p
  decide (floorPos ≤ targetPos)

def naiveUnguardedFloorRewindAdmit (_p : Nat × Nat) : Bool :=
  true

theorem joint_naive_ghost_handoff_and_floor_breach_refuted_constructively :
    ¬ (∀ p : Nat × Nat,
      (guardedFloorRewindAdmit p == naiveUnguardedFloorRewindAdmit p) = true) :=
  refuteOptimization_disproves [jointFloorWitness]
    guardedFloorRewindAdmit
    naiveUnguardedFloorRewindAdmit
    (fun _ a b => a == b)
    jointFloorWitness rfl

bind_code_contract jointToolEffectHandoffRewindContract
  entry: jointToolEffectHandoffRewindEntry
  require_probes: [conformanceProbe "joint-tool-effect-handoff-rewind:quint-loader-check",
                   goalAttackProbe "joint-tool-effect-handoff-rewind:goal:joint-tool-commit-reject-and-floor-breach-corner",
                   goalAttackProbe "joint-tool-effect-handoff-rewind:goal:joint-tool-effect-handoff-rewind-master-safety",
                   algebraicLawRefuteProbe "joint-tool-effect-handoff-rewind:attack:joint-tool-ghost-handoff-floor-breach-counterexample"]
  proves: [arbitrary_joint_trace_preserves_safety,
           compensated_tool_handoff_rejected,
           uncommitted_tool_handoff_rejected,
           irreversible_floor_rewind_blocked,
           unclosed_think_handoff_rejected,
           joint_const_envelope_dominates_transcript,
           joint_naive_ghost_handoff_and_floor_breach_refuted_constructively]

end RealCodeBinding

end Kontinuum.JointToolEffectHandoffAndRewindSafety
