/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Single-Authority Convergence Proofs for Runtime Inference
  Engine Execution-Policy, Owner-Verified Async Tickets, Weight Binding Wire
  Parity, Rollback-Epoch-Fenced Metal PSO Qualification, and Exact-Once Atomic
  BPE Tokenizer Teardown.
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace InferenceExecutionPolicySafety

-- ============================================================================
-- Section A: Execution-Engine Ticket Ownership & Three-Way Plan Conservation
-- ============================================================================

structure EngineLifecycleState where
  engineId       : Nat
  destroyed      : Bool
  activePresent  : Bool
  inflight       : Nat
  plansCreated   : Nat
  plansRetired   : Nat
  plansReclaimed : Nat
deriving DecidableEq, Repr

structure AsyncTicketState where
  ownerEngineId : Nat
  claimed       : Bool
  planRetired   : Bool
deriving DecidableEq, Repr

def activeCount (s : EngineLifecycleState) : Nat :=
  if s.activePresent then 1 else 0

def engineConserved (s : EngineLifecycleState) : Prop :=
  (s.destroyed = true → s.activePresent = false) ∧
  activeCount s + s.plansRetired + s.plansReclaimed = s.plansCreated

def unsafeForeignAwait (eng : EngineLifecycleState) (tk : AsyncTicketState) :
    Int × EngineLifecycleState :=
  if tk.claimed then
    (Int.ofNat eng.inflight, eng)
  else
    let newInflight : Int := Int.ofNat eng.inflight - 1
    let newEng : EngineLifecycleState :=
      { eng with
        inflight := eng.inflight - 1
        plansReclaimed := eng.plansReclaimed + 1 }
    (newInflight, newEng)

def safeOwnerCheckedAwait (eng : EngineLifecycleState) (tk : AsyncTicketState) :
    Bool × EngineLifecycleState × AsyncTicketState :=
  if tk.ownerEngineId ≠ eng.engineId then
    (false, eng, tk)
  else if tk.claimed then
    (true, eng, tk)
  else
    let decRet := if tk.planRetired ∧ eng.plansRetired > 0 then 1 else 0
    let incRec := decRet
    let eng' : EngineLifecycleState :=
      { eng with
        inflight := eng.inflight - 1
        plansRetired := eng.plansRetired - decRet
        plansReclaimed := eng.plansReclaimed + incRec }
    let tk' : AsyncTicketState := { tk with claimed := true }
    (true, eng', tk')

def engineDestroyOnce (s : EngineLifecycleState) (pinnedExternal : Bool) :
    EngineLifecycleState :=
  if s.destroyed then
    s
  else if s.activePresent then
    if pinnedExternal then
      { s with destroyed := true, activePresent := false, plansRetired := s.plansRetired + 1 }
    else
      { s with destroyed := true, activePresent := false, plansReclaimed := s.plansReclaimed + 1 }
  else
    { s with destroyed := true }

def engineHotswapPlan (s : EngineLifecycleState) (oldPinnedExternal : Bool) :
    EngineLifecycleState :=
  if s.destroyed then
    s
  else if s.activePresent then
    if oldPinnedExternal then
      { s with
        plansCreated := s.plansCreated + 1
        plansRetired := s.plansRetired + 1 }
    else
      { s with
        plansCreated := s.plansCreated + 1
        plansReclaimed := s.plansReclaimed + 1 }
  else
    { s with
      activePresent := true
      plansCreated := s.plansCreated + 1 }

theorem redTeamForeignTicketCausesUnderflowAndBreaksConservation :
    ∃ (eng : EngineLifecycleState) (tk : AsyncTicketState),
      engineConserved eng ∧
      tk.ownerEngineId ≠ eng.engineId ∧
      (unsafeForeignAwait eng tk).1 < 0 ∧
      ¬ engineConserved (unsafeForeignAwait eng tk).2 := by
  let eng : EngineLifecycleState :=
    { engineId := 2, destroyed := false, activePresent := true,
      inflight := 0, plansCreated := 1, plansRetired := 0, plansReclaimed := 0 }
  let tk : AsyncTicketState :=
    { ownerEngineId := 1, claimed := false, planRetired := false }
  refine ⟨eng, tk, ?_, ?_, ?_, ?_⟩
  · unfold engineConserved activeCount; decide
  · decide
  · decide
  · unfold unsafeForeignAwait engineConserved activeCount; decide

theorem blueTeamSafeAwaitRejectsForeignTicketWithoutMutation
    (eng : EngineLifecycleState) (tk : AsyncTicketState)
    (hfor : tk.ownerEngineId ≠ eng.engineId) :
    safeOwnerCheckedAwait eng tk = (false, eng, tk) := by
  unfold safeOwnerCheckedAwait
  simp [hfor]

theorem blueTeamSafeAwaitPreservesConservation
    (eng : EngineLifecycleState) (tk : AsyncTicketState)
    (hcons : engineConserved eng) :
    engineConserved (safeOwnerCheckedAwait eng tk).2.1 := by
  unfold safeOwnerCheckedAwait
  by_cases hfor : tk.ownerEngineId ≠ eng.engineId
  · simp [hfor, hcons]
  · simp only [hfor, ite_false]
    by_cases hcl : tk.claimed = true
    · simp [hcl, hcons]
    · simp only [hcl]
      rcases hcons with ⟨hdest, hsum⟩
      unfold engineConserved activeCount at *
      dsimp
      by_cases hp : tk.planRetired = true ∧ eng.plansRetired > 0
      · simp only [hp, and_self, ite_true]
        refine ⟨hdest, ?_⟩
        omega
      · simp only [hp, ite_false]
        refine ⟨hdest, ?_⟩
        omega

theorem blueTeamSafeAwaitIsIdempotentOnClaimedTicket
    (eng : EngineLifecycleState) (tk : AsyncTicketState)
    (hown : tk.ownerEngineId = eng.engineId)
    (hcl : tk.claimed = true) :
    safeOwnerCheckedAwait eng tk = (true, eng, tk) := by
  unfold safeOwnerCheckedAwait
  simp [hown, hcl]

theorem blueTeamSafeAwaitSecondCallNeverDoubleDecrements
    (eng : EngineLifecycleState) (tk : AsyncTicketState)
    (hown : tk.ownerEngineId = eng.engineId) :
    let rFirst := safeOwnerCheckedAwait eng tk
    let rSecond := safeOwnerCheckedAwait rFirst.2.1 rFirst.2.2
    rSecond.2.1 = rFirst.2.1 := by
  unfold safeOwnerCheckedAwait
  by_cases hcl : tk.claimed = true
  · simp [hown, hcl]
  · simp [hown, hcl]

theorem blueTeamEngineDestroyPreservesConservation
    (s : EngineLifecycleState) (pinned : Bool)
    (hcons : engineConserved s) :
    engineConserved (engineDestroyOnce s pinned) := by
  cases s with
  | mk engineId destroyed activePresent inflight plansCreated plansRetired plansReclaimed =>
    unfold engineDestroyOnce
    unfold engineConserved activeCount at hcons ⊢
    cases destroyed <;> cases activePresent <;> cases pinned <;> simp_all <;> omega

theorem blueTeamEngineDestroyIsIdempotent
    (s : EngineLifecycleState) (pFirst pSecond : Bool) :
    engineDestroyOnce (engineDestroyOnce s pFirst) pSecond = engineDestroyOnce s pFirst := by
  unfold engineDestroyOnce
  by_cases hd : s.destroyed = true
  · simp [hd]
  · by_cases ha : s.activePresent = true
    · by_cases hp : pFirst = true <;> simp [hd, ha, hp]
    · simp [hd, ha]

theorem blueTeamHotswapRejectedAfterDestroy
    (s : EngineLifecycleState) (pinned : Bool)
    (hd : s.destroyed = true) :
    engineHotswapPlan s pinned = s := by
  unfold engineHotswapPlan
  simp [hd]

theorem blueTeamHotswapPreservesConservation
    (s : EngineLifecycleState) (pinned : Bool)
    (hcons : engineConserved s) :
    engineConserved (engineHotswapPlan s pinned) := by
  cases s with
  | mk engineId destroyed activePresent inflight plansCreated plansRetired plansReclaimed =>
    unfold engineHotswapPlan
    unfold engineConserved activeCount at hcons ⊢
    cases destroyed <;> cases activePresent <;> cases pinned <;> simp_all <;> omega

-- ============================================================================
-- Section B: Weight Binding Wire Bijection & Fail-Closed Policy Bounds
-- ============================================================================

structure WbtHeaderFields where
  roleId      : Nat
  layerFilter : Nat
  transformId : Nat
  flags       : Nat
deriving DecidableEq, Repr

structure WbtWireHeaderBytes where
  bZero  : Nat
  bOne   : Nat
  bTwo   : Nat
  bThree : Nat
  bFour  : Nat
deriving DecidableEq, Repr

def packWbtWireHeader (f : WbtHeaderFields) : WbtWireHeaderBytes :=
  { bZero := f.roleId % 256
    bOne := (f.roleId / 256) % 256
    bTwo := f.layerFilter % 256
    bThree := f.transformId % 256
    bFour := f.flags % 256 }

def buggyShiftedUnpackWbtHeader (w : WbtWireHeaderBytes) : WbtHeaderFields :=
  { roleId := w.bZero
    layerFilter := w.bOne
    transformId := w.bTwo
    flags := w.bThree }

def canonicalUnpackWbtHeader (w : WbtWireHeaderBytes) : WbtHeaderFields :=
  { roleId := w.bZero + 256 * w.bOne
    layerFilter := w.bTwo
    transformId := w.bThree
    flags := w.bFour }

def policyFieldBoundsValid (roleId layerFilter transformId regime opCode : Int) : Bool :=
  decide (0 ≤ roleId ∧ roleId < 70 ∧
          0 ≤ layerFilter ∧ layerFilter < 7 ∧
          0 ≤ transformId ∧ transformId < 9 ∧
          0 ≤ regime ∧ regime ≤ 2 ∧
          0 ≤ opCode ∧ opCode < 32)

def legacyUnboundedPolicyCheck (roleId layerFilter transformId regime opCode : Int) : Bool :=
  decide (roleId < 70 ∧ layerFilter < 7 ∧ transformId < 9 ∧ regime ≤ 2 ∧ opCode < 32)

theorem redTeamShiftedUnpackCorruptsDefaultWbtHeader :
    ∃ f : WbtHeaderFields,
      f.roleId < 70 ∧ f.layerFilter < 7 ∧ f.transformId < 9 ∧ f.flags < 64 ∧
      buggyShiftedUnpackWbtHeader (packWbtWireHeader f) ≠ f := by
  refine ⟨{ roleId := 12, layerFilter := 2, transformId := 1, flags := 3 }, ?_, ?_, ?_, ?_, ?_⟩ <;>
    decide

theorem redTeamNegativePolicyFieldBypassesLegacyValidator :
    ∃ (r l t g o : Int),
      legacyUnboundedPolicyCheck r l t g o = true ∧
      policyFieldBoundsValid r l t g o = false := by
  refine ⟨-1, 0, 0, -2, -5, ?_, ?_⟩ <;> decide

theorem blueTeamCanonicalWbtWireRoundtripExact
    (f : WbtHeaderFields)
    (hr : f.roleId < 65536)
    (hl : f.layerFilter < 256)
    (ht : f.transformId < 256)
    (hf : f.flags < 256) :
    canonicalUnpackWbtHeader (packWbtWireHeader f) = f := by
  unfold canonicalUnpackWbtHeader packWbtWireHeader
  cases f with
  | mk roleId layerFilter transformId flags =>
    dsimp at hr hl ht hf ⊢
    congr 1
    · omega
    · exact Nat.mod_eq_of_lt hl
    · exact Nat.mod_eq_of_lt ht
    · exact Nat.mod_eq_of_lt hf

theorem blueTeamCanonicalUnpackPreservesDigestEquality
    (f : WbtHeaderFields)
    (hr : f.roleId < 70) (hl : f.layerFilter < 7)
    (ht : f.transformId < 9) (hf : f.flags < 64)
    (digestFn : WbtHeaderFields → Nat) :
    digestFn (canonicalUnpackWbtHeader (packWbtWireHeader f)) = digestFn f := by
  have h := blueTeamCanonicalWbtWireRoundtripExact f (by omega) (by omega) (by omega) (by omega)
  rw [h]

theorem blueTeamPolicyBoundsRejectsNegativeRole
    (r l t g o : Int) (hneg : r < 0) :
    policyFieldBoundsValid r l t g o = false := by
  unfold policyFieldBoundsValid
  simp [Int.not_le.mpr hneg]

theorem blueTeamPolicyBoundsRejectsNegativeRegime
    (r l t g o : Int) (hneg : g < 0) :
    policyFieldBoundsValid r l t g o = false := by
  unfold policyFieldBoundsValid
  have h : ¬ (0 ≤ g) := Int.not_le.mpr hneg
  simp [h]

theorem blueTeamPolicyBoundsAcceptsCanonicalRange
    (r l t g o : Int)
    (hr : 0 ≤ r ∧ r < 70) (hl : 0 ≤ l ∧ l < 7)
    (ht : 0 ≤ t ∧ t < 9) (hg : 0 ≤ g ∧ g ≤ 2) (ho : 0 ≤ o ∧ o < 32) :
    policyFieldBoundsValid r l t g o = true := by
  unfold policyFieldBoundsValid
  simp [hr.1, hr.2, hl.1, hl.2, ht.1, ht.2, hg.1, hg.2, ho.1, ho.2]

-- ============================================================================
-- Section C: Metal Evaluator Rollback-Epoch Fencing, Path Confinement & Bounds
-- ============================================================================

structure MetalPsoRegistry where
  promotedCount : Nat
  generation    : Nat
  rollbackEpoch : Nat
deriving DecidableEq, Repr

def psoRegistryConsistent (r : MetalPsoRegistry) : Prop :=
  (r.generation = 0 → r.promotedCount = 0) ∧
  r.promotedCount ≤ r.generation

def unsafeSplitBrainPromoteAfterRollback
    (r : MetalPsoRegistry) : MetalPsoRegistry :=
  { r with promotedCount := r.promotedCount + 1 }

def fencedMetalRollback (r : MetalPsoRegistry) : MetalPsoRegistry :=
  { promotedCount := 0
    generation := 0
    rollbackEpoch := r.rollbackEpoch + 1 }

def fencedMetalPromote (r : MetalPsoRegistry) (capturedEpoch : Nat) :
    Bool × MetalPsoRegistry :=
  if capturedEpoch ≠ r.rollbackEpoch then
    (false, r)
  else
    (true,
     { r with
       promotedCount := r.promotedCount + 1
       generation := r.generation + 1 })

def shaderFamilyCharSafe (c : Nat) : Bool :=
  (65 ≤ c ∧ c ≤ 90) ∨ (97 ≤ c ∧ c ≤ 122) ∨ (48 ≤ c ∧ c ≤ 57) ∨ c = 95 ∨ c = 45

def shaderFamilyNameSafe (cs : List Nat) : Bool :=
  match cs with
  | [] => false
  | _ => cs.all shaderFamilyCharSafe

def capDispatchBoundsValid (nb nsc gx gy gz bx byDim bz : Int) : Bool :=
  decide (0 ≤ nb ∧ nb ≤ 12 ∧ 0 ≤ nsc ∧ nsc ≤ 10 ∧
          gx > 0 ∧ gy > 0 ∧ gz > 0 ∧ bx > 0 ∧ byDim > 0 ∧ bz > 0)

theorem redTeamUnfencedRollbackPromoteBreaksGenerationParity :
    ∃ r : MetalPsoRegistry,
      psoRegistryConsistent r ∧
      ¬ psoRegistryConsistent (unsafeSplitBrainPromoteAfterRollback r) := by
  let r : MetalPsoRegistry := { promotedCount := 0, generation := 0, rollbackEpoch := 1 }
  refine ⟨r, ?_, ?_⟩
  · unfold psoRegistryConsistent; decide
  · unfold unsafeSplitBrainPromoteAfterRollback psoRegistryConsistent; decide

theorem blueTeamFencedRollbackRestoresCleanParity (r : MetalPsoRegistry) :
    psoRegistryConsistent (fencedMetalRollback r) ∧
    (fencedMetalRollback r).rollbackEpoch > r.rollbackEpoch := by
  unfold fencedMetalRollback psoRegistryConsistent
  dsimp
  exact ⟨⟨fun _ => rfl, Nat.le_refl 0⟩, Nat.lt_succ_self r.rollbackEpoch⟩

theorem blueTeamFencedPromoteRejectsStaleRollbackEpoch
    (r : MetalPsoRegistry) (capturedEpoch : Nat)
    (hstale : capturedEpoch ≠ r.rollbackEpoch) :
    fencedMetalPromote r capturedEpoch = (false, r) := by
  unfold fencedMetalPromote
  simp [hstale]

theorem blueTeamFencedPromotePreservesParity
    (r : MetalPsoRegistry) (capturedEpoch : Nat)
    (hcons : psoRegistryConsistent r) :
    psoRegistryConsistent (fencedMetalPromote r capturedEpoch).2 := by
  unfold fencedMetalPromote
  by_cases h : capturedEpoch ≠ r.rollbackEpoch
  · simp [h, hcons]
  · simp only [h, ite_false]
    rcases hcons with ⟨hzero, hle⟩
    unfold psoRegistryConsistent
    dsimp
    refine ⟨fun hgen => by omega, ?_⟩
    omega

theorem blueTeamRollbackInvalidatesPriorEvalEpoch (r : MetalPsoRegistry) :
    let epBefore := r.rollbackEpoch
    let rAfter := fencedMetalRollback r
    (fencedMetalPromote rAfter epBefore).1 = false ∧
    (fencedMetalPromote rAfter epBefore).2 = rAfter := by
  unfold fencedMetalRollback fencedMetalPromote
  simp

theorem blueTeamShaderFamilyRejectsSlashAndDotDot :
    shaderFamilyNameSafe [46, 46, 47, 101, 116, 99] = false ∧
    shaderFamilyNameSafe [103, 101, 109, 109, 47, 120] = false ∧
    shaderFamilyNameSafe [] = false := by
  decide

theorem blueTeamShaderFamilyAcceptsCanonicalFamily :
    shaderFamilyNameSafe [102, 108, 97, 115, 104, 95, 103, 113, 97] = true := by
  decide

theorem blueTeamCapDispatchRejectsBufferAndScalarOverflow :
    capDispatchBoundsValid 13 0 1 1 1 32 1 1 = false ∧
    capDispatchBoundsValid 4 11 1 1 1 32 1 1 = false ∧
    capDispatchBoundsValid 4 2 0 1 1 32 1 1 = false := by
  decide

-- ============================================================================
-- Section D: BPE Tokenizer Exact-Once Atomic Swap Destroy & Cell Isolation
-- ============================================================================

structure TokCacheEntry where
  cellId   : Nat
  refcount : Nat
  present  : Bool
deriving DecidableEq, Repr

structure TokHandleState where
  handleCellId : Nat
  liveTable    : Bool
deriving DecidableEq, Repr

def unsafeNonAtomicDoubleDestroy (entry : TokCacheEntry) : Int :=
  Int.ofNat entry.refcount - 2

def atomicSwapDestroy (entry : TokCacheEntry) (h : TokHandleState) :
    Bool × TokCacheEntry × TokHandleState :=
  if !h.liveTable then
    (false, entry, h)
  else
    let h' : TokHandleState := { h with liveTable := false }
    if entry.present ∧ entry.cellId = h.handleCellId ∧ entry.refcount > 0 then
      let rc' := entry.refcount - 1
      let entry' : TokCacheEntry :=
        { entry with refcount := rc', present := decide (rc' > 0) }
      (true, entry', h')
    else
      (true, entry, h')

theorem redTeamNonAtomicDoubleDestroyUnderflowsCacheRefcount :
    ∃ e : TokCacheEntry,
      e.present = true ∧ e.refcount = 1 ∧ unsafeNonAtomicDoubleDestroy e < 0 := by
  refine ⟨{ cellId := 1, refcount := 1, present := true }, rfl, rfl, ?_⟩
  decide

theorem blueTeamAtomicSwapDestroySecondCallIsNoOp
    (entry : TokCacheEntry) (h : TokHandleState) :
    let rFirst := atomicSwapDestroy entry h
    let rSecond := atomicSwapDestroy rFirst.2.1 rFirst.2.2
    rSecond.1 = false ∧ rSecond.2.1 = rFirst.2.1 := by
  unfold atomicSwapDestroy
  by_cases hl : h.liveTable = true
  · simp only [hl, Bool.not_true]
    by_cases hm : entry.present = true ∧ entry.cellId = h.handleCellId ∧ entry.refcount > 0
    · simp [hm]
    · simp [hm]
  · have hlf : h.liveTable = false := Bool.eq_false_iff.mpr hl
    simp [hlf]

theorem blueTeamAtomicSwapDestroyPreservesSiblingHandles
    (entry : TokCacheEntry) (h : TokHandleState)
    (hp : entry.present = true)
    (hcid : entry.cellId = h.handleCellId)
    (hrc : entry.refcount ≥ 2)
    (hl : h.liveTable = true) :
    let res := atomicSwapDestroy entry h
    res.2.1.present = true ∧ res.2.1.refcount = entry.refcount - 1 := by
  unfold atomicSwapDestroy
  have hgt : entry.refcount > 0 := by omega
  simp only [hl, Bool.not_true, hp, hcid, hgt, and_self, ite_true]
  dsimp
  refine ⟨?_, rfl⟩
  have hpos : entry.refcount - 1 > 0 := by omega
  simp [hpos]

theorem blueTeamAtomicSwapDestroyIgnoresReloadedForeignCell
    (entry : TokCacheEntry) (h : TokHandleState)
    (hdiff : entry.cellId ≠ h.handleCellId) :
    (atomicSwapDestroy entry h).2.1 = entry := by
  unfold atomicSwapDestroy
  by_cases hl : h.liveTable = true
  · simp [hl, hdiff]
  · have hlf : h.liveTable = false := Bool.eq_false_iff.mpr hl
    simp [hlf]

-- ============================================================================
-- Section E: Regime Discipline & Master Composed Convergence Safety Theorem
-- ============================================================================

inductive ServingRegimeKind where
  | coldNovelty
  | recurrentBarrier
deriving DecidableEq, Repr

def coordinatorRequireZeroUlp (reg : ServingRegimeKind) (explicitReq : Bool) : Bool :=
  match reg with
  | ServingRegimeKind.coldNovelty      => true
  | ServingRegimeKind.recurrentBarrier => explicitReq

theorem blueTeamColdNoveltyAlwaysEnforcesZeroUlp (explicitReq : Bool) :
    coordinatorRequireZeroUlp ServingRegimeKind.coldNovelty explicitReq = true := by
  rfl

theorem redTeamZeroUlpDowngradeImpossibleInColdNovelty :
    ¬ ∃ req : Bool, coordinatorRequireZeroUlp ServingRegimeKind.coldNovelty req = false := by
  intro ⟨req, h⟩
  cases h

theorem inferenceExecutionPolicyMasterSafety
    (eng : EngineLifecycleState)
    (tk : AsyncTicketState)
    (wbt : WbtHeaderFields)
    (pso : MetalPsoRegistry)
    (tokEntry : TokCacheEntry)
    (tokHandle : TokHandleState)
    (hcons : engineConserved eng)
    (hfor : tk.ownerEngineId ≠ eng.engineId)
    (hr : wbt.roleId < 70) (hl : wbt.layerFilter < 7)
    (ht : wbt.transformId < 9) (hf : wbt.flags < 64)
    (hcellDiff : tokEntry.cellId ≠ tokHandle.handleCellId) :
    (safeOwnerCheckedAwait eng tk).1 = false ∧
    engineConserved (safeOwnerCheckedAwait eng tk).2.1 ∧
    canonicalUnpackWbtHeader (packWbtWireHeader wbt) = wbt ∧
    psoRegistryConsistent (fencedMetalRollback pso) ∧
    (fencedMetalPromote (fencedMetalRollback pso) pso.rollbackEpoch).1 = false ∧
    (atomicSwapDestroy tokEntry tokHandle).2.1 = tokEntry ∧
    coordinatorRequireZeroUlp ServingRegimeKind.coldNovelty false = true := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, rfl⟩
  · rw [blueTeamSafeAwaitRejectsForeignTicketWithoutMutation eng tk hfor]
  · exact blueTeamSafeAwaitPreservesConservation eng tk hcons
  · exact blueTeamCanonicalWbtWireRoundtripExact wbt (by omega) (by omega) (by omega) (by omega)
  · exact (blueTeamFencedRollbackRestoresCleanParity pso).1
  · exact (blueTeamRollbackInvalidatesPriorEvalEpoch pso).1
  · exact blueTeamAtomicSwapDestroyIgnoresReloadedForeignCell tokEntry tokHandle hcellDiff

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeInferenceExecutionPolicySafetyEntry
  proves: [
    blueTeamAtomicSwapDestroySecondCallIsNoOp,
    blueTeamColdNoveltyAlwaysEnforcesZeroUlp,
    redTeamZeroUlpDowngradeImpossibleInColdNovelty,
    inferenceExecutionPolicyMasterSafety
  ]

end InferenceExecutionPolicySafety
