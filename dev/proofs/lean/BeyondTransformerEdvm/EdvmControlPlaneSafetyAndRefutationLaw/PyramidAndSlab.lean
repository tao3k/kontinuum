import BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw.CertAndCanary

namespace BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw

open LeanPoo.Business
open LeanPoo.Proof
open LeanPoo.Functional.Transformation
open LeanPoo.Verification
open LeanPoo.Quint
open BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
open scoped LeanPoo.Business.Syntax

/-! ## Section 3: Resident Zero-Miss Governance Non-Interference (`dflash-block-drafter.ss`) -/

inductive StorageTopology where
  | inRamStrided
  | fullPyramidZeroMiss
  | partialOverRam
  deriving DecidableEq, Repr

def StorageTopology.isResidentZeroMiss : StorageTopology → Bool
  | .inRamStrided => true
  | .fullPyramidZeroMiss => true
  | .partialOverRam => false

structure PyramidGovState where
  topo : StorageTopology
  consecEblk : Nat
  pauseRem : Nat
  roiSkips : Nat
  coldByteRejected : Bool
  spuriousOverramPenalty : Bool
  deriving DecidableEq, Repr

inductive PyramidGovEffect where
  | observeEblkWave
  | evaluateTreeColdPenalty
  | switchBackingToZeroMiss (nextTopo : StorageTopology)
  deriving DecidableEq, Repr

/-- Buggy `dflash-block-drafter.ss` step: branches on `topo == .inRamStrided`
instead of `topo.isResidentZeroMiss`, falsely penalizing `fullPyramidZeroMiss`
(`128/128, sbm = 0`) with Over-RAM ROI skips, 8-wave cooldowns, and NVMe cold-byte rejection. -/
def buggyPyramidGovStep (s : PyramidGovState) (e : PyramidGovEffect) : Option PyramidGovState :=
  let ir := s.topo == .inRamStrided
  match e with
  | .observeEblkWave =>
      if ir then
        let nc := s.consecEblk + 1
        let np := if nc >= 2 then (if s.pauseRem == 0 then 2 else 3) else 0
        some { s with consecEblk := if np > 0 then 0 else nc, pauseRem := np }
      else
        let bad := s.topo.isResidentZeroMiss
        some { s with
          consecEblk := s.consecEblk + 1
          pauseRem := 8
          roiSkips := s.roiSkips + 1
          spuriousOverramPenalty := s.spuriousOverramPenalty || bad }
  | .evaluateTreeColdPenalty =>
      if ir then
        some s
      else
        let bad := s.topo.isResidentZeroMiss
        some { s with
          coldByteRejected := true
          spuriousOverramPenalty := s.spuriousOverramPenalty || bad }
  | .switchBackingToZeroMiss _ => none

def zeroMissAsymmetryThreat : ThreatGoal PyramidGovState :=
  threat_query "full-pyramid-zero-miss-penalized-as-overram" (s : PyramidGovState)
    severity: "high"
    ?- s.spuriousOverramPenalty

def buggyPyramidGovSpec : BusinessSpec PyramidGovState PyramidGovEffect where
  name := "buggy-dflash-inram-only-branch"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyPyramidGovStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [zeroMissAsymmetryThreat]

def fullPyramidInitState : PyramidGovState :=
  { topo := .fullPyramidZeroMiss, consecEblk := 0, pauseRem := 0,
    roiSkips := 0, coldByteRejected := false, spuriousOverramPenalty := false }

def pyramidGovStateSpace : List PyramidGovState :=
  [ fullPyramidInitState
  , { fullPyramidInitState with consecEblk := 1, pauseRem := 8, roiSkips := 1, spuriousOverramPenalty := true }
  , { fullPyramidInitState with coldByteRejected := true, spuriousOverramPenalty := true } ]

def buggyPyramidGovSys : BackwardSystem PyramidGovState PyramidGovEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == fullPyramidInitState)
    pyramidGovStateSpace
    (auditForwardEdges [.observeEblkWave, .evaluateTreeColdPenalty] buggyPyramidGovStep)

/-- **Constructive Refutation (`[RED-NEG]`)**: Branching on in-RAM topology alone
in `dflash-block-drafter.ss` is provably UNSAFE — `refuteBusinessThreats` proves
a `128/128` zero-miss LUMI Full Pyramid session immediately suffers spurious
Over-RAM ROI skips and NVMe cold-byte tree rejection. -/
theorem buggy_full_pyramid_overram_asymmetry_refuted :
    ∃ tr, refuteBusinessThreats buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyPyramidGovSys.isInit buggyPyramidGovSys.stepRel s →
        buggyPyramidGovSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyPyramidGovSpec buggyPyramidGovSys pyramidGovStateSpace 3 32 tr h⟩

/-- Fixed `dflash-block-drafter.ss` step: gates all resident zero-miss governance
uniformly on `s.topo.isResidentZeroMiss`, making `InRamStrided` and
`FullPyramidZeroMiss` observationally identical while keeping `PartialOverRam`
strictly protected. -/
def safePyramidGovStep (s : PyramidGovState) (e : PyramidGovEffect) : Option PyramidGovState :=
  let zm := s.topo.isResidentZeroMiss
  match e with
  | .observeEblkWave =>
      if zm then
        let nc := s.consecEblk + 1
        let np := if nc >= 2 then (if s.pauseRem == 0 then 2 else 3) else 0
        some { s with consecEblk := if np > 0 then 0 else nc, pauseRem := np }
      else
        some { s with consecEblk := s.consecEblk + 1, pauseRem := 8, roiSkips := s.roiSkips + 1 }
  | .evaluateTreeColdPenalty =>
      if zm then some s
      else some { s with coldByteRejected := true }
  | .switchBackingToZeroMiss nextTopo =>
      if nextTopo.isResidentZeroMiss == s.topo.isResidentZeroMiss then
        some { s with topo := nextTopo }
      else none

/-- Public governance observable (independent of whether zero-miss backing is
`InRamStrided` or `FullPyramidZeroMiss`). -/
abbrev PyramidGovObs := Bool × Nat × Nat × Nat × Bool

def pyramidGovObs (s : PyramidGovState) : PyramidGovObs :=
  (s.topo.isResidentZeroMiss, s.consecEblk, s.pauseRem, s.roiSkips, s.coldByteRejected)

def pyramidGovIsPublic : PyramidGovEffect → Bool
  | .observeEblkWave => true
  | .evaluateTreeColdPenalty => true
  | .switchBackingToZeroMiss _ => false

def safePyramidGovSpec : BusinessSpec PyramidGovState PyramidGovEffect where
  name := "safe-dflash-resident-zero-miss-parity"
  protocol :=
    { inv := fun s => s.spuriousOverramPenalty = false
      authorized := fun s e =>
        match e with
        | .switchBackingToZeroMiss nextTopo => nextTopo.isResidentZeroMiss = s.topo.isResidentZeroMiss
        | _ => True
      transition := fun s e s' => safePyramidGovStep s e = some s'
      step_sound := by
        intro s e s' hInv hAuth hStep
        cases e with
        | observeEblkWave =>
            cases hZ : s.topo.isResidentZeroMiss <;>
              simp only [safePyramidGovStep, hZ, ↓reduceIte, Bool.false_eq_true, Option.some.injEq] at hStep <;>
              (subst hStep; exact hInv)
        | evaluateTreeColdPenalty =>
            cases hZ : s.topo.isResidentZeroMiss <;>
              simp only [safePyramidGovStep, hZ, ↓reduceIte, Bool.false_eq_true, Option.some.injEq] at hStep <;>
              (subst hStep; exact hInv)
        | switchBackingToZeroMiss nextTopo =>
            simp only [safePyramidGovStep, hAuth, beq_self_eq_true, ↓reduceIte, Option.some.injEq] at hStep
            subst hStep; exact hInv }
  threats := [zeroMissAsymmetryThreat]

theorem zero_miss_governance_step_noninterference :
    StepNonInterference safePyramidGovSpec pyramidGovObs pyramidGovIsPublic where
  private_preserves_obs := by
    intro s e s' _ hPriv hAuth hStep
    cases e with
    | observeEblkWave => cases hPriv
    | evaluateTreeColdPenalty => cases hPriv
    | switchBackingToZeroMiss nextTopo =>
        change nextTopo.isResidentZeroMiss = s.topo.isResidentZeroMiss at hAuth
        change safePyramidGovStep s (.switchBackingToZeroMiss nextTopo) = some s' at hStep
        simp [safePyramidGovStep, hAuth] at hStep
        subst hStep
        dsimp only [pyramidGovObs]
        rw [hAuth]
  public_step_respects_obs := by
    intro s1 s2 e s1' s2' _ _ hObs hPub _ hStep1 _ hStep2
    simp only [pyramidGovObs, Prod.mk.injEq] at hObs
    rcases hObs with ⟨hZm, hCb, hPr, hRs, hCr⟩
    change safePyramidGovStep s1 e = some s1' at hStep1
    change safePyramidGovStep s2 e = some s2' at hStep2
    cases e with
    | observeEblkWave =>
        cases hZ1 : s1.topo.isResidentZeroMiss with
        | true =>
            have hZ2 : s2.topo.isResidentZeroMiss = true := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hPr, hRs, hCr]
        | false =>
            have hZ2 : s2.topo.isResidentZeroMiss = false := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hRs, hCr]
    | evaluateTreeColdPenalty =>
        cases hZ1 : s1.topo.isResidentZeroMiss with
        | true =>
            have hZ2 : s2.topo.isResidentZeroMiss = true := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hPr, hRs, hCr]
        | false =>
            have hZ2 : s2.topo.isResidentZeroMiss = false := hZm.symm.trans hZ1
            simp [safePyramidGovStep, hZ1] at hStep1
            simp [safePyramidGovStep, hZ2] at hStep2
            subst hStep1; subst hStep2
            dsimp only [pyramidGovObs]; rw [hZ1, hZ2, hCb, hPr, hRs]
    | switchBackingToZeroMiss _ => cases hPub

/-- **Certified 2-Trace Relational Non-Interference (`LeanPoo.Business.Relational`)**:
Any two authorized wave streams starting from `InRamStrided` vs `FullPyramidZeroMiss`
(same `isResidentZeroMiss = true`) produce identical `eblk`, `pauseRem`, `roiSkips`,
and `coldByteRejected` governance outcomes for arbitrary trace lengths. -/
theorem zero_miss_governance_relational_noninterference :
    RelationalNonInterference safePyramidGovSpec pyramidGovObs pyramidGovIsPublic :=
  step_to_trace_nonInterference zero_miss_governance_step_noninterference

/-! ## Section 4: Quantized Surge-Slab Slot Bijection & Fail-Closed GPU Unbind (`lumi-nocache-slab-q2.ss`) -/

/-- Minimal 2-slot, 1-expert (`eid = 0`) Q2/Q3 surge table faithfully modeling
`lumi-nocache-slab-q2.ss`:
- `s0Occ`, `s1Occ`: whether slot 0 / slot 1 holds `eid = 0` (`seid[0]`, `seid[1]`)
- `e2s`: mapped slot for `eid = 0` (`0 = unbound`, `1 = slot 0`, `2 = slot 1`)
- `liveCount`: `lv[li]`
- `gpuBound`: whether `e2addr[0]` holds a non-dummy GPU address
- `danglingGpu`: whether `gpuBound = true` while `e2s = 0` (`unbound`). -/
structure Q2SlabState where
  s0Occ : Bool
  s1Occ : Bool
  e2s : Nat
  liveCount : Nat
  gpuBound : Bool
  danglingGpu : Bool
  deriving DecidableEq, Repr

def Q2SlabState.occupiedCount (s : Q2SlabState) : Nat :=
  (if s.s0Occ then 1 else 0) + (if s.s1Occ then 1 else 0)

def Q2SlabState.bijectionOk (s : Q2SlabState) : Bool :=
  (!(s.s0Occ && s.s1Occ)) &&
  (s.liveCount == s.occupiedCount) &&
  (match s.e2s with
   | 0 => !s.s0Occ && !s.s1Occ
   | 1 => s.s0Occ && !s.s1Occ
   | 2 => !s.s0Occ && s.s1Occ
   | _ => false)

inductive Q2SlabEffect where
  | requantOk (dstSlot : Nat)
  | selfRequantFail (dstSlot : Nat)
  | evictSlot (slot : Nat)
  deriving DecidableEq, Repr

/-- Buggy `lumi-nocache-slab-q2.ss` step:
1. Pass 1 only clears `old = seid[dstSlot]`, never clearing a prior distinct slot `e2s[eid] != dstSlot`.
2. When `old == eid` and GPU requant fails (`wrc != 0`), Pass 1 skipped `unbind-ind-fn`,
   leaving `gpuBound = true` while `e2s = 0` (`danglingGpu = true`). -/
def buggyQ2SlabStep (s : Q2SlabState) (e : Q2SlabEffect) : Option Q2SlabState :=
  match e with
  | .requantOk dstSlot =>
      if dstSlot == 0 then
        let lv1 := if s.s0Occ then s.liveCount - 1 else s.liveCount
        some { s with s0Occ := true, e2s := 1, liveCount := lv1 + 1, gpuBound := true }
      else if dstSlot == 1 then
        let lv1 := if s.s1Occ then s.liveCount - 1 else s.liveCount
        some { s with s1Occ := true, e2s := 2, liveCount := lv1 + 1, gpuBound := true }
      else none
  | .selfRequantFail dstSlot =>
      if dstSlot == 0 && s.s0Occ then
        some { s with
          s0Occ := false, e2s := 0, liveCount := s.liveCount - 1,
          gpuBound := true, danglingGpu := true }
      else none
  | .evictSlot slot =>
      if slot == 0 && s.s0Occ then
        some { s with s0Occ := false, e2s := 0, liveCount := s.liveCount - 1, gpuBound := false }
      else if slot == 1 && s.s1Occ then
        some { s with s1Occ := false, e2s := 0, liveCount := s.liveCount - 1, gpuBound := false }
      else none

def q2SlotBijectionThreat : ThreatGoal Q2SlabState :=
  threat_query "q2-slot-bijection-or-livecount-corrupted" (s : Q2SlabState)
    severity: "critical"
    ?- (!s.bijectionOk)

def q2DanglingGpuThreat : ThreatGoal Q2SlabState :=
  threat_query "q2-self-requant-fail-dangling-gpu-addr" (s : Q2SlabState)
    severity: "critical"
    ?- s.danglingGpu

def buggyQ2BijectionSpec : BusinessSpec Q2SlabState Q2SlabEffect where
  name := "buggy-lumi-q2-bijection"
  protocol :=
    { inv := fun _ => True
      authorized := fun _ _ => True
      transition := fun s e s' => buggyQ2SlabStep s e = some s'
      step_sound := fun _ _ _ _ _ _ => trivial }
  threats := [q2SlotBijectionThreat]

def buggyQ2DanglingSpec : BusinessSpec Q2SlabState Q2SlabEffect where
  name := "buggy-lumi-q2-dangling"
  protocol := buggyQ2BijectionSpec.protocol
  threats := [q2DanglingGpuThreat]

def q2SlabInitState : Q2SlabState :=
  { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0, gpuBound := false, danglingGpu := false }

def q2SlabStateSpace : List Q2SlabState :=
  [ q2SlabInitState
  , { s0Occ := true,  s1Occ := false, e2s := 1, liveCount := 1, gpuBound := true,  danglingGpu := false }
  , { s0Occ := false, s1Occ := true,  e2s := 2, liveCount := 1, gpuBound := true,  danglingGpu := false }
  , { s0Occ := true,  s1Occ := true,  e2s := 2, liveCount := 2, gpuBound := true,  danglingGpu := false }
  , { s0Occ := false, s1Occ := true,  e2s := 0, liveCount := 1, gpuBound := false, danglingGpu := false }
  , { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0, gpuBound := true,  danglingGpu := true  } ]

def buggyQ2Sys : BackwardSystem Q2SlabState Q2SlabEffect :=
  BackwardSystem.ofForwardStep
    (fun s => s == q2SlabInitState)
    q2SlabStateSpace
    (auditForwardEdges [.requantOk 0, .requantOk 1, .selfRequantFail 0, .evictSlot 0, .evictSlot 1] buggyQ2SlabStep)

/-- **Constructive Refutation (`[RED-NEG]`)**: Relocating `eid` into `slot 1`
while `eid` already occupies `slot 0` breaks slot bijection and inflates `lv[li]`
(`requantOk 0 -> requantOk 1`), and subsequent `evictSlot 0` wipes `e2s[eid] = 0`. -/
theorem buggy_q2_slot_bijection_leak_refuted :
    ∃ tr, refuteBusinessThreats buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyQ2Sys.isInit buggyQ2Sys.stepRel s →
        buggyQ2BijectionSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyQ2BijectionSpec buggyQ2Sys q2SlabStateSpace 4 64 tr h⟩

/-- **Constructive Refutation (`[RED-NEG]`)**: Failing GPU requantization on
`old == eid` after Pass 1 skipped `unbind-ind-fn` produces a 2-step `AttackTrace`
(`requantOk 0 -> selfRequantFail 0`) leaving a dangling GPU pointer (`danglingGpu = true`). -/
theorem buggy_q2_self_requant_fail_dangling_refuted :
    ∃ tr, refuteBusinessThreats buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64 = .refuted tr ∧
      ¬ (∀ s, Reachable buggyQ2Sys.isInit buggyQ2Sys.stepRel s →
        buggyQ2DanglingSpec.anyThreatActive s = false) := by
  have hFlag :
      (refuteBusinessThreats buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64).isRefuted = true := by
    decide
  cases h : refuteBusinessThreats buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64 with
  | exhausted _ => rw [h] at hFlag; cases hFlag
  | budgetExceeded _ => rw [h] at hFlag; cases hFlag
  | refuted tr =>
      exact ⟨tr, rfl,
        refuteBusinessThreats_disproves_safety buggyQ2DanglingSpec buggyQ2Sys q2SlabStateSpace 4 64 tr h⟩

/-- Root-cause fixed `lumi-nocache-slab-q2.ss` step:
1. Pass 1 always clears any prior distinct slot `prev = e2s[eid]` before publishing `dstSlot`.
2. On GPU requant failure (`wrc != 0`), always calls `unbind-ind-fn` when `e2s[eid] == -1`
   (including `old == eid`), eliminating dangling GPU pointers. -/
def safeQ2SlabStep (s : Q2SlabState) (e : Q2SlabEffect) : Option Q2SlabState :=
  match e with
  | .requantOk dstSlot =>
      if dstSlot == 0 then
        some { s0Occ := true, s1Occ := false, e2s := 1, liveCount := 1,
               gpuBound := true, danglingGpu := false }
      else if dstSlot == 1 then
        some { s0Occ := false, s1Occ := true, e2s := 2, liveCount := 1,
               gpuBound := true, danglingGpu := false }
      else none
  | .selfRequantFail dstSlot =>
      if dstSlot == 0 && s.s0Occ then
        some { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0,
               gpuBound := false, danglingGpu := false }
      else none
  | .evictSlot slot =>
      if slot == 0 && s.s0Occ then
        some { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0,
               gpuBound := false, danglingGpu := false }
      else if slot == 1 && s.s1Occ then
        some { s0Occ := false, s1Occ := false, e2s := 0, liveCount := 0,
               gpuBound := false, danglingGpu := false }
      else none

def forbidOutOfRangeQ2Slot : SealedGuard Q2SlabState Q2SlabEffect :=
  forbid_rule "forbid-out-of-range-q2-slot" (_s : Q2SlabState) (e : Q2SlabEffect)
    reason: "Q2/Q3 slab operations must target valid allocated slots and maintain bijection + fail-closed unbind"
    :- match e with | .requantOk d => d ≥ 2 | .selfRequantFail d => d ≥ 1 | .evictSlot sl => sl ≥ 2

def safeQ2SlabBaseSpec : BusinessSpec Q2SlabState Q2SlabEffect where
  name := "safe-lumi-q2-slab"
  protocol :=
    { inv := fun s =>
        s.bijectionOk = true ∧ s.liveCount = s.occupiedCount ∧ s.danglingGpu = false ∧
        (s.gpuBound = true ↔ s.e2s ≠ 0)
      authorized := fun s e =>
        match e with
        | .requantOk d => d = 0 ∨ d = 1
        | .selfRequantFail d => d = 0 ∧ s.s0Occ = true
        | .evictSlot sl => (sl = 0 ∧ s.s0Occ = true) ∨ (sl = 1 ∧ s.s1Occ = true)
      transition := fun s e s' => safeQ2SlabStep s e = some s'
      step_sound := by
        intro s e s' _ hAuth hStep
        cases e with
        | requantOk d =>
            cases hAuth with
            | inl h0 => subst h0; simp [safeQ2SlabStep] at hStep; subst hStep; decide
            | inr h1 => subst h1; simp [safeQ2SlabStep] at hStep; subst hStep; decide
        | selfRequantFail d =>
            rcases hAuth with ⟨h0, hOcc⟩
            subst h0
            simp [safeQ2SlabStep, hOcc] at hStep
            subst hStep; decide
        | evictSlot sl =>
            cases hAuth with
            | inl h0 =>
                rcases h0 with ⟨rfl, hOcc⟩
                simp [safeQ2SlabStep, hOcc] at hStep
                subst hStep; decide
            | inr h1 =>
                rcases h1 with ⟨rfl, hOcc⟩
                simp [safeQ2SlabStep, hOcc] at hStep
                subst hStep; decide }
  threats := [q2SlotBijectionThreat, q2DanglingGpuThreat]

def safeQ2SlabSpec : BusinessSpec Q2SlabState Q2SlabEffect :=
  business_refine safeQ2SlabBaseSpec where
    sealed_guard: forbidOutOfRangeQ2Slot
    threat: q2SlotBijectionThreat
    threat: q2DanglingGpuThreat

def safeQ2SlabMonitor : RuntimeMonitor safeQ2SlabSpec where
  decideAuth := fun s e =>
    match e with
    | .requantOk d => d == 0 || d == 1
    | .selfRequantFail d => d == 0 && s.s0Occ
    | .evictSlot sl => (sl == 0 && s.s0Occ) || (sl == 1 && s.s1Occ)
  applyStep := safeQ2SlabStep
  sound_auth := by
    intro s e hDec
    cases e with
    | requantOk d =>
        simp only [Bool.or_eq_true, beq_iff_eq] at hDec
        refine ⟨hDec, ?_⟩
        intro hGe; cases hDec with | inl h0 => omega | inr h1 => omega
    | selfRequantFail d =>
        simp only [Bool.and_eq_true, beq_iff_eq] at hDec
        refine ⟨hDec, ?_⟩
        intro hGe; omega
    | evictSlot sl =>
        simp only [Bool.or_eq_true, Bool.and_eq_true, beq_iff_eq] at hDec
        refine ⟨hDec, ?_⟩
        intro hGe; cases hDec with | inl h0 => omega | inr h1 => omega
  sound_step := fun _ _ _ _ hStep => hStep

/-- **Certified Fix (`RuntimeMonitor` + Slot Bijection & Live-Count Conservation)**:
Across ANY untrusted stream of Q2/Q3 loads, slot moves, self-requant GPU failures,
and evictions, slot bijection (`bijectionOk = true`), live-count conservation
(`liveCount = occupiedCount`), and zero dangling GPU pointers (`danglingGpu = false`)
hold unconditionally. -/
theorem safe_q2_slab_monitor_conserves_bijection_and_zero_dangling
    (stream : List Q2SlabEffect) :
    let sf := (safeQ2SlabMonitor.enforceTrace q2SlabInitState stream).finalState
    sf.bijectionOk = true ∧ sf.liveCount = sf.occupiedCount ∧ sf.danglingGpu = false := by
  have hInit : safeQ2SlabSpec.protocol.inv q2SlabInitState := by
    refine ⟨rfl, rfl, rfl, ?_⟩
    constructor
    · intro h; cases h
    · intro h; exact absurd rfl h
  have hFin := safeQ2SlabMonitor.enforceTrace_preserves_inv q2SlabInitState stream hInit
  exact ⟨hFin.1, hFin.2.1, hFin.2.2.1⟩


end BeyondTransformerEdvm.EdvmControlPlaneSafetyAndRefutationLaw
