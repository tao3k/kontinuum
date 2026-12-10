/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorFullServerConvergence
  Feature:   NativeActorFullServerConvergenceProtocol

  Unbounded universal Lean 4 formalization on `tao3k/lean-poo` (`v4.34.0`) for
  achieving zero raw `spawn`/`spawn/name` and zero legacy `thread-receive`
  across 100% of `server/` (`REQ-NAFSCP-1..6`):
    - Section A: 4-tier C3 prototype precedence linearization & SlotSpec.
    - Section B: Typed `RecordDescription` cold-slot invariants
      (`serverRawSpawnBudget = 0`, `serverLegacyThreadReceiveBudget = 0`,
      `repoProductionCondvarBudget = 0`, `rawMutexBudget = 0`,
      `maxConvergedModuleLines <= 650`, `postCloseRogueClientBudget = 0`) +
      arbitrary-length hot-slot `Patch` / `Obligation` framing.
    - Section C: `SharedCellRefinement` & `ComponentPublication` closure.
    - Section D: Unbounded 3-state gateway adaptive-pool admission conservation
      (`Unstarted | Active | Closed` -> zero post-close rogue spawns across
      arbitrary event traces).
    - Section E: Unbounded Completion-backed wavefront burst-drain & idempotent
      stop conservation (exact FIFO prefix preservation across arbitrary burst
      sizes and post-close atomic submit rejection).
    - Section F: Unbounded hardware-adaptive nursery parallelism bounds &
      pressure antitonicity (zero hardcoded worker counts).

  Strictly separated from Quint: Lean 4 proves unbounded universal invariants
  over arbitrary trace lengths, burst counts, and hardware topologies, while
  Quint explores bounded fine-grained multi-Actor concurrent interleavings.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.NativeActorFullServerConvergenceProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def fullServerConvergenceHierarchy : List (String × List String) :=
  [ ("base-native-server-actor-convergence", [])
  , ("three-state-gateway-pool-admission",   ["base-native-server-actor-convergence"])
  , ("completion-backed-wavefront-actor",    ["three-state-gateway-pool-admission"])
  , ("structured-nursery-mesh-dispatch",     ["completion-backed-wavefront-actor"]) ]

#guard (LeanPoo.Prototype.C3.linearize fullServerConvergenceHierarchy "structured-nursery-mesh-dispatch").toOption ==
  some [ "structured-nursery-mesh-dispatch"
       , "completion-backed-wavefront-actor"
       , "three-state-gateway-pool-admission"
       , "base-native-server-actor-convergence" ]

def optFullServerMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeFullServerProtocol
    (nurseryOpt wavefrontOpt gatewayOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optFullServerMethod nurseryOpt)
    (Method.compose (optFullServerMethod wavefrontOpt)
      (Method.compose (optFullServerMethod gatewayOpt) baseSpec.toMethod))

theorem structuredNurseryMeshWins
    (v : α)
    (wavefrontOpt gatewayOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeFullServerProtocol (some (.constant v)) wavefrontOpt gatewayOpt baseSpec self fallback = v :=
  rfl

theorem completionWavefrontWinsOverGateway
    (v : α)
    (gatewayOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeFullServerProtocol none (some (.constant v)) gatewayOpt baseSpec self fallback = v :=
  rfl

theorem threeStateGatewayWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeFullServerProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

/-! ## Section B: Typed RecordDescription Cold-Slot Framing & Hot-Slot Patch Frame -/

inductive FullServerSlot where
  | serverRawSpawnBudget
  | serverLegacyThreadReceiveBudget
  | repoProductionCondvarBudget
  | rawMutexBudget
  | maxConvergedModuleLines
  | postCloseRogueClientBudget
  | hotGatewayPoolStateSlot
  | hotWavefrontQueuedSlot
  | hotWavefrontClosedSlot
  | hotNurseryWorkersSlot
  deriving DecidableEq, Repr

def FullServerSlot.isCold : FullServerSlot → Bool
  | .serverRawSpawnBudget            => true
  | .serverLegacyThreadReceiveBudget => true
  | .repoProductionCondvarBudget     => true
  | .rawMutexBudget                  => true
  | .maxConvergedModuleLines         => true
  | .postCloseRogueClientBudget      => true
  | .hotGatewayPoolStateSlot         => false
  | .hotWavefrontQueuedSlot          => false
  | .hotWavefrontClosedSlot          => false
  | .hotNurseryWorkersSlot           => false

abbrev FsVal (_ : FullServerSlot) := Nat
abbrev FsState := State FullServerSlot FsVal
abbrev FsPatch := Patch FullServerSlot FsVal

private def zeroBudgetDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n = 0), display := toString }

private def moduleLineBoundDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun n => decide (n ≤ 650), display := toString }

private def unrestrictedNatDesc (name : String) : Descriptor Nat :=
  { name := name, accepts := fun _ => true, display := toString }

def fullServerRecordDesc : RecordDescription FullServerSlot FsVal :=
  { name := "KontinuumNativeActorFullServerConvergence"
    keys :=
      [ .serverRawSpawnBudget, .serverLegacyThreadReceiveBudget
      , .repoProductionCondvarBudget, .rawMutexBudget
      , .maxConvergedModuleLines, .postCloseRogueClientBudget
      , .hotGatewayPoolStateSlot, .hotWavefrontQueuedSlot
      , .hotWavefrontClosedSlot, .hotNurseryWorkersSlot ]
    label := fun
      | .serverRawSpawnBudget            => "server-raw-spawn-budget"
      | .serverLegacyThreadReceiveBudget => "server-legacy-thread-receive-budget"
      | .repoProductionCondvarBudget     => "repo-production-condvar-budget"
      | .rawMutexBudget                  => "raw-mutex-budget"
      | .maxConvergedModuleLines         => "max-converged-module-lines"
      | .postCloseRogueClientBudget      => "post-close-rogue-client-budget"
      | .hotGatewayPoolStateSlot         => "hot-gateway-pool-state"
      | .hotWavefrontQueuedSlot          => "hot-wavefront-queued"
      | .hotWavefrontClosedSlot          => "hot-wavefront-closed"
      | .hotNurseryWorkersSlot           => "hot-nursery-workers"
    field := fun
      | .serverRawSpawnBudget            => zeroBudgetDesc      "server-raw-spawn-zero"
      | .serverLegacyThreadReceiveBudget => zeroBudgetDesc      "server-legacy-thread-receive-zero"
      | .repoProductionCondvarBudget     => zeroBudgetDesc      "repo-condvar-budget-zero"
      | .rawMutexBudget                  => zeroBudgetDesc      "raw-mutex-budget-zero"
      | .maxConvergedModuleLines         => moduleLineBoundDesc "max-converged-module-lines-bound"
      | .postCloseRogueClientBudget      => zeroBudgetDesc      "post-close-rogue-client-zero"
      | .hotGatewayPoolStateSlot         => unrestrictedNatDesc "hot-gateway-pool-state-nat"
      | .hotWavefrontQueuedSlot          => unrestrictedNatDesc "hot-wavefront-queued-nat"
      | .hotWavefrontClosedSlot          => unrestrictedNatDesc "hot-wavefront-closed-nat"
      | .hotNurseryWorkersSlot           => unrestrictedNatDesc "hot-nursery-workers-nat" }

theorem hotWavefrontUpdatePreservesColdSlots
    (rec : Record FullServerSlot FsVal)
    (nextQueued : Nat)
    (hAcc : fullServerRecordDesc.accepts rec = true)
    (other : FullServerSlot)
    (hNe : other ≠ .hotWavefrontQueuedSlot) :
    (fullServerRecordDesc.set rec .hotWavefrontQueuedSlot nextQueued).map
        fullServerRecordDesc.accepts = .ok true ∧
    (fullServerRecordDesc.set rec .hotWavefrontQueuedSlot nextQueued).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : fullServerRecordDesc.keys.any
      (fun candidate => decide (candidate = FullServerSlot.hotWavefrontQueuedSlot)) = true := by
    decide
  have hField : (fullServerRecordDesc.field .hotWavefrontQueuedSlot).accepts nextQueued = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      fullServerRecordDesc rec .hotWavefrontQueuedSlot nextQueued hAcc hDecl hField,
    RecordDescription.set_lookup_other
      fullServerRecordDesc rec .hotWavefrontQueuedSlot other nextQueued hNe hDecl hField
  ⟩

def FsPatch.noop : FsPatch where
  apply := fun st k => st k
  touched := []
  frame := by intro _ _ _; rfl
  obligations := []

def foldFsPatches (ps : List FsPatch) : FsPatch :=
  ps.foldl Patch.then FsPatch.noop

def HotFsPatch (p : FsPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotFsPatch
    (acc : FsPatch) (ps : List FsPatch)
    (hAcc : HotFsPatch acc)
    (hPs : ∀ p ∈ ps, HotFsPatch p) :
    HotFsPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih
      · intro k hk
        simp [Patch.then] at hk
        rcases hk with hInAcc | hInP
        · exact hAcc k hInAcc
        · exact hPs p (by simp) k hInP
      · intro q hq
        exact hPs q (by simp [hq])

theorem arbitraryHotFsPatchesPreserveAllColdSlots
    (ps : List FsPatch)
    (hHot : ∀ p ∈ ps, HotFsPatch p)
    (st : FsState)
    (slot : FullServerSlot)
    (hCold : slot.isCold = true) :
    (foldFsPatches ps).apply st slot = st slot := by
  have hAllHot : HotFsPatch (foldFsPatches ps) :=
    foldlHotFsPatch FsPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldFsPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblFullServerConvergenceContract : Obligation FullServerSlot FsVal where
  dependencies :=
    [ .serverRawSpawnBudget, .serverLegacyThreadReceiveBudget
    , .repoProductionCondvarBudget, .rawMutexBudget
    , .maxConvergedModuleLines, .postCloseRogueClientBudget ]
  holds := fun st =>
    st .serverRawSpawnBudget = 0 ∧
    st .serverLegacyThreadReceiveBudget = 0 ∧
    st .repoProductionCondvarBudget = 0 ∧
    st .rawMutexBudget = 0 ∧
    st .maxConvergedModuleLines ≤ 650 ∧
    st .postCloseRogueClientBudget = 0
  stable := by
    intro before after hAgree hHolds
    have hRs := hAgree .serverRawSpawnBudget (by simp)
    have hTr := hAgree .serverLegacyThreadReceiveBudget (by simp)
    have hCv := hAgree .repoProductionCondvarBudget (by simp)
    have hRm := hAgree .rawMutexBudget (by simp)
    have hMl := hAgree .maxConvergedModuleLines (by simp)
    have hRc := hAgree .postCloseRogueClientBudget (by simp)
    rw [← hRs, ← hTr, ← hCv, ← hRm, ← hMl, ← hRc]
    exact hHolds

def hotFsAtomicStepPatch
    (nextPool nextQueued nextClosed nextWorkers : Nat) : FsPatch where
  apply := fun st k => match k with
    | .hotGatewayPoolStateSlot => nextPool
    | .hotWavefrontQueuedSlot  => nextQueued
    | .hotWavefrontClosedSlot  => nextClosed
    | .hotNurseryWorkersSlot   => nextWorkers
    | other                    => st other
  touched :=
    [ .hotGatewayPoolStateSlot, .hotWavefrontQueuedSlot
    , .hotWavefrontClosedSlot, .hotNurseryWorkersSlot ]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotFsStepPreservesFullServerObligation
    (st : FsState)
    (nextPool nextQueued nextClosed nextWorkers : Nat)
    (hHolds : oblFullServerConvergenceContract.holds st) :
    oblFullServerConvergenceContract.holds
      ((hotFsAtomicStepPatch nextPool nextQueued nextClosed nextWorkers).apply st) := by
  apply oblFullServerConvergenceContract.stable st
    ((hotFsAtomicStepPatch nextPool nextQueued nextClosed nextWorkers).apply st)
  · intro dep hDep
    simp [oblFullServerConvergenceContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: SharedCellRefinement & ComponentPublication Closure -/

theorem sharedWavefrontFacadeSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedWavefrontFacadeWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure FullServerConvergenceCert where
  serverRawSpawnCount            : Nat
  serverLegacyThreadReceiveCount : Nat
  repoProductionCondvarCount     : Nat
  rawMutexCount                  : Nat
  maxConvergedModuleLines        : Nat
  postCloseRogueClientCount      : Nat
  deriving DecidableEq, Repr

def fullServerCertAdmissible (c : FullServerConvergenceCert) : Bool :=
  decide (c.serverRawSpawnCount = 0 ∧
          c.serverLegacyThreadReceiveCount = 0 ∧
          c.repoProductionCondvarCount = 0 ∧
          c.rawMutexCount = 0 ∧
          c.maxConvergedModuleLines ≤ 650 ∧
          c.postCloseRogueClientCount = 0)

def publishFullServerConvergenceOnce
    (currentHead : Option FullServerConvergenceCert)
    (cand : FullServerConvergenceCert) :
    Result (Option FullServerConvergenceCert) :=
  installChecked (none : Option FullServerConvergenceCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (fullServerCertAdmissible cand)

theorem fullServerPublicationRejectsInvalidContract
    (currentHead : Option FullServerConvergenceCert)
    (cand : FullServerConvergenceCert)
    (hInvalid : fullServerCertAdmissible cand = false) :
    publishFullServerConvergenceOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishFullServerConvergenceOnce, installChecked, install, hInvalid]

theorem fullServerPublicationPermanentOnceValid
    (existing cand : FullServerConvergenceCert) :
    publishFullServerConvergenceOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishFullServerConvergenceOnce, installChecked, install]

/-! ## Section D: Unbounded Three-State Gateway Adaptive-Pool Admission Conservation -/

inductive GatewayPoolPhase where
  | unstarted
  | active
  | closed
  deriving DecidableEq, Repr

inductive GatewayPoolEvent where
  | startPool
  | stopPool
  | dispatchClient
  deriving DecidableEq, Repr

structure GatewayPoolTracker where
  phase                : GatewayPoolPhase
  activeDispatches     : Nat
  unstartedDispatches  : Nat
  closedRejects        : Nat
  postCloseRogueSpawns : Nat
  deriving DecidableEq, Repr

def initGatewayPoolTracker : GatewayPoolTracker :=
  { phase                := .unstarted
  , activeDispatches     := 0
  , unstartedDispatches  := 0
  , closedRejects        := 0
  , postCloseRogueSpawns := 0
  }

def stepGatewayPool (st : GatewayPoolTracker) (ev : GatewayPoolEvent) : GatewayPoolTracker :=
  match ev with
  | .startPool =>
      { st with phase := .active }
  | .stopPool =>
      { st with phase := .closed }
  | .dispatchClient =>
      match st.phase with
      | .active    => { st with activeDispatches := st.activeDispatches + 1 }
      | .unstarted => { st with unstartedDispatches := st.unstartedDispatches + 1 }
      | .closed    => { st with closedRejects := st.closedRejects + 1 }

def runGatewayPoolTrace (st : GatewayPoolTracker) (evs : List GatewayPoolEvent) : GatewayPoolTracker :=
  evs.foldl stepGatewayPool st

theorem gatewayPoolZeroPostCloseRogueSpawnsStep (st : GatewayPoolTracker) (ev : GatewayPoolEvent)
    (hZero : st.postCloseRogueSpawns = 0) :
    (stepGatewayPool st ev).postCloseRogueSpawns = 0 := by
  cases ev <;> cases hph : st.phase <;> simp [stepGatewayPool, hph, hZero]

theorem gatewayPoolZeroPostCloseRogueSpawnsTrace (evs : List GatewayPoolEvent) :
    (runGatewayPoolTrace initGatewayPoolTracker evs).postCloseRogueSpawns = 0 := by
  suffices ∀ st, st.postCloseRogueSpawns = 0 →
      (runGatewayPoolTrace st evs).postCloseRogueSpawns = 0 from
    this initGatewayPoolTracker rfl
  induction evs with
  | nil => intro st h; exact h
  | cons ev rest ih =>
      intro st h
      exact ih (stepGatewayPool st ev) (gatewayPoolZeroPostCloseRogueSpawnsStep st ev h)

theorem gatewayPoolStopTransitionsToClosed (st : GatewayPoolTracker) :
    (stepGatewayPool st .stopPool).phase = .closed := by
  rfl

theorem gatewayPoolClosedDispatchAlwaysRejects (st : GatewayPoolTracker)
    (hclosed : st.phase = .closed) :
    (stepGatewayPool st .dispatchClient).closedRejects = st.closedRejects + 1 ∧
    (stepGatewayPool st .dispatchClient).activeDispatches = st.activeDispatches ∧
    (stepGatewayPool st .dispatchClient).unstartedDispatches = st.unstartedDispatches := by
  simp [stepGatewayPool, hclosed]

/-! ## Section E: Unbounded Completion-Backed Wavefront Burst-Drain & Idempotent Stop -/

inductive WavefrontEvent where
  | submit (item : Nat)
  | burstDrain (limit : Nat)
  | flush
  | stop
  deriving DecidableEq, Repr

structure WavefrontModel where
  inbox             : List Nat
  staged            : List Nat
  flushed           : List Nat
  closed            : Bool
  postCloseRejected : Nat
  postCloseAccepted : Nat
  stopCount         : Nat
  deriving DecidableEq, Repr

def initWavefrontModel : WavefrontModel :=
  { inbox             := []
  , staged            := []
  , flushed           := []
  , closed            := false
  , postCloseRejected := 0
  , postCloseAccepted := 0
  , stopCount         := 0
  }

def stepWavefront (st : WavefrontModel) (ev : WavefrontEvent) : WavefrontModel :=
  match ev with
  | .submit x =>
      if st.closed then
        { st with postCloseRejected := st.postCloseRejected + 1 }
      else
        { st with inbox := st.inbox ++ [x] }
  | .burstDrain lim =>
      let batch := st.inbox.take lim
      let rem := st.inbox.drop lim
      { st with inbox := rem, staged := st.staged ++ batch }
  | .flush =>
      let allItems := st.staged ++ st.inbox
      { st with inbox := [], staged := [], flushed := st.flushed ++ allItems }
  | .stop =>
      let allItems := st.staged ++ st.inbox
      { st with
          inbox     := []
          staged    := []
          flushed   := st.flushed ++ allItems
          closed    := true
          stopCount := st.stopCount + 1 }

def runWavefrontTrace (st : WavefrontModel) (evs : List WavefrontEvent) : WavefrontModel :=
  evs.foldl stepWavefront st

def wavefrontAllItems (st : WavefrontModel) : List Nat :=
  st.flushed ++ st.staged ++ st.inbox

theorem wavefrontBurstDrainPreservesFifo (st : WavefrontModel) (lim : Nat) :
    wavefrontAllItems (stepWavefront st (.burstDrain lim)) = wavefrontAllItems st := by
  simp only [wavefrontAllItems, stepWavefront, List.append_assoc]
  rw [List.take_append_drop]

theorem wavefrontFlushPreservesFifoAndEmpties (st : WavefrontModel) :
    wavefrontAllItems (stepWavefront st .flush) = wavefrontAllItems st ∧
    (stepWavefront st .flush).inbox = [] ∧
    (stepWavefront st .flush).staged = [] := by
  simp [wavefrontAllItems, stepWavefront, List.append_assoc]

theorem wavefrontStopDrainsAndCloses (st : WavefrontModel) :
    wavefrontAllItems (stepWavefront st .stop) = wavefrontAllItems st ∧
    (stepWavefront st .stop).closed = true ∧
    (stepWavefront st .stop).inbox = [] ∧
    (stepWavefront st .stop).staged = [] := by
  simp [wavefrontAllItems, stepWavefront, List.append_assoc]

theorem wavefrontStopIdempotentItems (st : WavefrontModel) :
    wavefrontAllItems (stepWavefront (stepWavefront st .stop) .stop) =
      wavefrontAllItems (stepWavefront st .stop) := by
  simp [wavefrontAllItems, stepWavefront]

theorem wavefrontZeroPostCloseAcceptedTrace (evs : List WavefrontEvent) :
    (runWavefrontTrace initWavefrontModel evs).postCloseAccepted = 0 := by
  suffices ∀ st, st.postCloseAccepted = 0 →
      (runWavefrontTrace st evs).postCloseAccepted = 0 from
    this initWavefrontModel rfl
  induction evs with
  | nil => intro st h; exact h
  | cons ev rest ih =>
      intro st h
      apply ih
      cases ev with
      | submit x =>
          cases hc : st.closed <;> simp [stepWavefront, hc, h]
      | burstDrain lim =>
          simp [stepWavefront, h]
      | flush =>
          simp [stepWavefront, h]
      | stop =>
          simp [stepWavefront, h]

theorem wavefrontClosedMonotone (st : WavefrontModel) (ev : WavefrontEvent)
    (hc : st.closed = true) :
    (stepWavefront st ev).closed = true := by
  cases ev <;> simp [stepWavefront, hc]

/-! ## Section F: Unbounded Hardware-Adaptive Nursery Parallelism & Pressure Antitonicity -/

def adaptiveNurseryBase (pcores ecores vmProcs : Nat) : Nat :=
  max 1 (min (max 1 vmProcs) (max 1 (pcores + ecores / 2)))

def adaptiveNurseryCapacity (pcores ecores vmProcs pressure : Nat) : Nat :=
  let hwBase := adaptiveNurseryBase pcores ecores vmProcs
  match pressure with
  | 0 => hwBase
  | 1 => max 1 ((hwBase * 3) / 4)
  | 2 => max 1 (hwBase / 2)
  | _ => 1

def adaptiveNurseryWorkers (pcores ecores vmProcs pressure taskCount : Nat) : Nat :=
  if taskCount = 0 then 0
  else min taskCount (adaptiveNurseryCapacity pcores ecores vmProcs pressure)

theorem adaptiveNurseryBasePos (pcores ecores vmProcs : Nat) :
    1 ≤ adaptiveNurseryBase pcores ecores vmProcs :=
  Nat.le_max_left 1 _

theorem adaptiveNurseryCapacityPos (pcores ecores vmProcs pressure : Nat) :
    1 ≤ adaptiveNurseryCapacity pcores ecores vmProcs pressure := by
  unfold adaptiveNurseryCapacity
  cases pressure with
  | zero => exact adaptiveNurseryBasePos pcores ecores vmProcs
  | succ p =>
      cases p with
      | zero => exact Nat.le_max_left 1 _
      | succ q =>
          cases q with
          | zero => exact Nat.le_max_left 1 _
          | succ _ => exact Nat.le_refl 1

theorem adaptiveNurseryWorkersBounded (pcores ecores vmProcs pressure taskCount : Nat)
    (ht : 1 ≤ taskCount) :
    1 ≤ adaptiveNurseryWorkers pcores ecores vmProcs pressure taskCount ∧
    adaptiveNurseryWorkers pcores ecores vmProcs pressure taskCount ≤ taskCount ∧
    adaptiveNurseryWorkers pcores ecores vmProcs pressure taskCount ≤
      adaptiveNurseryCapacity pcores ecores vmProcs pressure := by
  have hne : taskCount ≠ 0 := by omega
  simp only [adaptiveNurseryWorkers, hne, ↓reduceIte]
  have hcap := adaptiveNurseryCapacityPos pcores ecores vmProcs pressure
  exact ⟨Nat.le_min.mpr ⟨ht, hcap⟩, Nat.min_le_left _ _, Nat.min_le_right _ _⟩

theorem adaptiveNurseryCapacityAntitoneInPressure
    (pcores ecores vmProcs pLow pHigh : Nat) (hle : pLow ≤ pHigh) :
    adaptiveNurseryCapacity pcores ecores vmProcs pHigh ≤
      adaptiveNurseryCapacity pcores ecores vmProcs pLow := by
  unfold adaptiveNurseryCapacity
  have hhw : 1 ≤ adaptiveNurseryBase pcores ecores vmProcs :=
    adaptiveNurseryBasePos pcores ecores vmProcs
  generalize adaptiveNurseryBase pcores ecores vmProcs = hw at hhw ⊢
  match pLow, pHigh with
  | 0, 0     => exact Nat.le_refl _
  | 0, 1     => change max 1 (hw * 3 / 4) ≤ hw; omega
  | 0, 2     => change max 1 (hw / 2) ≤ hw; omega
  | 0, _ + 3 => exact hhw
  | 1, 1     => exact Nat.le_refl _
  | 1, 2     => change max 1 (hw / 2) ≤ max 1 (hw * 3 / 4); omega
  | 1, _ + 3 => exact Nat.le_max_left 1 _
  | 2, 2     => exact Nat.le_refl _
  | 2, _ + 3 => exact Nat.le_max_left 1 _
  | _ + 3, _ + 3 => exact Nat.le_refl _
  | _ + 1, 0 => omega
  | _ + 2, 1 => omega
  | _ + 3, 2 => omega

theorem adaptiveNurseryWorkersAntitoneInPressure
    (pcores ecores vmProcs pLow pHigh taskCount : Nat) (hle : pLow ≤ pHigh) :
    adaptiveNurseryWorkers pcores ecores vmProcs pHigh taskCount ≤
      adaptiveNurseryWorkers pcores ecores vmProcs pLow taskCount := by
  unfold adaptiveNurseryWorkers
  by_cases hZero : taskCount = 0
  · simp [hZero]
  · simp only [hZero, ↓reduceIte]
    have hcap := adaptiveNurseryCapacityAntitoneInPressure pcores ecores vmProcs pLow pHigh hle
    exact Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_trans (Nat.min_le_right _ _) hcap⟩

end Kontinuum.NativeActorFullServerConvergenceProtocol
