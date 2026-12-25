/-
  ResidencyStorageSessionAndActorFaultSafety.lean

  Formal unbounded safety invariants for residency storage cleanup,
  cross-thread atomic KV-disk hydration handoff, tier-cascade and shadow-anchor
  teardown isolation, MoE-strata/KV-slice/layer-stream fault accounting,
  offheap-session/request-cascade/actor/triple-overlap teardown isolation, and
  eager POO prototype/factory materialization.

  Models strictly living runtime invariants across:
    - runtime/residency/delta-strata-safetensors.ss
    - runtime/residency/device-shadow-anchor-bridge.ss
    - runtime/residency/dram-tier-cascade-coordinator.ss
    - runtime/residency/peft-adapter-bundle.ss
    - runtime/residency/stratum-lazy-exporter.ss
    - runtime/residency/features/cartridge-plane/bank.ss
    - runtime/residency/features/expert-mesh/bridge.ss
    - runtime/residency/features/hole-dag-actors/actor.ss
    - runtime/residency/features/kv-disk-store/store.ss
    - runtime/residency/features/kv-slice-worker/worker.ss
    - runtime/residency/features/layer-stream-coherency/layer-slice-continuation.ss
    - runtime/residency/features/moe-strata-cache/cache.ss
    - runtime/residency/features/offheap-session/{branch-steal-mesh,merkle-kv-prefix,session}.ss
    - runtime/residency/features/policy-timeline/timeline.ss
    - runtime/residency/features/request-cascade/{single-flight-forest,spec-memo-tree}.ss
    - runtime/residency/features/span-serving-actors/actor.ss
    - runtime/residency/features/subspace-head-bank/bank.ss
    - runtime/residency/features/triple-overlap-scheduler/scheduler.ss
-/

namespace ResidencyStorageSessionAndActorFaultSafety

structure State where
  -- Atomic temp-file cleanup domain
  tmpCleanupFaults          : Nat
  tmpCleanupObserved        : Nat
  -- Shadow-anchor & tier-cascade child teardown isolation
  shadowClosed              : Bool
  tierCascadeClosed         : Bool
  compFabricClosed          : Bool
  shadowTeardownFaults      : Nat
  shadowTeardownObserved    : Nat
  -- Cross-thread KV-disk atomic res-box single-take handoff
  hydrateProduced           : Bool
  hydratePresent            : Bool
  hydrateTakes              : Nat
  diskWaitFaults            : Nat
  diskWaitObserved          : Nat
  -- MoE lane release, KV-slice post, and layer-slice abort drain
  streamOpFaults            : Nat
  streamOpObserved          : Nat
  -- Offheap session, request cascade, actor, and triple-overlap teardown
  actorClosed               : Bool
  actorCloseExecutions      : Nat
  actorFaults               : Nat
  actorObserved             : Nat
  -- Eager POO prototype & factory materialization before SMP publication
  protoMaterialized         : Bool
  publishedRef              : Bool
  concurrentReads           : Nat
  unforcedReadRaces         : Nat
  deriving Repr, DecidableEq

def initState : State :=
  { tmpCleanupFaults       := 0
  , tmpCleanupObserved     := 0
  , shadowClosed           := false
  , tierCascadeClosed      := false
  , compFabricClosed       := false
  , shadowTeardownFaults   := 0
  , shadowTeardownObserved := 0
  , hydrateProduced        := false
  , hydratePresent         := false
  , hydrateTakes           := 0
  , diskWaitFaults         := 0
  , diskWaitObserved       := 0
  , streamOpFaults         := 0
  , streamOpObserved       := 0
  , actorClosed            := false
  , actorCloseExecutions   := 0
  , actorFaults            := 0
  , actorObserved          := 0
  , protoMaterialized      := false
  , publishedRef           := false
  , concurrentReads        := 0
  , unforcedReadRaces      := 0 }

inductive Step : State -> State -> Prop where
  | tmpCleanup (s : State) (faulted : Bool) :
      Step s
        { s with
          tmpCleanupFaults   := s.tmpCleanupFaults + (if faulted then 1 else 0),
          tmpCleanupObserved := s.tmpCleanupObserved + (if faulted then 1 else 0) }
  | shadowClose (s : State) (tierFault compFault : Bool) :
      s.shadowClosed = false ->
      Step s
        { s with
          shadowClosed           := true,
          tierCascadeClosed      := true,
          compFabricClosed       := true,
          shadowTeardownFaults   := s.shadowTeardownFaults
                                      + (if tierFault then 1 else 0)
                                      + (if compFault then 1 else 0),
          shadowTeardownObserved := s.shadowTeardownObserved
                                      + (if tierFault then 1 else 0)
                                      + (if compFault then 1 else 0) }
  | hydratePublish (s : State) :
      s.hydrateProduced = false ->
      Step s
        { s with
          hydrateProduced := true,
          hydratePresent  := true }
  | hydrateAtomicTake (s : State) (waitFault : Bool) :
      s.hydratePresent = true ->
      Step s
        { s with
          hydratePresent   := false,
          hydrateTakes     := s.hydrateTakes + 1,
          diskWaitFaults   := s.diskWaitFaults + (if waitFault then 1 else 0),
          diskWaitObserved := s.diskWaitObserved + (if waitFault then 1 else 0) }
  | hydrateWaitOnly (s : State) (waitFault : Bool) :
      Step s
        { s with
          diskWaitFaults   := s.diskWaitFaults + (if waitFault then 1 else 0),
          diskWaitObserved := s.diskWaitObserved + (if waitFault then 1 else 0) }
  | streamOp (s : State) (faulted : Bool) :
      Step s
        { s with
          streamOpFaults   := s.streamOpFaults + (if faulted then 1 else 0),
          streamOpObserved := s.streamOpObserved + (if faulted then 1 else 0) }
  | actorReply (s : State) (faulted : Bool) :
      Step s
        { s with
          actorFaults   := s.actorFaults + (if faulted then 1 else 0),
          actorObserved := s.actorObserved + (if faulted then 1 else 0) }
  | actorCloseOnce (s : State) (stopFault joinFault : Bool) :
      s.actorClosed = false ->
      Step s
        { s with
          actorClosed          := true,
          actorCloseExecutions := s.actorCloseExecutions + 1,
          actorFaults          := s.actorFaults
                                    + (if stopFault then 1 else 0)
                                    + (if joinFault then 1 else 0),
          actorObserved        := s.actorObserved
                                    + (if stopFault then 1 else 0)
                                    + (if joinFault then 1 else 0) }
  | materializeProto (s : State) :
      s.protoMaterialized = false ->
      Step s { s with protoMaterialized := true }
  | publishProto (s : State) :
      s.protoMaterialized = true ->
      Step s { s with publishedRef := true }
  | concurrentRead (s : State) :
      s.publishedRef = true ->
      Step s
        { s with
          concurrentReads   := s.concurrentReads + 1,
          unforcedReadRaces := s.unforcedReadRaces + (if s.protoMaterialized then 0 else 1) }

inductive Reachable : State -> Prop where
  | init : Reachable initState
  | step {s s' : State} : Reachable s -> Step s s' -> Reachable s'

def Inv (s : State) : Prop :=
  s.tmpCleanupFaults = s.tmpCleanupObserved ∧
  s.shadowTeardownFaults = s.shadowTeardownObserved ∧
  (s.shadowClosed = true -> s.tierCascadeClosed = true ∧ s.compFabricClosed = true) ∧
  (s.hydratePresent = true -> s.hydrateProduced = true ∧ s.hydrateTakes = 0) ∧
  s.hydrateTakes ≤ (if s.hydrateProduced then 1 else 0) ∧
  s.diskWaitFaults = s.diskWaitObserved ∧
  s.streamOpFaults = s.streamOpObserved ∧
  s.actorFaults = s.actorObserved ∧
  s.actorCloseExecutions = (if s.actorClosed then 1 else 0) ∧
  (s.publishedRef = true -> s.protoMaterialized = true) ∧
  s.unforcedReadRaces = 0

theorem init_inv : Inv initState := by
  unfold Inv initState
  simp

theorem step_preserves_inv {s s' : State} (hinv : Inv s) (hstep : Step s s') : Inv s' := by
  rcases hinv with
    ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, hStr, hActF, hActC, hPub, hRace⟩
  cases hstep with
  | tmpCleanup faulted =>
      refine ⟨?_, hShF, hShC, hHydP, hHydT, hDisk, hStr, hActF, hActC, hPub, hRace⟩
      dsimp; omega
  | shadowClose tierFault compFault _ =>
      refine ⟨hTmp, ?_, ?_, hHydP, hHydT, hDisk, hStr, hActF, hActC, hPub, hRace⟩
      · dsimp; omega
      · intro _; exact ⟨rfl, rfl⟩
  | hydratePublish hnot =>
      refine ⟨hTmp, hShF, hShC, ?_, ?_, hDisk, hStr, hActF, hActC, hPub, hRace⟩
      · intro _
        have hz : s.hydrateTakes = 0 := by
          simp [hnot] at hHydT
          exact hHydT
        exact ⟨rfl, hz⟩
      · simp [hnot] at hHydT
        simp [hHydT]
  | hydrateAtomicTake waitFault hpres =>
      have ⟨hprod, hzero⟩ := hHydP hpres
      refine ⟨hTmp, hShF, hShC, ?_, ?_, ?_, hStr, hActF, hActC, hPub, hRace⟩
      · intro hfalse; cases hfalse
      · simp [hprod, hzero]
      · dsimp; omega
  | hydrateWaitOnly waitFault =>
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, ?_, hStr, hActF, hActC, hPub, hRace⟩
      dsimp; omega
  | streamOp faulted =>
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, ?_, hActF, hActC, hPub, hRace⟩
      dsimp; omega
  | actorReply faulted =>
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, hStr, ?_, hActC, hPub, hRace⟩
      dsimp; omega
  | actorCloseOnce stopFault joinFault hopen =>
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, hStr, ?_, ?_, hPub, hRace⟩
      · dsimp; omega
      · simp [hopen] at hActC
        simp [hActC]
  | materializeProto _ =>
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, hStr, hActF, hActC, ?_, hRace⟩
      intro _; rfl
  | publishProto hmat =>
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, hStr, hActF, hActC, ?_, hRace⟩
      intro _; exact hmat
  | concurrentRead hpublished =>
      have hmat := hPub hpublished
      refine ⟨hTmp, hShF, hShC, hHydP, hHydT, hDisk, hStr, hActF, hActC, hPub, ?_⟩
      simp [hmat, hRace]

theorem reachable_inv {s : State} (hr : Reachable s) : Inv s := by
  induction hr with
  | init => exact init_inv
  | step _ hstep ih => exact step_preserves_inv ih hstep

theorem tmp_cleanup_faults_exact {s : State} (hr : Reachable s) :
    s.tmpCleanupFaults = s.tmpCleanupObserved :=
  (reachable_inv hr).1

theorem shadow_teardown_faults_exact {s : State} (hr : Reachable s) :
    s.shadowTeardownFaults = s.shadowTeardownObserved :=
  (reachable_inv hr).2.1

theorem shadow_close_closes_both_children {s : State} (hr : Reachable s)
    (hclosed : s.shadowClosed = true) :
    s.tierCascadeClosed = true ∧ s.compFabricClosed = true :=
  (reachable_inv hr).2.2.1 hclosed

theorem hydrate_single_take_bounded {s : State} (hr : Reachable s) :
    s.hydrateTakes ≤ 1 := by
  have h := (reachable_inv hr).2.2.2.2.1
  by_cases hp : s.hydrateProduced <;> simp [hp] at h <;> omega

theorem hydrate_take_requires_production {s : State} (hr : Reachable s)
    (hnot : s.hydrateProduced = false) :
    s.hydrateTakes = 0 := by
  have h := (reachable_inv hr).2.2.2.2.1
  simp [hnot] at h
  exact h

theorem hydrate_present_means_untaken {s : State} (hr : Reachable s)
    (hpres : s.hydratePresent = true) :
    s.hydrateTakes = 0 :=
  ((reachable_inv hr).2.2.2.1 hpres).2

theorem disk_wait_faults_exact {s : State} (hr : Reachable s) :
    s.diskWaitFaults = s.diskWaitObserved :=
  (reachable_inv hr).2.2.2.2.2.1

theorem stream_op_faults_exact {s : State} (hr : Reachable s) :
    s.streamOpFaults = s.streamOpObserved :=
  (reachable_inv hr).2.2.2.2.2.2.1

theorem actor_faults_exact {s : State} (hr : Reachable s) :
    s.actorFaults = s.actorObserved :=
  (reachable_inv hr).2.2.2.2.2.2.2.1

theorem actor_close_exact_once {s : State} (hr : Reachable s) :
    s.actorCloseExecutions ≤ 1 := by
  have h := (reachable_inv hr).2.2.2.2.2.2.2.2.1
  by_cases hc : s.actorClosed <;> simp [hc] at h <;> omega

theorem actor_closed_implies_one_exec {s : State} (hr : Reachable s)
    (hc : s.actorClosed = true) :
    s.actorCloseExecutions = 1 := by
  have h := (reachable_inv hr).2.2.2.2.2.2.2.2.1
  simp [hc] at h
  exact h

theorem published_proto_materialized {s : State} (hr : Reachable s)
    (hp : s.publishedRef = true) :
    s.protoMaterialized = true :=
  (reachable_inv hr).2.2.2.2.2.2.2.2.2.1 hp

theorem zero_unforced_read_races {s : State} (hr : Reachable s) :
    s.unforcedReadRaces = 0 :=
  (reachable_inv hr).2.2.2.2.2.2.2.2.2.2

theorem total_faults_conserved {s : State} (hr : Reachable s) :
    s.tmpCleanupFaults + s.shadowTeardownFaults + s.diskWaitFaults +
      s.streamOpFaults + s.actorFaults =
    s.tmpCleanupObserved + s.shadowTeardownObserved + s.diskWaitObserved +
      s.streamOpObserved + s.actorObserved := by
  have h1 := tmp_cleanup_faults_exact hr
  have h2 := shadow_teardown_faults_exact hr
  have h3 := disk_wait_faults_exact hr
  have h4 := stream_op_faults_exact hr
  have h5 := actor_faults_exact hr
  omega

theorem step_faults_monotonic {s s' : State} (hstep : Step s s') :
    s.tmpCleanupFaults ≤ s'.tmpCleanupFaults ∧
    s.shadowTeardownFaults ≤ s'.shadowTeardownFaults ∧
    s.diskWaitFaults ≤ s'.diskWaitFaults ∧
    s.streamOpFaults ≤ s'.streamOpFaults ∧
    s.actorFaults ≤ s'.actorFaults := by
  cases hstep <;> refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> dsimp <;> omega

theorem step_shadow_closed_monotonic {s s' : State} (hstep : Step s s')
    (hc : s.shadowClosed = true) :
    s'.shadowClosed = true := by
  cases hstep <;> simp [hc]

theorem step_actor_closed_monotonic {s s' : State} (hstep : Step s s')
    (hc : s.actorClosed = true) :
    s'.actorClosed = true := by
  cases hstep <;> simp [hc]

end ResidencyStorageSessionAndActorFaultSafety
