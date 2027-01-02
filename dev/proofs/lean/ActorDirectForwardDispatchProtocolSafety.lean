/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorDirectForwardDispatch
  Feature:   ActorDirectForwardDispatchProtocol

  Unbounded Universal Safety Proofs for Hardware-Adaptive Persistent Native
  `spawn-actor` Request Dispatch Pools, Drain-Before-Stop Close Conservation,
  Zero-Thread `DirectReplyPeer` Single-Hop Proxy Reply Forwarding, and Native
  Adaptive Spin-Wait Companion Actors (`server/actor-protocol/actor-dispatch-pool.ss`,
  `server/actor-protocol/cluster-router.ss`, `server/actor-protocol/engine-actor.ss`,
  `server/actor-protocol/engine-fast-lanes.ss`, `server/actor-protocol/single-flight-forest.ss`,
  `server/actor-protocol/merkle-kv-prefix.ss`, `server/actor-protocol/branch-steal-mesh.ss`,
  `server/actor-protocol/spec-memo-tree.ss`, `server/actor-protocol/offheap-session.ss`,
  `server/actor-protocol/triple-overlap-scheduler.ss`), mechanized on
  `tao3k/lean-poo` (`v4.34.0`).

  Strict Verification Division (zero duplicated obligations with Quint):
    - Lean proves unbounded / universal invariants across ALL four protocol
      tiers, ALL arbitrary-length hot-slot mutation traces, ALL arbitrary host
      hardware topologies and pressure levels for adaptive worker sizing, ALL
      arbitrary request counts and worker counts for packed `(closed | inFlight)`
      admission and Drain-Before-Stop close conservation (including exception
      unwind settlement), and ALL arbitrary reply arrival sequences for
      zero-thread DirectReplyPeer single-hop proxy forwarding exact-once
      delivery and stale/duplicate rejection.
    - Quint independently explores bounded fine-grained multi-Actor concurrent
      micro-step interleavings across RPC callers, persistent dispatch workers,
      concurrent closer Drain-Before-Stop steps, exception unwinds, and
      adversarial duplicate/stale/disconnect DirectReplyPeer injections.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ActorDirectForwardDispatchProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def nativeDirectForwardHierarchy : List (String × List String) :=
  [ ("base-native-actor-direct-forward-dispatch",   [])
  , ("native-spawn-actor-burst-companions",         ["base-native-actor-direct-forward-dispatch"])
  , ("persistent-dispatch-drain-before-stop",       ["native-spawn-actor-burst-companions"])
  , ("direct-forward-zero-thread-proxy",            ["persistent-dispatch-drain-before-stop"]) ]

#guard (LeanPoo.Prototype.C3.linearize nativeDirectForwardHierarchy "direct-forward-zero-thread-proxy").toOption ==
  some [ "direct-forward-zero-thread-proxy"
       , "persistent-dispatch-drain-before-stop"
       , "native-spawn-actor-burst-companions"
       , "base-native-actor-direct-forward-dispatch" ]

def optDirectForwardMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeDirectForwardProtocol
    (proxyOpt poolDrainOpt companionOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optDirectForwardMethod proxyOpt)
    (Method.compose (optDirectForwardMethod poolDrainOpt)
      (Method.compose (optDirectForwardMethod companionOpt) baseSpec.toMethod))

theorem directForwardProxyWins
    (v : α)
    (poolDrainOpt companionOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeDirectForwardProtocol (some (.constant v)) poolDrainOpt companionOpt baseSpec self fallback = v :=
  rfl

theorem persistentPoolDrainWinsOverCompanions
    (v : α)
    (companionOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeDirectForwardProtocol none (some (.constant v)) companionOpt baseSpec self fallback = v :=
  rfl

theorem nativeBurstCompanionsWinOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeDirectForwardProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive DirectForwardSlot where
  | repoProductionCondvarBudget
  | rawMutexBudget
  | perRequestEngineSpawnBudget
  | perRequestRouterSpawnBudget
  | cacheLinePadSlots
  | dispatchAdmissionWordSlot
  | directForwardHandledSlot
  | companionBurstCountSlot
  deriving DecidableEq, Repr

def DirectForwardSlot.isCold : DirectForwardSlot → Bool
  | .repoProductionCondvarBudget => true
  | .rawMutexBudget              => true
  | .perRequestEngineSpawnBudget => true
  | .perRequestRouterSpawnBudget => true
  | .cacheLinePadSlots           => true
  | .dispatchAdmissionWordSlot   => false
  | .directForwardHandledSlot    => false
  | .companionBurstCountSlot     => false

abbrev DfdVal   := fun (_ : DirectForwardSlot) => Nat
abbrev DfdState := State DirectForwardSlot DfdVal
abbrev DfdPatch := Patch DirectForwardSlot DfdVal

private def zeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def cachePadDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≥ 16), display := toString }

private def unrestrictedNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def directForwardRecordDesc : RecordDescription DirectForwardSlot DfdVal :=
  { name := "KontinuumActorDirectForwardDispatch"
    keys :=
      [ .repoProductionCondvarBudget, .rawMutexBudget
      , .perRequestEngineSpawnBudget, .perRequestRouterSpawnBudget, .cacheLinePadSlots
      , .dispatchAdmissionWordSlot, .directForwardHandledSlot, .companionBurstCountSlot ]
    label := fun
      | .repoProductionCondvarBudget => "repo-production-condvar-budget"
      | .rawMutexBudget              => "raw-mutex-budget"
      | .perRequestEngineSpawnBudget => "per-request-engine-spawn-budget"
      | .perRequestRouterSpawnBudget => "per-request-router-spawn-budget"
      | .cacheLinePadSlots           => "cache-line-pad-slots"
      | .dispatchAdmissionWordSlot   => "dispatch-admission-word-slot"
      | .directForwardHandledSlot    => "direct-forward-handled-slot"
      | .companionBurstCountSlot     => "companion-burst-count-slot"
    field := fun
      | .repoProductionCondvarBudget => zeroBudgetDesc      "repo-condvar-budget-zero"
      | .rawMutexBudget              => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .perRequestEngineSpawnBudget => zeroBudgetDesc      "per-request-engine-spawn-zero"
      | .perRequestRouterSpawnBudget => zeroBudgetDesc      "per-request-router-spawn-zero"
      | .cacheLinePadSlots           => cachePadDesc        "cache-line-pad-slots-min"
      | .dispatchAdmissionWordSlot   => unrestrictedNatDesc "dispatch-admission-word-nat"
      | .directForwardHandledSlot    => unrestrictedNatDesc "direct-forward-handled-nat"
      | .companionBurstCountSlot     => unrestrictedNatDesc "companion-burst-count-nat" }

theorem hotDispatchAdmissionUpdatePreservesColdSlots
    (rec : Record DirectForwardSlot DfdVal)
    (nextWord : Nat)
    (hAcc : directForwardRecordDesc.accepts rec = true)
    (other : DirectForwardSlot)
    (hNe : other ≠ .dispatchAdmissionWordSlot) :
    (directForwardRecordDesc.set rec .dispatchAdmissionWordSlot nextWord).map
        directForwardRecordDesc.accepts = .ok true ∧
    (directForwardRecordDesc.set rec .dispatchAdmissionWordSlot nextWord).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : directForwardRecordDesc.keys.any
      (fun candidate => decide (candidate = DirectForwardSlot.dispatchAdmissionWordSlot)) = true := by
    decide
  have hField : (directForwardRecordDesc.field .dispatchAdmissionWordSlot).accepts nextWord = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      directForwardRecordDesc rec .dispatchAdmissionWordSlot nextWord hAcc hDecl hField,
    RecordDescription.set_lookup_other
      directForwardRecordDesc rec .dispatchAdmissionWordSlot other nextWord hNe hDecl hField
  ⟩

def DfdPatch.noop : DfdPatch where
  apply := fun st => st
  touched := []
  frame := fun _ _ _ => rfl
  obligations := []

def foldDfdPatches (ps : List DfdPatch) : DfdPatch :=
  ps.foldl Patch.then DfdPatch.noop

def HotDfdPatch (p : DfdPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotDfdPatch
    (acc : DfdPatch) (ps : List DfdPatch)
    (hAcc : HotDfdPatch acc)
    (hAll : ∀ p ∈ ps, HotDfdPatch p) :
    HotDfdPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
    apply ih (acc.then p)
    · intro k hk
      rcases List.mem_append.mp hk with hInA | hInP
      · exact hAcc k hInA
      · exact hAll p (List.mem_cons_self ..) k hInP
    · intro q hq
      exact hAll q (List.mem_cons_of_mem p hq)

theorem unboundedHotDfdPatchesPreserveColdSlots
    (ps : List DfdPatch)
    (hHot : ∀ p ∈ ps, HotDfdPatch p)
    (st : DfdState)
    (slot : DirectForwardSlot)
    (hCold : slot.isCold = true) :
    (foldDfdPatches ps).apply st slot = st slot := by
  have hAllHot : HotDfdPatch (foldDfdPatches ps) :=
    foldlHotDfdPatch DfdPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldDfdPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblDirectForwardZeroSpawnContract : Obligation DirectForwardSlot DfdVal where
  dependencies :=
    [ .repoProductionCondvarBudget, .rawMutexBudget
    , .perRequestEngineSpawnBudget, .perRequestRouterSpawnBudget, .cacheLinePadSlots ]
  holds := fun st =>
    st .repoProductionCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .perRequestEngineSpawnBudget = 0 ∧
    st .perRequestRouterSpawnBudget = 0 ∧
    st .cacheLinePadSlots ≥ 16
  stable := by
    intro before after hAgree hHolds
    have hCv := hAgree .repoProductionCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hEs := hAgree .perRequestEngineSpawnBudget (by simp)
    have hRs := hAgree .perRequestRouterSpawnBudget (by simp)
    have hCp := hAgree .cacheLinePadSlots (by simp)
    rw [← hCv, ← hRm, ← hEs, ← hRs, ← hCp]
    exact hHolds

def hotDfdAtomicStepPatch
    (nextAdmission nextHandled nextBurst : Nat) :
    DfdPatch where
  apply := fun st k => match k with
    | .dispatchAdmissionWordSlot => nextAdmission
    | .directForwardHandledSlot  => nextHandled
    | .companionBurstCountSlot   => nextBurst
    | other                      => st other
  touched := [.dispatchAdmissionWordSlot, .directForwardHandledSlot, .companionBurstCountSlot]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotDfdStepPreservesZeroSpawnObligation
    (st : DfdState)
    (nextAdmission nextHandled nextBurst : Nat)
    (hHolds : oblDirectForwardZeroSpawnContract.holds st) :
    oblDirectForwardZeroSpawnContract.holds
      ((hotDfdAtomicStepPatch nextAdmission nextHandled nextBurst).apply st) := by
  apply oblDirectForwardZeroSpawnContract.stable st
    ((hotDfdAtomicStepPatch nextAdmission nextHandled nextBurst).apply st)
  · intro dep hDep
    simp [oblDirectForwardZeroSpawnContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: SharedCellRefinement & ComponentPublication Closure -/

theorem sharedDispatchPolicyTableSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedDispatchPolicyTableWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure DirectForwardCert where
  repoProductionCondvarCount  : Nat
  rawMutexCount               : Nat
  perRequestEngineSpawnCount  : Nat
  perRequestRouterSpawnCount  : Nat
  cacheLinePadSlotCount       : Nat
  deriving DecidableEq, Repr

def directForwardCertAdmissible (c : DirectForwardCert) : Bool :=
  decide (c.repoProductionCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.perRequestEngineSpawnCount = 0 ∧
          c.perRequestRouterSpawnCount = 0 ∧
          c.cacheLinePadSlotCount ≥ 16)

def publishDirectForwardOnce
    (currentHead : Option DirectForwardCert)
    (cand : DirectForwardCert) :
    Result (Option DirectForwardCert) :=
  installChecked (none : Option DirectForwardCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (directForwardCertAdmissible cand)

theorem componentPublicationRejectsAnyInvalidDirectForwardContract
    (currentHead : Option DirectForwardCert)
    (cand : DirectForwardCert)
    (hInvalid : directForwardCertAdmissible cand = false) :
    publishDirectForwardOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishDirectForwardOnce, installChecked, install, hInvalid]

theorem componentPublicationPermanentOnceValidDirectForward
    (existing cand : DirectForwardCert) :
    publishDirectForwardOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishDirectForwardOnce, installChecked, install]

/-! ## Section D: Unbounded Hardware-Adaptive Dispatch Worker Sizing Laws -/

def clampNat (lo hi x : Nat) : Nat :=
  Nat.max lo (Nat.min hi x)

def pressureScaleNum (pressure : Nat) : Nat :=
  if pressure == 0 then 4
  else if pressure == 1 then 2
  else 1

def computeAdaptiveDispatchWorkers
    (pcores ecores pressure maxCap : Nat) (heterogeneous : Bool) : Nat :=
  clampNat 1 (Nat.max 1 maxCap)
    (((if heterogeneous then Nat.max 1 (Nat.max 1 pcores + ecores) else Nat.max 1 pcores) *
        pressureScaleNum pressure) / 4)

theorem adaptiveDispatchWorkersPositive
    (pcores ecores pressure maxCap : Nat) (heterogeneous : Bool) :
    computeAdaptiveDispatchWorkers pcores ecores pressure maxCap heterogeneous ≥ 1 := by
  unfold computeAdaptiveDispatchWorkers clampNat
  exact Nat.le_max_left 1 _

theorem adaptiveDispatchWorkersBounded
    (pcores ecores pressure maxCap : Nat) (heterogeneous : Bool) :
    computeAdaptiveDispatchWorkers pcores ecores pressure maxCap heterogeneous ≤ Nat.max 1 maxCap := by
  unfold computeAdaptiveDispatchWorkers clampNat
  exact Nat.max_le.mpr ⟨Nat.le_max_left 1 maxCap, Nat.min_le_left _ _⟩

theorem pressureScaleAntitone
    (pA pB : Nat) (hLe : pA ≤ pB) :
    pressureScaleNum pB ≤ pressureScaleNum pA := by
  unfold pressureScaleNum
  by_cases hA0 : pA = 0
  · subst hA0
    by_cases hB0 : pB = 0
    · subst hB0; decide
    · by_cases hB1 : pB = 1
      · subst hB1; decide
      · simp [hB0, hB1]
  · by_cases hA1 : pA = 1
    · subst hA1
      have hBne0 : pB ≠ 0 := by omega
      by_cases hB1 : pB = 1
      · subst hB1; decide
      · simp [hBne0, hB1]
    · have hBne0 : pB ≠ 0 := by omega
      have hBne1 : pB ≠ 1 := by omega
      simp [hA0, hA1, hBne0, hBne1]

theorem adaptiveDispatchWorkersAntitoneInPressure
    (pcores ecores pA pB maxCap : Nat) (heterogeneous : Bool)
    (hLe : pA ≤ pB) :
    computeAdaptiveDispatchWorkers pcores ecores pB maxCap heterogeneous ≤
      computeAdaptiveDispatchWorkers pcores ecores pA maxCap heterogeneous := by
  unfold computeAdaptiveDispatchWorkers clampNat
  have hP := pressureScaleAntitone pA pB hLe
  have hMul :
      (if heterogeneous then Nat.max 1 (Nat.max 1 pcores + ecores) else Nat.max 1 pcores) *
          pressureScaleNum pB ≤
      (if heterogeneous then Nat.max 1 (Nat.max 1 pcores + ecores) else Nat.max 1 pcores) *
          pressureScaleNum pA :=
    Nat.mul_le_mul_left _ hP
  have hDiv := Nat.div_le_div_right (c := 4) hMul
  have hMin :
      Nat.min (Nat.max 1 maxCap)
        (((if heterogeneous then Nat.max 1 (Nat.max 1 pcores + ecores) else Nat.max 1 pcores) *
            pressureScaleNum pB) / 4) ≤
      Nat.min (Nat.max 1 maxCap)
        (((if heterogeneous then Nat.max 1 (Nat.max 1 pcores + ecores) else Nat.max 1 pcores) *
            pressureScaleNum pA) / 4) :=
    Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) hDiv⟩
  exact Nat.max_le.mpr ⟨Nat.le_max_left 1 _, Nat.le_trans hMin (Nat.le_max_right 1 _)⟩

/-! ## Section E: Unbounded Packed Admission Bijection & Drain-Before-Stop Conservation -/

def encodePackedAdmission (closed : Bool) (inFlight : Nat) : Nat :=
  2 * inFlight + (if closed then 1 else 0)

def decodePackedClosed (packed : Nat) : Bool :=
  (packed % 2) == 1

def decodePackedInFlight (packed : Nat) : Nat :=
  packed / 2

theorem packedAdmissionRoundtripClosed (closed : Bool) (inFlight : Nat) :
    decodePackedClosed (encodePackedAdmission closed inFlight) = closed := by
  cases closed <;> simp [decodePackedClosed, encodePackedAdmission] <;> omega

theorem packedAdmissionRoundtripInFlight (closed : Bool) (inFlight : Nat) :
    decodePackedInFlight (encodePackedAdmission closed inFlight) = inFlight := by
  cases closed <;> simp [decodePackedInFlight, encodePackedAdmission] <;> omega

theorem packedAdmissionInjective
    (cA cB : Bool) (nA nB : Nat)
    (hEq : encodePackedAdmission cA nA = encodePackedAdmission cB nB) :
    cA = cB ∧ nA = nB := by
  have hC := congrArg decodePackedClosed hEq
  have hN := congrArg decodePackedInFlight hEq
  rw [packedAdmissionRoundtripClosed, packedAdmissionRoundtripClosed] at hC
  rw [packedAdmissionRoundtripInFlight, packedAdmissionRoundtripInFlight] at hN
  exact ⟨hC, hN⟩

structure DispatchPoolModel where
  packedAdmission : Nat
  workerCount     : Nat
  admitted        : Nat
  settledNormal   : Nat
  settledError    : Nat
  rejectedClosed  : Nat
  drainPosted     : Bool
  stopsSent       : Nat
  workersJoined   : Nat
  deriving Repr, DecidableEq

def poolClosed (m : DispatchPoolModel) : Bool :=
  decodePackedClosed m.packedAdmission

def poolInFlight (m : DispatchPoolModel) : Nat :=
  decodePackedInFlight m.packedAdmission

def dispatchPoolInvariant (m : DispatchPoolModel) : Prop :=
  m.workerCount ≥ 1 ∧
  poolInFlight m + m.settledNormal + m.settledError = m.admitted ∧
  (m.drainPosted = true → poolClosed m = true ∧ poolInFlight m = 0) ∧
  (m.stopsSent > 0 → m.drainPosted = true) ∧
  m.workersJoined ≤ m.stopsSent ∧
  m.stopsSent ≤ m.workerCount

def mkDispatchPoolModel (workers : Nat) : DispatchPoolModel :=
  { packedAdmission := encodePackedAdmission false 0
  , workerCount := Nat.max 1 workers
  , admitted := 0
  , settledNormal := 0
  , settledError := 0
  , rejectedClosed := 0
  , drainPosted := false
  , stopsSent := 0
  , workersJoined := 0 }

inductive DispatchPoolEvent where
  | tryAdmit
  | settleNormal
  | settleError
  | initiateClose
  | sendWorkerStop
  | joinWorker
  deriving Repr, DecidableEq

def stepDispatchPool (m : DispatchPoolModel) (ev : DispatchPoolEvent) : DispatchPoolModel :=
  match ev with
  | .tryAdmit =>
      if poolClosed m then
        { m with rejectedClosed := m.rejectedClosed + 1 }
      else
        { m with
          packedAdmission := encodePackedAdmission false (poolInFlight m + 1)
          admitted := m.admitted + 1 }
  | .settleNormal =>
      if poolInFlight m > 0 then
        { m with
          packedAdmission := encodePackedAdmission (poolClosed m) (poolInFlight m - 1)
          settledNormal := m.settledNormal + 1
          drainPosted := m.drainPosted || (poolClosed m && (poolInFlight m - 1 == 0)) }
      else
        m
  | .settleError =>
      if poolInFlight m > 0 then
        { m with
          packedAdmission := encodePackedAdmission (poolClosed m) (poolInFlight m - 1)
          settledError := m.settledError + 1
          drainPosted := m.drainPosted || (poolClosed m && (poolInFlight m - 1 == 0)) }
      else
        m
  | .initiateClose =>
      if poolClosed m then
        m
      else
        { m with
          packedAdmission := encodePackedAdmission true (poolInFlight m)
          drainPosted := m.drainPosted || (poolInFlight m == 0) }
  | .sendWorkerStop =>
      if m.drainPosted && m.stopsSent < m.workerCount then
        { m with stopsSent := m.stopsSent + 1 }
      else
        m
  | .joinWorker =>
      if m.workersJoined < m.stopsSent then
        { m with workersJoined := m.workersJoined + 1 }
      else
        m

theorem mkDispatchPoolSatisfiesInvariant (workers : Nat) :
    dispatchPoolInvariant (mkDispatchPoolModel workers) := by
  unfold dispatchPoolInvariant mkDispatchPoolModel poolClosed poolInFlight
  simp only [packedAdmissionRoundtripClosed, packedAdmissionRoundtripInFlight]
  refine ⟨Nat.le_max_left 1 workers, by simp, ?_, ?_, Nat.le_refl 0, Nat.zero_le _⟩
  · intro h; cases h
  · intro h; omega

theorem stepDispatchPoolPreservesInvariant
    (m : DispatchPoolModel) (ev : DispatchPoolEvent)
    (hInv : dispatchPoolInvariant m) :
    dispatchPoolInvariant (stepDispatchPool m ev) := by
  rcases hInv with ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩
  cases ev with
  | tryAdmit =>
      unfold stepDispatchPool
      by_cases hC : poolClosed m = true
      · simp only [hC, ↓reduceIte]
        exact ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩
      · have hCf : poolClosed m = false := by cases hc : poolClosed m <;> simp_all
        simp only [hCf, Bool.false_eq_true, ↓reduceIte]
        unfold dispatchPoolInvariant poolClosed poolInFlight
        simp only [packedAdmissionRoundtripClosed, packedAdmissionRoundtripInFlight]
        refine ⟨hW, by unfold poolInFlight at hCons; omega, ?_, hStopDrain, hJoinLe, hStopLe⟩
        intro hD
        have ⟨hCt, _⟩ := hDrain hD
        rw [hCf] at hCt
        cases hCt
  | settleNormal =>
      unfold stepDispatchPool
      by_cases hPos : poolInFlight m > 0
      · simp only [hPos, ↓reduceIte]
        unfold dispatchPoolInvariant poolClosed poolInFlight
        simp only [packedAdmissionRoundtripClosed, packedAdmissionRoundtripInFlight]
        refine ⟨hW, by unfold poolInFlight at hCons hPos; omega, ?_, ?_, hJoinLe, hStopLe⟩
        · intro hOr
          cases hD : m.drainPosted with
          | true =>
              have ⟨_, hZ⟩ := hDrain hD
              omega
          | false =>
              simp only [hD, Bool.false_or, Bool.and_eq_true, beq_iff_eq] at hOr
              exact ⟨hOr.1, hOr.2⟩
        · intro hSp
          have hD := hStopDrain hSp
          simp [hD]
      · simp only [hPos, ↓reduceIte]
        exact ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩
  | settleError =>
      unfold stepDispatchPool
      by_cases hPos : poolInFlight m > 0
      · simp only [hPos, ↓reduceIte]
        unfold dispatchPoolInvariant poolClosed poolInFlight
        simp only [packedAdmissionRoundtripClosed, packedAdmissionRoundtripInFlight]
        refine ⟨hW, by unfold poolInFlight at hCons hPos; omega, ?_, ?_, hJoinLe, hStopLe⟩
        · intro hOr
          cases hD : m.drainPosted with
          | true =>
              have ⟨_, hZ⟩ := hDrain hD
              omega
          | false =>
              simp only [hD, Bool.false_or, Bool.and_eq_true, beq_iff_eq] at hOr
              exact ⟨hOr.1, hOr.2⟩
        · intro hSp
          have hD := hStopDrain hSp
          simp [hD]
      · simp only [hPos, ↓reduceIte]
        exact ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩
  | initiateClose =>
      unfold stepDispatchPool
      by_cases hC : poolClosed m = true
      · simp only [hC, ↓reduceIte]
        exact ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩
      · have hCf : poolClosed m = false := by cases hc : poolClosed m <;> simp_all
        simp only [hCf, Bool.false_eq_true, ↓reduceIte]
        unfold dispatchPoolInvariant poolClosed poolInFlight
        simp only [packedAdmissionRoundtripClosed, packedAdmissionRoundtripInFlight]
        refine ⟨hW, hCons, ?_, ?_, hJoinLe, hStopLe⟩
        · intro hOr
          cases hD : m.drainPosted with
          | true =>
              have ⟨hCt, _⟩ := hDrain hD
              rw [hCf] at hCt
              cases hCt
          | false =>
              simp only [hD, Bool.false_or, beq_iff_eq] at hOr
              exact ⟨trivial, hOr⟩
        · intro hSp
          have hD := hStopDrain hSp
          simp [hD]
  | sendWorkerStop =>
      unfold stepDispatchPool
      by_cases hCond : m.drainPosted = true ∧ m.stopsSent < m.workerCount
      · simp only [hCond.1, hCond.2, decide_true, Bool.and_self, ↓reduceIte]
        unfold dispatchPoolInvariant poolClosed poolInFlight
        dsimp only
        refine ⟨hW, hCons, ?_, ?_, by omega, by omega⟩
        · intro _; exact hDrain hCond.1
        · intro _; rfl
      · have hB : (m.drainPosted && decide (m.stopsSent < m.workerCount)) = false := by
          cases hd : m.drainPosted <;> by_cases hlt : m.stopsSent < m.workerCount <;> simp_all
        simp only [hB, Bool.false_eq_true, ↓reduceIte]
        exact ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩
  | joinWorker =>
      unfold stepDispatchPool
      by_cases hLt : m.workersJoined < m.stopsSent
      · simp only [hLt, ↓reduceIte]
        unfold dispatchPoolInvariant poolClosed poolInFlight
        dsimp only
        exact ⟨hW, hCons, hDrain, hStopDrain, by omega, hStopLe⟩
      · simp only [hLt, ↓reduceIte]
        exact ⟨hW, hCons, hDrain, hStopDrain, hJoinLe, hStopLe⟩

def runDispatchPoolTrace (m : DispatchPoolModel) : List DispatchPoolEvent → DispatchPoolModel
  | [] => m
  | ev :: rest => runDispatchPoolTrace (stepDispatchPool m ev) rest

theorem dispatchPoolTracePreservesInvariant
    (m : DispatchPoolModel) (trace : List DispatchPoolEvent)
    (hInv : dispatchPoolInvariant m) :
    dispatchPoolInvariant (runDispatchPoolTrace m trace) := by
  induction trace generalizing m with
  | nil => exact hInv
  | cons ev rest ih =>
      exact ih _ (stepDispatchPoolPreservesInvariant m ev hInv)

theorem closedPoolRejectsAdmitFailClosed
    (m : DispatchPoolModel) (hClosed : poolClosed m = true) :
    let m' := stepDispatchPool m .tryAdmit
    poolClosed m' = true ∧
    poolInFlight m' = poolInFlight m ∧
    m'.admitted = m.admitted ∧
    m'.rejectedClosed = m.rejectedClosed + 1 := by
  simp [stepDispatchPool, hClosed]
  exact ⟨hClosed, rfl⟩

theorem drainBeforeStopGuaranteesZeroLostInFlight
    (m : DispatchPoolModel) (hInv : dispatchPoolInvariant m)
    (hStopped : m.stopsSent > 0) :
    poolClosed m = true ∧
    poolInFlight m = 0 ∧
    m.settledNormal + m.settledError = m.admitted := by
  rcases hInv with ⟨_, hCons, hDrain, hStopDrain, _, _⟩
  have hD := hStopDrain hStopped
  have ⟨hC, hZ⟩ := hDrain hD
  exact ⟨hC, hZ, by omega⟩

/-! ## Section F: Unbounded Zero-Thread DirectReplyPeer Proxy Forwarding Safety -/

inductive ForwardReplyKind where
  | normalReply
  | disconnectReply
  deriving Repr, DecidableEq

structure DirectForwardTargetModel where
  expectedSeqno  : Nat
  handled        : Bool
  deliveredCount : Nat
  suppressedDup  : Nat
  rejectedStale  : Nat
  spawnedThreads : Nat
  lastKind       : Option ForwardReplyKind
  deriving Repr, DecidableEq

def mkDirectForwardTarget (seqno : Nat) : DirectForwardTargetModel :=
  { expectedSeqno := seqno
  , handled := false
  , deliveredCount := 0
  , suppressedDup := 0
  , rejectedStale := 0
  , spawnedThreads := 0
  , lastKind := none }

def directForwardTargetInvariant (t : DirectForwardTargetModel) : Prop :=
  t.spawnedThreads = 0 ∧
  t.deliveredCount ≤ 1 ∧
  (t.handled = true ↔ t.deliveredCount = 1) ∧
  (t.deliveredCount = 1 ↔ t.lastKind.isSome)

def stepDirectForwardReply
    (t : DirectForwardTargetModel) (seqno : Nat) (kind : ForwardReplyKind) :
    DirectForwardTargetModel :=
  if seqno ≠ t.expectedSeqno then
    { t with rejectedStale := t.rejectedStale + 1 }
  else if t.handled then
    { t with suppressedDup := t.suppressedDup + 1 }
  else
    { t with
      handled := true
      deliveredCount := t.deliveredCount + 1
      lastKind := some kind }

theorem mkDirectForwardTargetSatisfiesInvariant (seqno : Nat) :
    directForwardTargetInvariant (mkDirectForwardTarget seqno) := by
  unfold directForwardTargetInvariant mkDirectForwardTarget
  simp

theorem stepDirectForwardReplyPreservesInvariant
    (t : DirectForwardTargetModel) (seqno : Nat) (kind : ForwardReplyKind)
    (hInv : directForwardTargetInvariant t) :
    directForwardTargetInvariant (stepDirectForwardReply t seqno kind) := by
  rcases hInv with ⟨hZero, hLe, hIff, hKind⟩
  unfold stepDirectForwardReply
  split
  · exact ⟨hZero, hLe, hIff, hKind⟩
  · split
    · exact ⟨hZero, hLe, hIff, hKind⟩
    · rename_i _ hH
      have hHf : t.handled = false := by cases hh : t.handled <;> simp_all
      have hDelZero : t.deliveredCount = 0 := by
        cases hc : t.deliveredCount with
        | zero => rfl
        | succ n =>
            have hOne : t.deliveredCount = 1 := by omega
            have hHt := hIff.mpr hOne
            rw [hHf] at hHt
            cases hHt
      unfold directForwardTargetInvariant
      simp [hZero, hDelZero]

def runDirectForwardTrace
    (t : DirectForwardTargetModel) : List (Nat × ForwardReplyKind) → DirectForwardTargetModel
  | [] => t
  | (seq, k) :: rest => runDirectForwardTrace (stepDirectForwardReply t seq k) rest

theorem directForwardTracePreservesExactOnceAndZeroSpawns
    (t : DirectForwardTargetModel) (trace : List (Nat × ForwardReplyKind))
    (hInv : directForwardTargetInvariant t) :
    directForwardTargetInvariant (runDirectForwardTrace t trace) := by
  induction trace generalizing t with
  | nil => exact hInv
  | cons ev rest ih =>
      rcases ev with ⟨seq, k⟩
      exact ih _ (stepDirectForwardReplyPreservesInvariant t seq k hInv)

theorem directForwardMatchingArrivalSettlesOnce
    (seqno : Nat) (kind : ForwardReplyKind) (tail : List (Nat × ForwardReplyKind)) :
    let final := runDirectForwardTrace (stepDirectForwardReply (mkDirectForwardTarget seqno) seqno kind) tail
    final.deliveredCount = 1 ∧ final.handled = true ∧ final.spawnedThreads = 0 := by
  have hStepInv :
      directForwardTargetInvariant
        (stepDirectForwardReply (mkDirectForwardTarget seqno) seqno kind) :=
    stepDirectForwardReplyPreservesInvariant _ _ _ (mkDirectForwardTargetSatisfiesInvariant seqno)
  have hStepHandled :
      (stepDirectForwardReply (mkDirectForwardTarget seqno) seqno kind).handled = true := by
    simp [stepDirectForwardReply, mkDirectForwardTarget]
  have hMono : ∀ (u : DirectForwardTargetModel) (tr : List (Nat × ForwardReplyKind)),
      directForwardTargetInvariant u → u.handled = true →
      (runDirectForwardTrace u tr).handled = true ∧
      (runDirectForwardTrace u tr).deliveredCount = 1 ∧
      (runDirectForwardTrace u tr).spawnedThreads = 0 := by
    intro u tr
    induction tr generalizing u with
    | nil =>
        intro hU hHu
        rcases hU with ⟨hZ, _, hIff, _⟩
        exact ⟨hHu, hIff.mp hHu, hZ⟩
    | cons ev rest ih =>
        intro hU hHu
        rcases ev with ⟨sq, kd⟩
        have hU' := stepDirectForwardReplyPreservesInvariant u sq kd hU
        have hHu' : (stepDirectForwardReply u sq kd).handled = true := by
          unfold stepDirectForwardReply
          by_cases hS : sq ≠ u.expectedSeqno
          · simp [hS, hHu]
          · simp [hS, hHu]
        exact ih _ hU' hHu'
  have hRes := hMono _ tail hStepInv hStepHandled
  exact ⟨hRes.2.1, hRes.1, hRes.2.2⟩

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  actorDirectForwardDispatchEntry
  proves: [unboundedHotDfdPatchesPreserveColdSlots,
           hotDfdStepPreservesZeroSpawnObligation,
           adaptiveDispatchWorkersPositive,
           adaptiveDispatchWorkersBounded,
           directForwardTracePreservesExactOnceAndZeroSpawns,
           directForwardMatchingArrivalSettlesOnce]

end Kontinuum.ActorDirectForwardDispatchProtocol
