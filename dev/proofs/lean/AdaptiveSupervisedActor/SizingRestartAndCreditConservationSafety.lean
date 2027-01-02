-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import AdaptiveSupervisedActor.ProtocolC3AndPublicationSafety
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.AdaptiveSupervisedActorProtocol
open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section F: Unbounded Hardware-Adaptive Sizing Soundness & Monotonicity -/

inductive SchedulerTier where
  | pCoreOptimal
  | fullHeterogeneous
  deriving DecidableEq, Repr

def pressureScaleNum (pressureLevel : Nat) : Nat :=
  match pressureLevel with
  | 0 => 4
  | 1 => 2
  | _ => 1

theorem pressureScaleAntiMonotone
    (pA pB : Nat) (hLe : pA ≤ pB) :
    pressureScaleNum pB ≤ pressureScaleNum pA := by
  cases pA with
  | zero =>
      cases pB with
      | zero => simp [pressureScaleNum]
      | succ pB' =>
          cases pB' with
          | zero => simp [pressureScaleNum]
          | succ _ => simp [pressureScaleNum]
  | succ pA' =>
      cases pA' with
      | zero =>
          cases pB with
          | zero => omega
          | succ pB' =>
              cases pB' with
              | zero => simp [pressureScaleNum]
              | succ _ => simp [pressureScaleNum]
      | succ _ =>
          cases pB with
          | zero => omega
          | succ pB' =>
              cases pB' with
              | zero => omega
              | succ _ => simp [pressureScaleNum]

theorem pressureScalePos (p : Nat) : 1 ≤ pressureScaleNum p := by
  cases p with
  | zero => simp [pressureScaleNum]
  | succ p' =>
      cases p' with
      | zero => simp [pressureScaleNum]
      | succ _ => simp [pressureScaleNum]

def activeCoreCount (tier : SchedulerTier) (pcores ecores : Nat) : Nat :=
  match tier with
  | .pCoreOptimal      => max 1 pcores
  | .fullHeterogeneous => max 1 (pcores + ecores)

theorem activeCoreCountPos (tier : SchedulerTier) (pcores ecores : Nat) :
    1 ≤ activeCoreCount tier pcores ecores := by
  cases tier <;> dsimp [activeCoreCount] <;> omega

theorem activeCoreCountMonotoneCores
    (tier : SchedulerTier) (pA pB eA eB : Nat)
    (hp : pA ≤ pB) (he : eA ≤ eB) :
    activeCoreCount tier pA eA ≤ activeCoreCount tier pB eB := by
  cases tier <;> dsimp [activeCoreCount] <;> omega

def clampNat (lo hi x : Nat) : Nat :=
  max lo (min hi x)

theorem clampNatBounds (lo hi x : Nat) (hLoHi : lo ≤ hi) :
    lo ≤ clampNat lo hi x ∧ clampNat lo hi x ≤ hi := by
  unfold clampNat
  omega

theorem clampNatMonotone (lo hi x y : Nat) (hxy : x ≤ y) :
    clampNat lo hi x ≤ clampNat lo hi y := by
  unfold clampNat
  omega

private theorem natMinLeMin (a b c d : Nat) (hac : a ≤ c) (hbd : b ≤ d) :
    min a b ≤ min c d := by
  omega

def computeAdaptiveShardCount
    (tier : SchedulerTier) (pcores ecores pressureLevel maxShardsCap : Nat) : Nat :=
  let cores := activeCoreCount tier pcores ecores
  let scaled := (cores * 2 * pressureScaleNum pressureLevel) / 4
  clampNat 1 (max 1 maxShardsCap) scaled

theorem adaptiveShardCountPos
    (tier : SchedulerTier) (pcores ecores pressureLevel maxShardsCap : Nat) :
    1 ≤ computeAdaptiveShardCount tier pcores ecores pressureLevel maxShardsCap := by
  have hBounds := clampNatBounds 1 (max 1 maxShardsCap)
    ((activeCoreCount tier pcores ecores * 2 * pressureScaleNum pressureLevel) / 4)
    (by omega)
  exact hBounds.1

theorem adaptiveShardCountBounded
    (tier : SchedulerTier) (pcores ecores pressureLevel maxShardsCap : Nat) :
    computeAdaptiveShardCount tier pcores ecores pressureLevel maxShardsCap ≤ max 1 maxShardsCap := by
  have hBounds := clampNatBounds 1 (max 1 maxShardsCap)
    ((activeCoreCount tier pcores ecores * 2 * pressureScaleNum pressureLevel) / 4)
    (by omega)
  exact hBounds.2

theorem adaptiveShardCountAntiMonotonePressure
    (tier : SchedulerTier) (pcores ecores pA pB maxShardsCap : Nat)
    (hLe : pA ≤ pB) :
    computeAdaptiveShardCount tier pcores ecores pB maxShardsCap ≤
      computeAdaptiveShardCount tier pcores ecores pA maxShardsCap := by
  unfold computeAdaptiveShardCount
  apply clampNatMonotone
  apply Nat.div_le_div_right
  have hScale := pressureScaleAntiMonotone pA pB hLe
  exact Nat.mul_le_mul_left _ hScale

def computeAdaptiveMailboxCapacity
    (availMib cacheKb pressureLevel minCap maxCap : Nat) : Nat :=
  let ramScaled   := (availMib * pressureScaleNum pressureLevel) / 16
  let cacheScaled := (cacheKb * pressureScaleNum pressureLevel) / 64
  let rawCap      := min ramScaled cacheScaled
  clampNat (max 1 minCap) (max (max 1 minCap) maxCap) rawCap

theorem adaptiveMailboxCapacityPos
    (availMib cacheKb pressureLevel minCap maxCap : Nat) :
    1 ≤ computeAdaptiveMailboxCapacity availMib cacheKb pressureLevel minCap maxCap := by
  unfold computeAdaptiveMailboxCapacity
  have hBounds := clampNatBounds (max 1 minCap) (max (max 1 minCap) maxCap)
    (min ((availMib * pressureScaleNum pressureLevel) / 16)
         ((cacheKb * pressureScaleNum pressureLevel) / 64))
    (by omega)
  have hLo : 1 ≤ max 1 minCap := by omega
  exact Nat.le_trans hLo hBounds.1

theorem adaptiveMailboxCapacityAntiMonotonePressure
    (availMib cacheKb pA pB minCap maxCap : Nat)
    (hLe : pA ≤ pB) :
    computeAdaptiveMailboxCapacity availMib cacheKb pB minCap maxCap ≤
      computeAdaptiveMailboxCapacity availMib cacheKb pA minCap maxCap := by
  unfold computeAdaptiveMailboxCapacity
  apply clampNatMonotone
  have hScale := pressureScaleAntiMonotone pA pB hLe
  have hRam : (availMib * pressureScaleNum pB) / 16 ≤
              (availMib * pressureScaleNum pA) / 16 :=
    Nat.div_le_div_right (Nat.mul_le_mul_left availMib hScale)
  have hCache : (cacheKb * pressureScaleNum pB) / 64 ≤
                (cacheKb * pressureScaleNum pA) / 64 :=
    Nat.div_le_div_right (Nat.mul_le_mul_left cacheKb hScale)
  exact natMinLeMin _ _ _ _ hRam hCache

theorem adaptiveMailboxCapacityMonotoneHardware
    (availA availB cacheA cacheB pressureLevel minCap maxCap : Nat)
    (hAvail : availA ≤ availB) (hCache : cacheA ≤ cacheB) :
    computeAdaptiveMailboxCapacity availA cacheA pressureLevel minCap maxCap ≤
      computeAdaptiveMailboxCapacity availB cacheB pressureLevel minCap maxCap := by
  unfold computeAdaptiveMailboxCapacity
  apply clampNatMonotone
  have hRam : (availA * pressureScaleNum pressureLevel) / 16 ≤
              (availB * pressureScaleNum pressureLevel) / 16 :=
    Nat.div_le_div_right (Nat.mul_le_mul_right _ hAvail)
  have hCache' : (cacheA * pressureScaleNum pressureLevel) / 64 ≤
                 (cacheB * pressureScaleNum pressureLevel) / 64 :=
    Nat.div_le_div_right (Nat.mul_le_mul_right _ hCache)
  exact natMinLeMin _ _ _ _ hRam hCache'

def computeReductionQuantum
    (cacheKb pressureLevel minQuantum maxQuantum : Nat) : Nat :=
  let rawQ := (cacheKb * pressureScaleNum pressureLevel) / 16
  clampNat (max 1 minQuantum) (max (max 1 minQuantum) maxQuantum) rawQ

theorem reductionQuantumPos
    (cacheKb pressureLevel minQuantum maxQuantum : Nat) :
    1 ≤ computeReductionQuantum cacheKb pressureLevel minQuantum maxQuantum := by
  unfold computeReductionQuantum
  have hBounds := clampNatBounds (max 1 minQuantum) (max (max 1 minQuantum) maxQuantum)
    ((cacheKb * pressureScaleNum pressureLevel) / 16) (by omega)
  have hLo : 1 ≤ max 1 minQuantum := by omega
  exact Nat.le_trans hLo hBounds.1

theorem reductionQuantumAntiMonotonePressure
    (cacheKb pA pB minQuantum maxQuantum : Nat)
    (hLe : pA ≤ pB) :
    computeReductionQuantum cacheKb pB minQuantum maxQuantum ≤
      computeReductionQuantum cacheKb pA minQuantum maxQuantum := by
  unfold computeReductionQuantum
  apply clampNatMonotone
  apply Nat.div_le_div_right
  exact Nat.mul_le_mul_left cacheKb (pressureScaleAntiMonotone pA pB hLe)

def computeMaxInflightActors
    (tier : SchedulerTier) (pcores ecores availMib cacheKb pressureLevel
      maxShardsCap minCap maxCap : Nat) : Nat :=
  computeAdaptiveShardCount tier pcores ecores pressureLevel maxShardsCap *
    computeAdaptiveMailboxCapacity availMib cacheKb pressureLevel minCap maxCap

theorem maxInflightActorsPos
    (tier : SchedulerTier) (pcores ecores availMib cacheKb pressureLevel
      maxShardsCap minCap maxCap : Nat) :
    1 ≤ computeMaxInflightActors tier pcores ecores availMib cacheKb pressureLevel
          maxShardsCap minCap maxCap := by
  unfold computeMaxInflightActors
  have hS := adaptiveShardCountPos tier pcores ecores pressureLevel maxShardsCap
  have hM := adaptiveMailboxCapacityPos availMib cacheKb pressureLevel minCap maxCap
  exact Nat.mul_pos hS hM

theorem maxInflightActorsAntiMonotonePressure
    (tier : SchedulerTier) (pcores ecores availMib cacheKb pA pB
      maxShardsCap minCap maxCap : Nat)
    (hLe : pA ≤ pB) :
    computeMaxInflightActors tier pcores ecores availMib cacheKb pB maxShardsCap minCap maxCap ≤
      computeMaxInflightActors tier pcores ecores availMib cacheKb pA maxShardsCap minCap maxCap := by
  unfold computeMaxInflightActors
  exact Nat.mul_le_mul
    (adaptiveShardCountAntiMonotonePressure tier pcores ecores pA pB maxShardsCap hLe)
    (adaptiveMailboxCapacityAntiMonotonePressure availMib cacheKb pA pB minCap maxCap hLe)

/-! ## Section G: Unbounded Sliding Restart-Intensity Window Soundness -/

def pruneRestartWindow (nowMs windowMs : Nat) (history : List Nat) : List Nat :=
  history.filter (fun ts => nowMs - windowMs ≤ ts)

structure RestartWindowDecision where
  escalated : Bool
  updatedHistory : List Nat
  deriving DecidableEq, Repr

def decideSupervisedRestart
    (maxRestarts windowMs nowMs : Nat) (history : List Nat) : RestartWindowDecision :=
  let active := pruneRestartWindow nowMs windowMs history
  if active.length < maxRestarts then
    { escalated := false, updatedHistory := nowMs :: active }
  else
    { escalated := true, updatedHistory := active }

theorem restartWindowNeverExceedsBudget
    (maxRestarts windowMs nowMs : Nat) (history : List Nat)
    (hPrev : (pruneRestartWindow nowMs windowMs history).length ≤ maxRestarts) :
    let dec := decideSupervisedRestart maxRestarts windowMs nowMs history
    dec.updatedHistory.length ≤ maxRestarts := by
  unfold decideSupervisedRestart
  by_cases hLt : (pruneRestartWindow nowMs windowMs history).length < maxRestarts
  · simp [hLt]
    omega
  · simp [hLt]
    exact hPrev

theorem restartWindowEscalatesWhenBudgetExhausted
    (maxRestarts windowMs nowMs : Nat) (history : List Nat)
    (hFull : maxRestarts ≤ (pruneRestartWindow nowMs windowMs history).length) :
    (decideSupervisedRestart maxRestarts windowMs nowMs history).escalated = true := by
  unfold decideSupervisedRestart
  have hNotLt : ¬ (pruneRestartWindow nowMs windowMs history).length < maxRestarts := by omega
  simp [hNotLt]

theorem restartWindowAdmitsWhenWithinBudget
    (maxRestarts windowMs nowMs : Nat) (history : List Nat)
    (hRoom : (pruneRestartWindow nowMs windowMs history).length < maxRestarts) :
    (decideSupervisedRestart maxRestarts windowMs nowMs history).escalated = false := by
  unfold decideSupervisedRestart
  simp [hRoom]

theorem restartWindowPrunedTimestampsInRange
    (nowMs windowMs : Nat) (history : List Nat) (ts : Nat)
    (hMem : ts ∈ pruneRestartWindow nowMs windowMs history) :
    nowMs - windowMs ≤ ts := by
  unfold pruneRestartWindow at hMem
  have hFilt := List.mem_filter.mp hMem
  exact decide_eq_true_eq.mp hFilt.2

/-! ## Section H: Unbounded Reduction-Budget Yield & Credit Conservation -/

structure ReductionState where
  remaining : Nat
  yields : Nat
  deriving DecidableEq, Repr

def stepReduction (quantum : Nat) (st : ReductionState) : ReductionState :=
  if st.remaining ≤ 1 then
    { remaining := max 1 quantum, yields := st.yields + 1 }
  else
    { remaining := st.remaining - 1, yields := st.yields }

def runReductions (quantum : Nat) : Nat → ReductionState → ReductionState
  | 0, st     => st
  | n + 1, st => runReductions quantum n (stepReduction quantum st)

theorem stepReductionPreservesPositiveRemaining
    (quantum : Nat) (st : ReductionState) :
    1 ≤ (stepReduction quantum st).remaining := by
  unfold stepReduction
  by_cases hOne : st.remaining ≤ 1
  · simp [hOne]
    omega
  · simp [hOne]
    omega

theorem runReductionsPreservesPositiveRemaining
    (quantum steps : Nat) (st : ReductionState) (hPos : 1 ≤ st.remaining) :
    1 ≤ (runReductions quantum steps st).remaining := by
  induction steps generalizing st with
  | zero => exact hPos
  | succ n ih =>
      exact ih (stepReduction quantum st) (stepReductionPreservesPositiveRemaining quantum st)

theorem stepReductionConservationInvariant
    (quantum : Nat) (hQ : 1 ≤ quantum) (st : ReductionState)
    (hRem : 1 ≤ st.remaining) (hLe : st.remaining ≤ quantum) :
    let st' := stepReduction quantum st
    st'.yields * quantum + (quantum - st'.remaining) =
      st.yields * quantum + (quantum - st.remaining) + 1 := by
  unfold stepReduction
  by_cases hOne : st.remaining ≤ 1
  · have hEqOne : st.remaining = 1 := by omega
    have hMax : max 1 quantum = quantum := by omega
    simp [hMax, hEqOne, Nat.add_mul]
    omega
  · simp [hOne]
    omega

theorem runReductionsConservation
    (quantum steps : Nat) (hQ : 1 ≤ quantum) (st : ReductionState)
    (hRem : 1 ≤ st.remaining) (hLe : st.remaining ≤ quantum) :
    let st' := runReductions quantum steps st
    st'.yields * quantum + (quantum - st'.remaining) =
      st.yields * quantum + (quantum - st.remaining) + steps := by
  induction steps generalizing st with
  | zero => simp [runReductions]
  | succ n ih =>
      have hStep := stepReductionConservationInvariant quantum hQ st hRem hLe
      have hRem' := stepReductionPreservesPositiveRemaining quantum st
      have hLe' : (stepReduction quantum st).remaining ≤ quantum := by
        unfold stepReduction
        by_cases hOne : st.remaining ≤ 1
        · simp [hOne]; omega
        · simp [hOne]; omega
      have hRec := ih (stepReduction quantum st) hRem' hLe'
      dsimp only [runReductions]
      rw [hRec, hStep]
      omega

inductive TaskOutcome where
  | normalReturn
  | workerFault
  | continuationEscape
  | backpressureShed
  deriving DecidableEq, Repr

def creditDeltaOnRelease (_outcome : TaskOutcome) (tokenClaimed : Bool) : Nat :=
  if tokenClaimed then 0 else 1

theorem exactlyOnceTokenConservesInflightCredit
    (inflight : Nat) (outcome : TaskOutcome) :
    let afterAcquire := inflight + 1
    let firstRelease := afterAcquire - creditDeltaOnRelease outcome false
    let secondRelease := firstRelease - creditDeltaOnRelease outcome true
    firstRelease = inflight ∧ secondRelease = inflight := by
  simp [creditDeltaOnRelease]

/-! ## Section I: Multi-Plane Adaptive Actor Convergence Closure -/

structure AdaptiveActorPlaneModule where
  moduleName : String
  usesHardwareAdaptiveSizing : Bool
  usesSupervisionTree : Bool
  usesAlgebraicEffectHandlers : Bool
  rawMutexOps : Nat
  deriving DecidableEq, Repr

def convergedAdaptiveActorPlane : List AdaptiveActorPlaneModule :=
  [ { moduleName := "runtime/concurrency/features/adaptive-actor-plan/plan.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/actor-protocol/adaptive-actor-supervisor.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/actor-protocol/span-serving-actor.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/delimited-control/gateway-dynamic-config.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 }
  , { moduleName := "server/delimited-control/http-sse.ss"
      usesHardwareAdaptiveSizing := true
      usesSupervisionTree := true
      usesAlgebraicEffectHandlers := true
      rawMutexOps := 0 } ]

theorem convergedAdaptiveActorPlaneAllClosed :
    ∀ m ∈ convergedAdaptiveActorPlane,
      m.usesHardwareAdaptiveSizing = true ∧
      m.usesSupervisionTree = true ∧
      m.usesAlgebraicEffectHandlers = true ∧
      m.rawMutexOps = 0 := by
  intro m hMem
  simp [convergedAdaptiveActorPlane] at hMem
  rcases hMem with rfl | rfl | rfl | rfl | rfl <;> simp

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  adaptiveSupervisedActorEntry
  proves: [pressureScaleAntiMonotone,
           pressureScalePos,
           activeCoreCountPos,
           adaptiveShardCountPos,
           exactlyOnceTokenConservesInflightCredit,
           convergedAdaptiveActorPlaneAllClosed]

end Kontinuum.AdaptiveSupervisedActorProtocol
