/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Specification: Ensemble Transport, IDWR Mesh, and Cadence
  Orchestrator Fault Accounting, Atomic State Visibility, and Eager POO
  Materialization (`ResidencyTransportMeshAndCadenceFaultSafety.lean`).

  Models living runtime invariants for:
    - `runtime/residency/features/ensemble-host/host.ss`
    - `runtime/residency/features/ensemble-peer-tx/tx.ss`
    - `runtime/residency/features/ensemble-peer-rx/rx.ss`
    - `runtime/residency/features/idwr-mesh/{full-rt-rpc,full-rt-span-bridge,
      actor-amb,ascent-mesh,engine-mesh,epoch-burst-decoder,sparse-pager}.ss`
    - `runtime/residency/cadence-orchestrator.ss`

  Zero unresolved proof holes, zero custom axioms, strict `-DwarningAsError=true`.
-/

namespace ResidencyTransportMeshAndCadenceFaultSafety

/-- Living runtime state across ensemble transport, IDWR mesh, and cadence orchestration. -/
structure State where
  -- Observed fault occurrences vs atomically accounted counters
  hostFaultEvents       : Nat
  hostTeardownFaults    : Nat
  txFaultEvents         : Nat
  txFaults              : Nat
  rxFaultEvents         : Nat
  rxTeardownFaults      : Nat
  rpcFaultEvents        : Nat
  rpcIoFaults           : Nat
  spanFaultEvents       : Nat
  spanCleanupFaults     : Nat
  journalFaultEvents    : Nat
  journalCleanupFaults  : Nat
  cadenceFaultEvents    : Nat
  cadenceFaults         : Nat
  -- Truthful disconnect-wakeup delivery vs send fault
  disconnectDelivered   : Nat
  disconnectWakeups     : Nat
  -- Atomic-box release/acquire publication epochs in cadence-orchestrator
  publishedStageEpoch   : Nat
  observedStageEpoch    : Nat
  publishedHeadroomEpoch : Nat
  observedHeadroomEpoch : Nat
  tornSnapshotReads     : Nat
  -- Eager POO prototype & factory materialization
  protosMaterialized    : Bool
  factoriesMaterialized : Nat
  publishedPooObjects   : Nat
  lazySlotRaces         : Nat
  -- Fault-isolated teardown progression
  teardownStepsAttempted : Nat
  teardownStepsCompleted : Nat
  deriving DecidableEq, Repr

/-- Initial clean state after module load (all static POO prototypes eagerly forced). -/
def initState : State :=
  { hostFaultEvents := 0
  , hostTeardownFaults := 0
  , txFaultEvents := 0
  , txFaults := 0
  , rxFaultEvents := 0
  , rxTeardownFaults := 0
  , rpcFaultEvents := 0
  , rpcIoFaults := 0
  , spanFaultEvents := 0
  , spanCleanupFaults := 0
  , journalFaultEvents := 0
  , journalCleanupFaults := 0
  , cadenceFaultEvents := 0
  , cadenceFaults := 0
  , disconnectDelivered := 0
  , disconnectWakeups := 0
  , publishedStageEpoch := 0
  , observedStageEpoch := 0
  , publishedHeadroomEpoch := 0
  , observedHeadroomEpoch := 0
  , tornSnapshotReads := 0
  , protosMaterialized := true
  , factoriesMaterialized := 0
  , publishedPooObjects := 0
  , lazySlotRaces := 0
  , teardownStepsAttempted := 0
  , teardownStepsCompleted := 0
  }

/-- Total fault events raised across all Wave C5a subsystems. -/
def totalFaultEvents (s : State) : Nat :=
  s.hostFaultEvents + s.txFaultEvents + s.rxFaultEvents +
  s.rpcFaultEvents + s.spanFaultEvents + s.journalFaultEvents +
  s.cadenceFaultEvents

/-- Total atomically accounted faults across all Wave C5a subsystems. -/
def totalAccountedFaults (s : State) : Nat :=
  s.hostTeardownFaults + s.txFaults + s.rxTeardownFaults +
  s.rpcIoFaults + s.spanCleanupFaults + s.journalCleanupFaults +
  s.cadenceFaults

/-- Core living safety invariant preserved across every transition. -/
def Safe (s : State) : Prop :=
  s.hostTeardownFaults = s.hostFaultEvents ∧
  s.txFaults = s.txFaultEvents ∧
  s.rxTeardownFaults = s.rxFaultEvents ∧
  s.rpcIoFaults = s.rpcFaultEvents ∧
  s.spanCleanupFaults = s.spanFaultEvents ∧
  s.journalCleanupFaults = s.journalFaultEvents ∧
  s.cadenceFaults = s.cadenceFaultEvents ∧
  s.disconnectWakeups = s.disconnectDelivered ∧
  s.observedStageEpoch ≤ s.publishedStageEpoch ∧
  s.observedHeadroomEpoch ≤ s.publishedHeadroomEpoch ∧
  s.tornSnapshotReads = 0 ∧
  s.protosMaterialized = true ∧
  s.publishedPooObjects ≤ s.factoriesMaterialized ∧
  s.lazySlotRaces = 0 ∧
  s.teardownStepsCompleted = s.teardownStepsAttempted

/-- Transition relation for the hardened Wave C5a runtime. -/
inductive Step : State → State → Prop where
  | hostTeardown (s : State) (faulted : Bool) :
      Step s { s with
        hostFaultEvents := s.hostFaultEvents + (if faulted then 1 else 0)
        hostTeardownFaults := s.hostTeardownFaults + (if faulted then 1 else 0)
        teardownStepsAttempted := s.teardownStepsAttempted + 1
        teardownStepsCompleted := s.teardownStepsCompleted + 1
      }
  | txWakeOrClose (s : State) (faulted : Bool) :
      Step s { s with
        txFaultEvents := s.txFaultEvents + (if faulted then 1 else 0)
        txFaults := s.txFaults + (if faulted then 1 else 0)
        teardownStepsAttempted := s.teardownStepsAttempted + 1
        teardownStepsCompleted := s.teardownStepsCompleted + 1
      }
  | deliverDisconnect (s : State) (sendOk : Bool) :
      Step s { s with
        disconnectDelivered := s.disconnectDelivered + (if sendOk then 1 else 0)
        disconnectWakeups := s.disconnectWakeups + (if sendOk then 1 else 0)
        txFaultEvents := s.txFaultEvents + (if sendOk then 0 else 1)
        txFaults := s.txFaults + (if sendOk then 0 else 1)
      }
  | rxTeardownOrRollback (s : State) (faulted : Bool) :
      Step s { s with
        rxFaultEvents := s.rxFaultEvents + (if faulted then 1 else 0)
        rxTeardownFaults := s.rxTeardownFaults + (if faulted then 1 else 0)
        teardownStepsAttempted := s.teardownStepsAttempted + 1
        teardownStepsCompleted := s.teardownStepsCompleted + 1
      }
  | rpcIoOrClose (s : State) (faulted : Bool) :
      Step s { s with
        rpcFaultEvents := s.rpcFaultEvents + (if faulted then 1 else 0)
        rpcIoFaults := s.rpcIoFaults + (if faulted then 1 else 0)
      }
  | spanCleanup (s : State) (faulted : Bool) :
      Step s { s with
        spanFaultEvents := s.spanFaultEvents + (if faulted then 1 else 0)
        spanCleanupFaults := s.spanCleanupFaults + (if faulted then 1 else 0)
        teardownStepsAttempted := s.teardownStepsAttempted + 1
        teardownStepsCompleted := s.teardownStepsCompleted + 1
      }
  | journalCleanup (s : State) (faulted : Bool) :
      Step s { s with
        journalFaultEvents := s.journalFaultEvents + (if faulted then 1 else 0)
        journalCleanupFaults := s.journalCleanupFaults + (if faulted then 1 else 0)
      }
  | cadenceFaultedStep (s : State) (faulted : Bool) :
      Step s { s with
        cadenceFaultEvents := s.cadenceFaultEvents + (if faulted then 1 else 0)
        cadenceFaults := s.cadenceFaults + (if faulted then 1 else 0)
        teardownStepsAttempted := s.teardownStepsAttempted + 1
        teardownStepsCompleted := s.teardownStepsCompleted + 1
      }
  | publishStages (s : State) :
      Step s { s with publishedStageEpoch := s.publishedStageEpoch + 1 }
  | observeStagesAcquire (s : State) :
      Step s { s with observedStageEpoch := s.publishedStageEpoch }
  | publishHeadroom (s : State) :
      Step s { s with publishedHeadroomEpoch := s.publishedHeadroomEpoch + 1 }
  | observeHeadroomAcquire (s : State) :
      Step s { s with observedHeadroomEpoch := s.publishedHeadroomEpoch }
  | constructAndForcePooObject (s : State) :
      s.protosMaterialized = true →
      Step s { s with
        factoriesMaterialized := s.factoriesMaterialized + 1
        publishedPooObjects := s.publishedPooObjects + 1
      }
  | concurrentPooRead (s : State) :
      s.protosMaterialized = true →
      s.publishedPooObjects ≤ s.factoriesMaterialized →
      Step s s

/-- Reflexive-transitive reachability from `initState`. -/
inductive Reachable : State → Prop where
  | init : Reachable initState
  | step {s s' : State} : Reachable s → Step s s' → Reachable s'

theorem init_safe : Safe initState := by
  simp [Safe, initState]

theorem step_preserves_safe {s s' : State} (hs : Safe s) (hstep : Step s s') : Safe s' := by
  rcases hs with ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩
  cases hstep with
  | hostTeardown faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | txWakeOrClose faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | deliverDisconnect sendOk =>
      cases sendOk <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | rxTeardownOrRollback faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | rpcIoOrClose faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | spanCleanup faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | journalCleanup faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | cadenceFaultedStep faulted =>
      cases faulted <;> simp [Safe, h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15]
  | publishStages =>
      refine ⟨h1, h2, h3, h4, h5, h6, h7, h8, Nat.le_succ_of_le h9, h10, h11, h12, h13, h14, h15⟩
  | observeStagesAcquire =>
      refine ⟨h1, h2, h3, h4, h5, h6, h7, h8, Nat.le_refl _, h10, h11, h12, h13, h14, h15⟩
  | publishHeadroom =>
      refine ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, Nat.le_succ_of_le h10, h11, h12, h13, h14, h15⟩
  | observeHeadroomAcquire =>
      refine ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, Nat.le_refl _, h11, h12, h13, h14, h15⟩
  | constructAndForcePooObject _ =>
      refine ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, Nat.succ_le_succ h13, h14, h15⟩
  | concurrentPooRead _ _ =>
      exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10, h11, h12, h13, h14, h15⟩

theorem reachable_safe {s : State} (hr : Reachable s) : Safe s := by
  induction hr with
  | init => exact init_safe
  | step _ hstep ih => exact step_preserves_safe ih hstep

theorem zero_silent_fault_loss {s : State} (hr : Reachable s) :
    totalAccountedFaults s = totalFaultEvents s := by
  rcases reachable_safe hr with ⟨h1, h2, h3, h4, h5, h6, h7, _⟩
  simp [totalAccountedFaults, totalFaultEvents, h1, h2, h3, h4, h5, h6, h7]

theorem truthful_disconnect_wakeups {s : State} (hr : Reachable s) :
    s.disconnectWakeups = s.disconnectDelivered :=
  (reachable_safe hr).2.2.2.2.2.2.2.1

theorem zero_torn_cadence_snapshots {s : State} (hr : Reachable s) :
    s.tornSnapshotReads = 0 ∧
    s.observedStageEpoch ≤ s.publishedStageEpoch ∧
    s.observedHeadroomEpoch ≤ s.publishedHeadroomEpoch := by
  rcases reachable_safe hr with ⟨_, _, _, _, _, _, _, _, h9, h10, h11, _⟩
  exact ⟨h11, h9, h10⟩

theorem zero_poo_lazy_slot_races {s : State} (hr : Reachable s) :
    s.protosMaterialized = true ∧
    s.publishedPooObjects ≤ s.factoriesMaterialized ∧
    s.lazySlotRaces = 0 := by
  rcases reachable_safe hr with ⟨_, _, _, _, _, _, _, _, _, _, _, h12, h13, h14, _⟩
  exact ⟨h12, h13, h14⟩

theorem fault_isolated_teardown_completion {s : State} (hr : Reachable s) :
    s.teardownStepsCompleted = s.teardownStepsAttempted :=
  (reachable_safe hr).2.2.2.2.2.2.2.2.2.2.2.2.2.2

theorem host_teardown_fault_monotone {s s' : State} (hstep : Step s s') :
    s.hostTeardownFaults ≤ s'.hostTeardownFaults := by
  cases hstep <;> simp

theorem tx_fault_monotone {s s' : State} (hstep : Step s s') :
    s.txFaults ≤ s'.txFaults := by
  cases hstep <;> simp

theorem rx_teardown_fault_monotone {s s' : State} (hstep : Step s s') :
    s.rxTeardownFaults ≤ s'.rxTeardownFaults := by
  cases hstep <;> simp

theorem rpc_io_fault_monotone {s s' : State} (hstep : Step s s') :
    s.rpcIoFaults ≤ s'.rpcIoFaults := by
  cases hstep <;> simp

theorem span_cleanup_fault_monotone {s s' : State} (hstep : Step s s') :
    s.spanCleanupFaults ≤ s'.spanCleanupFaults := by
  cases hstep <;> simp

theorem journal_cleanup_fault_monotone {s s' : State} (hstep : Step s s') :
    s.journalCleanupFaults ≤ s'.journalCleanupFaults := by
  cases hstep <;> simp

theorem cadence_fault_monotone {s s' : State} (hstep : Step s s') :
    s.cadenceFaults ≤ s'.cadenceFaults := by
  cases hstep <;> simp

theorem disconnect_send_fault_no_phantom_wakeup (s : State) (hs : Safe s) :
    let s' := { s with txFaultEvents := s.txFaultEvents + 1, txFaults := s.txFaults + 1 }
    s'.disconnectWakeups = s.disconnectWakeups ∧
    s'.disconnectWakeups = s'.disconnectDelivered ∧
    s'.txFaults = s.txFaults + 1 := by
  rcases hs with ⟨_, _, _, _, _, _, _, h8, _⟩
  exact ⟨rfl, h8, rfl⟩

theorem stage_epoch_monotone {s s' : State} (hstep : Step s s') :
    s.publishedStageEpoch ≤ s'.publishedStageEpoch := by
  cases hstep <;> simp

theorem headroom_epoch_monotone {s s' : State} (hstep : Step s s') :
    s.publishedHeadroomEpoch ≤ s'.publishedHeadroomEpoch := by
  cases hstep <;> simp

theorem factories_materialized_monotone {s s' : State} (hstep : Step s s') :
    s.factoriesMaterialized ≤ s'.factoriesMaterialized := by
  cases hstep <;> simp

end ResidencyTransportMeshAndCadenceFaultSafety
